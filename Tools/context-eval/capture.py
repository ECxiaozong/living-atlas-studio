#!/usr/bin/env python3
"""Exercise the native store and production stream adapters on disposable atlases."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent


def run(output, provider, cases, model, cache_probe):
    output.mkdir(parents=True, exist_ok=False)
    wire = output / "wire"
    wire.mkdir()

    class Receiver(BaseHTTPRequestHandler):
        def do_POST(self):
            case = self.path.split("/")[1]
            if case not in {f"C{i:02}" for i in range(1, 14)}:
                self.send_error(404)
                return
            payload = self.rfile.read(int(self.headers["Content-Length"]))
            (wire / (case + ".json")).write_bytes(payload)
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            self.wfile.write(b'data: {"choices":[{"delta":{"content":"receiver"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n')

        def log_message(self, *_):
            pass

    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip()
    with ThreadingHTTPServer(("127.0.0.1", 0), Receiver) as server, tempfile.TemporaryDirectory() as temp:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        env = dict(os.environ, ATLAS_CONTEXT_PROVIDER=provider, ATLAS_CONTEXT_COMMIT=commit,
                   ATLAS_CONTEXT_CAPTURE=str(output), ATLAS_CONTEXT_ENDPOINT=f"http://127.0.0.1:{server.server_port}")
        if cache_probe:
            env["ATLAS_CONTEXT_CACHE_PROBE"] = "1"
        if cases:
            env["ATLAS_CONTEXT_CASES"] = cases
        if model:
            env["ATLAS_CONTEXT_MODEL"] = model
        if provider == "cli":
            # Observe only the two model-bound methods on stdin. Account responses
            # travel on inherited stdout directly from the real binary to the app.
            binary = shutil.which("codex")
            if not binary:
                raise RuntimeError("Codex CLI unavailable")
            wrapper = Path(temp) / "codex"
            wrapper.write_text("#!" + sys.executable + "\n" + f"binary={binary!r}\nwire={str(wire)!r}\n" + """
import json, os, sys, subprocess
p = subprocess.Popen([binary, *sys.argv[1:]], stdin=subprocess.PIPE)
try:
    for line in sys.stdin.buffer:
        packet = json.loads(line)
        if packet.get("method") in ("thread/start", "turn/start"):
            with open(os.path.join(wire, "cli.jsonl"), "ab") as f:
                f.write(line)
        p.stdin.write(line)
        p.stdin.flush()
finally:
    p.stdin.close()
    p.wait()
""")
            wrapper.chmod(0o700)
            env["PATH"] = temp + os.pathsep + env["PATH"]
        subprocess.run(["bash", "Tools/运行测试.sh", "--filter", "ContextAuditTests"], cwd=ROOT, env=env, check=True)
        server.shutdown()
    records = []
    for item in sorted(output.glob("C??.json")):
        record = json.loads(item.read_text())
        if provider == "loopback":
            raw = (wire / item.name).read_bytes()
            if hashlib.sha256(raw).hexdigest() != record["request_sha256"]:
                raise RuntimeError("Frozen and received bytes differ for " + item.name)
            record["request_body_json"] = raw.decode()
        records.append(record)
    if not records:
        raise RuntimeError("No captures")
    if provider == "cli":
        packets = [json.loads(line) for line in (wire / "cli.jsonl").read_text().splitlines()]
        if len(packets) != 2 * len(records):
            raise RuntimeError("Missing CLI boundary calls")
        for record, start, turn in zip(records, packets[::2], packets[1::2]):
            msgs = json.loads(record["request_body_json"])["messages"]
            assert start["params"]["baseInstructions"] == msgs[0]["content"]
            assert json.loads(turn["params"]["input"][0]["text"])["messages"] == msgs[1:]
    data = output / "captures.jsonl"
    data.write_text("".join(json.dumps(r, ensure_ascii=False, separators=(",", ":")) + "\n" for r in records))
    if provider == "loopback" and not cases:
        with (output / "contract.json").open("w") as report:
            subprocess.run(["node", HERE / "check.cjs", "validate", data], stdout=report, check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--provider", choices=["cli", "deepseek", "loopback"], default="loopback")
    parser.add_argument("--cases")
    parser.add_argument("--model")
    parser.add_argument("--cache-probe", action="store_true", help="Issue two extra same-input retries and a source-version control on C13.")
    args = parser.parse_args()
    if args.cache_probe and args.provider != "deepseek":
        parser.error("--cache-probe requires DeepSeek")
    run(args.output.resolve(), args.provider, args.cases, args.model, args.cache_probe)
