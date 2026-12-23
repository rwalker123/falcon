#!/usr/bin/env python3
"""Help bot experiment (#1107), fine-tune step 2: turn the teacher's answers into training examples.

Each example is exactly what the help bot sees at play time: help_bot_eval.SYSTEM_PROMPT, the
manual sections BM25 picks for the question, and (for questions about the game, and half the
others) the report trimmed for the question; then the player's question and the teacher's answer.

Drops an example when
- its answer names a band the trimmed report left out (it would teach inventing),
- its question is close to one of the eval's (scripts/help_bot/*.json), which must stay unseen,
- it is longer than --max-tokens (training memory) or its answer is longer than the scored window.

    <venv>/bin/python scripts/help_bot_train_data.py --teacher train.jsonl --tokenizer <model dir> \
        --out <dir>        # writes <dir>/train.jsonl and <dir>/valid.jsonl
"""

import argparse
import json
import random
import re
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import help_bot_eval as ev  # noqa: E402
from help_bot_train import ANSWER_WINDOW  # noqa: E402

DEFAULT_MAX_TOKENS = 5500  # one training step at 6k tokens needs ~16 GB: swapping on a 24 GB Mac
ANSWER_MARGIN_TOKENS = 16  # the template's closing tokens sit inside the scored window too
NEAR_DUPLICATE = 0.6  # word-set overlap with an eval question at or above this drops the example
VALID_SHARE = 0.06  # whole reports held out for the validation loss
REPORT_WITH_FACT_QUESTION = 0.5  # in play the report is always there; in the eval it is not
SPLIT_SEED = 1107


def eval_questions():
    found = []
    for path in (ev.QUESTIONS, ev.STATE_QUESTIONS):
        found += [q["question"] for q in json.loads(path.read_text())["questions"]]
    return [set(ev.terms(q)) for q in found]


def near_eval(question, held_out):
    words = set(ev.terms(question))
    return any(
        words and len(words & other) / len(words | other) >= NEAR_DUPLICATE for other in held_out
    )


def band_names(report):
    return {name for name, _ in ev.report_blocks(report)[1]}


def prompt_text(tokenizer, system, question):
    return tokenizer.apply_chat_template(
        [{"role": "system", "content": system}, {"role": "user", "content": question}],
        add_generation_prompt=True, tokenize=False, enable_thinking=False,
    )


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--teacher", type=Path, required=True)
    parser.add_argument("--tokenizer", required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--max-tokens", type=int, default=DEFAULT_MAX_TOKENS)
    parser.add_argument("--top-k", type=int, default=ev.DEFAULT_TOP_K)
    args = parser.parse_args()

    from transformers import AutoTokenizer

    tokenizer = AutoTokenizer.from_pretrained(args.tokenizer)
    contexts, _ = ev.build_contexts(args.top_k)
    held_out = eval_questions()
    rng = random.Random(SPLIT_SEED)
    rows = [json.loads(line) for line in args.teacher.read_text().splitlines() if line.strip()]

    reports = sorted({r["report"] for r in rows})
    valid_reports = set(rng.sample(reports, max(1, round(len(reports) * VALID_SHARE))))
    dropped = Counter()
    sets = {"train": [], "valid": []}
    for row in rows:
        question, answer = row["question"].strip(), row["answer"].strip()
        if near_eval(question, held_out):
            dropped["near an eval question"] += 1
            continue
        manual, _ = contexts["picked"](question)
        system = ev.SYSTEM_PROMPT + manual
        with_report = row["kind"] == "state" or rng.random() < REPORT_WITH_FACT_QUESTION
        if with_report:
            report = ev.trim_report(row["report_text"], question)
            missing = {
                name for name in band_names(row["report_text"]) - band_names(report)
                if re.search(rf"\b{re.escape(name)}\b", answer)
            }
            if missing:
                dropped["answer names a band the trimmed report left out"] += 1
                continue
            system += ev.STATE_HEADER + report + ev.STATE_RULES
        prompt = prompt_text(tokenizer, system, question)
        full = prompt + answer + "<|im_end|>\n"
        prompt_tokens = len(tokenizer.encode(prompt))
        total_tokens = len(tokenizer.encode(full))
        if total_tokens > args.max_tokens:
            dropped["too long to train"] += 1
            continue
        if total_tokens - prompt_tokens > ANSWER_WINDOW - ANSWER_MARGIN_TOKENS:
            dropped["answer longer than the scored window"] += 1
            continue
        split = "valid" if row["report"] in valid_reports else "train"
        sets[split].append({"prompt": prompt, "completion": answer + "<|im_end|>\n",
                            "kind": row["kind"], "report": row["report"], "tokens": total_tokens})

    args.out.mkdir(parents=True, exist_ok=True)
    for split, items in sets.items():
        rng.shuffle(items)
        (args.out / f"{split}.jsonl").write_text("".join(json.dumps(i) + "\n" for i in items))
    kinds = Counter(i["kind"] for i in sets["train"])
    lengths = sorted(i["tokens"] for i in sets["train"])
    print(f"train {len(sets['train'])} ({dict(kinds)}), valid {len(sets['valid'])}")
    if lengths:
        print(f"tokens: median {lengths[len(lengths) // 2]}, max {lengths[-1]}")
    print(f"dropped: {dict(dropped)}")


if __name__ == "__main__":
    main()
