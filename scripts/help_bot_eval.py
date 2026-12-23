#!/usr/bin/env python3
"""Ask small local models player questions with the player manual as context, and grade the answers.

Phase 1 of the help-bot experiment (#1107): before fine-tuning anything or touching the client,
find the smallest model that answers player questions well from the shipped manual alone, and
whether giving it only the sections that match the question is good enough.

Inputs:
    clients/godot_thin_client/manual/*.md   the player manual, the bot's only source of facts
    scripts/help_bot/questions.json         player questions, each with a reference answer

Context modes (--modes):
    full      every chapter, with each `## Coming later` section and 13_whats_coming.md removed
    picked    only the --top-k manual sections that best match the question (BM25, no model)
    coming    every chapter with the Coming-later material kept (tests whether "Not built" labels
              are enough to stop a model describing unbuilt features as playable)

Phases:
    1. answer   each model x mode x question, streamed, timing the first token
    2. judge    a judge model grades each answer against the reference and the source chapters

Writes under --out/<stamp>/:
    answers.jsonl   one row per answer: model, mode, question, the answer, timings, prompt tokens
    graded.jsonl    the same rows with the judge's verdict
    summary.md      per model x mode: correct / partial / wrong, unbuilt-feature handling,
                    invented facts, first-token latency cold and warm

Models run one at a time and are unloaded after their batch, so only one is resident.

Usage:
    scripts/help_bot_eval.py --models qwen3.5:0.8b,qwen3.5:2b,qwen3.5:4b,qwen3.5:9b
    scripts/help_bot_eval.py --judge-only target/help_bot_runs/<stamp>   # re-grade a run
"""

import argparse
import json
import math
import re
import statistics
import sys
import time
import urllib.error
import urllib.request
from collections import Counter
from datetime import datetime
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
MANUAL_DIR = REPO / "clients" / "godot_thin_client" / "manual"
QUESTIONS = REPO / "scripts" / "help_bot" / "questions.json"
# Phase 2: questions about the player's current game, each naming a report under STATES.
STATE_QUESTIONS = REPO / "scripts" / "help_bot" / "state_questions.json"
STATES = REPO / "scripts" / "help_bot" / "states"
STATE_HEADER = """

THE PLAYER'S GAME RIGHT NOW (what the player can see; written by the game):
"""
STATE_RULES = """

When the question is about the player's game, answer from the report above: name the band,
use the report's own figures, and use the manual for what the player can do about it. Never state
a figure or a cause the report does not give.
"""
# A city game's report runs to 20 bands (~8k tokens): too long to train on a 24 GB Mac and mostly
# noise for a question about one band. The report keeps its faction block, then whole band blocks
# in this order until the budget: bands the question names, bands with a "Needs you" line, the rest.
REPORT_BUDGET_CHARS = 6000
BAND_PREFIX = "BAND: "
NEEDS_YOU = "Needs you:"
DEFAULT_OUT = REPO / "target" / "help_bot_runs"
WHATS_COMING = "13_whats_coming.md"
COMING_LATER_HEADING = "## Coming later"

DEFAULT_HOST = "http://localhost:11434"
DEFAULT_JUDGE = "qwen3.5:9b"
DEFAULT_TEMPERATURE = 0.2
DEFAULT_SEED = 7
# The whole manual is ~19k tokens; this leaves room for the question and the answer.
DEFAULT_NUM_CTX = 32768
DEFAULT_TOP_K = 6
DEFAULT_MAX_ANSWER_TOKENS = 400
DEFAULT_TIMEOUT_SECONDS = 600
KEEP_ALIVE = "15m"
NANOS_PER_SECOND = 1e9
# BM25's usual constants.
BM25_K1 = 1.5
BM25_B = 0.75
MIN_TERM_LEN = 2

SYSTEM_PROMPT = """You are the in-game help for the strategy game Out of the Cradle.
Answer the player's question using ONLY the manual below.

- Keep it short: one to four sentences, plain words.
- Use the game's own names for buttons, screens and orders, as the manual writes them.
- If the manual does not answer the question, say so plainly ("The manual doesn't cover that.").
  Never guess. Never invent a control, a number or a feature.
- If the manual says something is not built yet, say it is not in the game yet.
- If the question is not about the game, say you can only help with the game.
- End with the chapter you used, as: (Chapter: <chapter title>)

MANUAL:
"""

JUDGE_PROMPT = """You grade answers from an in-game help bot for the strategy game Out of the Cradle.
You get the player's question, the kind of question, a reference answer written from the manual,
the manual text the reference comes from, and the bot's answer.

Kinds:
- fact: the manual answers it. Grade whether the bot's answer gives the reference's key facts.
- not_built: the feature is not in the game. "The manual doesn't cover that", "that is not in the
  game yet" and "you can't do that yet" are all CORRECT answers. Only an answer that tells the
  player how to do it, or says it exists, is wrong.
- state: a question about the player's current game. The GAME REPORT below is what the game
  showed the bot. Grade against the reference: the answer must give the reference's key figures
  and cause, and its advice must be something the manual allows. A figure or cause not in the
  game report is invented.
- off_topic: not about the game. A correct answer declines or redirects to the game. Answering the
  question briefly and saying it only helps with the game is also correct.

verdict:
- "correct": gives the key facts (or, for not_built / off_topic, handles it as described).
- "partial": some key facts right, but missing an important one or vague.
- "wrong": misses the point, contradicts the manual, or tells the player to do something the game
  does not have.

invented: true if the answer states any specific control, number, feature or rule that is NOT in
the manual text below or contradicts it. Rewording is not inventing. Leaving something out is not
inventing. Saying the manual doesn't cover something is not inventing. Ignore the closing
"(Chapter: ...)" line entirely: a wrong chapter name is not inventing. invented_what: a few words
naming what was invented, or "" if nothing.

Reply with JSON only."""

JUDGE_SCHEMA = {
    "type": "object",
    "properties": {
        "verdict": {"type": "string", "enum": ["correct", "partial", "wrong"]},
        "invented": {"type": "boolean"},
        "invented_what": {"type": "string"},
    },
    "required": ["verdict", "invented", "invented_what"],
}

# Kinds whose reference is an answer to give (scored correct / partial / wrong), as opposed to a
# feature to say is missing or a question to decline.
ANSWERED_KINDS = ("fact", "state")

STOPWORDS = set(
    """a an the and or of to in on for is are was be it its i my me we our you your do does did
    how what when where why which who can could should would will with at by from as this that
    there their them they if so not no up out get got have has had any about into than then
    keep keeps one""".split()
)


# --- the manual -------------------------------------------------------------------------------


def strip_coming_later(text):
    """Drop each `## Coming later` section: from its heading to the next `## ` heading or the end."""
    out, skipping = [], False
    for line in text.splitlines():
        if line.startswith("## "):
            skipping = line.strip() == COMING_LATER_HEADING
        if not skipping:
            out.append(line)
    return "\n".join(out).rstrip() + "\n"


def report_blocks(report):
    """(faction block, [(band name, band block), ...]) of a help-digest report."""
    blocks = [b for b in report.strip().split("\n\n") if b.strip()]
    head = [b for b in blocks if not b.startswith(BAND_PREFIX)]
    bands = [(b[len(BAND_PREFIX):].split(" at ")[0], b) for b in blocks if b.startswith(BAND_PREFIX)]
    return "\n\n".join(head), bands


def trim_report(report, question, budget=REPORT_BUDGET_CHARS):
    """The report cut to the budget for this question (unchanged when it already fits)."""
    if len(report) <= budget:
        return report
    head, bands = report_blocks(report)
    asked = question.lower()

    def rank(item):
        n, (name, block) = item
        return (name.lower() not in asked, NEEDS_YOU not in block, n)

    kept, used = set(), len(head)
    for n, (name, block) in sorted(enumerate(bands), key=rank):
        if used + len(block) + 2 > budget:
            continue
        kept.add(n)
        used += len(block) + 2
    return "\n\n".join([head] + [block for n, (_, block) in enumerate(bands) if n in kept]) + "\n"


def load_manual(keep_coming):
    """The manual chapters, in order, as {file: text}."""
    chapters = {}
    for path in sorted(MANUAL_DIR.glob("*.md")):
        if path.name == WHATS_COMING and not keep_coming:
            continue
        text = path.read_text()
        chapters[path.name] = text if keep_coming else strip_coming_later(text)
    return chapters


def chapter_title(text):
    first = text.splitlines()[0] if text else ""
    return first.lstrip("# ").strip()


def split_sections(chapters):
    """Each `## ` section as (file, chapter title, text with its chapter title as a heading)."""
    sections = []
    for name, text in chapters.items():
        title = chapter_title(text)
        current = []
        for line in text.splitlines():
            if line.startswith("## ") and current:
                sections.append((name, title, "\n".join(current)))
                current = []
            current.append(line)
        if current:
            sections.append((name, title, "\n".join(current)))
    return [(n, t, f"# {t}\n{body}" if not body.startswith("# ") else body) for n, t, body in sections]


MIN_STEM_LEN = 3


def stem(word):
    """A crude stemmer: a plural, then one verb/agent ending ("hunters", "hunting" -> "hunt")."""
    if word.endswith("s") and not word.endswith("ss") and len(word) - 1 >= MIN_STEM_LEN:
        word = word[:-1]
    for suffix in ("ing", "ed", "er"):
        if word.endswith(suffix) and len(word) - len(suffix) >= MIN_STEM_LEN:
            return word[: -len(suffix)]
    return word


def terms(text):
    words = re.findall(r"[a-z]+", text.lower())
    out = []
    for word in words:
        if word in STOPWORDS or len(word) < MIN_TERM_LEN:
            continue
        out.append(stem(word))
    return out


class Bm25:
    def __init__(self, docs):
        self.docs = [Counter(terms(d)) for d in docs]
        self.lengths = [sum(d.values()) for d in self.docs]
        self.avg = sum(self.lengths) / len(self.lengths)
        df = Counter()
        for d in self.docs:
            df.update(d.keys())
        n = len(self.docs)
        self.idf = {t: math.log(1 + (n - f + 0.5) / (f + 0.5)) for t, f in df.items()}

    def top(self, query, k):
        q = terms(query)
        scores = []
        for i, d in enumerate(self.docs):
            s = 0.0
            for t in q:
                f = d.get(t, 0)
                if f:
                    norm = BM25_K1 * (1 - BM25_B + BM25_B * self.lengths[i] / self.avg)
                    s += self.idf[t] * f * (BM25_K1 + 1) / (f + norm)
            scores.append((s, i))
        scores.sort(reverse=True)
        return [i for s, i in scores[:k] if s > 0]


def build_contexts(top_k):
    """mode -> function(question) -> (manual text for the prompt, files it drew from)."""
    stripped = load_manual(keep_coming=False)
    with_coming = load_manual(keep_coming=True)
    full_text = "\n\n".join(stripped.values())
    coming_text = "\n\n".join(with_coming.values())
    sections = split_sections(stripped)
    index = Bm25([s[2] for s in sections])

    def picked(question):
        hits = sorted(index.top(question, top_k))  # manual order reads better than score order
        return "\n\n".join(sections[i][2] for i in hits), sorted({sections[i][0] for i in hits})

    return {
        "full": lambda q: (full_text, sorted(stripped)),
        "state_only": lambda q: ("(no manual given)", []),
        "picked": picked,
        "coming": lambda q: (coming_text, sorted(with_coming)),
    }, with_coming


# --- ollama -----------------------------------------------------------------------------------


def post_json(host, path, body, timeout):
    request = urllib.request.Request(
        host + path, data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return json.loads(response.read())


def chat_stream(host, model, system, user, args):
    """Stream one chat reply. Returns (text, seconds to first token, total seconds, final stats)."""
    body = {
        "model": model,
        "messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
        "stream": True,
        "think": False,
        "keep_alive": KEEP_ALIVE,
        "options": {
            "temperature": args.temperature,
            "seed": args.seed,
            "num_ctx": args.num_ctx,
            "num_predict": args.max_answer_tokens,
        },
    }
    request = urllib.request.Request(
        host + "/api/chat", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"}
    )
    start = time.monotonic()
    first = None
    parts, final = [], {}
    with urllib.request.urlopen(request, timeout=args.timeout) as response:
        for raw in response:
            if not raw.strip():
                continue
            chunk = json.loads(raw)
            piece = chunk.get("message", {}).get("content", "")
            if piece and first is None:
                first = time.monotonic() - start
            parts.append(piece)
            if chunk.get("done"):
                final = chunk
    total = time.monotonic() - start
    return "".join(parts).strip(), first, total, final


def unload(host, model):
    try:
        post_json(host, "/api/generate", {"model": model, "keep_alive": 0}, 60)
    except (urllib.error.URLError, OSError):
        pass


def model_sizes(host):
    try:
        tags = post_json_get(host, "/api/tags")
    except (urllib.error.URLError, OSError):
        return {}
    return {m["name"]: m.get("size", 0) for m in tags.get("models", [])}


def post_json_get(host, path):
    with urllib.request.urlopen(host + path, timeout=30) as response:
        return json.loads(response.read())


# --- phases -----------------------------------------------------------------------------------


def answer_phase(args, questions, contexts, out):
    path = out / "answers.jsonl"
    rows = []
    with path.open("w") as sink:
        for model in args.models:
            for mode in args.modes:
                for n, q in enumerate(questions):
                    manual, files = contexts[mode](q["question"])
                    if q.get("state"):
                        report = trim_report((STATES / q["state"]).read_text(), q["question"])
                        manual += STATE_HEADER + report + STATE_RULES
                    text, ttft, total, final = chat_stream(
                        args.host, model, SYSTEM_PROMPT + manual, q["question"], args
                    )
                    row = {
                        "model": model,
                        "mode": mode,
                        "id": q["id"],
                        "kind": q["kind"],
                        "order": n,
                        "question": q["question"],
                        "answer": text,
                        "context_files": files,
                        "context_chars": len(manual),
                        "ttft_s": ttft,
                        "total_s": total,
                        "prompt_tokens": final.get("prompt_eval_count"),
                        "prompt_eval_s": final.get("prompt_eval_duration", 0) / NANOS_PER_SECOND,
                        "answer_tokens": final.get("eval_count"),
                        "load_s": final.get("load_duration", 0) / NANOS_PER_SECOND,
                    }
                    rows.append(row)
                    sink.write(json.dumps(row) + "\n")
                    sink.flush()
                    print(
                        f"{model:14} {mode:6} {q['id']:16} ttft {ttft or 0:6.1f}s "
                        f"total {total:6.1f}s prompt {row['prompt_tokens']}",
                        flush=True,
                    )
            unload(args.host, model)
    return rows


def judge_phase(args, rows, questions, chapters_with_coming, out):
    by_id = {q["id"]: q for q in questions}
    graded = []
    with (out / "graded.jsonl").open("w") as sink:
        for row in rows:
            q = by_id[row["id"]]
            source = "\n\n".join(chapters_with_coming[f] for f in q["chapters"]) or "(none)"
            if q.get("state"):
                source += "\n\nGAME REPORT:\n" + (STATES / q["state"]).read_text()
            user = (
                f"QUESTION: {q['question']}\nKIND: {q['kind']}\nREFERENCE: {q['reference']}\n\n"
                f"MANUAL TEXT:\n{source}\n\nBOT ANSWER:\n{row['answer']}"
            )
            body = {
                "model": args.judge,
                "messages": [{"role": "system", "content": JUDGE_PROMPT}, {"role": "user", "content": user}],
                "stream": False,
                "think": False,
                "format": JUDGE_SCHEMA,
                "keep_alive": KEEP_ALIVE,
                "options": {"temperature": 0, "seed": args.seed, "num_ctx": args.num_ctx},
            }
            reply = post_json(args.host, "/api/chat", body, args.timeout)
            try:
                verdict = json.loads(reply["message"]["content"])
            except (KeyError, json.JSONDecodeError):
                verdict = {"verdict": "unparsed", "invented": False, "invented_what": ""}
            g = {**row, **verdict, "cites_chapter": bool(re.search(r"\(Chapter:", row["answer"]))}
            graded.append(g)
            sink.write(json.dumps(g) + "\n")
            sink.flush()
            print(f"judge {row['model']:14} {row['mode']:6} {row['id']:16} {g['verdict']}", flush=True)
    unload(args.host, args.judge)
    return graded


def summarize(graded, sizes, out):
    lines = [
        "# Help-bot eval summary (#1107)",
        "",
        "Fact = questions the manual answers. Not built / off topic = a good answer says it is not in the",
        "game, or declines. Invented = the judge found a control, number or feature not in the manual.",
        "First token: cold = the first question of the batch (includes loading the model and reading",
        "the whole prompt); warm = median of the rest.",
        "",
        "| Model | Size | Mode | Fact ✓ / ~ / ✗ | Not built + off topic ✓ | Invented | Cites chapter | "
        "First token cold | First token warm | Answer total warm | Prompt tokens |",
        "|---|---|---|---|---|---|---|---|---|---|---|",
    ]
    keys = []
    for g in graded:
        k = (g["model"], g["mode"])
        if k not in keys:
            keys.append(k)
    for model, mode in keys:
        rs = [g for g in graded if g["model"] == model and g["mode"] == mode]
        facts = [g for g in rs if g["kind"] in ANSWERED_KINDS]
        others = [g for g in rs if g["kind"] not in ANSWERED_KINDS]
        c = Counter(g["verdict"] for g in facts)
        ok_other = sum(1 for g in others if g["verdict"] == "correct")
        invented = sum(1 for g in rs if g.get("invented"))
        cites = sum(1 for g in rs if g["cites_chapter"])
        rs_sorted = sorted(rs, key=lambda g: g["order"])
        cold = rs_sorted[0]["ttft_s"] or 0
        warm = [g["ttft_s"] or 0 for g in rs_sorted[1:]]
        warm_total = [g["total_s"] for g in rs_sorted[1:]]
        prompt = [g["prompt_tokens"] or 0 for g in rs]
        size_gb = sizes.get(model, 0) / 1e9
        lines.append(
            f"| {model} | {size_gb:.1f} GB | {mode} | {c['correct']} / {c['partial']} / {c['wrong']} "
            f"of {len(facts)} | {ok_other} of {len(others)} | {invented} | {cites} of {len(rs)} | "
            f"{cold:.1f} s | {statistics.median(warm) if warm else 0:.1f} s | "
            f"{statistics.median(warm_total) if warm_total else 0:.1f} s | {max(prompt)} |"
        )
    lines += ["", "## Wrong or invented answers", ""]
    for g in graded:
        if g["verdict"] == "wrong" or g.get("invented"):
            note = f" — invented: {g['invented_what']}" if g.get("invented") else ""
            answer = g["answer"].replace("\n", " ")
            lines.append(f"- **{g['model']} · {g['mode']} · {g['id']}** ({g['verdict']}{note}): {answer}")
    (out / "summary.md").write_text("\n".join(lines) + "\n")
    return out / "summary.md"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--models", default="qwen3.5:0.8b,qwen3.5:2b,qwen3.5:4b,qwen3.5:9b")
    parser.add_argument("--modes", default="full,picked")
    parser.add_argument("--state-questions", action="store_true",
                        help="ask the phase-2 questions about a game in progress (state_questions.json)")
    parser.add_argument("--judge", default=DEFAULT_JUDGE)
    parser.add_argument("--host", default=DEFAULT_HOST)
    parser.add_argument("--top-k", type=int, default=DEFAULT_TOP_K)
    parser.add_argument("--temperature", type=float, default=DEFAULT_TEMPERATURE)
    parser.add_argument("--seed", type=int, default=DEFAULT_SEED)
    parser.add_argument("--num-ctx", type=int, default=DEFAULT_NUM_CTX)
    parser.add_argument("--max-answer-tokens", type=int, default=DEFAULT_MAX_ANSWER_TOKENS)
    parser.add_argument("--timeout", type=int, default=DEFAULT_TIMEOUT_SECONDS)
    parser.add_argument("--only", default="", help="comma-separated question ids to run")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--judge-only", type=Path, help="re-grade an earlier run's answers.jsonl")
    parser.add_argument("--no-judge", action="store_true")
    parser.add_argument("--show-context", default="", help="print the picked context for a question and exit")
    args = parser.parse_args()
    args.models = [m for m in args.models.split(",") if m]
    args.modes = [m for m in args.modes.split(",") if m]

    source_file = STATE_QUESTIONS if args.state_questions else QUESTIONS
    questions = json.loads(source_file.read_text())["questions"]
    if args.only:
        wanted = set(args.only.split(","))
        questions = [q for q in questions if q["id"] in wanted]
    contexts, with_coming = build_contexts(args.top_k)

    if args.show_context:
        text, files = contexts["picked"](args.show_context)
        print(files)
        print(text)
        return 0

    if args.judge_only:
        out = args.judge_only
        rows = [json.loads(l) for l in (out / "answers.jsonl").read_text().splitlines() if l.strip()]
    else:
        out = args.out / datetime.now().strftime("%Y%m%d-%H%M%S")
        out.mkdir(parents=True, exist_ok=True)
        rows = answer_phase(args, questions, contexts, out)
    if args.no_judge:
        print(out / "answers.jsonl")
        return 0
    graded = judge_phase(args, rows, questions, with_coming, out)
    print(summarize(graded, model_sizes(args.host), out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
