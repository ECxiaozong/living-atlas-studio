"""Check first-use guidance and terminal camera behavior through the signed app's native window."""
import argparse
from contextlib import ExitStack, contextmanager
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

from review_canvas import recording

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas"
QUESTION = "追问中断时，哪些输入已经保存？"
SENTENCE = "进程结束后，ViewModel 中的对象也随之释放。"
CASES = ["cancel-empty", "cancel-partial", "fail-empty", "fail-partial", "complete"]


def until(fn, timeout=15):
    limit = time.monotonic() + timeout
    while time.monotonic() < limit:
        value = fn()
        if value:
            return value
        time.sleep(.12)
    raise AssertionError("条件超时 " + str(fn.__code__.co_firstlineno))


@contextmanager
def transport():
    arrivals = []
    gates = [threading.Event() for _ in CASES]
    replied = [threading.Event() for _ in CASES]

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_POST(self):
            self.rfile.read(int(self.headers["Content-Length"]))
            attempt = len(arrivals)
            arrivals.append(attempt)
            case = CASES[attempt]

            def delta(text):
                packet = json.dumps({"choices": [{"delta": {"content": text}}]})
                self.wfile.write(("data: " + packet + "\n\n").encode())
                self.wfile.flush()

            try:
                if case == "fail-empty":
                    gates[attempt].wait(90)
                    self.send_error(503)
                    return
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                if "partial" in case:
                    delta("已保存片段 " + case)
                gates[attempt].wait(90)
                if case == "fail-partial":
                    return  # Unexpected EOF, no [DONE].
                delta("迟到输出" if case.startswith("cancel") else "重试完成。")
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
            except ConnectionError:
                pass
            finally:
                replied[attempt].set()

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            profile = {"endpoint": f"http://127.0.0.1:{server.server_port}/v1/chat/completions", "model": "camera-replay"}
            yield json.dumps(profile).encode(), arrivals, gates, replied
        finally:
            for gate in gates:
                gate.set()
            server.shutdown()


def review(sample, out, work):
    project, home = work / "Atlas", work / "preferences"
    shutil.copytree(sample, project)
    home.mkdir()
    out.mkdir(parents=True, exist_ok=True)
    ui = work / "ui"
    shutil.copyfile(ROOT/"Tools/living-ui", work/"ui.swift")
    subprocess.run(["xcrun", "swiftc", work/"ui.swift", "-o", ui], check=True)
    report = {"binary_sha256": hashlib.sha256(BINARY.read_bytes()).hexdigest(), "transport": "controlled HTTP SSE",
              "sample_sqlite_sha256": hashlib.sha256((sample/"workspace.sqlite").read_bytes()).hexdigest(), "checks": {}}

    def record(name, value):
        report["checks"][name] = value
        (out/"核对.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
        print(name, flush=True)

    with sqlite3.connect(project/"workspace.sqlite") as db, transport() as (profile, arrivals, gates, replied):
        def launch():
            return subprocess.Popen([BINARY, "-recentAtlas", project, "-modelProfile", "<"+profile.hex()+">"],
                env=dict(os.environ, CFFIXED_USER_HOME=str(home), LIVING_ATLAS_TRIAL_HOME=str(home), LIVING_ATLAS_IPC_DIR=str(work/"ipc")),
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

        def close():
            subprocess.run(["swift", "-e", f"import AppKit; _ = NSRunningApplication(processIdentifier:{app.pid})?.terminate()"], check=True)
            app.wait(15)

        def act(*args):
            proc = subprocess.run([ui, "--pid", str(app.pid), *map(str,args)], capture_output=True, text=True, timeout=25)
            if proc.returncode:
                raise RuntimeError(str(args)+" "+proc.stderr)
            return json.loads(proc.stdout)

        def tree():
            return act("tree")

        def labels():
            return [r["label"] for r in tree()]

        def press(label):
            act("press", label)

        def modal(button, expected):
            try:
                press(button)
            except RuntimeError as err:
                if not any(code in str(err) for code in ["-25200", "-25202", "-25204"]):
                    raise
            act("wait", expected)

        def snapshot():
            rows = tree()
            wx, wy, *_ = rows[0]["screen_rect"]
            positions = {r["identifier"]:[r["screen_rect"][0]-wx,r["screen_rect"][1]-wy] for r in rows
                         if r.get("identifier","").startswith("canvas.entrance.")}
            return json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.camera'").fetchone()[0]), positions

        def runs():
            return db.execute("""SELECT g.id,g.status,coalesce(v.body_markdown,d.body_text,''), g.turn_id
                FROM generation_run g JOIN inquiry_turn t ON t.id=g.turn_id JOIN content_version q ON q.id=t.question_version_id
                LEFT JOIN content_version v ON v.id=g.answer_version_id LEFT JOIN draft d ON d.generation_run_id=g.id
                WHERE q.plain_text=? ORDER BY g.rowid""", (QUESTION,)).fetchall()

        captures = ExitStack()
        app = launch()
        try:
            act("wait", "图谱")
            rows=tree()
            wx,wy,*_=rows[0]["screen_rect"]
            entry=next(r for r in rows if r.get("identifier","").startswith("canvas.entrance.") and
                       130 < r["screen_rect"][0]-wx < 850 and 110 < r["screen_rect"][1]-wy < 550)
            x,y,*_=entry["screen_rect"]
            # Move across the header so a pointer left over the same card by a prior run enters it anew.
            act("click",x-wx+46,y-wy+15)
            if "移动卡片" not in labels():
                act("drag",x-wx+55,y-wy+12,x-wx+62,y-wy+18)
            act("wait","移动卡片")
            press("知道了")
            act("space-drag",x-wx+55,y-wy+80,x-wx+79,y-wy+98)
            act("wait","框选与平移")
            press("知道了")
            record("移动与平移的首次提示",True)
            press("搜索或执行命令")
            act("replace", "搜索画布命令和卡片", "整理")
            modal("整理所选材料…", "噗噗 · 平静")
            act("shot", out/"00 等待选择整理范围.png")
            press("关闭")
            act("shortcut", "group")
            act("wait", "canvas.group.name")
            assert not any(row["role"] == "AXSheet" for row in tree())
            act("replace", "canvas.group.name", "状态恢复案例")
            act("shot", out/"01 原地建立分组.png")
            act("shortcut", "confirm")
            act("wait", "折叠分组 状态恢复案例")
            act("edit-command", "undo")
            record("分组原地创建、内联改名与撤销", True)
            press("搜索或执行命令")
            act("replace", "搜索画布命令和卡片", "状态恢复笔记.pdf")
            page = next(r["label"] for r in tree() if r["role"]=="AXButton" and r["label"].startswith("状态恢复笔记.pdf · "))
            press(page)
            line = until(lambda:next((r for r in tree() if r["label"]==SENTENCE),None))
            rows = tree()
            wx,wy,*_=rows[0]["screen_rect"]
            x,y,w,h=line["screen_rect"]
            act("drag", x-wx+.1,y-wy+h*.6,x-wx+w+.3,y-wy+h*.6)
            act("wait", "跳过首用提示")
            assert "选好原句后点追问，问题会留在原文旁。" in labels()
            press("跳过首用提示")
            close()
            assert (home/"preferences-id").is_file()
            app=launch()
            act("wait","图谱")
            act("shortcut", "group")
            act("wait", "canvas.group.name")
            assert "跳过首用提示" not in labels()
            act("shortcut", "escape")
            act("edit-command", "undo")
            act("press", "搜索或执行命令")
            act("replace", "搜索画布命令和卡片", "画布操作帮助")
            modal("画布操作帮助", "关闭帮助")
            for title in ["移动卡片","框选与平移","追问这句","同属一个分组"]:
                assert title in labels()
            act("shot",out/"02 跳过并重开后的帮助.png")
            press("关闭帮助")
            record("选句提示、跳过、重开和帮助重看",True)
            recorder = work/"record"
            subprocess.run(["xcrun","swiftc","-parse-as-library",ROOT/"Tools/record-review-window.swift","-o",recorder],check=True)
            captures.enter_context(recording(recorder,app.pid,out/"取消失败与重试.mp4",work/"stop-recording"))
            act("shortcut", "search")
            act("replace","搜索文字、代码或记得的关系","ViewModel")
            act("wait","打开来源")
            act("wait","噗噗 · 发现")
            act("shot",out/"03 找到可回看的来源.png")
            press("关闭")
            press("新建")
            press("提问")
            act("wait","噗噗 · 探索")
            act("type",QUESTION)
            act("shot",out/"04 输入追问.png")
            press("连接模型…" if "连接模型…" in labels() else "提交问题")
            if "保存配置并返回" in labels():
                press("保存配置并返回")
                press("提交问题")
            previous=[]
            for i,case in enumerate(CASES):
                until(lambda:len(arrivals)==i+1)
                act("wait","停止")
                act("wait","噗噗 · 工作")
                if "partial" in case:
                    until(lambda:"已保存片段" in runs()[-1][2])
                if case == "cancel-partial": act("shot",out/"04 生成中的噗噗.png")
                before,positions=snapshot()
                entrance="canvas.entrance.map.turn."+runs()[-1][3]
                x,y=positions[entrance]
                act("space-drag",max(125,x+50),max(110,y+65),max(125,x+50)+24,max(110,y+65)+14)
                until(lambda:snapshot()[1].get(entrance)!=positions[entrance])
                time.sleep(.5)
                camera,positions=snapshot()
                assert entrance in positions and before != camera, "手动平移未改变相机"
                if case.startswith("cancel"):
                    act("--within",entrance,"press","停止")
                    act("wait","重试")
                gates[i].set()
                assert replied[i].wait(5)
                status = "cancelled" if case.startswith("cancel") else "failed" if case.startswith("fail") else "completed"
                until(lambda:runs()[-1][1]==status)
                time.sleep(.4)
                after,visible=snapshot()
                rows=runs()
                expected="已保存片段 "+case if "partial" in case else "重试完成。" if case=="complete" else ""
                assert rows[:-1]==previous and rows[-1][2]==expected, rows
                assert camera==after and visible.get(entrance)==positions[entrance],(camera,after,positions,visible)
                assert "噗噗 · 工作" not in labels()
                record(case,dict(before_pan=before,after_pan=camera,terminal_camera=after,
                                 card_after_pan=positions[entrance],terminal_card=visible[entrance],status=status,answer=expected))
                if case in ["cancel-partial","fail-partial"]:
                    act("shot",out/(case+".png"))
                previous=rows
                if case!="complete":
                    act("--within",entrance,"press","重试")
            assert len(arrivals)==len(CASES)
            record("窗口中的四态", ["整理待选择 · 平静","输入问题 · 探索","正在回答 · 工作","已定位检索来源 · 发现"])
        except Exception:
            if app.poll() is None:
                (out/"window-on-failure.json").write_text(json.dumps(tree(), ensure_ascii=False))
            raise
        finally:
            captures.close()
            if app.poll() is None:
                app.terminate()
                app.wait(10)


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sample",type=Path)
    parser.add_argument("output",type=Path)
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="atlas-guidance-") as scratch:
        review(args.sample.resolve(),args.output.resolve(),Path(scratch))
