#!/usr/bin/env python3
"""Help bot experiment (#1107), fine-tune step 4: answer the eval questions with an MLX model.

Ollama cannot load a LoRA adapter trained in MLX, so the base and the fine-tuned model both
answer here, on the same weights, with the same prompts help_bot_eval.py builds. It writes an
answers.jsonl in help_bot_eval's format; grade it with

    python3 scripts/help_bot_eval.py --judge-only <out dir> [--state-questions]

    <venv>/bin/python scripts/help_bot_mlx_answer.py --model <dir> [--adapters <dir>] \
        --label 4b-tuned --out <dir> [--state-questions] [--modes picked,full]
"""

import argparse
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import help_bot_eval as ev  # noqa: E402

MAX_ANSWER_TOKENS = ev.DEFAULT_MAX_ANSWER_TOKENS


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--model", required=True)
    parser.add_argument("--adapters")
    parser.add_argument("--label", required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--state-questions", action="store_true")
    parser.add_argument("--modes", default="picked")
    parser.add_argument("--top-k", type=int, default=ev.DEFAULT_TOP_K)
    args = parser.parse_args()

    from mlx_lm import generate, load
    from mlx_lm.sample_utils import make_sampler

    model, tokenizer = load(args.model, adapter_path=args.adapters)
    sampler = make_sampler(temp=0.0)  # greedy: base and tuned compared without sampling noise
    source = ev.STATE_QUESTIONS if args.state_questions else ev.QUESTIONS
    questions = json.loads(source.read_text())["questions"]
    contexts, _ = ev.build_contexts(args.top_k)
    args.out.mkdir(parents=True, exist_ok=True)
    with (args.out / "answers.jsonl").open("a") as sink:
        for mode in args.modes.split(","):
            for n, q in enumerate(questions):
                manual, files = contexts[mode](q["question"])
                if q.get("state"):
                    report = ev.trim_report((ev.STATES / q["state"]).read_text(), q["question"])
                    manual += ev.STATE_HEADER + report + ev.STATE_RULES
                prompt = tokenizer.apply_chat_template(
                    [{"role": "system", "content": ev.SYSTEM_PROMPT + manual},
                     {"role": "user", "content": q["question"]}],
                    add_generation_prompt=True, tokenize=False, enable_thinking=False,
                )
                started = time.time()
                answer = generate(model, tokenizer, prompt, max_tokens=MAX_ANSWER_TOKENS,
                                  sampler=sampler)
                row = {"model": args.label, "mode": mode, "id": q["id"], "kind": q["kind"],
                       "order": n, "question": q["question"], "answer": answer.strip(),
                       "context_files": files, "context_chars": len(manual),
                       "total_s": time.time() - started,
                       # help_bot_eval's summary reads these; MLX's generate() measures neither
                       "ttft_s": None, "prompt_tokens": None}
                sink.write(json.dumps(row) + "\n")
                sink.flush()
                print(f"{args.label} {mode} {q['id']:16} {row['total_s']:.1f}s", flush=True)


if __name__ == "__main__":
    main()
