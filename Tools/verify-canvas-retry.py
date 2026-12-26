"""Exercise cancellation, late output, directory navigation and retry on a copy of a real canvas."""

import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import threading
import time


ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas"


@contextmanager
def replay(cycles):
    requests = []
    stopped = threading.Event()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            requests.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
            attempt = len(requests)
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            try:
                sequence = 0
                while not stopped.is_set():
                    sequence += 1
                    delta = f"第{attempt}次输出，第{sequence}段。"
                    event = json.dumps({"choices": [{"delta": {"content": delta}}]})
                    self.wfile.write(("data: " + event + "\n\n").encode())
                    self.wfile.flush()
                    if attempt > cycles and sequence == 2:
                        break
                    stopped.wait(.75)
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
            except ConnectionError:
                pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        profile = {"endpoint": f"http://127.0.0.1:{server.server_port}/v1/chat/completions", "model": "review-sse"}
        try:
            yield json.dumps(profile).encode(), requests
        finally:
            stopped.set()
            server.shutdown()


def verify(sample, output, work, cycles, dwell):
    project = work / "测试 Atlas"
    shutil.copytree(sample, project)
    home = work / "用户环境"
    home.mkdir()
    ui_source, ui = work / "living-ui.swift", work / "ui"
    shutil.copyfile(ROOT / "Tools/living-ui", ui_source)
    subprocess.run(["xcrun", "swiftc", ui_source, "-o", ui], check=True)

    with sqlite3.connect(project / "workspace.sqlite") as db, replay(cycles) as (profile, requests):
        initial = db.execute("SELECT count(*) FROM placement WHERE view_id='atlas'").fetchone()[0]
        question = "怎样验证恢复的搜索条件？"

        def launch():
            return subprocess.Popen([BINARY, "-recentAtlas", project, "-modelProfile", "<" + profile.hex() + ">"],
                env=dict(os.environ, CFFIXED_USER_HOME=str(home), LIVING_ATLAS_IPC_DIR=str(home/"ipc")),
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

        def action(*args):
            return json.loads(subprocess.check_output([ui, "--pid", str(app.pid), *map(str, args)], timeout=25))

        def labels():
            return [r["label"] for r in action("tree")]

        def close():
            subprocess.run(["swift", "-e", f"import AppKit; _ = NSRunningApplication(processIdentifier: {app.pid})?.terminate()"], check=True)
            app.wait(timeout=15)

        def runs():
            return db.execute("""SELECT g.id,g.status,coalesce(a.plain_text,''),g.answer_version_id
                FROM generation_run g JOIN inquiry_turn t ON t.id=g.turn_id
                JOIN content_version q ON q.id=t.question_version_id LEFT JOIN content_version a ON a.id=g.answer_version_id
                WHERE q.plain_text=? ORDER BY g.rowid""", (question,)).fetchall()

        if runs():
            raise ValueError("样本已含本次测试问题，请使用未修改的阅读现场副本")
        app = launch()
        start = time.monotonic()
        steps, previous = [], []
        try:
            action("wait", "图谱")
            action("press", "新建")
            action("press", "提问")
            action("wait", "输入问题")
            action("type", question)
            action("press", "连接模型…" if "连接模型…" in labels() else "提交问题")
            if "保存配置并返回" in labels():
                action("press", "保存配置并返回")
                action("press", "提交问题")
            for attempt in range(1, cycles + 1):
                action("wait", "停止")
                if attempt % 2 == 0:
                    if "回到刚才" in labels():
                        action("press", "回到刚才")
                    action("press", "搜索或执行命令")
                    action("replace", "搜索画布命令和对象", question)
                    title = next(r["label"] for r in action("tree") if r["role"] == "AXButton" and r["label"].startswith(question + " · "))
                    action("press", title)
                    action("wait", "停止")
                time.sleep(dwell)
                action("press", "停止")
                action("wait", "重试")
                current = runs()
                if len(requests) != attempt or current[:-1] != previous:
                    raise RuntimeError("重试重复发起，或已停止的历史回答收到额外内容")
                run, status, body, version = current[-1]
                if status != "cancelled" or not version or not body.startswith(f"第{attempt}次输出"):
                    raise RuntimeError("已停止的本次输出未独立保存")
                previous = current
                steps.append(dict(attempt=attempt, run=run, length=len(body), version=version))
                if attempt == 1:
                    action("shot", output / "01 停止保留内容.png")
                action("press", "重试")
            deadline = time.monotonic() + 12
            while time.monotonic() < deadline and runs()[-1][1] != "completed":
                time.sleep(.15)
            final = runs()
            if final[:-1] != previous or final[-1][1] != "completed" or len(requests) != cycles + 1:
                raise RuntimeError("最后一次重试未独立完成")
            action("shot", output / "02 重试后完整回答.png")
            close()
            app = launch()
            action("wait", "图谱")
            if runs() != final or db.execute("PRAGMA integrity_check").fetchone() != ("ok",) or db.execute("PRAGMA foreign_key_check").fetchone():
                raise RuntimeError("重开后的版本或数据库完整性不一致")
            report = dict(seconds=round(time.monotonic()-start, 1), initial_entrances=initial, cancelled=cycles, retries=cycles,
                requests=len(requests), versions=len({r[3] for r in final}), after_reopen=True, stream="controlled HTTP SSE",
                binary_sha256=hashlib.sha256(BINARY.read_bytes()).hexdigest(), steps=steps)
            (output / "核对.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
        finally:
            if app.poll() is None:
                close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sample", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--cycles", type=int, default=8)
    parser.add_argument("--seconds", type=float, default=60)
    args = parser.parse_args()
    sample, out = args.sample.resolve(), args.out.resolve()
    if args.cycles < 1 or args.seconds < 2 or not (sample/"workspace.sqlite").is_file() or sample in (out, *out.parents):
        parser.error("请指定可重开的样本、样本外的新输出目录、至少一次停止和每轮至少两秒")
    out.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="atlas-retry-") as tmp:
        verify(sample, out, Path(tmp), args.cycles, args.seconds)
