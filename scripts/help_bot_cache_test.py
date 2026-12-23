#!/usr/bin/env python3
"""Can a saved prompt cache remove the help bot's cold start? (#1107, phase 2)

With the whole manual in the prompt, the first answer of a session waits for the model to read
~17k tokens (27 s for the 4B on an M4 Pro in phase 1). The manual is the same for every player of
a build, so its processed cache could be made once and shipped, or made once per machine and kept.
This measures that with llama.cpp's server, the engine a shipped client would embed:

    1. start llama-server and time how long the model takes to load
    2. ask a question cold: the server reads the whole manual (the cost to avoid)
    3. save the slot's cache to disk; time it and note the file size
    4. stop the server, start a fresh one, restore the cache, and time the restore
    5. ask a different question: if the cache worked, only the question is read

Needs `llama-server` (brew install llama.cpp) and a GGUF model file.

Usage:
    scripts/help_bot_cache_test.py --model <path/to/model.gguf>
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import help_bot_eval  # noqa: E402  (the same prompt the phase-1 eval sends)

DEFAULT_PORT = 8091
DEFAULT_NUM_CTX = 32768
READY_TIMEOUT_SECONDS = 300
READY_POLL_SECONDS = 0.25
REQUEST_TIMEOUT_SECONDS = 600
SLOT = 0
CACHE_FILE = "manual_cache.bin"
MAX_ANSWER_TOKENS = 200
COLD_QUESTION = "How do I end my turn?"
WARM_QUESTION = "What do I need to become a city?"
BYTES_PER_MB = 1e6


def start_server(model, port, ctx, slot_dir, log):
    start = time.monotonic()
    proc = subprocess.Popen(
        [
            "llama-server", "-m", str(model), "--port", str(port), "-c", str(ctx),
            "--slot-save-path", str(slot_dir), "-np", "1", "--no-webui",
        ],
        stdout=log, stderr=subprocess.STDOUT,
    )
    url = f"http://127.0.0.1:{port}/health"
    while time.monotonic() - start < READY_TIMEOUT_SECONDS:
        try:
            with urllib.request.urlopen(url, timeout=5) as response:
                if json.loads(response.read()).get("status") == "ok":
                    return proc, time.monotonic() - start
        except (urllib.error.URLError, OSError, json.JSONDecodeError):
            pass
        if proc.poll() is not None:
            sys.exit(f"llama-server exited early; see {log.name}")
        time.sleep(READY_POLL_SECONDS)
    proc.kill()
    sys.exit("llama-server never became ready")


def post(port, path, body):
    request = urllib.request.Request(
        f"http://127.0.0.1:{port}{path}", data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    start = time.monotonic()
    with urllib.request.urlopen(request, timeout=REQUEST_TIMEOUT_SECONDS) as response:
        return json.loads(response.read()), time.monotonic() - start


def ask(port, system, question):
    """Stream one answer. Returns (text, seconds to first token, prompt tokens actually read)."""
    body = {
        "messages": [{"role": "system", "content": system}, {"role": "user", "content": question}],
        "stream": True, "temperature": 0.2, "seed": 7, "max_tokens": MAX_ANSWER_TOKENS,
        "id_slot": SLOT, "cache_prompt": True,
        "chat_template_kwargs": {"enable_thinking": False},
        "stream_options": {"include_usage": True}, "timings_per_token": False,
    }
    request = urllib.request.Request(
        f"http://127.0.0.1:{port}/v1/chat/completions", data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    start, first, parts, timings = time.monotonic(), None, [], {}
    with urllib.request.urlopen(request, timeout=REQUEST_TIMEOUT_SECONDS) as response:
        for raw in response:
            line = raw.decode().strip()
            if not line.startswith("data:") or line.endswith("[DONE]"):
                continue
            chunk = json.loads(line[len("data:"):])
            for choice in chunk.get("choices", []):
                piece = (choice.get("delta") or {}).get("content") or ""
                if piece and first is None:
                    first = time.monotonic() - start
                parts.append(piece)
            timings = chunk.get("timings", timings)
    return "".join(parts).strip(), first, timings.get("prompt_n")


def stop(proc):
    proc.terminate()
    try:
        proc.wait(timeout=30)
    except subprocess.TimeoutExpired:
        proc.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    parser.add_argument("--num-ctx", type=int, default=DEFAULT_NUM_CTX)
    parser.add_argument("--keep", action="store_true", help="keep the cache directory")
    args = parser.parse_args()
    if not shutil.which("llama-server"):
        sys.exit("llama-server not found (brew install llama.cpp)")

    contexts, _ = help_bot_eval.build_contexts(help_bot_eval.DEFAULT_TOP_K)
    manual, _ = contexts["full"]("")
    system = help_bot_eval.SYSTEM_PROMPT + manual

    slot_dir = Path(tempfile.mkdtemp(prefix="help_bot_slots_"))
    log = open(slot_dir / "server.log", "w")
    print(f"model: {args.model.name} ({args.model.stat().st_size / BYTES_PER_MB:.0f} MB)")

    proc, load_s = start_server(args.model, args.port, args.num_ctx, slot_dir, log)
    print(f"1. model load: {load_s:.1f} s")
    text, ttft, read = ask(args.port, system, COLD_QUESTION)
    print(f"2. cold question: first word {ttft:.1f} s, read {read} prompt tokens\n   {text[:160]}")
    saved, save_s = post(args.port, f"/slots/{SLOT}?action=save", {"filename": CACHE_FILE})
    size = (slot_dir / CACHE_FILE).stat().st_size
    print(f"3. save cache: {save_s:.1f} s, {size / BYTES_PER_MB:.0f} MB on disk ({saved.get('n_saved')} tokens)")
    stop(proc)

    proc, load2_s = start_server(args.model, args.port, args.num_ctx, slot_dir, log)
    restored, restore_s = post(args.port, f"/slots/{SLOT}?action=restore", {"filename": CACHE_FILE})
    print(f"4. fresh server: load {load2_s:.1f} s, restore cache {restore_s:.1f} s "
          f"({restored.get('n_restored')} tokens)")
    text, ttft, read = ask(args.port, system, WARM_QUESTION)
    print(f"5. after restore: first word {ttft:.1f} s, read {read} prompt tokens\n   {text[:160]}")
    stop(proc)
    log.close()
    if args.keep:
        print(f"cache kept in {slot_dir}")
    else:
        shutil.rmtree(slot_dir, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
