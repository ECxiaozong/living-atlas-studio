"""Reopen the reviewed Markdown answer, follow its frozen quotation and start another question."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
QUOTE = "进程结束后，ViewModel 中的对象也随之释放。"


def walk(binary, sample, out):
    out.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="atlas-source-compose-") as scratch:
        work = Path(scratch)
        project = work / "状态恢复笔记 Atlas"
        shutil.copytree(sample, project)
        code, ui = work / "ui.swift", work / "ui"
        shutil.copyfile(ROOT / "Tools/living-ui", code)
        subprocess.run(["xcrun", "swiftc", code, "-o", ui], check=True)
        home = work / "偏好"
        home.mkdir()
        app = subprocess.Popen([binary, "-recentAtlas", project],
            env=dict(os.environ, CFFIXED_USER_HOME=str(home), LIVING_ATLAS_IPC_DIR=str(work/"ipc")),
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        def act(*args):
            return json.loads(subprocess.check_output([ui, "--pid", str(app.pid), *map(str,args)], timeout=20))
        try:
            act("wait", QUOTE)
            act("press", QUOTE)
            act("wait", "就引文追问")
            act("press", "就引文追问")
            act("wait", "输入问题")
            time.sleep(.9)  # Wait for the sheet dismissal and any pending camera animation.
            rows=act("tree")
            window=rows[0]["screen_rect"]
            def within(rect):
                x,y,w,h=rect
                return x>=window[0] and y>=window[1] and x+w<=window[0]+window[2]+1 and y+h<=window[1]+window[3]+1
            controls={k:next(r["screen_rect"] for r in rows if r["label"]==k) for k in ["输入问题","提交问题"]}
            result=dict(binary_sha256=hashlib.sha256(binary.read_bytes()).hexdigest(), window=window,
                        controls=controls, fully_visible=all(map(within,controls.values())), quotation=QUOTE)
            act("shot", out/"从历史引文继续追问.png")
            (out/"输入框边界.json").write_text(json.dumps(result, ensure_ascii=False, indent=2))
            if not result["fully_visible"]: raise RuntimeError("输入或提交超出实际窗口边界")
            act("type","草稿与已经提交的搜索条件应该怎样分别恢复？")
        finally:
            app.terminate()
            app.wait(12)


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--binary", type=Path, default=ROOT/"dist/Living Atlas.app/Contents/MacOS/LivingAtlas")
    parser.add_argument("--sample", type=Path, default=ROOT/"dist/Codex 选句追问实测 Atlas")
    args=parser.parse_args()
    walk(args.binary.resolve(),args.sample.resolve(),args.out.resolve())
