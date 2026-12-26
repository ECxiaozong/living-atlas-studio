"""Measure world-space artwork and window-space controls at 100% on the frozen review Atlas."""
import argparse
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time

from PIL import Image, ImageChops, ImageStat

ROOT = Path(__file__).resolve().parents[1]
CAPE = (-348, 308, 350, 260)
FIXED = {"画布目录", "放大画布", "缩小画布"}


def measure(source, output, scratch):
    project = scratch / "Atlas"
    shutil.copytree(source, project)
    swift = scratch / "ui.swift"
    shutil.copyfile(ROOT / "Tools/living-ui", swift)
    ui = scratch / "ui"
    subprocess.run(["xcrun", "swiftc", swift, "-o", ui], check=True)
    with sqlite3.connect(project / "workspace.sqlite") as db:
        def camera():
            row = db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.camera'").fetchone()
            return json.loads(row[0])

        pose = dict(x=470, y=-80, zoom=1, overview=False)
        db.execute("UPDATE workspace_settings SET value_json=? WHERE key='view.map.camera'", (json.dumps(pose),))
        db.commit()
        entry, world_x, world_y = db.execute("SELECT id,x,y FROM placement WHERE x<0 ORDER BY rowid LIMIT 1").fetchone()
        app = subprocess.Popen([ROOT / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas", "-recentAtlas", project],
            env=dict(os.environ, CFFIXED_USER_HOME=str(scratch/"prefs"), LIVING_ATLAS_IPC_DIR=str(scratch/"ipc")),
            stderr=subprocess.DEVNULL)

        def action(*args):
            return json.loads(subprocess.check_output([ui, "--pid", str(app.pid), *map(str, args)], timeout=30))

        def capture(name):
            path = output / (name + ".png")
            action("shot", path)
            rows = action("tree")
            frame = rows[0]["screen_rect"]
            card = next(r["screen_rect"] for r in rows if r.get("identifier") == "canvas.entrance." + entry)
            with Image.open(path) as window:
                scale = window.width / frame[2]
                # The paper's measured position includes native title-bar and viewport offsets.
                x = (card[0] - frame[0] - world_x + CAPE[0]) * scale
                y = (card[1] - frame[1] - world_y + CAPE[1]) * scale
                rect = [x, y, x + CAPE[2]*scale, y + CAPE[3]*scale]
                crop = window.crop(tuple(round(v) for v in rect)).convert("RGB")
            crop.save(output / (name + "-地标原尺寸.png"))
            controls = {r["label"]: r["screen_rect"] for r in rows if r["label"] in FIXED}
            return crop, (x, y), scale, controls

        try:
            action("wait", "画布目录")
            time.sleep(1)
            before, origin, scale, controls = capture("平移前")
            old = camera()
            action("wheel", 210, 260, 84, 32)
            time.sleep(.8)
            after, end, end_scale, end_controls = capture("平移后")
            new = camera()
            assert scale == end_scale and set(controls) == FIXED and controls == end_controls
            assert abs(new["x"] - old["x"]) > 10
            for axis, key in enumerate(("x", "y")):
                assert abs((end[axis] - origin[axis])/scale - (new[key] - old[key])) < 2
            error = ImageStat.Stat(ImageChops.difference(before, after)).mean
            assert max(error) < 4, error
            record = dict(scale=scale, before=old, after=new, fixed=controls, landmarkPixelsBefore=origin,
                          landmarkPixelsAfter=end, cropRGBMeanAbsoluteError=error)
            (output/"世界坐标核对.json").write_text(json.dumps(record, ensure_ascii=False, indent=2) + "\n")
        finally:
            app.terminate()
            app.wait(10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="冻结的状态恢复笔记 Atlas")
    parser.add_argument("out", type=Path)
    args = parser.parse_args()
    source, output = args.source.resolve(), args.out.resolve()
    if output == source or source in output.parents:
        parser.error("请选择样例以外的输出目录")
    output.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="atlas-world-") as temp:
        measure(source, output, Path(temp))
