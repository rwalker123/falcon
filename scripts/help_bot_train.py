#!/usr/bin/env python3
"""Help bot experiment (#1107), fine-tune step 3: LoRA-train a Qwen 3.5 model on a 24 GB Mac.

Run with the venv that has mlx-lm, on the data help_bot_train_data.py wrote:

    <venv>/bin/python scripts/help_bot_train.py --model <dir> --data <dir> --adapters <dir>
    <venv>/bin/python scripts/help_bot_train.py --selftest

The adapters it writes load with mlx_lm's own `load(model, adapter_path=...)`.

Three things in mlx-lm's own trainer (`mlx_lm lora`) stop it training Qwen 3.5 on this machine:

- The linear-attention layers (the gated delta rule) have a fast Metal kernel for inference, but
  mlx-lm turns it off in training (`use_kernel=not self.training`) and falls back to a Python
  loop over every token that keeps every step's state for the backward pass: it crawls at 1.5k
  tokens and runs out of memory at 2.5k. This swaps in the chunked form of the same recurrence
  (the "WY" form the PyTorch training kernels use): within a chunk of 64 tokens it is a few
  matrix products, and only one state per chunk is carried. Same maths; `--selftest` checks it
  against mlx-lm's loop, outputs and gradients both.
- Its loss computes next-token scores over the whole 248k-word vocabulary at every position,
  then masks all but the answer: at 5k tokens a 5 GB array before its softmax and gradient.
  Here only the last ANSWER_WINDOW positions, where the answer is, are scored.
- Its training step is compiled, and the compiled step needs far more memory than the same step
  run eagerly (killed at 5k tokens, where an eager step peaks at 12.5 GB). This loop is eager.
"""

import math
import sys
import time

import mlx.core as mx
import mlx.nn as nn
from mlx_lm.models import gated_delta as gd
from mlx_lm.models import qwen3_5

CHUNK = 64
ANSWER_WINDOW = 384  # tokens scored at the end of each example; answers must fit inside
SERIES_BLOCK = 8  # invert blocks this small by series; combine them by block doubling
SELFTEST_TOLERANCE = 2e-3
SHUFFLE_SEED = 1107


def unit_lower_inverse(a):
    """(I + a)^-1 for a strictly lower triangular [..., n, n], n a power of two.

    The series (I - a)(I + a^2)(I + a^4)... is exact for nilpotent a, but when the keys in a chunk
    are alike, a is near all-ones and a^n grows like a binomial coefficient: at n = 64 the terms
    reach 1e17 and cancel to garbage in float32. So the series is only used on small diagonal
    blocks, and the blocks are joined by the block formula, whose products stay moderate.
    """
    n = a.shape[-1]
    if n <= SERIES_BLOCK:
        eye = mx.eye(n, dtype=a.dtype)
        inverse, power = eye - a, a
        for _ in range(int(math.log2(n)) - 1):
            power = power @ power
            inverse = inverse @ (eye + power)
        return inverse
    half = n // 2
    top = unit_lower_inverse(a[..., :half, :half])
    bottom = unit_lower_inverse(a[..., half:, half:])
    corner = -(bottom @ a[..., half:, :half] @ top)
    zeros = mx.zeros(top.shape, dtype=a.dtype)
    return mx.concatenate(
        [mx.concatenate([top, zeros], axis=-1), mx.concatenate([corner, bottom], axis=-1)],
        axis=-2,
    )


def chunked_gated_delta(q, k, v, log_g, beta, state, chunk=CHUNK):
    """The gated delta rule over a whole sequence, a chunk at a time.

    Shapes as `gated_delta.gated_delta_ops` with scalar gating: q, k [B, T, Hk, Dk];
    v [B, T, Hv, Dv]; log_g, beta [B, T, Hv]; state [B, Hv, Dv, Dk]. Per step, with
    g = exp(log_g): S = g S; S += beta (v - S k) k^T; y = S q.

    Takes the log of the decay, not the decay: g underflows to exactly 0 for fast-forgetting
    heads, and log(0)'s gradient is NaN, which poisons the whole adapter on the first step.
    """
    batch, length, k_heads, _ = q.shape
    v_heads, v_dim = v.shape[-2:]
    out_dtype = q.dtype
    if (repeat := v_heads // k_heads) > 1:
        q = mx.repeat(q, repeat, -2)
        k = mx.repeat(k, repeat, -2)
    q, k, v, beta = (x.astype(mx.float32) for x in (q, k, v, beta))
    log_g = log_g.astype(mx.float32)

    pad = (-length) % chunk
    if pad:  # zero keys, values and beta, and no decay: the padding changes nothing before it
        widths = [(0, 0), (0, pad), (0, 0), (0, 0)]
        q, k, v = (mx.pad(x, widths) for x in (q, k, v))
        beta, log_g = (mx.pad(x, widths[:3]) for x in (beta, log_g))
    chunks = (length + pad) // chunk

    def by_chunk(x):  # [B, T, H, D] -> [B, H, N, C, D]
        return x.reshape(batch, chunks, chunk, v_heads, -1).transpose(0, 3, 1, 2, 4)

    q, k, v = by_chunk(q), by_chunk(k), by_chunk(v)
    beta = beta.reshape(batch, chunks, chunk, v_heads).transpose(0, 3, 1, 2)
    cum = mx.cumsum(log_g.reshape(batch, chunks, chunk, v_heads).transpose(0, 3, 1, 2), axis=-1)

    lower = mx.tril(mx.ones((chunk, chunk), dtype=mx.bool_))
    strict_lower = mx.tril(mx.ones((chunk, chunk), dtype=mx.bool_), k=-1)
    # decay[i, j] = prod of g over (j, i] for j <= i, else 0 (masked before exp: no overflow)
    decay = mx.exp(mx.where(lower, cum[..., :, None] - cum[..., None, :], -mx.inf))

    k_beta = k * beta[..., None]
    a = mx.where(strict_lower, (k_beta @ k.swapaxes(-1, -2)) * decay, 0.0)
    inverse = unit_lower_inverse(a)
    u = inverse @ (v * beta[..., None])
    w = inverse @ (k_beta * mx.exp(cum)[..., None])

    s = state.astype(mx.float32).swapaxes(-1, -2)  # [B, H, Dk, Dv]
    outs = []
    for n in range(chunks):
        qn, kn, cn = q[:, :, n], k[:, :, n], cum[:, :, n]
        v_new = u[:, :, n] - w[:, :, n] @ s
        inner = (qn @ kn.swapaxes(-1, -2)) * decay[:, :, n]
        outs.append((qn * mx.exp(cn)[..., None]) @ s + inner @ v_new)
        last = cn[..., -1]
        s = s * mx.exp(last)[..., None, None] + (
            kn * mx.exp(last[..., None] - cn)[..., None]
        ).swapaxes(-1, -2) @ v_new
    y = mx.stack(outs, axis=2).transpose(0, 2, 3, 1, 4).reshape(batch, -1, v_heads, v_dim)
    return y[:, :length].astype(out_dtype), s.swapaxes(-1, -2)


_original_update = gd.gated_delta_update


def patched_update(
    q, k, v, a, b, A_log, dt_bias, state=None, mask=None, *,
    use_kernel=True, lower_bound=None, allow_neg_eigval=False,
):
    """mlx-lm's gated_delta_update, with the chunked form where it would loop per token."""
    if use_kernel or mask is not None:
        return _original_update(
            q, k, v, a, b, A_log, dt_bias, state, mask, use_kernel=use_kernel,
            lower_bound=lower_bound, allow_neg_eigval=allow_neg_eigval,
        )
    beta = mx.sigmoid(b)
    if allow_neg_eigval:
        beta = beta * 2.0
    # gd.compute_g / compute_lower_bound_g, before their exp
    if lower_bound is None:
        log_g = -mx.exp(A_log.astype(mx.float32)) * nn.softplus(a + dt_bias)
    else:
        log_g = lower_bound * mx.sigmoid(
            mx.exp(A_log.astype(mx.float32)) * (a.astype(mx.float32) + dt_bias)
        )
    if state is None:
        batch, _, _, k_dim = q.shape
        v_heads, v_dim = v.shape[-2:]
        state = mx.zeros((batch, v_heads, v_dim, k_dim), dtype=mx.float32)
    return chunked_gated_delta(q, k, v, log_g, beta, state)


def selftest():
    mx.random.seed(0)
    batch, length, k_heads, v_heads, dim = 1, 150, 2, 4, 32
    q = mx.random.normal((batch, length, k_heads, dim)) * 0.2
    # keys alike within a chunk, as a real model's are: the case that breaks a naive inverse
    k = mx.random.normal((batch, 1, k_heads, dim)) + 0.1 * mx.random.normal(
        (batch, length, k_heads, dim)
    )
    k = k / mx.linalg.norm(k, axis=-1, keepdims=True)
    v = mx.random.normal((batch, length, v_heads, dim))
    log_g = mx.log(mx.random.uniform(0.6, 1.0, (batch, length, v_heads)))
    log_g[:, ::7, 0] = -200.0  # a head that forgets completely: exp underflows to 0
    beta = mx.random.uniform(0.5, 1.0, (batch, length, v_heads))
    state = mx.random.normal((batch, v_heads, dim, dim)) * 0.1

    def loss(fn):
        def run(q, k, v, log_g, beta, state):
            y, s = fn(q, k, v, log_g, beta, state)
            return (y * y).sum() + (s * s).sum(), (y, s)

        return run

    worst = 0.0
    results = []
    def reference(q, k, v, log_g, beta, state):
        return gd.gated_delta_ops(q, k, v, mx.exp(log_g), beta, state)

    for fn in (reference, chunked_gated_delta):
        (value, (y, s)), grads = mx.value_and_grad(loss(fn), argnums=(0, 1, 2, 3, 4, 5))(
            q, k, v, log_g, beta, state
        )
        results.append((y, s, grads))
    (y0, s0, g0), (y1, s1, g1) = results
    for name, ref, got in [("y", y0, y1), ("state", s0, s1)] + [
        (f"grad {n}", a, b) for n, a, b in zip("q k v log_g beta state".split(), g0, g1)
    ]:
        if not mx.all(mx.isfinite(got)).item():
            print(f"{name:11} NOT FINITE")
            return False
        err = (mx.abs(ref - got).max() / (mx.abs(ref).max() + 1e-6)).item()
        worst = max(worst, err)
        print(f"{name:11} max relative error {err:.2e}")
    print("PASS" if worst < SELFTEST_TOLERANCE else "FAIL")
    return worst < SELFTEST_TOLERANCE


def answer_only_loss(model, batch, lengths):
    """mlx_lm.tuner.trainer.default_loss, with the vocabulary scores taken over the last
    ANSWER_WINDOW positions, where the answer is."""
    inputs, targets = batch[:, :-1], batch[:, 1:]
    text = model.language_model
    hidden = text.model(inputs)
    steps = mx.arange(1, targets.shape[1] + 1)
    mask = mx.logical_and(steps >= lengths[:, 0:1], steps <= lengths[:, 1:])
    start = max(targets.shape[1] - ANSWER_WINDOW, 0)
    hidden = hidden[:, start:]
    if text.args.tie_word_embeddings:
        logits = text.model.embed_tokens.as_linear(hidden)
    else:
        logits = text.lm_head(hidden)
    span = mask[:, start:]
    ce = nn.losses.cross_entropy(logits, targets[:, start:]) * span
    ntoks = span.sum()
    return ce.astype(mx.float32).sum() / ntoks, ntoks


DEFAULT_LAYERS = 16  # LoRA on the top this many decoder layers
DEFAULT_RANK = 8
DEFAULT_SCALE = 20.0  # mlx-lm's default LoRA scale
DEFAULT_LR = 1e-4
DEFAULT_EPOCHS = 2
DEFAULT_ACCUMULATE = 4  # examples per optimizer step (each example is its own forward/backward)
WARMUP_STEPS = 10
DEFAULT_VALID_EVERY = 50  # optimizer steps
VALID_CAP = 40  # examples scored for each validation loss


def tokenize(tokenizer, example):
    prompt = tokenizer.encode(example["prompt"])
    tokens = tokenizer.encode(example["prompt"] + example["completion"])
    return mx.array([tokens]), mx.array([[len(prompt), len(tokens) - 1]])


def train(args):
    import json
    import random
    from pathlib import Path

    import mlx.optimizers as optim
    from mlx.utils import tree_flatten, tree_map
    from mlx_lm import load
    from mlx_lm.tuner.trainer import grad_checkpoint
    from mlx_lm.tuner.utils import linear_to_lora_layers

    qwen3_5.gated_delta_update = patched_update
    model, tokenizer = load(args.model)
    model.freeze()
    lora = {"rank": args.rank, "scale": args.scale, "dropout": 0.0}
    linear_to_lora_layers(model, args.layers, lora)
    grad_checkpoint(model.layers[0])
    model.train()

    def read(name):
        lines = (Path(args.data) / name).read_text().splitlines()
        return [tokenize(tokenizer, json.loads(line)) for line in lines if line.strip()]

    train_set, valid_set = read("train.jsonl"), read("valid.jsonl")[:VALID_CAP]
    steps = args.epochs * len(train_set) // args.accumulate
    warmup = min(WARMUP_STEPS, steps // 2)
    schedule = optim.join_schedules(
        [optim.linear_schedule(0.0, args.lr, warmup), optim.cosine_decay(args.lr, steps - warmup)],
        [warmup],
    )
    optimizer = optim.Adam(learning_rate=schedule)
    out = Path(args.adapters)
    out.mkdir(parents=True, exist_ok=True)
    (out / "adapter_config.json").write_text(json.dumps(
        {"fine_tune_type": "lora", "num_layers": args.layers, "lora_parameters": lora}
    ))
    loss_and_grad = nn.value_and_grad(model, answer_only_loss)

    def validate():
        total = count = 0.0
        for batch, lengths in valid_set:
            loss, ntoks = answer_only_loss(model, batch, lengths)
            total += loss.item() * ntoks.item()
            count += ntoks.item()
        return total / max(count, 1)

    def save(name):
        weights = dict(tree_flatten(model.trainable_parameters()))
        mx.save_safetensors(str(out / name), weights)

    print(f"{len(train_set)} train, {len(valid_set)} valid; {steps} steps; "
          f"valid loss before {validate():.3f}", flush=True)
    rng = random.Random(SHUFFLE_SEED)
    best = float("inf")
    step, seen, running, started = 0, 0, [], time.time()
    accumulated = None
    for epoch in range(args.epochs):
        order = list(range(len(train_set)))
        rng.shuffle(order)
        for i in order:
            batch, lengths = train_set[i]
            (loss, _), grads = loss_and_grad(model, batch, lengths)
            accumulated = grads if accumulated is None else tree_map(mx.add, accumulated, grads)
            mx.eval(loss, accumulated)
            running.append(loss.item())
            seen += 1
            if seen % args.accumulate:
                continue
            optimizer.update(model, tree_map(lambda g: g / args.accumulate, accumulated))
            mx.eval(model.trainable_parameters(), optimizer.state)
            accumulated = None
            step += 1
            if step % args.valid_every == 0 or step == steps:
                valid = validate()
                flag = ""
                if valid < best:
                    best, flag = valid, " (best, saved)"
                    save("adapters.safetensors")
                print(f"epoch {epoch + 1} step {step}/{steps}: train {sum(running) / len(running):.3f}"
                      f" valid {valid:.3f}{flag}; {time.time() - started:.0f}s; "
                      f"peak {mx.get_peak_memory() / 1e9:.1f} GB", flush=True)
                running = []
    save("last.safetensors")


def main():
    import argparse

    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--selftest", action="store_true")
    parser.add_argument("--model")
    parser.add_argument("--data")
    parser.add_argument("--adapters")
    parser.add_argument("--layers", type=int, default=DEFAULT_LAYERS)
    parser.add_argument("--rank", type=int, default=DEFAULT_RANK)
    parser.add_argument("--scale", type=float, default=DEFAULT_SCALE)
    parser.add_argument("--lr", type=float, default=DEFAULT_LR)
    parser.add_argument("--epochs", type=int, default=DEFAULT_EPOCHS)
    parser.add_argument("--accumulate", type=int, default=DEFAULT_ACCUMULATE)
    parser.add_argument("--valid-every", type=int, default=DEFAULT_VALID_EVERY)
    args = parser.parse_args()
    if args.selftest:
        sys.exit(0 if selftest() else 1)
    if not (args.model and args.data and args.adapters):
        parser.error("--model, --data and --adapters are required to train")
    train(args)


if __name__ == "__main__":
    main()
