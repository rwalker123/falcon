#!/usr/bin/env python3
"""Ask local Ollama models to play the AI orchestrator over recorded digests, and tabulate the plans.

The feasibility probe for an LLM orchestrator (docs/plan_ai_opponents.md §5, docs/plan_ai_driver.md
§3, §9). Its input is the directory `sim_ai llm-digest` writes:

    <dir>/digests/t<tick>_<profile>.txt   one situation report per (tick, profile)
    <dir>/index.json                      what each digest is, and the constant-stance fallback plan
    <dir>/schema.json                     the LlmPlan JSON schema (passed to Ollama as `format`)
    <dir>/system_prompt.txt               the orchestrator's system prompt

For every model x digest it POSTs /api/chat (stream false, low temperature, fixed seed, thinking
off), records wall latency and Ollama's own timings, checks the reply with `sim_ai llm-check` (the
Rust type's own parse, never a re-implementation here) and writes, under <dir>/runs/<stamp>/:

    results.jsonl     one row per call: model, tick, profile, latency, timings, raw reply, check
    table.md          the plans side by side, by tick x profile, one column per model + the fallback
    summary.md        per model: parse rate, range violations, latency vs the 30 s budget,
                      profile divergence (same model, same tick, different profile)

Models run one at a time and are unloaded after their batch, so only one is resident in memory.
The first call to a model is a cold load and is reported separately from the warm latencies.

Usage:
    scripts/llm_orchestrator_probe.py --dir <llm-digest out> \
        --models qwen3.5:9b,gemma4:12b,llama3.1:8b [--sim-ai target/release/sim_ai] [--repeats 1]
"""

import argparse
import json
import statistics
import subprocess
import sys
import time
import urllib.error
import urllib.request
from datetime import datetime
from pathlib import Path

# The sim_ai turn loop's decide budget (`DECIDE_BUDGET`, sim_ai/src/main.rs).
DECIDE_BUDGET_SECONDS = 30.0
DEFAULT_HOST = "http://localhost:11434"
DEFAULT_TEMPERATURE = 0.2
DEFAULT_SEED = 7
DEFAULT_NUM_CTX = 8192
DEFAULT_TIMEOUT_SECONDS = 300
# A worker-share difference this large between two profiles' plans counts as "a different plan".
SHARE_DIVERGENCE = 0.1
NANOS_PER_SECOND = 1e9
CONNECT_ATTEMPTS = 3
CONNECT_RETRY_SECONDS = 1.0


def post(host, path, body, timeout):
    request = urllib.request.Request(
        host + path,
        data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    for attempt in range(CONNECT_ATTEMPTS):
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                return json.loads(response.read())
        except urllib.error.HTTPError:
            raise
        except urllib.error.URLError:
            # A connection that never opened (not a model that answered badly): try again.
            if attempt + 1 == CONNECT_ATTEMPTS:
                raise
            time.sleep(CONNECT_RETRY_SECONDS)


def chat(host, model, system, digest, schema, args):
    body = {
        "model": model,
        "messages": [
            {"role": "system", "content": system},
            {"role": "user", "content": digest},
        ],
        "format": schema,
        "stream": False,
        "think": args.think,
        "keep_alive": "10m",
        "options": {
            "temperature": args.temperature,
            "seed": args.seed,
            "num_ctx": args.num_ctx,
        },
    }
    started = time.monotonic()
    try:
        reply = post(host, "/api/chat", body, args.timeout)
    except urllib.error.HTTPError as err:
        detail = err.read().decode(errors="replace")
        # A model with no thinking mode may refuse the `think` key; ask again without it.
        if err.code == 400 and "think" in detail:
            body.pop("think")
            started = time.monotonic()
            reply = post(host, "/api/chat", body, args.timeout)
        else:
            raise RuntimeError(f"HTTP {err.code}: {detail}") from err
    wall = time.monotonic() - started
    return wall, reply


def unload(host, model):
    try:
        post(host, "/api/generate", {"model": model, "keep_alive": 0}, 60)
    except Exception as err:  # noqa: BLE001 - unloading is best effort
        print(f"  (unload of {model} failed: {err})", file=sys.stderr)


def check(sim_ai, text, scratch, bands=None):
    scratch.write_text(text)
    command = [sim_ai, "llm-check", str(scratch)]
    if bands:
        command += ["--bands", ",".join(f"{b['band']}:{int(bool(b['split_possible']))}" for b in bands)]
    out = subprocess.run(command, capture_output=True, text=True, check=False)
    try:
        return json.loads(out.stdout.strip().splitlines()[-1])
    except (IndexError, json.JSONDecodeError):
        return {"parsed": False, "error": f"llm-check gave no verdict: {out.stderr.strip()}",
                "violations": [], "plan": None}


def seconds(reply, key):
    value = reply.get(key)
    return None if value is None else value / NANOS_PER_SECOND


def short_plan(plan):
    if not plan:
        return "—"
    goals = plan["food_goals"]
    return (
        f"**{plan['stance']}** · food {plan['food']['worker_share']:.2f}/"
        f"land {plan['land']['worker_share']:.2f} · prio {plan['food']['priority']:.1f}/"
        f"{plan['land']['priority']:.1f} · runway {goals['runway_turns']:.0f}t · "
        f"net +{goals['net_income_per_turn']:.1f} · {goals['ground_rung']}"
    )


def short_fallback(fallback):
    return (
        f"**{fallback['stance']}** · food {fallback['food_share']:.2f}/"
        f"land {fallback['land_share']:.2f} · prio {fallback['food_priority']:.1f}/"
        f"{fallback['land_priority']:.1f} · runway {fallback['runway_goal']:.0f}t · "
        f"net +{fallback['net_income_goal']:.1f} · {fallback['ground_rung']}"
    )


def cell(rows):
    """A table cell for one (model, tick, profile): the first repeat's plan, its reason, latency."""
    first = rows[0]
    verdict = first["check"]
    if not verdict.get("parsed"):
        return f"✗ unparsed ({first['wall_seconds']:.1f}s)"
    plan = verdict["plan"]
    flags = " ⚠ " + "; ".join(verdict["violations"]) if verdict["violations"] else ""
    stances = {r["check"]["plan"]["stance"] for r in rows if r["check"].get("parsed")}
    repeat_note = f" (repeats: {'/'.join(sorted(stances))})" if len(rows) > 1 else ""
    reason = plan["reason"].replace("|", "/")
    return f"{short_plan(plan)}{band_note(first)}{flags}{repeat_note}<br>*{reason}* ({first['wall_seconds']:.1f}s)"


def band_note(row):
    """The model's split/hold per band, with the rules' answer beside it where the seat log gave one."""
    plan = row["check"].get("plan") or {}
    chosen = {c["band"]: c["choice"] for c in plan.get("bands", [])}
    if not row.get("bands"):
        return ""
    parts = []
    for band in row["bands"]:
        mine = chosen.get(band["band"], "—")
        rules = band.get("rules")
        possible = "" if band["split_possible"] else " (no option)"
        parts.append(f"b{band['band']} {mine}" + (f" [rules {rules}]" if rules else "") + possible)
    return "<br>" + " · ".join(parts)


def split_summary(rows):
    """Per model: how often it splits (by profile), and its agreement with the rules where they acted."""
    by_profile, agree, total, impossible = {}, 0, 0, 0
    for row in rows:
        plan = row["check"].get("plan")
        if not plan or not row.get("bands"):
            continue
        chosen = {c["band"]: c["choice"] for c in plan.get("bands", [])}
        for band in row["bands"]:
            choice = chosen.get(band["band"])
            if choice is None:
                continue
            if band["split_possible"]:
                splits, options = by_profile.get(row["profile"], (0, 0))
                by_profile[row["profile"]] = (splits + (choice == "split"), options + 1)
            elif choice == "split":
                impossible += 1
            if band.get("rules"):
                total += 1
                agree += choice == band["rules"]
    rates = ", ".join(f"{p} {s}/{o}" for p, (s, o) in sorted(by_profile.items()))
    return rates or "—", f"{agree}/{total}" if total else "—", impossible


def divergence(rows_by_key, model, ticks, profiles):
    """Per tick, did the profiles get different plans from this model?"""
    differ, total = 0, 0
    for tick in ticks:
        plans = []
        for profile in profiles:
            rows = rows_by_key.get((model, tick, profile), [])
            if rows and rows[0]["check"].get("parsed"):
                plans.append(rows[0]["check"]["plan"])
        if len(plans) < 2:
            continue
        total += 1
        first = plans[0]
        if any(
            p["stance"] != first["stance"]
            or abs(p["food"]["worker_share"] - first["food"]["worker_share"]) >= SHARE_DIVERGENCE
            or p["food_goals"]["ground_rung"] != first["food_goals"]["ground_rung"]
            for p in plans[1:]
        ):
            differ += 1
    return differ, total


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", required=True, type=Path, action="append",
                        help="an llm-digest out dir; repeat for several situations (the dir name labels it)")
    parser.add_argument("--out", type=Path, help="where runs/<stamp> goes (default: the first --dir)")
    parser.add_argument("--models", required=True)
    parser.add_argument("--host", default=DEFAULT_HOST)
    parser.add_argument("--sim-ai", default="target/release/sim_ai")
    parser.add_argument("--repeats", type=int, default=1, help="calls per digest (vary the seed)")
    parser.add_argument("--temperature", type=float, default=DEFAULT_TEMPERATURE)
    parser.add_argument("--seed", type=int, default=DEFAULT_SEED)
    parser.add_argument("--num-ctx", type=int, default=DEFAULT_NUM_CTX)
    parser.add_argument("--timeout", type=float, default=DEFAULT_TIMEOUT_SECONDS)
    parser.add_argument("--think", default="false",
                        help="Ollama's `think`: false (default), true, or a level the model names (low/medium/high)")
    args = parser.parse_args()
    args.think = {"false": False, "true": True}.get(args.think.lower(), args.think)

    index = []
    for directory in args.dir:
        for entry in json.loads((directory / "index.json").read_text()):
            entry["situation"] = directory.name
            entry["path"] = directory / entry["file"]
            index.append(entry)
    schema = json.loads((args.dir[0] / "schema.json").read_text())
    system = (args.dir[0] / "system_prompt.txt").read_text()
    models = [m.strip() for m in args.models.split(",") if m.strip()]
    ticks = sorted({(entry["situation"], entry["tick"]) for entry in index})
    profiles = sorted({entry["profile"] for entry in index}, key=lambda p: [e["profile"] for e in index].index(p))

    run_dir = (args.out or args.dir[0]) / "runs" / datetime.now().strftime("%Y%m%d-%H%M%S")
    run_dir.mkdir(parents=True)
    scratch = run_dir / ".reply.txt"
    results_path = run_dir / "results.jsonl"
    rows_by_key = {}
    cold = {}

    with results_path.open("w") as results:
        for model in models:
            print(f"== {model}")
            first_call = True
            for entry in index:
                digest = entry["path"].read_text()
                for repeat in range(args.repeats):
                    call_args = argparse.Namespace(**vars(args))
                    call_args.seed = args.seed + repeat
                    try:
                        wall, reply = chat(args.host, model, system, digest, schema, call_args)
                        content = reply.get("message", {}).get("content", "")
                        error = None
                    except Exception as err:  # noqa: BLE001 - a failed call is a result
                        wall, reply, content, error = 0.0, {}, "", str(err)
                    verdict = check(args.sim_ai, content, scratch, entry.get("bands")) if not error else {
                        "parsed": False, "error": error, "violations": [], "plan": None}
                    row = {
                        "model": model,
                        "situation": entry["situation"],
                        "tick": entry["tick"],
                        "profile": entry["profile"],
                        "repeat": repeat,
                        "cold": first_call,
                        "wall_seconds": wall,
                        "load_seconds": seconds(reply, "load_duration"),
                        "prompt_tokens": reply.get("prompt_eval_count"),
                        "prompt_seconds": seconds(reply, "prompt_eval_duration"),
                        "reply_tokens": reply.get("eval_count"),
                        "reply_seconds": seconds(reply, "eval_duration"),
                        "thinking": reply.get("message", {}).get("thinking"),
                        "raw": content,
                        "check": verdict,
                        "fallback": entry["fallback"],
                        "alarms": entry.get("alarms", []),
                        "bands": entry.get("bands"),
                    }
                    results.write(json.dumps(row) + "\n")
                    results.flush()
                    if first_call:
                        cold[model] = wall
                    first_call = False
                    rows_by_key.setdefault((model, (entry["situation"], entry["tick"]), entry["profile"]), []).append(row)
                    mark = "ok" if verdict.get("parsed") and not verdict["violations"] else (
                        "VIOL" if verdict.get("parsed") else "FAIL")
                    print(f"  {entry['situation']:<14} t{entry['tick']:<3} {entry['profile']:<10} r{repeat} {wall:6.1f}s {mark}"
                          + (f"  {verdict.get('error')}" if not verdict.get("parsed") else ""))
            unload(args.host, model)
    scratch.unlink(missing_ok=True)

    # table.md — one row per (tick, profile), one column per model, plus the fallback.
    lines = ["| situation | tick | profile | alarms | fallback (constant stance) | " + " | ".join(models) + " |",
             "|---|---|---|---|---|" + "---|" * len(models)]
    for entry in index:
        alarms = ", ".join(a if isinstance(a, str) else a.get("kind", str(a)) for a in entry.get("alarms", [])) or "—"
        cells = [cell(rows_by_key[(m, (entry["situation"], entry["tick"]), entry["profile"])]) for m in models]
        lines.append(f"| {entry['situation']} | {entry['tick']} | {entry['profile']} | {alarms} | {short_fallback(entry['fallback'])} | "
                     + " | ".join(cells) + " |")
    (run_dir / "table.md").write_text("\n".join(lines) + "\n")

    # summary.md — per model.
    summary = ["| model | parsed | in range | cold load s | warm mean s | warm p95 s | warm max s | "
               "over 30 s | reply tokens (mean) | profiles differ (ticks) |",
               "|---|---|---|---|---|---|---|---|---|---|"]
    for model in models:
        rows = [r for rows in rows_by_key.values() for r in rows if r["model"] == model]
        parsed = [r for r in rows if r["check"].get("parsed")]
        clean = [r for r in parsed if not r["check"]["violations"]]
        warm = sorted(r["wall_seconds"] for r in rows if not r["cold"] and r["wall_seconds"] > 0)
        p95 = warm[min(len(warm) - 1, int(round(0.95 * (len(warm) - 1))))] if warm else None
        tokens = [r["reply_tokens"] for r in rows if r["reply_tokens"]]
        differ, total = divergence(rows_by_key, model, ticks, profiles)
        fmt = lambda v: "—" if v is None else f"{v:.1f}"  # noqa: E731
        summary.append(
            f"| {model} | {len(parsed)}/{len(rows)} | {len(clean)}/{len(rows)} | {fmt(cold.get(model))} | "
            f"{fmt(statistics.mean(warm) if warm else None)} | {fmt(p95)} | {fmt(warm[-1] if warm else None)} | "
            f"{sum(1 for w in warm if w > DECIDE_BUDGET_SECONDS)} | "
            f"{fmt(statistics.mean(tokens) if tokens else None)} | {differ}/{total} |"
        )
    if any(entry.get("bands") for entry in index):
        summary += ["", "| model | splits chosen / split options, by profile | agrees with the rules | split where none possible |",
                    "|---|---|---|---|"]
        for model in models:
            rows = [r for rows in rows_by_key.values() for r in rows if r["model"] == model]
            rates, agreement, impossible = split_summary(rows)
            summary.append(f"| {model} | {rates} | {agreement} | {impossible} |")
    (run_dir / "summary.md").write_text("\n".join(summary) + "\n")
    print(f"\nwrote {run_dir}/results.jsonl, table.md, summary.md\n")
    print("\n".join(summary))


if __name__ == "__main__":
    main()
