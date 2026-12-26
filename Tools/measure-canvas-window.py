"""Measure the signed canvas window on copies of the 25-, 100- and 300-entrance review workspaces."""

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas"


def process_memory(app_pid, existing=()):
    rows = []
    snapshot = subprocess.check_output(["ps", "-axo", "pid=,rss=,comm="], text=True)
    for line in snapshot.splitlines():
        pid, rss, command = line.strip().split(None, 2)
        pid = int(pid)
        if pid == app_pid or ("com.apple.WebKit." in command and pid not in existing):
            rows.append(dict(pid=pid, name=Path(command).name, RSS_MiB=round(int(rss) / 1024, 1)))
    return rows


def prepare_readers(db, page_fixture):
    docs = db.execute("""SELECT min(p.id),d.kind FROM placement p JOIN document d ON p.document_id=d.id
        WHERE p.view_id='atlas' GROUP BY d.id ORDER BY d.kind DESC,d.rowid""").fetchall()
    pdf = next(entry for entry, kind in docs if kind == "pdf")
    answer, = db.execute("SELECT id FROM placement WHERE target_kind='turn' ORDER BY rowid LIMIT 1").fetchone()
    entries = [pdf, answer] + [entry for entry, kind in docs if kind == "markdown"][:4]
    if len(entries) != 6:
        raise ValueError("样本缺少六个不同材料的阅读入口")
    for index, entry in enumerate(entries):
        x, y = -1800 + (index % 3) * 470, 20 + (index // 3) * 390
        db.execute("UPDATE placement SET x=?,y=?,width=430,height=350,display_mode='reading' WHERE id=?", (x, y, entry))
    if page_fixture:
        # Measure an actual page shape from a recorded workspace with the identical PDF asset.
        meta, digest = page_fixture
        version, current_digest = db.execute("""SELECT v.id,v.original_asset_sha256 FROM placement p
            JOIN document d ON d.id=p.document_id JOIN document_version v ON v.id=d.current_version_id
            WHERE p.id=?""", (pdf,)).fetchone()
        if current_digest != digest:
            raise ValueError("样本 PDF 与记录中的完整页不同")
        meta = dict(meta, version=version)
        db.execute("UPDATE placement SET width=?,height=?,reader_state_json=? WHERE id=?",
                   (meta["width"], meta["height"]+36, json.dumps({"pdf_page":meta}),pdf))
    db.execute("UPDATE workspace_settings SET value_json=? WHERE key='view.map.camera'",
               (json.dumps(dict(x=1306, y=45, zoom=.70, overview=False)),))
    db.commit()
    return pdf


def distinct_objects(db):
    """Replace repeated entrances only in the disposable load fixture, retaining its world geometry."""
    seen=set()
    for placement,kind,target in db.execute("SELECT id,target_kind,coalesce(document_id,turn_id,content_id) FROM placement ORDER BY rowid").fetchall():
        if (kind,target) not in seen:
            seen.add((kind,target))
            continue
        node="scale-note-"+placement
        version=node+"-v1"
        title="恢复实验记录 "+str(len(seen)+1)
        text=title+"。对照查询键、进程标识与读回结果的时刻。"
        stamp="2026-11-24T00:00:00Z"
        db.execute("INSERT INTO content_node(id,kind,title,created_at) VALUES (?,'idea',?,?)",(node,title,stamp))
        db.execute("""INSERT INTO content_version(id,node_id,ordinal,body_markdown,plain_text,body_sha256,origin_kind,actor_kind,created_at)
            VALUES (?,?,1,?,?,?,'user','user',?)""",(version,node,text,text,hashlib.sha256(text.encode()).hexdigest(),stamp))
        db.execute("UPDATE content_node SET current_version_id=? WHERE id=?",(version,node))
        db.execute("""UPDATE placement SET target_kind='content',content_id=?,document_id=NULL,turn_id=NULL,
            reader_state_json='{}' WHERE id=?""",(node,placement))
        db.execute("INSERT INTO workspace_settings VALUES (?,'true',1,?)",("map.seed.map.content."+node,stamp))
        seen.add(("content",node))
    db.commit()
    assert db.execute("PRAGMA integrity_check").fetchone()==("ok",) and not db.execute("PRAGMA foreign_key_check").fetchall()


def measure(count, sample_dir, output, work, ui, pan, page_fixture, attempt, checkpoint, distinct=False, binary=BINARY, check_landmark=False):
    project = work / f"样本-{count}"
    shutil.copytree(sample_dir / f"阅读现场-{count}", project)
    home = work / f"偏好-{count}"
    home.mkdir()
    results = attempt["samples"]
    with sqlite3.connect(project / "workspace.sqlite") as db:
        if distinct: distinct_objects(db)
        unique=db.execute("SELECT count(distinct coalesce(document_id,turn_id,content_id)) FROM placement").fetchone()[0]
        if distinct: assert unique==count
        pdf_id = prepare_readers(db, page_fixture)
        pdf_entrances = {r[0] for r in db.execute("""SELECT p.id FROM placement p JOIN document d ON d.id=p.document_id
            WHERE p.view_id='atlas' AND d.kind='pdf'""")}
        assert db.execute("SELECT count(*) FROM placement WHERE view_id='atlas'").fetchone()[0] == count
        fixture_hash = hashlib.sha256("\n".join(db.iterdump()).encode()).hexdigest()
        existing = {p["pid"] for p in process_memory(-1)}
        start = time.monotonic()
        app = subprocess.Popen([binary, "-recentAtlas", project], stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, env=dict(os.environ, CFFIXED_USER_HOME=str(home),
                               LIVING_ATLAS_IPC_DIR=str(home / "ipc")))

        def action(*args):
            attempt["stage"] = " ".join(map(str, args[:2]))
            return json.loads(subprocess.check_output([ui, "--pid", str(app.pid), *map(str, args)], timeout=30))

        def camera():
            return json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.camera'").fetchone()[0])

        try:
            action("wait", "画布目录")
            ready = round((time.monotonic() - start) * 1000, 1)
            time.sleep(.8)
            def positions():
                return db.execute("SELECT id,x,y,width,height FROM placement ORDER BY id").fetchall()
            initial_positions=positions()
            for scale in ["阅读", "局部", "全图"]:
                attempt.update(scale=scale, stage="切换尺度")
                if scale == "局部": reading_position=camera()
                if scale in ("局部","全图"):
                    zoom_menu=next(r["label"] for r in action("tree") if r["label"].endswith("%") and r["role"] in ("AXMenuButton","AXButton","AXPopUpButton"))
                    action("press",zoom_menu)
                    action("press","局部脉络" if scale=="局部" else "整体地图")
                time.sleep(.5)
                action("shot", output / f"{count}-{scale}.png")
                rows = action("tree")
                entrances = {r["identifier"] for r in rows if r.get("identifier", "").startswith("canvas.entrance.")
                             and r["screen_rect"][2] > 0}
                def fixed_controls(tree):
                    return {r["label"]: r["screen_rect"] for r in tree
                            if r["role"] == "AXButton" and r["label"] in {"画布目录", "缩小画布", "放大画布"}}
                controls = fixed_controls(rows)
                # AppKit exposes PDFKit's document as AXPage descendants. A thumbnail exposes
                # AXImage. Count reader instances, not pages or on-screen card shells.
                native_pdfs = []
                for entry in sorted(pdf_entrances):
                    group = "canvas.entrance." + entry
                    if group in entrances and any(r["role"] == "AXPage" for r in action("--within", group, "tree")):
                        native_pdfs.append(entry)
                if page_fixture and scale == "阅读" and pdf_id not in native_pdfs:
                    raise RuntimeError("阅读尺度未找到样例完整页的原生 PDFKit 阅读器")
                rss = process_memory(app.pid, existing)
                before = camera()
                attempt["stage"] = "捕获平移窗口变化"
                stamps = json.loads(subprocess.check_output([pan, str(app.pid)], timeout=16))
                raw_intervals = [1000 * (b-a) for a, b in zip(stamps, stamps[1:]) if b > a]
                intervals = sorted(raw_intervals)
                attempt["pending_intervals_ms"] = raw_intervals
                time.sleep(.5)
                after = camera()
                after_controls = fixed_controls(action("tree"))
                if not controls or controls != after_controls:
                    raise RuntimeError(f"{count} · {scale} · 屏幕控件位置 {controls} → {after_controls}")
                if count == 25 and scale == "阅读":
                    action("shot", output / "25-阅读-平移后.png")
                if not intervals or abs(before["x"] - after["x"]) <= 2:
                    raise RuntimeError("未确认当前窗口实际平移")
                percentiles = {str(q): round(intervals[math.ceil(q * len(intervals))-1], 1) for q in [.5, .95, .99]}
                results.append(dict(entries=count, fixture_sha256=fixture_hash, distinct_objects=unique, scale=scale, window=rows[0]["screen_rect"], ready_ax_ms=ready,
                                    fixed_controls=controls, mounted_cards=len(entrances), page_objects=int(bool(page_fixture)),
                                    page_ax_visible=bool(page_fixture and "canvas.entrance."+pdf_id in entrances),
                                    pdf=len(native_pdfs), pdf_reader_ids=native_pdfs,
                                    web=max(sum(r.get("identifier") == "canvas.reader.web" for r in rows),
                                            sum(r["role"] == "AXWebArea" for r in rows)), rss=rss, camera_before=before,
                                    camera=after, pan_confirmed=True, changed_frames=len(stamps), window_frame_ms=percentiles,
                                    frame_intervals_ms=raw_intervals, interval_count=len(intervals),
                                    max_frame_ms=max(intervals), over33_count=sum(ms > 33 for ms in intervals),
                                    over33_fraction=round(sum(ms > 33 for ms in intervals) / len(intervals), 3)))
                del attempt["pending_intervals_ms"]
                checkpoint()
            if check_landmark:
                tree = action("tree")
                wx, wy, width, height = tree[0]["screen_rect"]
                for row in tree:
                    if row["role"] != "AXButton" or not row["label"].startswith("定位卡片 恢复实验记录 "):
                        continue
                    x, y, w, h = row["screen_rect"]
                    cx, cy = x + w / 2 - wx, y + h / 2 - wy
                    if 130 < cx < width-100 and 150 < cy < height-120:
                        break
                else:
                    raise AssertionError("平移后找不到可点的样例地标")
                target = row["label"].removeprefix("定位卡片 ")
                action("click", cx, cy)
                action("wait", "回到刚才")
                action("wait", target)
                action("press", "回到刚才")
                action("wait", "返回阅读位置")
                time.sleep(.65)
                assert all(abs(camera()[k]-after[k])<.01 for k in ("zoom","x","y"))
                results[-1]["clicked_landmark_after_pan"] = target
            action("press","返回阅读位置")
            time.sleep(.65)
            restored=camera()
            assert all(abs(restored[k]-reading_position[k])<.01 for k in ("zoom","x","y")), (reading_position,restored)
            assert positions()==initial_positions,"切换尺度改变了入口布局"
            results[-1]["returned_to_reading"]=True
            results[-1]["unchanged_placements"]=len(initial_positions)
        finally:
            subprocess.run(["swift", "-e", f"import AppKit; _ = NSRunningApplication(processIdentifier: {app.pid})?.terminate()"], check=True)
            app.wait(timeout=15)
    time.sleep(1)
    remaining = {p["pid"] for p in process_memory(-1)}
    for result in results:
        result["rss"] = [p for p in result["rss"] if p["pid"] == app.pid or p["pid"] not in remaining]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("samples", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--page-atlas", type=Path, help="Use a recorded full-page placement from the same PDF.")
    parser.add_argument("--distinct",action="store_true",help="Use a separate content object for every entrance.")
    parser.add_argument("--count", type=int, choices=(25, 100, 300), action="append")
    parser.add_argument("--runs", type=int, default=1)
    parser.add_argument("--binary", type=Path, default=BINARY)
    parser.add_argument("--check-landmark", action="store_true", help="Click a visible synthetic landmark after the timed pan and verify return.")
    args = parser.parse_args()
    if args.runs < 1: parser.error("--runs must be positive")
    fixture = None
    if args.page_atlas:
        with sqlite3.connect((args.page_atlas/"workspace.sqlite").resolve().as_uri()+"?mode=ro", uri=True) as db:
            raw, digest = db.execute("""SELECT json_extract(p.reader_state_json,'$.pdf_page'),v.original_asset_sha256
                FROM placement p JOIN document_version v ON v.id=json_extract(p.reader_state_json,'$.pdf_page.version')
                ORDER BY p.rowid LIMIT 1""").fetchone()
            fixture = json.loads(raw), digest
    output = args.out.resolve()
    output.mkdir(parents=True, exist_ok=False)
    info = dict(sha256=hashlib.sha256(args.binary.read_bytes()).hexdigest(),
                hardware=subprocess.check_output(["sysctl", "-n", "hw.model"], text=True).strip(),
                ram=int(subprocess.check_output(["sysctl", "-n", "hw.memsize"])),
                os=subprocess.check_output(["sw_vers", "-productVersion"], text=True).strip(), samples=[])
    info["attempts"] = []
    def checkpoint():
        snapshot = dict(info)
        snapshot["samples"] = [
            dict(sample, run=attempt["run"])
            for attempt in info["attempts"] for sample in attempt["samples"]
        ]
        snapshot["attempts"] = [
            {key: value for key, value in attempt.items() if key != "samples"}
            for attempt in info["attempts"]
        ]
        temp_file = output / "运行.tmp"
        temp_file.write_text(json.dumps(snapshot, ensure_ascii=False, indent=2))
        temp_file.replace(output / "运行.json")

    with tempfile.TemporaryDirectory(prefix="atlas-frame-") as temp:
        work = Path(temp)
        ui_source = work / "living-ui.swift"
        shutil.copyfile(ROOT / "Tools/living-ui", ui_source)
        ui, pan = work / "ui", work / "pan"
        subprocess.run(["xcrun", "swiftc", ui_source, "-o", ui], check=True)
        subprocess.run(["xcrun", "swiftc", "-parse-as-library", ROOT / "Tools/capture-window-pan.swift", "-o", pan], check=True)
        for run in range(1, args.runs + 1):
            folder = output if args.runs == 1 else output / f"第{run}次"
            folder.mkdir(exist_ok=True)
            run_work = work / str(run)
            run_work.mkdir()
            for count in args.count or [25, 100, 300]:
                attempt = dict(run=run, entries=count, stage="准备样本", status="running", samples=[])
                info["attempts"].append(attempt)
                checkpoint()
                try:
                    measure(count, args.samples.resolve(), folder, run_work, ui, pan, fixture,
                            attempt, checkpoint, args.distinct, args.binary.resolve(), args.check_landmark)
                except (Exception, KeyboardInterrupt) as error:
                    attempt.update(status="failed", error=f"{type(error).__name__}: {error}")
                    checkpoint()
                    raise
                attempt.update(status="passed", stage="核对返回视口和入口几何")
                checkpoint()
