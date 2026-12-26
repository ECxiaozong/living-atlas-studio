"""Drag on the real source/answer pair in a private copy; compare camera and window frame times."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time


def review(args, work):
    project = work / "Atlas"
    shutil.copytree(args.sample, project, ignore=shutil.ignore_patterns("workspace.sqlite*", "tmp", "cache"))
    with sqlite3.connect((args.sample/"workspace.sqlite").resolve().as_uri()+"?mode=ro", uri=True) as src, sqlite3.connect(project/"workspace.sqlite") as db:
        src.backup(db)
    snapshot_hash = hashlib.sha256((project/"workspace.sqlite").read_bytes()).hexdigest()
    db = sqlite3.connect(project/"workspace.sqlite")
    source = db.execute("""SELECT id FROM placement WHERE view_id='atlas' AND target_kind='document'
        AND json_extract(reader_state_json,'$.pdf_page.index')=1 ORDER BY y,x LIMIT 1""").fetchone()[0]
    answer = db.execute("SELECT id FROM placement WHERE view_id='atlas' AND target_kind='turn' ORDER BY y,x LIMIT 1").fetchone()[0]
    db.execute("UPDATE workspace_settings SET value_json=? WHERE key='view.map.camera'",
               (json.dumps(dict(x=70,y=65,zoom=.90,overview=False)),))
    db.commit()
    binary = args.app / "Contents/MacOS/LivingAtlas"
    env = dict(os.environ, CFFIXED_USER_HOME=str(work/"prefs"), LIVING_ATLAS_TRIAL_HOME=str(work/"prefs"),
               LIVING_ATLAS_IPC_DIR=str(work/"ipc"))
    if args.diagnostic:
        env["LIVING_ATLAS_DIAGNOSTICS"] = "1"
    app = subprocess.Popen([binary,"-recentAtlas",project],env=env,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    def act(*command):
        return json.loads(subprocess.check_output([args.ui,"--pid",str(app.pid),*map(str,command)],timeout=30))
    def camera():
        return json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.camera'").fetchone()[0])
    def boxes():
        rows=act("tree")
        wx,wy,ww,wh=rows[0]["screen_rect"]
        def rect(key):
            x,y,w,h=next(r['screen_rect'] for r in rows if r.get('identifier')=='canvas.entrance.'+key)
            return x-wx,y-wy,w,h
        x,y,w,h=rect(source)
        ax,ay,aw,ah=rect(answer)
        return dict(header=(x+52,y+14),pdf=(x+w*.4,y+h*.50),edge=((x+w+ax)/2,(y+h/2+ay+ah/2)/2),
                    blank=(ww-36,140),node=(ax+80,ay+18),answer=(ax+aw*.55,ay+ah*.48),margin=(x+7,y+h*.57))
    renderer = next((args.app/"Contents/Resources").rglob("AnswerRendering/reader.js"))
    report=dict(renderer=hashlib.sha256(renderer.read_bytes()).hexdigest(), sampleDatabase=snapshot_hash, binary=hashlib.sha256(binary.read_bytes()).hexdigest(),gestures=[],trackpad=[],scroll=[])
    try:
        act("wait","图谱")
        time.sleep(1)
        if args.diagnostic:
            act("press", "搜索或执行命令")
            act("replace", "搜索画布命令和卡片", "开启试用诊断")
            act("press", "开启试用诊断")
        for axis in ("x","y"):
            for i,target in enumerate(("blank","edge","node","pdf","answer")):
                x,y=boxes()[target]
                dx,dy=(2 if i%2==0 else -2,0) if axis=="x" else (0,-2 if i%2==0 else 2)
                before=camera()
                injected = subprocess.check_output([args.trackpad,str(app.pid),str(x),str(y),str(dx),str(dy)])
                time.sleep(.5)
                after=camera()
                row=dict(origin=target,axis=axis,dx=dx,dy=dy,pan=[round(after[k]-before[k],1) for k in ("x","y")])
                if injected.strip():
                    row["injection"] = json.loads(injected)
                report["trackpad"].append(row)
                print(row,flush=True)
        for mode,hit in [("drag","edge"),("space-drag","edge"),("drag","header"),("drag","margin"),("drag","pdf"),("space-drag","pdf"),("space-drag","node"),("space-drag","edge")]:
            before=camera()
            old=db.execute("SELECT x,y FROM placement WHERE id=?",(source,)).fetchone()
            x,y=boxes()[hit]
            act("space-drag" if mode=="space-drag" else "drag",x,y,x+26,y+8)
            time.sleep(.55)
            after=camera()
            new=db.execute("SELECT x,y FROM placement WHERE id=?",(source,)).fetchone()
            row=dict(input=mode,target=hit,zoom=before["zoom"],screen=[round(x,1),round(y,1)],pan=[round(after[k]-before[k],1) for k in ('x','y')],
                     sourceMove=[round(b-a,1) for a,b in zip(old,new)])
            report['gestures'].append(row)
            print(row,flush=True)
        for row in report["gestures"]:
            expected_pan = [0, 0] if row["input"] == "drag" else [26, 8]
            expected_move = [0, 0]
            if row["target"] == "header":
                expected_move = [round(delta / row["zoom"], 1) for delta in (26, 8)]
            if row["pan"] != expected_pan or any(abs(a - b) > .2 for a, b in zip(row["sourceMove"], expected_move)):
                raise RuntimeError("拖动改变了错误的对象或位移不符 " + str(row))
        if args.diagnostic: act("press","停止试用诊断")
        if args.diagnostic:
            logs = list((work/"prefs").rglob("*.jsonl"))
            if len(logs) != 1:
                raise RuntimeError("诊断开关应创建一份日志")
            time.sleep(.2)
            closed = logs[0].read_bytes()
            report["trace"] = [json.loads(line) for line in closed.splitlines()]
        targets = ['pdf', 'blank'] * 3
        if args.diagnostic:
            targets = ['node', 'edge'] + targets
        for target in targets:
            x,y=boxes()[target]
            process=subprocess.Popen([args.probe,str(app.pid),str(x),str(y)],stdout=subprocess.PIPE)
            last=db.execute("pragma data_version").fetchone()[0]
            changes=0
            while process.poll() is None:
                current=db.execute("pragma data_version").fetchone()[0]
                changes+=current!=last
                last=current
                time.sleep(.008)
            if process.returncode: raise RuntimeError("出帧采样失败")
            ts=json.loads(process.stdout.read())
            gaps=sorted((b-a)*1000 for a,b in zip(ts,ts[1:]))
            row=dict(target=target,frames=len(ts),p95=round(gaps[int(.95*(len(gaps)-1))],1),max=round(max(gaps),1),
                     above50=sum(n>50 for n in gaps),dbChangeSamples=changes)
            report['scroll'].append(row)
            print(row,flush=True)
        if args.diagnostic:
            if logs[0].read_bytes() != closed:
                raise RuntimeError("关闭诊断后仍有写入")
            report["noWritesAfterStop"] = True
            trace = report["trace"]
            actual = [g for g in trace if g.get("input") == "wheel"]
            if not any(g["event"] == "frames-ready" for g in trace) or trace[-1]["event"] != "stop":
                raise RuntimeError("窗口出帧采样或关闭标记缺失")
            if len(actual) != len(report["trackpad"]):
                raise RuntimeError("触控板事件分组不完整")
            areas = dict(blank="blank", edge="edge", node="node-header", pdf="pdf-body", answer="node-body")
            for row, g in zip(report["trackpad"], actual):
                if areas[row["origin"]] != g["origin"] or "momentum-ended" not in g["phases"] or not g["precise_scroll"]:
                    raise RuntimeError("双指事件与起点不匹配 "+str(row))
                reading = row["origin"] == "answer" and row["axis"] == "y"
                # AppKit can reserve the first non-zero began packet over WebKit. Compare the
                # camera to delivered input as well as keeping the full injected distance in the report.
                injected = [row["dx"]*17, row["dy"]*17]
                delivered = [g["dx"], g["dy"]]
                if any(abs(a-b) > (2 if row["origin"] == "answer" else 0) for a,b in zip(injected, delivered)):
                    raise RuntimeError("窗口缺失滚动增量 "+str(row))
                expected = [0, 0] if reading else delivered
                if row["pan"] != expected or ("reader-scroll" if reading else "pan") not in g["actions"]:
                    raise RuntimeError("滚动去向或惯性终点不符 "+str(row))
    finally:
        app.terminate()
        app.wait(12)
        db.close()
        args.output.write_text(json.dumps(report,indent=2,ensure_ascii=False)+"\n")

if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ("app","sample","ui","probe","trackpad","output"): parser.add_argument(name,type=Path)
    parser.add_argument("--diagnostic",action="store_true")
    args=parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="atlas-pan-") as scratch: review(args,Path(scratch))
