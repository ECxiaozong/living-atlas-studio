"""Walk the signed app from a distant viewport in a disposable copy of the mixed Atlas."""
import argparse
import hashlib
import json
import math
import os
import plistlib
from pathlib import Path
import shutil
import signal
import sqlite3
import subprocess
import tempfile
import time
import uuid

root = Path(__file__).resolve().parents[1]
sample = root / "验证/R3同画布写作/样本 Atlas"
binary = root / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas"


def check(condition, message):
    if not condition:
        raise RuntimeError(message)


def setup_tasks(db):
    # Use three existing runs and real answer versions from this fixture. Only the two entrance
    # positions, their presentation and the pin are staged in the disposable copy.
    question = "请用中文写三句话介绍应用如何恢复搜索词。"
    runs = db.execute("""SELECT g.id, g.turn_id, v.ordinal, v.plain_text
        FROM generation_run g JOIN inquiry_turn t ON t.id=g.turn_id
        JOIN content_version q ON q.id=t.question_version_id
        LEFT JOIN content_version v ON v.id=g.answer_version_id
        WHERE q.plain_text=? ORDER BY g.rowid""", (question,)).fetchall()
    check([r[2] for r in runs] == [None, 1, 2], "三次生成与样本不一致")
    entry, = db.execute("SELECT id FROM placement WHERE view_id='atlas' AND turn_id=?",
                        (runs[1][1],)).fetchone()
    db.execute("UPDATE placement SET x=6400,y=6400, display_mode='overview' WHERE id=?", (entry,))
    following = entry + ".following"
    db.execute("""INSERT INTO placement(id,view_id,target_kind,turn_id,x,y,width,height,display_mode)
        SELECT ?,'atlas','turn',turn_id,12800,6400,width,height,'overview' FROM placement WHERE id=?""",
        (following, entry))
    pins = {entry: runs[1][0]}
    db.execute("""INSERT OR REPLACE INTO workspace_settings(key,value_json,revision,updated_at)
        VALUES ('view.map.shown-runs',?,1,datetime('now'))""", (json.dumps(pins),))
    return question, runs, pins, following


def walk_tasks(act, db, fixture, out):
    question, runs, pins, following = fixture
    details = ["第 1 次生成 · 已停止 · 尚无输出", "第 2 次生成 · 版本 1 · 已停止 · 保留未完成回答",
               "第 3 次生成 · 版本 2 · 已完成"]
    for index in [1, 2, 0]:
        # Use both navigation entry points, including mounting the canvas from history.
        act("press", "记录")
        act("press", question + " · " + details[index])
        if index:
            act("wait", "返回")
            act("wait", "版本 " + str(index))
            act("press", "选句追问", expected_after="回答原句")
            act("select", "回答原句", runs[index][3])
            check(runs[index][3] in act("selected"), "系统选区与本次回答正文不同")
            act("press", "关闭")
            act("shot", out / ("定位版本" + str(index) + ".png"))
            act("press", "返回")
        else:
            act("wait", question)
            act("wait", "已停止 · 尚无输出")
            act("shot", out / "无输出任务临时查看.png")
            act("press", "返回画布")
        act("wait", "图谱")
        labels = {r["label"] for r in act("tree")}
        check("返回" not in labels and "选句追问" not in labels, "未返回之前的空白视口")
    actual = db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.shown-runs'").fetchone()
    check(json.loads(actual[0]) == pins, "任务定位改变了入口的版本固定")
    return {"question": question, "pinned_entrance": next(iter(pins)), "following_entrance": following,
            "runs": [r[0] for r in runs], "matched_answer_versions": [1, 2],
            "matched_full_answer_characters": [len(r[3]) for r in runs[1:]],
            "no_output_opened_temporarily": True}


def walk_organization(act, db, fixture, out, window, pdf_entry):
    def checks():
        return {r["label"]: r["checked"] for r in act("tree") if r["role"] == "AXCheckBox"}

    def positions():
        return {r["id"]: (r["x"], r["y"], r["parent_region_id"]) for r in
                db.execute("SELECT id,x,y,parent_region_id FROM placement WHERE view_id='atlas'")}

    def label(entry):
        row = db.execute("""SELECT coalesce(d.title,n.title,q.title,'') FROM placement p
            LEFT JOIN document d ON p.document_id=d.id LEFT JOIN content_node n ON p.content_id=n.id
            LEFT JOIN inquiry_turn t ON p.turn_id=t.id LEFT JOIN content_node q ON t.question_node_id=q.id
            WHERE p.id=?""", (entry,)).fetchone()
        return (row[0] or "无标题") + " · " + entry[-6:]

    old, current = fixture["historyPlacement"], fixture["followPlacement"]
    buttons = sorted(r["screen_rect"] for r in act("tree") if r["role"] == "AXButton" and r["label"] == "打开阅读")
    check(len(buttons) == 2, "样本应有两份相邻材料")
    first, last = buttons
    act("drag", str(first[0]-window[0]-250), str(first[1]-window[1]-34),
        str(last[0]-window[0]+5), str(last[1]-window[1]+32))
    act("press", "更多卡片操作")
    act("press", "整理画布选区…", expected_after="可读取的材料 · 已选 2 张卡片")
    state = checks()
    check(state.get(label(old)) and state.get(label(pdf_entry)) and label(current) not in state,
          "框选混入了同一材料的另一个入口")
    check({k for k, checked in state.items() if checked} == {label(old), label(pdf_entry), "只看已选卡片", "移动卡片"},
          "框选扩大了权限或预先勾选了地域")
    act("shot", out / "两处入口的整理范围.png")
    act("press", label(pdf_entry))
    act("wait", "可读取的材料 · 已选 1 张卡片")
    act("press", "手动拟案")
    act("replace", "为什么需要这项修改", "移动旧版笔记入口，留出阅读空间。")
    act("press", "加入提案")
    act("press", "查看整理对照", expected_after="应用选中修改")
    row = db.execute("SELECT id,read_scope_json FROM change_batch WHERE status='reviewable' ORDER BY rowid DESC LIMIT 1").fetchone()
    scope = json.loads(row["read_scope_json"])
    objects = scope["objects"]
    version, body = db.execute("SELECT id,plain_text FROM document_version WHERE id=?", (fixture["historicalVersion"],)).fetchone()
    check([(o["id"], o["version"], o["body"]) for o in objects] == [(old, version, body)]
          and scope["allowed"] == ["move"] and not scope["regions"], "提案未冻结修正后的范围、旧版原文或权限")
    before = positions()
    act("press", "应用选中修改", expected_after="撤回整批")
    moved = positions()
    check(before.keys() == moved.keys() and {k for k in before if before[k] != moved[k]} == {old}, "应用移动了其他入口")
    act("press", "撤回整批", expected_after="已撤回")
    check(positions() == before, "撤回后位置不匹配")
    act("press", "关闭")
    act("wait", "图谱")
    # The canvas selection survives narrowing the draft's own scope.
    act("press", "测试 Atlas")
    act("press", "整理所选材料…", expected_after="可读取的材料 · 已选 2 张卡片")
    check(checks().get(label(pdf_entry)), "项目菜单未读取当前画布选区")
    act("press", "关闭")
    act("wait", "图谱")

    name = "历史版本核对"
    act("press", "折叠分组 " + name)
    rect = next(r["screen_rect"] for r in act("tree") if r["label"] == "展开分组 " + name)
    act("click", str(rect[0]-window[0]+48), str(rect[1]-window[1]+14))
    act("press", "更多卡片操作")
    act("press", "整理画布选区…", expected_after="整理图谱")
    state = checks()
    members = {r[0] for r in db.execute("SELECT id FROM placement WHERE view_id='atlas' AND parent_region_id IN (?,?)",
                                        (fixture["historyRegion"], fixture["region"]))}
    check({k for k, v in state.items() if v} == {label(e) for e in members} | {name, "只看已选卡片", "移动卡片"},
          "折叠地域的后代入口或目标地域选择不正确")
    act("shot", out / "折叠地域的整理范围.png")
    act("press", "手动拟案")
    act("replace", "为什么需要这项修改", "在所选地域留出阅读空间。")
    act("press", "加入提案")
    act("press", "查看整理对照", expected_after="应用选中修改")
    region_plan = db.execute("SELECT id,read_scope_json FROM change_batch WHERE status='reviewable' ORDER BY rowid DESC LIMIT 1").fetchone()
    region_scope = json.loads(region_plan["read_scope_json"])
    check({o["id"] for o in region_scope["objects"]} == members
          and [r["id"] for r in region_scope["regions"]] == [fixture["historyRegion"]]
          and region_scope["allowed"] == ["move"], "地域提案扩大了读取、目标地域或修改范围")
    check({o["version"] for o in region_scope["objects"] if o["target"] == fixture["markdown"]} ==
          {fixture["historicalVersion"], fixture["currentVersion"]}, "同一文档的两个入口失去了各自的版本")
    act("press", "放弃提案", expected_after="已放弃")
    act("press", "关闭")
    return {"result": "passed", "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
            "marquee": [pdf_entry, old], "excluded_other_entrance": current, "reviewed_placements": [old],
            "version": version, "source_sha256": hashlib.sha256(body.encode()).hexdigest(), "plan": row["id"],
            "restored_positions": len(before), "selected_region": fixture["historyRegion"],
            "region_members": sorted(members), "abandoned_region_plan": region_plan["id"], "model_calls": 0}


def setup_readers(db, camera):
    def documents(kind, limit):
        return [r[0] for r in db.execute("""SELECT min(p.id) FROM placement p JOIN document d ON d.id=p.document_id
            WHERE p.view_id='atlas' AND p.parent_region_id IS NULL AND d.kind=? AND d.current_version_id IS NOT NULL
            GROUP BY d.id ORDER BY d.id LIMIT ?""", (kind, limit))]
    turn = db.execute("""SELECT id FROM placement WHERE view_id='atlas' AND parent_region_id IS NULL
        AND target_kind='turn' ORDER BY id LIMIT 1""").fetchone()
    check(turn is not None, "压力样本缺少问答入口")
    ids = documents("pdf", 1) + [turn[0]] + documents("markdown", 10)
    check(len(ids) == 12, "压力样本需要一份 PDF、一条问答和十份 Markdown")
    for n, entry in enumerate(ids):
        db.execute("""UPDATE placement SET x=?,y=?,display_mode='reading' WHERE id=?""",
                   (-10000 + n % 4 * 425, -10000 + n // 4 * 360, entry))
    camera.update(x=6094, y=6036, zoom=0.6)
    db.execute("DELETE FROM workspace_settings WHERE key='view.map.resumed-readers'")


def verify(out, tasks=False, directory=False, overview=False, distant=False, scale_sample=None, recovery=False,
           readers=False, link_materials=False, organization=False, range_replay=None, pdf_review=False, follow_pdf=False, overlap=False, keyboard=False, clipboard=False, journey=None):
    project = out / "测试 Atlas"
    shutil.copytree(scale_sample or sample, project)
    home = out / "用户环境"
    home.mkdir()
    service_profile = journey[0] if journey else (range_replay[0] if range_replay else None)
    if service_profile:
        prefs = home / "Library/Preferences"
        prefs.mkdir(parents=True)
        (prefs / "local.livingatlas.mac.plist").write_bytes(plistlib.dumps({"modelProfile": service_profile}))
    path = project / "workspace.sqlite"
    camera = {"x": 8100, "y": -6400, "zoom": 1.0, "overview": False}
    with sqlite3.connect(path) as setup:
        if journey:
            fixture = json.loads((sample.parent / "样本定位.json").read_text())
            pdf_entry = "map.document." + fixture["pdf"]
            camera.update(x=-900, y=-840, zoom=0.8)
            for i, turn in enumerate((fixture["independentQuestion1"], fixture["independentQuestion2"])):
                setup.execute("UPDATE placement SET x=?,y=870 WHERE turn_id=? AND view_id='atlas'", (2300+i*430,turn))
            for entry, x, y in [(fixture["historyPlacement"], 1200, 1440), (pdf_entry, 1500, 1270),
                                (fixture["followPlacement"], 1190, 1120)]:
                setup.execute("UPDATE placement SET x=?,y=?,width=470,height=440,display_mode='overview' WHERE id=?", (x,y,entry))
        elif range_replay:
            fixture = json.loads((sample.parent / "样本定位.json").read_text())
            setup.execute("UPDATE region SET parent_region_id=? WHERE id=?", (fixture["historyRegion"], fixture["region"]))
            setup.execute("UPDATE region SET collapsed=1 WHERE id=?", (fixture["historyRegion"],))
        elif keyboard:
            fixture = json.loads((sample.parent / "样本定位.json").read_text())
            camera["zoom"] = 0.8
            child, = setup.execute("SELECT id FROM region WHERE id NOT IN (?,?) AND view_id='atlas' ORDER BY id LIMIT 1",
                                   (fixture["region"], fixture["historyRegion"])).fetchone()
            setup.execute("UPDATE region SET parent_region_id=? WHERE id=?", (fixture["historyRegion"], child))
            setup.execute("UPDATE region SET x=?,y=?,collapsed=1 WHERE id=?",
                          ((50-camera["x"])/camera["zoom"], (495-camera["y"])/camera["zoom"], fixture["historyRegion"]))
            fixture["keyboardChildRegion"] = child
            pdf_entry = "map.document." + fixture["pdf"]
            for entry, x in [(pdf_entry, 65), (fixture["followPlacement"], 490)]:
                setup.execute("""UPDATE placement SET x=?, y=?, width=460, height=420, display_mode='reading'
                    WHERE id=?""", ((x-camera["x"])/camera["zoom"], (80-camera["y"])/camera["zoom"], entry))
        elif overlap:
            fixture = json.loads((sample.parent / "样本定位.json").read_text())
            pdf_entry = "map.document." + fixture["pdf"]
            for entry, x in [(pdf_entry, 60), (fixture["historyPlacement"], 260)]:
                setup.execute("""UPDATE placement SET x=?, y=?, width=420, height=375, display_mode='reading'
                    WHERE id=?""", (x-camera["x"], 60-camera["y"], entry))
        elif link_materials or organization or clipboard:
            fixture = json.loads((sample.parent / "样本定位.json").read_text())
            pdf_entry, = setup.execute("SELECT id FROM placement WHERE view_id='atlas' AND document_id=? ORDER BY rowid LIMIT 1",
                                       (fixture["pdf"],)).fetchone()
            for ident, x in [(pdf_entry, -8000), (fixture["historyPlacement"], -7490)]:
                setup.execute("UPDATE placement SET parent_region_id=NULL,x=?,y=6550,display_mode='overview' WHERE id=?",
                              (x, ident))
            if clipboard:
                setup.execute("UPDATE placement SET parent_region_id=NULL,x=-8000,y=6800,display_mode='overview' WHERE id=?",
                              (fixture["followPlacement"],))
            if organization:
                # Keep the two visible entrances in their actual regions for the nested-region check.
                setup.execute("UPDATE placement SET parent_region_id=? WHERE id=?", (fixture["historyRegion"], fixture["historyPlacement"]))
                setup.execute("UPDATE region SET x=-8000,y=6740,collapsed=0 WHERE id=?", (fixture["historyRegion"],))
                setup.execute("UPDATE region SET parent_region_id=?,collapsed=0 WHERE id=?", (fixture["historyRegion"], fixture["region"]))
        elif readers:
            setup_readers(setup, camera)
        elif scale_sample:
            camera.update(x=32, y=24)
        elif overview or recovery:
            fixture = json.loads((sample.parent / "样本定位.json").read_text())
            if distant:
                # Move the region together with its member inside this disposable fixture.
                setup.execute("UPDATE region SET x=x+45000 WHERE id=?", (fixture["historyRegion"],))
                setup.execute("UPDATE placement SET x=x+45000 WHERE parent_region_id=?", (fixture["historyRegion"],))
            # Frame the entrance without changing its placement or version.
            entrance = fixture["followPlacement" if recovery else "historyPlacement"]
            x, y = setup.execute("SELECT x,y FROM placement WHERE id=?", (entrance,)).fetchone()
            camera.update(x=35-x, y=35-y)
        changed = setup.execute("UPDATE workspace_settings SET value_json=? WHERE key='view.map.camera'",
                                (json.dumps(camera),)).rowcount
        if not changed and scale_sample:
            setup.execute("INSERT INTO workspace_settings VALUES ('view.map.camera',?,1,datetime('now'))", (json.dumps(camera),))
        else:
            check(changed == 1, "样本缺少画布视口")
        if tasks:
            fixture = setup_tasks(setup)
        if directory:
            fixture = json.loads((sample.parent / "样本定位.json").read_text())
            setup.execute("UPDATE region SET collapsed=1 WHERE id=?", (fixture["region"],))
            setup.execute("UPDATE region SET collapsed=1,parent_region_id=? WHERE id=?",
                          (fixture["region"], fixture["historyRegion"]))
    setup.close()
    db = sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)
    db.row_factory = sqlite3.Row
    def placements():
        return {r["id"]: dict(r) for r in db.execute("SELECT * FROM placement WHERE view_id='atlas'")}

    def current_camera():
        row = db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.camera'").fetchone()
        return json.loads(row[0])

    review_env = {"LIVING_ATLAS_REVIEW_PASTEBOARD": "local.livingatlas.review." + str(uuid.uuid4())} if clipboard or journey else {}

    def launch():
        profile_args = ["-modelProfile", "<" + service_profile.hex() + ">"] if service_profile else []
        return subprocess.Popen([binary, "-recentAtlas", project, *profile_args],
                                env={**os.environ, **review_env, "CFFIXED_USER_HOME": str(home), "LIVING_ATLAS_IPC_DIR": str(home / "ipc")},
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    driver = root / "Tools/living-ui"
    if journey:
        # Compile once so switching drivers between actions cannot dismiss an open system menu.
        source = home / "living-ui.swift"
        shutil.copyfile(driver, source)
        driver = home / "living-ui"
        subprocess.run(["/usr/bin/xcrun", "swiftc", source, "-o", driver], check=True)
        source.unlink()

    def act(*args, expected_after=None):
        result = subprocess.run([driver, "--pid", str(app.pid), *args],
                                capture_output=True, text=True, timeout=35)
        if expected_after:
            # Opening a sheet can invalidate its originating button during the AX request.
            return act("wait", expected_after)
        check(result.returncode == 0, result.stderr.strip() or "窗口操作失败")
        return json.loads(result.stdout)

    def close():
        subprocess.run(["/usr/bin/swift", "-e",
            'import AppKit; if let app = NSRunningApplication(processIdentifier: '
            + str(app.pid) + '), app.bundleIdentifier == "local.livingatlas.mac" { _ = app.terminate() }'],
            check=True, timeout=15)
        check(app.wait(timeout=15) == 0, "发布窗口未正常退出")

    before = placements()
    added = []
    app = launch()
    try:
        act("wait", "图谱")
        window = next(row["screen_rect"] for row in act("tree") if row["role"] == "AXWindow")
        if journey:
            from review_canvas import walk
            def reopen():
                nonlocal app
                close()
                app = launch()
                act("wait", "图谱")
            try:
                report = walk(act, db, window, fixture, pdf_entry, current_camera, placements, out, reopen, journey[1])
            except Exception:
                (out / "最后窗口.json").write_text(json.dumps(act("tree"), ensure_ascii=False))
                raise
            close()
            return {**report, "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest()}
        if clipboard:
            def identities(count):
                rows = act("tree")
                suffix = str(count) + " 张卡片共用正文"
                fixed = [r for r in rows if r["label"] == "历史 · v1"]
                current = [r for r in rows if r["label"].startswith("最新 · v2")]
                check(len(fixed) == count-1 and len(current) == 1 and sum(r["label"] == suffix for r in rows) == count, "收起图版未如实显示固定版本、跟随版本及共享入口数")
                return fixed[0]["screen_rect"]
            identities(2)
            x, y, _, height = max((r["screen_rect"] for r in act("tree") if r["role"] == "AXStaticText"
                                    and r["label"] == "我的状态恢复理解"), key=lambda rect: rect[0])
            act("click", str(x-window[0]+5), str(y-window[1]+height/2))
            act("shot", out / "历史与当前入口.png")
            act("edit-command", "copy")
            act("edit-command", "paste")
            deadline = time.monotonic() + 4
            after = placements()
            while after.keys() == before.keys() and time.monotonic() < deadline:
                time.sleep(0.1)
                after = placements()
            new = list(after.keys() - before.keys())
            check(len(new) == 1 and after[new[0]]["document_id"] == fixture["markdown"], "快捷键粘贴应新增同一份旧版材料的入口")
            def pinned():
                row = db.execute("SELECT value_json FROM workspace_settings WHERE key=?", ("view.map.writing." + new[0],)).fetchone()
                return json.loads(row[0])["pinnedVersion"] if row else None
            check(pinned() == fixture["historicalVersion"], "粘贴未保留旧版")
            act("edit-command", "undo")
            deadline = time.monotonic() + 4
            while new[0] in placements() and time.monotonic() < deadline:
                time.sleep(0.1)
            check(placements() == before, "撤销没有恢复原布局")
            act("edit-command", "redo")
            deadline = time.monotonic() + 4
            while new[0] not in placements() and time.monotonic() < deadline:
                time.sleep(0.1)
            restored = placements()
            check(restored.keys() == after.keys(), "重做未恢复入口")
            close()
            app = launch()
            act("wait", "图谱")
            check(placements() == restored and pinned() == fixture["historicalVersion"], "重开后入口或固定版本变化")
            # A safe paste can fall outside the original viewport. Verify all three identities
            # by their real directory rows and open the new entrance without moving any cards.
            act("press", "搜索或执行命令")
            act("replace", "搜索画布命令和卡片", "我的状态恢复理解")
            rows = [r["label"] for r in act("tree") if r["role"] == "AXButton" and
                    r["label"].startswith("我的状态恢复理解 · Markdown")]
            fixed = [label for label in rows if "历史 · v1" in label]
            check(len(rows) == 3 and len(fixed) == 2 and any("最新 · v2" in label for label in rows),
                  "目录未区分三处共享入口及各自版本")
            act("press", fixed[-1])
            act("wait", "历史 · v1")
            act("wait", "3 张卡片共用正文")
            act("shot", out / "重开后的引用入口.png")
            close()
            return {"result": "passed", "keys": ["Cmd+C", "Cmd+V"], "original": fixture["historyPlacement"],
                    "new_entrance": new[0], "shared_document": fixture["markdown"], "pinned_version": pinned(),
                    "before": len(before), "after": len(after), "undo_redo": True, "reopened": True,
                    "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest()}
        if keyboard:
            from keyboard_walk import walk
            report = walk(act, db, window, pdf_entry, fixture, placements)
            region_query = "SELECT * FROM region WHERE view_id='atlas' ORDER BY id"
            regions = db.execute(region_query).fetchall()
            layout = placements()
            close()
            app = launch()
            act("wait", "图谱")
            act("select", "编辑原文", "恢复草稿")
            check("恢复草稿" in act("selected"), "重开没有保留编辑器里的中文草稿")
            check(placements() == layout and db.execute(region_query).fetchall() == regions and current_camera() == camera,
                  "重开改变了键盘微调后的入口、地域或视口")
            close()
            return {**report, "result": "passed", "reopened": True, "camera": camera, "model_calls": 0,
                    "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest()}
        if overlap:
            from overlap_walk import walk
            report = walk(act, db, window, pdf_entry, fixture, out, placements)
            layout = placements()
            close()
            app = launch()
            act("wait", "历史 · 版本 1")
            act("wait", "版本 1 · 已固定")
            act("wait", "用选句追问")
            close()
            check(placements() == layout and current_camera() == camera, "重开后入口布局或相机改变")
            key = "view.map.pdf." + pdf_entry + "." + report["pdf_version"]
            reopened_place = json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key=?", (key,)).fetchone()[0])
            saved = report["pdf_place"]
            check(all(reopened_place.get(k) == saved.get(k) for k in ("page", "scaleMode", "selection"))
                  and all(abs(reopened_place[k]-saved[k]) < 0.01 for k in ("x", "y", "scale")),
                  "重开后 PDF 的原句、页面位置或独立缩放改变")
            return {**report, "result": "passed", "reopened": True, "model_calls": 0,
                    "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest()}
        if range_replay:
            from organization_range_walk import walk
            try:
                report = walk(act, db, fixture, out, range_replay[1], pdf_review)
                if follow_pdf:
                    from organization_range_walk import follow_review, directory_entry, open_reviewed_pdf
                    follow, quote = follow_review(act, db, fixture, out, range_replay[1])
                    close()
                    app = launch()
                    act("wait", "图谱")
                    directory_entry(act, follow["question"])
                    layout = placements()
                    open_reviewed_pdf(act, quote, out, temporary=True)
                    pins = json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.pdf-versions'").fetchone()[0])
                    check(follow["source_entrance"] not in pins, "打开历史原件后，跟随当前版的入口被固定到了旧版")
                    digest = report["pdf_review"]["file_sha256"]
                    asset = project / "assets" / digest[:2] / digest
                    held = asset.with_suffix(".held")
                    asset.rename(held)
                    try:
                        act("press", quote, expected_after="提问时保存的原文")
                        act("wait", quote)
                        act("press", "返回提问处", expected_after=quote)
                    finally:
                        held.rename(asset)
                    follow["missing_original_retained_quote"] = True
                    check(placements() == layout, "临时回源改写了画布入口")
                    act("press", "返回")
                    report.update(follow=follow, reopened_historical_pdf=True, replay_calls=len(range_replay[1]))
            except Exception:
                (out / "失败窗口.json").write_text(json.dumps(act("tree"), ensure_ascii=False))
                raise
            close()
            restored = current_camera()
            check(all(restored[k] == v for k, v in camera.items()), "离开整理定位后没有恢复原始相机")
            return {**report, "result": "passed", "restored_camera": restored, "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest()}
        if organization:
            report = walk_organization(act, db, fixture, out, window, pdf_entry)
            close()
            app = launch()
            act("wait", "图谱")
            act("press", "搜索或执行命令")
            act("replace", "搜索画布命令和卡片", "整理材料")
            act("press", "整理材料…", expected_after="可读取的材料 · 已选 0 张卡片")
            act("press", "手动整理 · 已撤回", expected_after="当时的整理结果")
            row = db.execute("SELECT status,read_scope_json FROM change_batch WHERE id=?", (report["plan"],)).fetchone()
            check(row["status"] == "rolled_back" and json.loads(row["read_scope_json"])["objects"][0]["version"] == report["version"],
                  "重开后整理历史或来源版本不一致")
            act("press", "关闭")
            close()
            report["reopened_history"] = True
            return report
        if link_materials:
            toggles = sorted(r["screen_rect"] for r in act("tree") if r["role"] == "AXButton" and r["label"] == "打开阅读")
            check(len(toggles) == 2, "应有两个相邻的材料入口")
            first, last = toggles
            act("drag", str(first[0]-window[0]-250), str(first[1]-window[1]-34),
                str(last[0]-window[0]+5), str(last[1]-window[1]+32))
            act("press", "建立连线", expected_after="相关")
            act("press", "相关")
            act("press", "比较")
            explanation = "对照实验手册和当时的状态恢复笔记。"
            act("replace", "关系说明", explanation)
            act("press", "保存说明")
            act("shot", out / "两份材料的连线.png")
            act("press", "就这条关系提问")
            act("press", "本次引用 · 查看关系与两端依据")
            act("wait", explanation)
            act("shot", out / "历史关系的两份材料.png")
            # Open each endpoint through its own control, including the older Markdown.
            refs = db.execute("""SELECT r.id, a.document_version_id AS lhs,b.document_version_id AS rhs
                FROM semantic_relation r JOIN relation_version v ON v.id=r.current_version_id
                JOIN reference_snapshot a ON a.id=v.from_reference_id JOIN reference_snapshot b ON b.id=v.to_reference_id
                WHERE v.explanation=?""", (explanation,)).fetchall()
            pdf_version, = db.execute("SELECT id FROM document_version WHERE document_id=? AND ordinal=1",
                                      (fixture["pdf"],)).fetchone()
            expected = {pdf_version, fixture["historicalVersion"]}
            check(len(refs) == 1 and {refs[0]["lhs"], refs[0]["rhs"]} == expected, "旧版端点不匹配")
            for control, label, version in [("打开第一项依据原文", "第一项原文", refs[0]["lhs"]),
                                             ("打开第二项依据原文", "第二项原文", refs[0]["rhs"])]:
                act("press", control)
                act("wait", "返回关系")
                act("wait", "版本 1")
                expected_reader = "AXPage" if version == pdf_version else "AXWebArea"
                until = time.monotonic() + 10
                while True:
                    tree = act("tree")
                    start = next((i for i, row in enumerate(tree) if row["role"] == "AXSheet"), len(tree))
                    sheet = tree[start:]
                    if (any(row["role"] == expected_reader for row in sheet)
                            and any(fixture["historicalQuote"] in row["label"] for row in sheet)):
                        break
                    check(time.monotonic() < until, "原文阅读器中未找到旧版原句")
                    time.sleep(0.1)
                act("shot", out / (label + ".png"))
                act("press", "返回关系")
            act("press", "关闭")
            close()
            app = launch()
            act("wait", "比较")
            act("press", "比较")
            act("wait", explanation)
            pair = json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key=?",
                                        ("view.map.relation-pair." + refs[0]["id"],)).fetchone()[0])
            check({pair["lhs"], pair["rhs"]} == {pdf_entry, fixture["historyPlacement"]}, "关系未固定在所选入口")
            check(placements() == before and current_camera() == camera, "关系修改了现有入口或视口")
            # Only change the disposable fixture with the app closed. Keep the original
            # endpoint far from its folded boundary and a second entrance to the same document.
            close()
            with sqlite3.connect(path) as stage:
                stage.execute("UPDATE region SET collapsed=1,x=-7490,y=6550,width=4800,height=2100 WHERE id=?",
                              (fixture["region"],))
                stage.execute("UPDATE region SET collapsed=1,x=-5200,y=6900,parent_region_id=? WHERE id=?",
                              (fixture["region"], fixture["historyRegion"]))
                stage.execute("UPDATE placement SET x=-5150,y=7000,parent_region_id=? WHERE id=?",
                              (fixture["historyRegion"], fixture["historyPlacement"]))
            folded = placements()
            def folds():
                return [r[0] for r in db.execute("SELECT collapsed FROM region WHERE id IN (?,?)",
                        (fixture["region"], fixture["historyRegion"]))]
            app = launch()
            act("press", "比较")
            act("press", "查看关系依据")
            markdown_side = "第一项依据" if refs[0]["lhs"] == fixture["historicalVersion"] else "第二项依据"
            act("press", "定位" + markdown_side + "的画布卡片", expected_after="返回")
            groups = {r.get("identifier") for r in act("tree") if r["role"] == "AXGroup"}
            check("canvas.entrance." + fixture["historyPlacement"] in groups
                  and "canvas.entrance." + fixture["followPlacement"] not in groups,
                  "未到达折叠地域内远处的 Markdown 入口")
            act("shot", out / "定位折叠地域内的入口.png")
            act("press", "返回", expected_after="打开" + markdown_side + "原文")
            act("press", "关闭")
            act("wait", "比较")
            close()
            app = launch()
            act("wait", "比较")
            check(placements() == folded and folds() == [1, 1] and current_camera() == camera,
                  "定位改变了折叠状态、入口或原视口")
            act("press", "比较")
            act("press", "查看关系依据")
            act("press", "定位" + markdown_side + "的画布卡片", expected_after="返回")
            act("press", "更多卡片操作")
            act("press", "移出画布")
            act("press", "返回", expected_after="这张画布卡片已不存在")
            labels = [r["label"] for r in act("tree")]
            check("定位" + markdown_side + "的画布卡片" not in labels, "已移除的入口仍可定位")
            act("press", "打开" + markdown_side + "原文")
            act("wait", fixture["historicalQuote"])
            act("shot", out / "移除入口后查看关系原文.png")
            act("press", "关闭")
            close()
            retained = {k: v for k, v in folded.items() if k != fixture["historyPlacement"]}
            app = launch()
            act("wait", "图谱")
            check(placements() == retained and fixture["followPlacement"] in retained
                  and folds() == [1, 1] and current_camera() == camera, "入口复活、误删或改变了出发位置")
            return {"result":"passed", "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
                    "relation": dict(refs[0]), "historical_pdf_version": pdf_version, "historical_markdown_version": fixture["historicalVersion"],
                    "source_entrances": [pdf_entry, fixture["historyPlacement"]], "placements_preserved":len(before),
                    "remaining_after_explicit_removal": len(retained), "historical_text_after_removal": fixture["historicalQuote"],
                    "folded_levels_after_reopen": folds(), "visited_entrance": fixture["historyPlacement"],
                    "verified_after_reopen": True, "visible_in_both_readers": fixture["historicalQuote"], "model_calls": 0}
        if readers:
            def count():
                labels = [r["label"] for r in act("tree") if r["role"] == "AXButton"]
                check(labels.count("收起") == 12, "未显示全部十二个阅读入口")
                return labels.count("继续阅读")
            waiting = [count()]
            check(waiting == [6], "初始自动加载数量异常")
            for expected in reversed(range(6)):
                act("press", "继续阅读")
                waiting.append(count())
                check(waiting[-1] == expected, "继续阅读后，另一份正文被卸载")
            close()
            app = launch()
            act("wait", "图谱")
            check(count() == 0, "重开后显式恢复的正文被卸载")
            act("shot", out / "十二个入口同时阅读.png")
            close()
            check(before == placements() and current_camera() == camera, "恢复阅读器改变了入口或相机")
            return {"result": "passed", "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
                    "window_points": window[2:], "waiting_after_each_press": waiting,
                    "expanded_entrances": 12, "waiting_after_reopen": 0, "model_calls": 0}
        if recovery:
            def versions():
                return [tuple(r) for r in db.execute(
                    "SELECT id, ordinal, markdown_text FROM document_version WHERE document_id=? ORDER BY ordinal",
                    (fixture["markdown"],))]

            original = versions()
            check([r[0] for r in original] == [fixture["historicalVersion"], fixture["currentVersion"]]
                  and fixture["historicalQuote"] in original[0][2], "样本不含预期的原句及两个版本")
            text = "# 中断前的草稿\n\n进程结束后，回到同一张画布。"
            act("wait", "版本 2")
            act("press", "编辑 Markdown")
            # No observer connection, database polling, save button or graceful quit before the kill.
            db.close()
            act("replace", "编辑原文", text)
            app.kill()
            check(app.wait(timeout=10) == -signal.SIGKILL, "测试进程未被 SIGKILL 中断")
            app = launch()
            act("wait", "编辑原文")
            act("select", "编辑原文", text)
            check(text in act("selected"), "重开后的系统选区未读到草稿")
            act("shot", out / "异常重开后的画布草稿.png")
            db = sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)
            db.row_factory = sqlite3.Row
            check(current_camera() == camera and before == placements(), "异常重开改写了入口或视口")
            pin = db.execute("SELECT value_json FROM workspace_settings WHERE key=?",
                             ("view.map.writing." + fixture["historyPlacement"],)).fetchone()
            check(json.loads(pin[0])["pinnedVersion"] == fixture["historicalVersion"], "历史入口版本漂移")
            saved = db.execute("SELECT body_text FROM draft WHERE document_id=?", (fixture["markdown"],)).fetchall()
            check([r[0] for r in saved] == [text] and versions() == original, "草稿或历史版本发生变化")
            current = db.execute("SELECT current_version_id FROM document WHERE id=?", (fixture["markdown"],)).fetchone()
            check(current[0] == fixture["currentVersion"], "草稿被意外发布")
            integrity = [r[0] for r in db.execute("PRAGMA integrity_check")]
            violations = db.execute("PRAGMA foreign_key_check").fetchall()
            check(integrity == ["ok"] and not violations, "恢复后数据库或引用不完整")
            act("press", "搜索或执行命令")
            act("replace", "搜索画布命令和卡片", "我的状态恢复理解")
            choices = [r["label"] for r in act("tree") if r["role"] == "AXButton"
                       and "我的状态恢复理解 · Markdown" in r["label"] and "历史版本核对" in r["label"]]
            check(len(choices) == 1, "画布目录缺少唯一的历史 Markdown 入口")
            act("press", choices[0])
            act("wait", "历史 · 版本 1")
            check(any(fixture["historicalQuote"] in r["label"] for r in act("tree")), "未显示固定版原句")
            act("shot", out / "异常重开后回到版本1.png")
            act("press", "返回")
            act("wait", "编辑原文")
            act("select", "编辑原文", text)
            close()
            check(current_camera() == camera and placements() == before, "返回草稿改变了画布布局")
            return {"result": "passed", "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
                    "historical_quote_visible_after_reopen": True, "returned_to_draft": True,
                    "interruption": "SIGKILL after AX confirmed final character", "reopened_draft": text,
                    "current_version": current[0], "historical_version": original[0][0],
                    "historical_quote": fixture["historicalQuote"], "published_versions_unchanged": len(original),
                    "unchanged_placements": len(before), "restored_camera": camera,
                    "sqlite_integrity": integrity, "foreign_key_violations": len(violations), "model_calls": 0}
        if scale_sample:
            def digest(table):
                result = hashlib.sha256()
                for row in db.execute("SELECT * FROM " + table + " ORDER BY id"):
                    result.update(json.dumps(list(row), ensure_ascii=False).encode() + b"\n")
                return result.hexdigest()
            tables = ("placement", "region", "semantic_relation")
            counts = {t: db.execute("SELECT count(*) FROM " + t).fetchone()[0] for t in tables}
            tier = {(3000, 100, 6000): "M", (15000, 500, 30000): "L"}.get(tuple(counts[t] for t in tables))
            check(tier is not None, "请使用 M 或 L 级回放样本")
            digests = {t: digest(t) for t in tables}
            act("shortcut", "fit")
            act("wait", "阅读位置")
            fitted = current_camera()
            width, height = fitted["readingPlace"]["viewport"]
            zoom = fitted["zoom"]
            check(0 < zoom < 0.15, "未切换远景")
            for table in tables[:2]:
                for row in db.execute("SELECT x,y,width,height FROM " + table):
                    w,h = (246,114) if table == "placement" else (row["width"],row["height"])
                    x, y = fitted["x"]+zoom*row["x"], fitted["y"]+zoom*row["y"]
                    check(x>=0 and y>=0 and x+w*zoom<=width+1 and y+h*zoom<=height+1,
                          "全图裁掉了入口或地域")
            act("shot", out / (tier + "级全图.png"))
            cluster_report = {}
            if tier == "L":
                # Use the fixture's entrance centers, not application-generated hit targets.
                groups = {}
                for row in before.values():
                    x, y = row["x"] + 123, row["y"] + 57
                    key = (math.floor(x*zoom/12), math.floor(y*zoom/12))
                    groups.setdefault(key, []).append((x, y))
                controls = [r["screen_rect"] for r in act("tree") if r["role"] in
                            ("AXButton", "AXMenuButton", "AXPopUpButton")]
                for members in sorted(groups.values(), key=len, reverse=True):
                    if len(members) < 2:
                        break
                    wx, wy = (sum(values)/len(members) for values in zip(*members))
                    px = window[2]-width + fitted["x"] + wx*zoom
                    py = window[3]-height + fitted["y"] + wy*zoom
                    sx, sy = px + window[0], py + window[1]
                    if any(x-5 <= sx <= x+w+5 and y-5 <= sy <= y+h+5 for x,y,w,h in controls):
                        continue
                    act("double-click", str(px), str(py))
                    act("wait", "返回")
                    xs, ys = zip(*members)
                    group_width, group_height = max(xs)-min(xs)+246, max(ys)-min(ys)+114
                    local_zoom = min(1, (width-64)/group_width, (height-64)/group_height)
                    check(local_zoom > zoom, "测试点不足以验证放大")
                    act("wait", str(int(local_zoom*100)) + "%")
                    check(current_camera() == fitted, "临时定位覆盖了持久化的出发视口")
                    act("shot", out / "密集点局部.png")
                    act("press", "返回")
                    act("wait", "<1%")
                    check(current_camera() == fitted, "返回后未恢复全图")
                    cluster_report = {"cluster_size": len(members), "local_zoom_label": str(int(local_zoom*100)) + "%"}
                    break
                check(cluster_report, "未找到可点击的密集点")
            act("press", "返回阅读位置")
            act("wait", "概览视图")
            close()
            check(current_camera() == camera and all(digest(t)==digests[t] for t in tables), "全图往返改写了数据或视口")
            return {"result":"passed","app_sha256":hashlib.sha256(binary.read_bytes()).hexdigest(),
                    **cluster_report, "tier":tier, "counts":counts, "before_after_sha256":digests,"camera":fitted,"restored_camera":camera}
        if overview:
            act("press", "打开阅读")
            act("wait", "历史 · 版本 1")
            reading = current_camera()
            check(reading == camera, "展开阅读改变了入场视口")
            before = placements()
            def snapshot():
                return {table: [tuple(r) for r in db.execute("SELECT * FROM " + table + " ORDER BY id")]
                        for table in ["region", "content_version", "semantic_relation"]}
            contents = snapshot()
            def check_history():
                value = db.execute("SELECT value_json FROM workspace_settings WHERE key=?",
                                   ("view.map.writing." + fixture["historyPlacement"],)).fetchone()[0]
                check(json.loads(value)["pinnedVersion"] == fixture["historicalVersion"], "历史入口的版本已改变")
                check(any(fixture["historicalQuote"] in r["label"] for r in act("tree")), "历史正文未恢复")
            check_history()
            # Use the actual text frame, in window points, so the drag also exercises WebKit selection.
            act("shot", out / "历史选句前.png")
            text_row = next(r for r in act("tree") if r["label"] == fixture["historicalQuote"])
            sx, sy, width, height = text_row["screen_rect"]
            x, y = sx - window[0], sy - window[1] + min(8, height / 2)
            act("drag", str(x+2), str(y), str(x+min(80, width-2)), str(y))
            act("wait", "追问")
            key = "view.markdown.selection.placement." + fixture["historyPlacement"] + "." + fixture["historicalVersion"]
            bookmark_row = db.execute("SELECT value_json FROM workspace_settings WHERE key=?", (key,)).fetchone()
            check(bookmark_row, "版本 1 入口未保存 Markdown 选句")
            parts = json.loads(bookmark_row[0])["parts"]
            check(len(parts) == 1, "预期在一处原句中拖选")
            selected = parts[0]["quote"]
            check(2 < len(selected) < len(fixture["historicalQuote"]) and selected in fixture["historicalQuote"],
                  "没有从历史原文中选中预期的部分句子")
            if distant:
                act("shortcut", "fit")
            else:
                act("press", "搜索或执行命令")
                act("replace", "搜索画布命令和卡片", "切换到概览视图")
                act("press", "切换到概览视图")
            act("wait", "阅读位置")
            overview_camera = current_camera()
            bookmark = overview_camera["readingPlace"]
            check(overview_camera["overview"] and overview_camera["zoom"] < reading["zoom"], "未显示地域概览")
            check(bookmark["focus"] == fixture["historyPlacement"], "阅读入口没有随视口保存")
            act("shot", out / "概览中的阅读位置.png")
            if distant:
                def screen_rect(camera, row):
                    return [camera["x"]+row["x"]*camera["zoom"], camera["y"]+row["y"]*camera["zoom"],
                            row["width"]*camera["zoom"], row["height"]*camera["zoom"]]
                width, height = bookmark["viewport"]
                frames = {r["id"]: screen_rect(overview_camera, r) for r in db.execute("SELECT * FROM region")}
                check(0 < overview_camera["zoom"] < 0.15 and all(
                    x >= 0 and y >= 0 and x+w <= width+1 and y+h <= height+1 for x,y,w,h in frames.values()),
                    "全图未容纳两端地域")
                act("press", "3 个分组")
                act("press", "状态恢复工作台")
                act("wait", "折叠分组 状态恢复工作台")
                act("shortcut", "fit")
                act("wait", "定位分组 历史版本核对")
                point = before[fixture["historyPlacement"]]
                px = window[2]-width + overview_camera["x"] + (point["x"]+123)*overview_camera["zoom"]
                py = window[3]-height + overview_camera["y"] + (point["y"]+57)*overview_camera["zoom"]
                act("double-click", str(px), str(py))
                act("wait", "历史 · 版本 1")
                check_history()
                act("press", "返回")
                act("wait", "定位分组 历史版本核对")
                act("press", "定位分组 历史版本核对")
                act("wait", "折叠分组 历史版本核对")
                local = current_camera()
                row = db.execute("SELECT * FROM region WHERE id=?", (fixture["historyRegion"],)).fetchone()
                x, y, w, h = screen_rect(local, row)
                check(abs(x+w/2-width/2)<1 and abs(y+h/2-height/2)<1 and local["zoom"]>=0.15,
                      "未定位到远端地域中心")
                act("shortcut", "fit")
                act("wait", "定位分组 历史版本核对")
                check(current_camera() == overview_camera, "重新适合全图后相机或阅读位置改变")
            if not distant:
                region_name = "状态恢复工作台"
                act("shortcut", "palette")
                act("replace", "搜索画布命令和卡片", region_name)
                row = next(r for r in act("tree") if r["role"] == "AXButton"
                           and r["label"].startswith((region_name + " · 分组 · ", region_name + " · 已折叠 · ")))
                act("press", row["label"])
                deadline = time.monotonic() + 5
                while current_camera() == overview_camera and time.monotonic() < deadline:
                    time.sleep(0.05)
                destination = current_camera()
                check(destination["readingPlace"] == bookmark and destination != overview_camera, "跨地域定位丢失阅读书签")
                act("shortcut", "fit")
                act("wait", "返回阅读位置")
                check(current_camera()["readingPlace"] == bookmark, "全图覆盖了历史位置")
            before_zoom = current_camera()["zoom"]
            act("shortcut", "zoom-in")
            moved = current_camera()
            check(abs(moved["zoom"] / before_zoom - 1.25) < 0.00001 and moved["readingPlace"] == bookmark,
                  "浏览概览覆盖了阅读位置")
            close()
            app = launch()
            act("wait", "返回阅读位置")
            check(current_camera() == moved, "重开未恢复概览")
            act("press", "返回阅读位置")
            act("wait", "历史 · 版本 1")
            check_history()
            check(current_camera() == reading, "阅读相机未精确恢复")
            act("wait", "追问")
            act("shot", out / "重开后返回历史阅读入口.png")
            act("press", "概览视图")
            check(current_camera()["readingPlace"]["focus"] == fixture["historyPlacement"], "原入口焦点未恢复")
            act("press", "返回阅读位置")
            act("wait", "追问")
            act("press", "追问")
            act("wait", "输入问题")
            source = "引自 我的状态恢复理解 · 版本 1"
            act("wait", source)
            check(any(r["label"] == selected for r in act("tree")), "草稿引文与进入概览前的选句不一致")
            frozen = db.execute("""SELECT b.document_version_id, b.ordinal, a.start_offset, a.end_offset, r.quote_snapshot
                FROM workspace_settings w JOIN reference_snapshot r ON r.id=json_extract(w.value_json,'$.referenceID')
                JOIN source_anchor a ON a.reference_id=r.id JOIN document_block b ON b.id=a.document_block_id
                WHERE w.key LIKE 'canvas.question.%' AND json_extract(w.value_json,'$.sourcePlacementID')=?
                AND json_extract(w.value_json,'$.quote')=?""", (fixture["historyPlacement"], selected)).fetchall()
            check([tuple(r) for r in frozen] == [(fixture["historicalVersion"], parts[0]["block"],
                  parts[0]["start"], parts[0]["end"], selected)], "草稿来源的版本、段落或字符位置错误")
            act("shot", out / "用恢复的选句追问.png")
            act("press", "收起")
            row = next(r for r in act("tree") if r["label"] == fixture["historicalQuote"])
            rx, ry, rw, rh = row["screen_rect"]
            act("click", str(rx-window[0]+min(150, rw-2)), str(ry-window[1]+min(8, rh/2)))
            act("press", "概览视图")
            act("press", "返回阅读位置")
            check_history()
            cleared = db.execute("SELECT value_json FROM workspace_settings WHERE key=?", (key,)).fetchone()
            check(cleared and not json.loads(cleared[0])["parts"] and
                  not any(r["label"] == "追问" for r in act("tree")), "已手动取消的选句重新出现")
            close()
            check(current_camera() == reading and placements() == before and snapshot() == contents,
                  "呈现切换改写了入口、地域、正文版本或关系")
            return {**({"regions_in_frame": frames, "landmark_camera": local, "double_clicked_entrance": fixture["historyPlacement"]} if distant else {}),
                    "result": "passed", "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
                    "reading_camera": reading, "overview_camera": overview_camera, "reopened_overview": moved,
                    "unchanged_placements": len(before), "unchanged_rows": {k: len(v) for k,v in contents.items()},
                    "restored_focus": bookmark["focus"], "restored_version": fixture["historicalVersion"],
                    "quote": fixture["historicalQuote"], "draft_selection": parts, "draft_source": source,
                    "cleared_selection_stays_empty": True, "verified_after_reopen": True}
        if directory:
            def region_state():
                return [tuple(row) for row in db.execute("SELECT * FROM region ORDER BY id")]

            def pin():
                row = db.execute("SELECT value_json FROM workspace_settings WHERE key=?",
                    ("view.map.writing." + fixture["historyPlacement"],)).fetchone()
                return json.loads(row[0])["pinnedVersion"]

            initial_regions = region_state()
            def directory_rows(query):
                act("press", "搜索或执行命令")
                act("wait", "搜索画布命令和卡片")
                act("replace", "搜索画布命令和卡片", query)
                return {row["label"] for row in act("tree") if row["role"] == "AXButton"}

            title, current, historical = "我的状态恢复理解", "状态恢复工作台", "历史版本核对"
            labels = directory_rows("Markdown " + title)
            def version_row(version, path):
                found = [label for label in labels if label.startswith(title + " · Markdown · ")
                         and version in label and label.endswith(" · " + path)]
                check(len(found) == 1, "缺少可单独定位的版本入口：" + version + " / " + path)
                return found[0]
            current_label = version_row("最新 · v2", current)
            history_label = version_row("历史 · v1", current + " › " + historical)
            act("shot", out / "两个地域中的Markdown入口.png")
            act("press", history_label)
            act("wait", "历史 · 版本 1")
            act("wait", "返回")
            act("shot", out / "折叠地域内的版本1.png")
            check(region_state() == initial_regions and pin() == fixture["historicalVersion"],
                  "临时定位改写了地域或所读版本")
            act("press", "返回")
            check("历史 · 版本 1" not in {r["label"] for r in act("tree")}, "返回后仍在历史入口")
            directory_rows(title)
            act("press", current_label)
            act("wait", "版本 2")
            act("shot", out / "当前入口的版本2.png")
            act("press", "返回")
            directory_rows(historical)
            act("press", historical + " · 已折叠 · " + current)
            act("wait", "展开分组 " + historical)
            act("shot", out / "定位到地域边界.png")
            act("press", "返回")
            close()
            app = launch()
            act("wait", "搜索或执行命令")
            check("展开分组 " + historical not in {r["label"] for r in act("tree")}, "重开时跳到了刚才访问的地域")
            close()
            check(current_camera() == camera and before == placements() and region_state() == initial_regions,
                  "目录导航或重开改写了原视口、入口或折叠状态")
            return {"result": "passed", "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
                    "window_points": window[2:], "camera": camera, "placements_unchanged": len(before),
                    "regions_unchanged": len(initial_regions), "temporary_folded_levels": 2,
                    "document": fixture["markdown"], "current_placement": fixture["followPlacement"],
                    "current_version": fixture["currentVersion"], "history_placement": fixture["historyPlacement"],
                    "history_version": pin(), "verified_after_reopen": True, "model_calls": 0}
        if tasks:
            report = walk_tasks(act, db, fixture, out)
            close()
            app = launch()
            act("wait", "图谱")
            check(placements() == before and current_camera() == camera, "重开改变了原入口或相机")
            check("选句追问" not in {r["label"] for r in act("tree")}, "重开未显示初始视口")
            question, _, pins, following = fixture
            latest_label = question + " · 第 3 次生成 · 版本 2 · 已完成"
            act("press", "记录")
            act("press", latest_label)
            act("wait", "版本 2")
            act("press", "更多卡片操作")
            act("press", "移出画布")
            act("press", "返回")
            close()
            app = launch()
            act("wait", "图谱")
            act("press", "记录")
            act("press", latest_label)
            act("wait", question)
            act("wait", "版本 2 · 已完成")
            act("shot", out / "移除入口后查看版本2.png")
            act("press", "返回画布")
            close()
            retained = {key: value for key, value in before.items() if key != following}
            check(placements() == retained and current_camera() == camera, "回看已移除的入口改变了布局")
            found = db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.shown-runs'").fetchone()
            check(json.loads(found[0]) == pins, "临时查看覆写了另一入口的固定版本")
            return {"result": "passed", "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
                    "window_points": window[2:], "camera": camera, "placements_unchanged": len(before),
                    **report, "verified_after_reopen": True, "model_calls": 0,
                    "removed_entrance_stayed_removed": True, "after_explicit_removal": len(retained)}
        for title, kind, body in [
            ("Markdown 文档", "document", "# 进程恢复时要保留什么？\n\n保留已经提交的搜索词，再用它重新查询结果。"),
            ("灵感", "content", "待验证：还没提交的输入，恢复后应该留在搜索框里。"),
        ]:
            old = placements()
            act("press", "添加")
            act("press", title)
            deadline = time.monotonic() + 8
            after = placements()
            while after.keys() == old.keys() and time.monotonic() < deadline:
                time.sleep(0.1)
                after = placements()
            if after.keys() == old.keys():
                (out / "失败时的窗口.json").write_text(json.dumps(act("tree"), ensure_ascii=False))
            created = list(after.keys() - old.keys())
            check(len(created) == 1, "一次操作未产生唯一画布入口")
            record = after[created[0]]
            check(record["target_kind"] == kind and record["display_mode"] == "reading", "新入口类型或阅读模式有误")
            check(record["parent_region_id"] is None, "未指定主题却改变了归属")
            check(all(old[i] == after[i] for i in old), "既有入口被改写")
            check(current_camera() == camera, "添加材料移动了相机")
            # This fixture uses a 100% viewport at world (-8100, 6400).
            check(0 <= record["x"] + camera["x"] < window[2] and 0 <= record["y"] + camera["y"] < window[3],
                  "新入口落在当前窗口外")
            act("replace", "编辑原文", body)
            if kind == "document":
                act("press", "预览")
            added.append({"body": body, "kind": kind, "id": record["id"], "x": record["x"], "y": record["y"]})
        check((added[0]["x"], added[0]["y"]) != (added[1]["x"], added[1]["y"]), "新材料完全覆盖前一入口")
        if window[2] >= 1000:
            check(abs(added[0]["x"] - added[1]["x"]) >= 400 or abs(added[0]["y"] - added[1]["y"]) >= 340,
                  "窗口有足够空间，但新材料遮住了另一入口")
        close()
        app = launch()
        act("wait", "图谱")
        check(after == placements() and current_camera() == camera, "关闭重开后画布发生变化")
        for entry in added:
            saved = db.execute("""SELECT body_text FROM draft d JOIN placement p
                ON p.document_id=d.document_id OR p.content_id=d.content_id WHERE p.id=?""",
                (entry["id"],)).fetchone()
            check(saved is not None and saved[0] == entry["body"], "重开后未恢复该入口的草稿")
        act("shot", out / "重开后的远处画布.png")
        close()
        return {"result": "passed", "app_sha256": hashlib.sha256(binary.read_bytes()).hexdigest(),
                "camera": camera, "window_points": window[2:], "unchanged_existing_placements": len(before), "new_placements": added,
                "verified_after_reopen": True, "model_calls": 0}
    finally:
        if app.poll() is None:
            app.terminate()
            app.wait(timeout=8)
        db.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--recovery", action="store_true")
    mode.add_argument("--tasks", action="store_true")
    mode.add_argument("--directory", action="store_true")
    mode.add_argument("--overview", action="store_true")
    mode.add_argument("--journey", action="store_true")
    mode.add_argument("--clipboard", action="store_true")
    mode.add_argument("--keyboard", action="store_true")
    mode.add_argument("--overlap", action="store_true")
    mode.add_argument("--readers", action="store_true")
    mode.add_argument("--organization-follow", action="store_true")
    mode.add_argument("--organization-pdf", action="store_true")
    mode.add_argument("--organization-range", action="store_true")
    mode.add_argument("--organization", action="store_true")
    mode.add_argument("--link-materials", action="store_true")
    parser.add_argument("--distant", action="store_true")
    parser.add_argument("--scale-sample", type=Path)
    args = parser.parse_args()
    if args.readers and not args.scale_sample:
        parser.error("--readers 需要 --scale-sample")
    if args.scale_sample and (not (args.overview or args.readers) or args.distant or not (args.scale_sample / "workspace.sqlite").is_file()):
        parser.error("--scale-sample 需要 --overview 或 --readers 和实际的 M 或 L 样本目录，与 --distant 分开使用")
    if args.distant and not args.overview:
        parser.error("--distant 需要 --overview")
    if args.out:
        output = args.out.resolve()
        check(not any(p.resolve() in (output, *output.parents) for p in [sample, args.scale_sample] if p), "请指定样本以外的新目录")
        output.mkdir(mode=0o700, parents=True, exist_ok=False)
    else:
        output = Path(tempfile.mkdtemp(prefix="LivingAtlas-Placement-"))
    if args.journey:
        from review_canvas import stream
        with stream() as service:
            report = verify(output, journey=service)
    elif args.organization_range or args.organization_pdf or args.organization_follow:
        from organization_range_walk import replay
        pdf_review = args.organization_pdf or args.organization_follow
        with replay(pdf_review) as service:
            report = verify(output, range_replay=service, pdf_review=pdf_review, follow_pdf=args.organization_follow)
    else:
        report = verify(output, args.tasks, args.directory, args.overview, args.distant, args.scale_sample, args.recovery, args.readers, args.link_materials, args.organization, overlap=args.overlap, keyboard=args.keyboard, clipboard=args.clipboard)
    (output / "运行.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({"result": report["result"], "report": str(output / "运行.json")}, ensure_ascii=False))
