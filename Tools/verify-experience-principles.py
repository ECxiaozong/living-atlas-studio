"""Record one signed release and a copy of the frozen State Recovery Notes atlas."""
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

from review_canvas import BRANCHES, recording, stream

ROOT = Path(__file__).resolve().parents[1]
SOURCE = "进程结束后，ViewModel 中的对象也随之释放。"
QUESTION = "哪些输入应该从进程状态中恢复？"
DRAFT = "待核对：筛选条件要怎样恢复？"
SAMPLE = "068d880a0d5f72575097ecfccf09d2e41dadf346aaceb48eeede5551b105498c"


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def digest_of_version(db, version):
    return db.execute("SELECT original_asset_sha256 FROM document_version WHERE id=?",(version,)).fetchone()[0]


def manifest(source):
    files = {str(p.relative_to(source)):sha(p) for p in sorted(source.rglob("*")) if p.is_file() and p.name != ".DS_Store"}
    raw = json.dumps(files, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(raw).hexdigest(), files


def write(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2) + "\n")


def wait(check, why, timeout=12):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = check()
        if result:
            return result
        time.sleep(.1)
    raise RuntimeError(why)


def walk(source, binary, out, work, rehearse=False, third_page=False, check_answer_hint=False, undo_focus=False):
    quote = "编辑框中的文本可能尚未提交。" if third_page else SOURCE
    digest, files = manifest(source)
    if digest != SAMPLE:
        raise ValueError("样例与固定基线的清单不同。请使用联合复评包中未打开的状态恢复笔记 Atlas。")
    project = out/"走查后 Atlas"
    shutil.copytree(source, project)
    home = work/"偏好"
    home.mkdir()
    code, ui, movie = work/"ui.swift", work/"ui", work/"movie"
    shutil.copyfile(ROOT/"Tools/living-ui", code)
    subprocess.run(["xcrun","swiftc",code,"-o",ui],check=True)
    subprocess.run(["xcrun","swiftc","-parse-as-library",ROOT/"Tools/record-review-window.swift","-o",movie],check=True)
    report = dict(source_hash=digest, source_files=files, binary_sha256=sha(binary), transport="隔离 Atlas，受控 HTTP SSE",
                  capture="发布版窗口，系统辅助功能和真实鼠标事件驱动", steps=[], checks={})
    db = sqlite3.connect(project/"workspace.sqlite")
    def checkpoint(name, value):
        report["steps"].append(name)
        report["checks"][name] = value
        write(out/"核对.json",report)
        print(name,flush=True)
    with stream() as (profile,(release,requests,transcript)):
        transcript.append("进程结束后，先从已保存的查询条件恢复界面。")
        def launch():
            return subprocess.Popen([binary,"-recentAtlas",project,"-modelProfile","<"+profile.hex()+">"],
                env=dict(os.environ,CFFIXED_USER_HOME=str(home),LIVING_ATLAS_IPC_DIR=str(work/"ipc")),
                stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        app = launch()
        def close():
            subprocess.run(["swift","-e",f"import AppKit; _ = NSRunningApplication(processIdentifier:{app.pid})?.terminate()"],check=True)
            app.wait(15)
        def act(*args, transition=None):
            command = [ui,"--pid",str(app.pid),*map(str,args)]
            result = subprocess.run(command,capture_output=True,text=True,timeout=30)
            # AppKit can invalidate the AX element while opening its modal picker.
            if result.returncode and transition and any(code in result.stderr for code in ("-25200", "-25202", "-25204")):
                return act("wait", transition)
            if result.returncode:
                raise RuntimeError(f"{args} · {result.stderr.strip()}")
            if transition:
                return act("wait",transition)
            return json.loads(result.stdout)
        def shortcut(redo=False, settle=True):
            modifiers = "{command down, shift down}" if redo else "command down"
            script = f"""tell application "System Events"
                set targetProcess to first application process whose unix id is {app.pid}
                set frontmost of targetProcess to true
                delay {0.25 if settle else 0}
                if not frontmost of targetProcess then error "目标窗口未获得焦点"
                tell targetProcess to key code 6 using {modifiers}
                delay 0.25
            end tell"""
            subprocess.run(["/usr/bin/osascript", "-e", script], check=True)
        def labels():
            return [r["label"] for r in act("tree")]
        def shot(name):
            act("shot",out/(name+".png"))
        def geometry():
            return {r[0]:r[1:] for r in db.execute("SELECT id,x,y,width,height FROM placement WHERE view_id='atlas' ORDER BY rowid")}
        def camera():
            return json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.camera'").fetchone()[0])
        def drafts():
            return {r[0]:json.loads(r[1]) for r in db.execute("SELECT key,value_json FROM workspace_settings WHERE key LIKE 'canvas.question.%'")}
        def run_for(title):
            return db.execute("""SELECT g.id,g.turn_id,g.status FROM generation_run g JOIN inquiry_turn t ON t.id=g.turn_id
              JOIN content_version q ON q.id=t.question_version_id WHERE q.plain_text=? ORDER BY g.rowid DESC LIMIT 1""",(title,)).fetchone()
        def group(placement): return ("--within","canvas.entrance."+placement)
        def locate(fragment):
            act("press","搜索或执行命令")
            act("replace","搜索画布命令和卡片",fragment)
            rows = [r["label"] for r in act("tree") if r["role"]=="AXButton" and r["label"].startswith(fragment+" · ")]
            if not rows: raise RuntimeError("目录缺少 "+fragment)
            act("press",rows[0])
            time.sleep(.3)
        def relative(placement):
            def rendered_rows():
                tree = act("tree")
                return tree if any(r.get("identifier") == "canvas.entrance."+placement for r in tree) else None
            rows = wait(rendered_rows, "画布未显示入口 "+placement)
            x,y,w,h = next(r["screen_rect"] for r in rows if r.get("identifier") == "canvas.entrance."+placement)
            wx,wy,*_ = rows[0]["screen_rect"]
            return x-wx,y-wy,w,h
        def visible_entrances():
            rows = act("tree")
            wx,wy,ww,wh=rows[0]["screen_rect"]
            return {r["identifier"][len("canvas.entrance."):]:[r["screen_rect"][0]-wx,r["screen_rect"][1]-wy]
                    for r in rows if r.get("identifier","").startswith("canvas.entrance.")}
        def same_entrances(before):
            now = visible_entrances()
            common = before.keys() & now.keys()
            return bool(common) and all(abs(before[k][axis]-now[k][axis])<1 for k in common for axis in (0,1))
        def blank_point():
            rows=act("tree");wx,wy,w,h=rows[0]["screen_rect"]
            boxes=[r["screen_rect"] for r in rows if r.get("identifier","").startswith("canvas.entrance.")]
            for y in range(int(h)-105,175,-55):
                for x in range(int(w)-115,130,-65):
                    if all(not (bx-5<=wx+x<=bx+bw+5 and by-5<=wy+y<=by+bh+5) for bx,by,bw,bh in boxes):return x,y
            raise RuntimeError("当前窗口没有可用于平移的空白区域")
        def drag(placement, settle=True):
            x,y,_,_ = relative(placement)
            act("drag",x+46,y+15,x+82,y+37)
            if settle: time.sleep(.35)
        def menu(redo=False):
            edit_menu(redo)
        def edit_menu(redo):
            name = "重做" if redo else "撤销"
            script = f"""tell application "System Events"
                tell (first application process whose unix id is {app.pid})
                    set frontmost to true
                    if exists menu bar item "Edit" of menu bar 1 then
                        set editItem to menu bar item "Edit" of menu bar 1
                    else
                        set editItem to menu bar item "编辑" of menu bar 1
                    end if
                    click editItem
                    click menu item "{name}" of menu 1 of editItem
                end tell
            end tell"""
            subprocess.run(["/usr/bin/osascript", "-e", script], check=True)
        def layout(placement):
            before = geometry()
            drag(placement)
            moved = geometry()
            assert moved[placement] != before[placement] and all(before[k]==v for k,v in moved.items() if k!=placement)
            shot("01 移动所选页")
            shortcut()
            time.sleep(.4)
            undo = geometry()==before
            if not undo and not rehearse:
                raise RuntimeError("标题拖动后的 ⌘Z 未恢复原位置")
            if not undo:
                menu()
            wait(lambda: geometry()==before,"菜单未恢复原位置")
            if undo:
                shortcut(redo=True)
                wait(lambda: geometry()==moved,"⇧⌘Z 未恢复移动结果")
                menu(); wait(lambda: geometry()==before,"菜单未能撤销键盘重做")
                menu(redo=True); wait(lambda: geometry()==moved,"菜单重做没有恢复移动")
                shortcut(); wait(lambda: geometry()==before,"键盘未能撤销菜单重做")
                edit_menu(True); wait(lambda: geometry()==moved,"编辑菜单重做没有恢复移动")
                edit_menu(False); wait(lambda: geometry()==before,"编辑菜单撤销没有恢复坐标")
            checkpoint("移动与撤销",dict(id=placement,before=before[placement],after=moved[placement],keyboardUndo=undo,menuMatches=geometry()==before))
            shot("02 撤销后原位置")
        try:
            act("wait","图谱")
            if check_answer_hint: assert "选择一句追问" not in labels()
            with recording(movie,app.pid,out/"同一图谱连续走查.mp4",work/"结束"):
                rotating, = db.execute("""SELECT p.id FROM placement p JOIN document d ON d.id=p.document_id
                    WHERE d.title='页框与旋转.pdf' AND json_extract(reader_state_json,'$.pdf_page.index')=1""").fetchone()
                if undo_focus:
                    trials = []
                    for focus in ["画布", "PDF 正文", "问题输入框"]:
                        if focus == "问题输入框":
                            act("press","新建")
                            act("press","提问",transition="输入问题")
                            act("replace","输入问题",DRAFT)
                            wait(lambda:any(v["text"]==DRAFT for v in drafts().values()),"输入未保存")
                        for iteration in range(3):
                            x,y,w,h=relative(rotating)
                            if focus == "PDF 正文": act("click",x+w/2,y+min(65,h/2))
                            if focus == "问题输入框":
                                # Keep the page header and draft visible together after composing.
                                if y < 90:
                                    bx, by = blank_point()
                                    act("wheel", bx, by, 0, round(140 - y))
                                    wait(lambda: relative(rotating)[1] >= 90, "原文标题未进入视口")
                                act("replace","输入问题",DRAFT+str(iteration))
                                wait(lambda:any(v["text"]==DRAFT+str(iteration) for v in drafts().values()),"草稿未更新")
                            saved=drafts()
                            before=geometry()
                            drag(rotating, settle=False)
                            wait(lambda: geometry()[rotating] != before[rotating], "拖动标题后的位置未保存：" + focus)
                            moved=geometry()
                            shortcut(settle=False)
                            wait(lambda:geometry()==before,"拖标题后立即撤销未恢复：" + focus)
                            shortcut(redo=True)
                            wait(lambda:geometry()==moved,"重做未恢复：" + focus)
                            if iteration % 2: edit_menu(False)
                            else: shortcut()
                            wait(lambda:geometry()==before,"再次撤销未恢复：" + focus)
                            assert drafts()==saved, "画布撤销修改了草稿"
                            trials.append(dict(focus=focus,iteration=iteration+1,
                                moved=moved[rotating],original=before[rotating],drafts_unchanged=True))
                            checkpoint("标题拖动焦点矩阵",list(trials))
                    shot("九次跨焦点撤销")
                    return
                layout(rotating)
                x,y,_,_ = relative(rotating)
                start = camera(); stable = geometry()
                act("space-drag",x+55,y+92,x+99,y+117)
                wait(lambda: abs(camera()["x"]-start["x"]) > 30,"在 PDF 正文上按 Space 拖动未平移")
                finish = camera()
                assert stable == geometry()
                checkpoint("正文上临时平移",dict(start=start, end=finish, unchangedPlacements=True))
                before_text = geometry()
                act("press","新建");act("press","提问");act("type",DRAFT)
                key = wait(lambda:next((k for k,v in drafts().items() if v['text']==DRAFT),None),"草稿未保存")
                shortcut(); time.sleep(.5)
                text_undone = drafts().get(key,{}).get('text')!=DRAFT
                assert geometry()==before_text
                shortcut(redo=True);time.sleep(.5)
                if not rehearse:
                    assert text_undone and drafts()[key]["text"]==DRAFT,"原生编辑撤销或重做未起效"
                if drafts()[key]["text"]!=DRAFT:act("replace","输入问题",DRAFT)
                checkpoint("编辑草稿",dict(id=key,undo=text_undone,layoutUnchanged=geometry()==before_text,text=drafts()[key]["text"]))
                if third_page:
                    def import_version(ordinal):
                        digest, = db.execute("""SELECT v.original_asset_sha256 FROM document_version v
                            JOIN document d ON d.id=v.document_id WHERE d.title='状态恢复笔记.pdf' AND v.ordinal=?""",(ordinal,)).fetchone()
                        material = work/"恢复实验复核.pdf"
                        shutil.copyfile(project/"assets"/digest[:2]/digest,material)
                        act("press","资料库")
                        act("wait","阅读选项与资料管理")
                        if ordinal == 2 and material.name not in labels():
                            act("press","阅读选项与资料管理")
                            act("press",material.name,transition="将 PDF 放到画布")
                            wait(lambda: material.name in labels(),"整书阅读器未切到待更新原件")
                        time.sleep(.5)
                        act("press","阅读选项与资料管理")
                        command="导入 PDF…" if ordinal == 1 else "导入新版本…"
                        act("wait",command)
                        act("press",command)
                        act("choose-file",material)
                        wait(lambda: db.execute("""SELECT 1 FROM document_version v JOIN document d ON d.id=v.document_id
                            WHERE d.title=? AND v.ordinal=?""",(material.name,ordinal)).fetchone(),"资料版本未保存")
                    import_version(1)
                    act("press", "将 PDF 放到画布", transition="拆出此页到画布")
                    shot("03a 整本 PDF 直接落位")
                    act("press", "拆出此页到画布")
                    for index in range(2):
                        page_id = wait(lambda: db.execute("""SELECT id FROM placement
                            WHERE json_extract(reader_state_json,'$.pdf_page.index')=? AND document_id=(
                            SELECT id FROM document WHERE title='恢复实验复核.pdf' ORDER BY rowid DESC LIMIT 1)
                            ORDER BY rowid DESC LIMIT 1""", (index,)).fetchone(), "没有生成当前页")[0]
                        act(*group(page_id), "press", "页面操作")
                        act("press", "把下一页也放到画布")
                    act("wait", "恢复实验复核.pdf · 第 3 页")
                    old_page,meta=db.execute("""SELECT p.id,json_extract(p.reader_state_json,'$.pdf_page') FROM placement p JOIN document d
                        ON p.document_id=d.id WHERE d.title='恢复实验复核.pdf' AND json_extract(p.reader_state_json,'$.pdf_page.index')=2""").fetchone()
                    meta=json.loads(meta)
                    assert meta["sourceSHA256"]==digest_of_version(db,meta["version"]) and meta["cropBox"] and meta["rotation"]==0
                    act(*group(old_page),"wait","页面版本 1")
                    checkpoint("第三页持久入口",dict(placement=old_page,page=meta))
                    shot("03b 第3页独立入口")
                else:
                    locate("为什么进程结束后不能只依赖 ViewModel？")
                    locate("状态恢复笔记.pdf")
                    old_page, = db.execute("""SELECT p.id FROM placement p JOIN document_version v ON v.id=json_extract(p.reader_state_json,'$.pdf_page.version')
                        JOIN document d ON d.id=v.document_id WHERE d.title='状态恢复笔记.pdf' AND v.ordinal=1""").fetchone()
                page_rows = act(*group(old_page),"tree")
                line = next(r for r in page_rows if r["role"]=="AXStaticText" and r["label"]==quote)
                wx,wy,*_ = act("tree")[0]["screen_rect"]
                x,y,w,h = line["screen_rect"]
                act("drag",x-wx+.1,y-wy+h*.6,x-wx+w+.3,y-wy+h*.6)
                ask = next((name for name in ["追问这句","用选句追问"] if name in labels()),None)
                if not ask: raise RuntimeError("选句就地追问入口未出现")
                shot("03 原生 PDF 选句")
                act(*group(old_page),"press",ask,transition="输入问题")
                act("type",QUESTION)
                draft = next(v for v in drafts().values() if v['text']==QUESTION)
                assert draft['quote']==quote and draft['sourcePlacementID']==old_page
                shot("04 选句与当前追问"); composed_camera=camera(); composed_positions=visible_entrances()
                act("press","连接模型…" if "连接模型…" in labels() else "提交问题")
                if "保存配置并返回" in labels():act("press","保存配置并返回");act("press","提交问题")
                root = wait(lambda:run_for(QUESTION),"根追问未建")
                act("wait","停止")
                assert camera()==composed_camera and same_entrances(composed_positions),"提交或开始输出后再次移动了镜头"
                checkpoint("原地追问",dict(source=old_page,quote=draft['quote'],run=root[0],stableCamera=composed_camera))
                root_card = group("map.turn."+root[1])
                forks=[]
                for i,(excerpt,title) in enumerate(BRANCHES,1):
                    if check_answer_hint and i == 1:
                        act(*root_card,"wait","选择一句追问")
                        rows=act("tree")
                        window=rows[0]["screen_rect"]
                        button=next(row["screen_rect"] for row in rows if row["label"]=="选择一句追问")
                        assert all(window[k] <= button[k] and button[k]+button[k+2] <= window[k]+window[k+2]
                                   for k in (0,1)), (window,button)
                        shot("04a 第一段回答旁的追问提示")
                        act(*root_card,"press","选择一句追问",transition="回答原句")
                        checkpoint("首次回答就地提示",dict(button=button,window=window,run=root[0]))
                    else:
                        locate(QUESTION)
                        if check_answer_hint: assert "选择一句追问" not in labels()
                        act(*root_card,"press","选句追问",transition="回答原句")
                    act("select","回答原句",excerpt)
                    act("press","用所选片段追问",transition="输入问题")
                    act("type",title)
                    previous=geometry()
                    before_camera=camera(); before_positions=visible_entrances()
                    act("press","提交问题")
                    child=wait(lambda:(r:=run_for(title)) and r[2]=="completed" and r,"分支未完成")
                    assert run_for(QUESTION)[2]=="streaming"
                    assert same_entrances(before_positions) and camera()==before_camera and all(geometry().get(k)==rect for k,rect in previous.items())
                    frozen=db.execute("""SELECT s.quote_snapshot,json_extract(a.geometry_json,'$.parentRunID')
                        FROM inquiry_reference i JOIN reference_snapshot s ON s.id=i.reference_id
                        JOIN source_anchor a ON a.reference_id=s.id WHERE i.turn_id=? AND i.role='actual_trigger'""",(child[1],)).fetchone()
                    assert frozen==(excerpt,root[0])
                    forks.append(dict(branch=i,question=title,run=child[0],source=excerpt))
                    shot(f"0{i+4} 第{i}条分支")
                checkpoint("同一来源两条分支",forks)
                # Navigation may persist its return bookmark while the visible camera is elsewhere.
                # Measure the same rendered card, not just that persisted bookmark.
                last_entrance="map.turn."+run_for(BRANCHES[-1][1])[1]
                past=relative(last_entrance)[:2]; px,py=blank_point()
                act("wheel",px,py,-105,65);time.sleep(.6); manual=relative(last_entrance)[:2]
                assert abs(manual[0]-past[0])>10 or abs(manual[1]-past[1])>10
                release.set();wait(lambda:run_for(QUESTION)[2]=="completed","父回答未结束");time.sleep(.3)
                assert relative(last_entrance)[:2]==manual
                checkpoint("后台完成保留手动镜头",dict(windowPlacement=last_entrance,before=past,manual=manual,after=relative(last_entrance)[:2]))
                if third_page:
                    locate(BRANCHES[-1][1])
                    moved_card = last_entrance
                    before_move=geometry()
                    header=next(r for r in act(*group(moved_card),"tree") if r["role"]=="AXStaticText" and r["label"]==BRANCHES[-1][1])
                    hx,hy,hw,hh=header["screen_rect"]; wx,wy,*_=act("tree")[0]["screen_rect"]
                    x,y=hx-wx+min(12,hw/2),hy-wy+hh/2
                    act("drag",x,y,x+36,y+22);time.sleep(.4)
                    assert before_move[moved_card]!=geometry()[moved_card]
                    shortcut();wait(lambda: geometry()==before_move,"第二分支移动后撤销未恢复")
                    import_version(2)
                    act("press","图谱")
                locate(QUESTION); back=camera(); return_position=relative("map.turn."+root[1])[:2]
                act(*root_card,"press",quote,transition="返回提问处")
                act("wait","提问时版本")
                assert quote in act("selected")
                shot("07 回到版本1原句")
                assert any(r['label']==quote for r in act(*group(old_page),"tree"))
                act("press","返回提问处"); time.sleep(.35);shot("08 返回原问题")
                assert camera()==back and drafts()[key]['text']==DRAFT and relative("map.turn."+root[1])[:2]==return_position
                ref=db.execute("""SELECT d.revision,v.ordinal,a.page_index,s.quote_snapshot FROM inquiry_reference i
                  JOIN reference_snapshot s ON s.id=i.reference_id JOIN source_anchor a ON a.reference_id=s.id
                  JOIN document_version v ON v.id=s.document_version_id JOIN document d ON d.id=v.document_id
                  WHERE i.turn_id=? AND i.role='actual_trigger'""",(root[1],)).fetchone()
                assert ref==(2,1,2 if third_page else 1,quote)

                assert len(requests)==3 and quote in str(requests[0]) and BRANCHES[0][1] not in str(requests[2])
                checkpoint("历史来源与返回",dict(current=ref[0],frozen=ref[1],physicalPage=ref[2]+1,quote=ref[3],restoredDraft=DRAFT,camera=back))
            final_geo=geometry()
            stored_page = lambda: db.execute("SELECT document_id,x,y,width,height,display_mode,reader_state_json FROM placement WHERE id=?",(old_page,)).fetchone()
            final_page=stored_page()
            close();app=launch();act("wait","图谱")
            assert drafts()[key]['text']==DRAFT and geometry()==final_geo and all(run_for(f["question"])[2]=="completed" for f in forks)
            assert db.execute("pragma integrity_check").fetchone()==("ok",) and not db.execute("pragma foreign_key_check").fetchone()
            if third_page:
                assert stored_page()==final_page and old_page in final_geo
                with recording(movie,app.pid,out/"重开后复核.mp4",work/"结束重开复核"):
                    locate(QUESTION)
                    act(*root_card,"press",quote,transition="提问时版本")
                    assert quote in act("selected")
                    shot("09 重开后回到同一原句")
                    act("press","返回提问处")
                checkpoint("重开保留页对象与引用",dict(placement=old_page,rect=final_geo[old_page],quote=quote))
            if check_answer_hint:
                assert "选择一句追问" not in labels()
                checkpoint("追问及重开未重复提示",True)
            checkpoint("关闭重开",dict(placements=len(final_geo),drafts=len(drafts()),httpRequests=len(requests),integrity="ok"))
        finally:
            release.set()
            if app.poll() is None:
                try: close()
                except subprocess.TimeoutExpired:
                    # Cleanup only the spawned disposable copy if a failing step left a modal open.
                    app.terminate()
                    app.wait(10)
            db.close()


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path)
    parser.add_argument("out",type=Path)
    parser.add_argument("--undo-focus",action="store_true",help="只测三个焦点来源下标题拖动的撤销/重做。")
    parser.add_argument("--check-answer-hint",action="store_true",help="从首次回答就地提示选句，并核对后续分支与重开。")
    parser.add_argument("--third-page",action="store_true",help="从整本阅读器选择第3页，生成两条分支，更新原件并回到提问时版本。")
    parser.add_argument("--binary",type=Path,default=ROOT/"dist/Living Atlas.app/Contents/MacOS/LivingAtlas")
    parser.add_argument("--rehearse",action="store_true",help="Probe an older build; log shortcut failures and continue via the menu.")
    args=parser.parse_args()
    out=args.out.resolve();source=args.source.resolve()
    if source==out or source in out.parents:parser.error("必须在样例以外写入走查结果")
    out.mkdir(parents=True,exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="atlas-principles-window-") as scratch:
        walk(source,args.binary.resolve(),out,Path(scratch),args.rehearse,args.third_page,args.check_answer_hint,args.undo_focus)
