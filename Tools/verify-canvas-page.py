"""Walk from the actual file picker to a scan-region question and interrupt the camera."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time

from review_canvas import stream

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas"
SCAN = ROOT / "验证/原文与当前追问/同内容复评/进程恢复实验手册.pdf"


def walk(out, work):
    home, atlas = work/"偏好", work/"图谱"
    home.mkdir()
    atlas.mkdir()
    code, ui, recorder = work/"ui.swift", work/"ui", work/"recorder"
    shutil.copyfile(ROOT/"Tools/living-ui", code)
    subprocess.run(["xcrun", "swiftc", code, "-o", ui], check=True)
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", ROOT/"Tools/record-review-window.swift",
                    "-o", recorder], check=True)
    with sqlite3.connect(atlas/"workspace.sqlite") as db, stream() as (profile, controlled):
        release, requests, transcript = controlled
        transcript.append("此处保存扫描区域的位置，没有识别图像文字。")
        app = subprocess.Popen([BINARY, "-recentAtlas", atlas, "-modelProfile", "<"+profile.hex()+">"],
                               env=dict(os.environ, CFFIXED_USER_HOME=str(home), LIVING_ATLAS_IPC_DIR=str(work/"ipc")),
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

        def act(*args):
            return json.loads(subprocess.check_output([ui, "--pid", str(app.pid), *map(str,args)], timeout=30))

        @contextmanager
        def record(name):
            stop = work/name
            movie = subprocess.Popen([recorder, str(app.pid), out/(name+".mp4"), stop], stdout=subprocess.PIPE)
            try:
                if movie.stdout.readline().strip() != b"ready":
                    raise RuntimeError("未能录制发布版窗口")
                time.sleep(1.25)
                yield
                time.sleep(1.5)
            finally:
                stop.touch()
                movie.wait(timeout=10)
                if movie.returncode:
                    raise RuntimeError("录制未正常结束")

        def state():
            camera, = db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.camera'").fetchone()
            status, = db.execute("SELECT status FROM generation_run ORDER BY rowid DESC LIMIT 1").fetchone()
            return dict(camera=json.loads(camera),status=status)

        try:
            act("wait", "图谱")
            with record("01 从整本 PDF 拆页到圈选追问"):
                act("press", "新建")
                act("press", "导入文件…")
                act("choose-file", SCAN)
                act("wait", "拆出此页到画布")
                act("shot", out/"01 整本 PDF 卡片.png")
                act("press", "拆出此页到画布")
                for page_index in range(2):
                    placement = db.execute("""SELECT id FROM placement
                      WHERE json_extract(reader_state_json,'$.pdf_page.index')=? ORDER BY rowid DESC LIMIT 1""",
                      (page_index,)).fetchone()[0]
                    act("--within", "canvas.entrance." + placement, "press", "页面操作")
                    act("press", "把下一页也放到画布")
                act("wait", "进程恢复实验手册.pdf · 第 3 页")
                time.sleep(1)
                act("shot",out/"02 完整扫描页.png")
                rows = act("tree")
                wx,wy,*_ = rows[0]["screen_rect"]
                page = next(r for r in rows if r.get("identifier","").startswith("canvas.entrance."))
                x,y,w,h = page["screen_rect"]
                act("drag",x-wx+w*.24,y-wy+h*.30,x-wx+w*.65,y-wy+h*.45)
                act("wait","用区域追问")
                act("shot",out/"03 区域引用.png")
                time.sleep(1)
                act("press","用区域追问")
                act("type","这个扫描区域记录了什么？")
            with record("03 手动移走直到后台完成"):
                act("press","提交问题")
                act("wait","停止")
                time.sleep(1.2)
                a = state()
                rows = act("tree")
                _,_,w,h = rows[0]["screen_rect"]
                act("wheel",w-100,h-130,-150,80)
                time.sleep(1)
                b = state()
                release.set()
                until = time.monotonic()+8
                while state()["status"] != "completed" and time.monotonic()<until:
                    time.sleep(.1)
                c = state()
                if (a["status"],b["status"],c["status"]) != ("streaming","streaming","completed") or a["camera"]==b["camera"] or b["camera"]!=c["camera"]:
                    raise RuntimeError(f"平移或后台完成时镜头不符合预期：{[a,b,c]}")
                if len(requests)!=1 or "未识别图像内容" not in str(requests[0]):
                    raise RuntimeError("未在 HTTP 接收端找到扫描位置说明")
            (out/"镜头核对.json").write_text(json.dumps(dict(sha256=hashlib.sha256(BINARY.read_bytes()).hexdigest(),
                film="同一发布版窗口，受控 HTTP SSE", snapshots=[a,b,c]),ensure_ascii=False,indent=2))
        finally:
            release.set()
            app.terminate()
            app.wait(timeout=15)
    shutil.copytree(atlas,out/"扫描页图谱")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output",type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True,exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="atlas-page-window-") as temp:
        walk(output,Path(temp))
