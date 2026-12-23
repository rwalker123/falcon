#!/usr/bin/env python3
"""Help bot experiment (#1107), fine-tune step 1: a large model writes the training answers.

Reads game reports written by `sim_ai help-digest` (digests/t<tick>.txt under each --digests
dir), sends them to Claude through the `claude` command line a few at a time with the whole
player manual, and writes the questions a player would ask about each one with the answer the
help bot should give. The answers follow the help bot's own rules (help_bot_eval.SYSTEM_PROMPT),
so the small model learns that voice.

Output: one JSON line per question in --out (appended, so a stopped run resumes; reports
already answered are skipped).

    python3 scripts/help_bot_teacher.py --digests <dir> [<dir> ...] --out train.jsonl \
        [--per-call 5] [--limit-calls N] [--model sonnet]

The reports must come from games the eval does not use (scripts/help_bot/states/ are the held
out set), or the eval measures memory, not skill.
"""

import argparse
import json
import random
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import help_bot_eval as ev  # noqa: E402

DEFAULT_MODEL = "sonnet"
DEFAULT_PER_CALL = 5
QUESTIONS_PER_REPORT = 7
CALL_TIMEOUT_SECONDS = 900
SHUFFLE_SEED = 1107  # mix games within a call; fixed so a resumed run batches the same way

TEACHER_PROMPT = """You are writing training data for a small in-game help bot for the strategy game
Out of the Cradle. The small model will see one game report and a few sections of the player
manual, and must answer a player's question in the voice and under the rules below. You write
the questions players would really ask and the ideal answer for each.

THE HELP BOT'S RULES (your answers must follow them exactly):
- Keep it short: one to four sentences, plain words.
- Use the game's own names for buttons, screens and orders, as the manual writes them.
- If the manual does not answer the question, say so plainly ("The manual doesn't cover that.").
  Never guess. Never invent a control, a number or a feature.
- If the manual says something is not built yet, say it is not in the game yet.
- If the question is not about the game, say you can only help with the game.
- When the question is about the player's game, answer from the report: name the band, use the
  report's own figures, and use the manual for what the player can do about it. Never state a
  figure or a cause the report does not give.
- End with the chapter used, as: (Chapter: <chapter title>)

FOR EACH REPORT write about {n} questions:
- Most about that game: why is <band> short of food, how long will its food last, are my
  people fed, what should I do next, is anyone idle, what is that warning, can my militia fight,
  what is being built and how far along, is anything threatening me. Vary the wording the way
  real players do (short, casual, sometimes vague like "what's wrong?" or "why is it red?").
  Ask about different bands and different lines of the report; ask about things that are fine
  as well as things that are wrong.
- One or two plain questions about how the game works that the manual answers (no report
  needed), in a player's words.
- Now and then one the manual does not answer, or one about a feature the manual marks
  "Not built", so the bot learns to say so.
- When a report line is a figure the player can see (food in store, runway, a crew count),
  quote it; when it is a consequence, explain it in a sentence; when the report gives a "Needs
  you" line, the answer should say what to do about it using the manual's controls.
- Only use what the report says and what the manual says. If the report does not say why,
  the answer says what the report shows and what the player can check, not a guessed cause.

The manual follows. Sections under "Coming later" and the "What's coming" chapter describe
features that are NOT in the game yet.

MANUAL:
"""

OUTPUT_SCHEMA = {
    "type": "object",
    "properties": {
        "items": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "report": {"type": "string"},
                    "kind": {"type": "string", "enum": ["state", "fact", "not_covered"]},
                    "question": {"type": "string"},
                    "answer": {"type": "string"},
                },
                "required": ["report", "kind", "question", "answer"],
            },
        }
    },
    "required": ["items"],
}


def reports(dirs):
    """(report id, text) for every digest, in a stable order."""
    found = []
    for root in dirs:
        root = Path(root)
        for path in sorted((root / "digests").glob("t*.txt")):
            found.append((f"{root.name}/{path.stem}", path.read_text()))
    return found


def done_ids(out):
    if not out.exists():
        return set()
    return {json.loads(line)["report"] for line in out.read_text().splitlines() if line.strip()}


def ask(model, system_file, batch):
    body = "\n\n".join(f"=== REPORT {rid} ===\n{text}" for rid, text in batch)
    user = (
        f"Write the training questions and answers for these {len(batch)} reports. "
        "Set each item's report to the id after REPORT.\n\n" + body
    )
    cmd = [
        "claude", "-p", "--model", model, "--tools", "", "--no-session-persistence",
        "--setting-sources", "", "--system-prompt-file", str(system_file),
        "--output-format", "json", "--json-schema", json.dumps(OUTPUT_SCHEMA),
    ]
    started = time.time()
    run = subprocess.run(
        cmd, input=user, capture_output=True, text=True, timeout=CALL_TIMEOUT_SECONDS
    )
    if run.returncode != 0:
        raise RuntimeError(f"claude exited {run.returncode}: {run.stderr[-2000:]}")
    result = json.loads(run.stdout)
    payload = result.get("structured_output") or json.loads(result["result"])
    return payload["items"], result.get("usage", {}), time.time() - started


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--digests", nargs="+", required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--per-call", type=int, default=DEFAULT_PER_CALL)
    parser.add_argument("--limit-calls", type=int)
    parser.add_argument("--model", default=DEFAULT_MODEL)
    args = parser.parse_args()

    manual = "\n\n".join(ev.load_manual(keep_coming=True).values())
    system_file = args.out.with_suffix(".system.txt")
    system_file.write_text(TEACHER_PROMPT.format(n=QUESTIONS_PER_REPORT) + manual)

    every = reports(args.digests)
    random.Random(SHUFFLE_SEED).shuffle(every)
    todo = [r for r in every if r[0] not in done_ids(args.out)]
    batches = [todo[i : i + args.per_call] for i in range(0, len(todo), args.per_call)]
    if args.limit_calls is not None:
        batches = batches[: args.limit_calls]
    print(f"{len(todo)} reports to do, {len(batches)} calls", flush=True)

    texts = dict(todo)
    with args.out.open("a") as sink:
        for n, batch in enumerate(batches, 1):
            try:
                items, usage, secs = ask(args.model, system_file, batch)
            except Exception as err:  # keep going; a rerun picks the batch up again
                print(f"call {n}: FAILED {err}", flush=True)
                continue
            ids = {rid for rid, _ in batch}
            kept = 0
            for item in items:
                if item["report"] not in ids:
                    continue
                item["report_text"] = texts[item["report"]]
                sink.write(json.dumps(item) + "\n")
                kept += 1
            sink.flush()
            print(
                f"call {n}/{len(batches)}: {kept} items in {secs:.0f}s; usage {json.dumps(usage)}",
                flush=True,
            )


if __name__ == "__main__":
    main()
