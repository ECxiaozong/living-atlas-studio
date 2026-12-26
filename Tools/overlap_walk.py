"""Check which paper actually receives a mouse drag inside the shared area of two native readers."""
import hashlib
import json
import time


def walk(act, db, window, pdf, fixture, out, placements):
    note = fixture["historyPlacement"]
    hint = "排开重叠"

    def versions():
        rows = db.execute("SELECT id,document_id,ordinal,plain_text FROM document_version ORDER BY id").fetchall()
        return hashlib.sha256(json.dumps([tuple(row) for row in rows], ensure_ascii=False).encode()).hexdigest()

    def setting(key):
        row = db.execute("SELECT value_json FROM workspace_settings WHERE key=?", (key,)).fetchone()
        return json.loads(row[0]) if row else None

    def wait_until(read, description):
        deadline = time.monotonic() + 6
        while time.monotonic() < deadline:
            value = read()
            if value:
                return value
            time.sleep(0.1)
        raise RuntimeError(description)

    def moved(entry, old, dx):
        new = placements()
        return {i for i in old if old[i] != new.get(i)} == {entry} and new.keys() == old.keys() and (
            abs(new[entry]["x"] - old[entry]["x"] - dx) < 2 and abs(new[entry]["y"] - old[entry]["y"]) < 1
            and all(new[entry][k] == v for k, v in old[entry].items() if k not in ("x", "y", "layout_revision")))

    act("wait", "历史 · 版本 1")
    act("wait", "版本 1 · 已固定")
    old = placements()
    text_before = versions()
    pins = setting("view.map.pdf-versions")
    note_version = setting("view.map.writing." + note)
    # Use the actual title row, so window chrome and toolbar heights need no calibration.
    titles = [r["screen_rect"] for r in act("tree") if r["role"] == "AXStaticText" and r["label"] == "进程恢复实验手册.pdf"]
    if not titles:
        raise RuntimeError("未找到 PDF 图版标题")
    x, y, _, h = titles[0]
    x, y = x-window[0], y-window[1]+h/2
    shared = x+275

    def pointer(action, *coords):
        act(action, *[str(round(v)) for v in coords])

    pointer("click", x+30, y)
    act("wait", hint)
    act("shot", out / "排开前.png")
    act("press", hint, expected_after="已排开重叠")
    applied = placements()
    dx = old[pdf]["x"] + old[pdf]["width"] + 36 - old[note]["x"]
    if not moved(note, old, dx) or versions() != text_before:
        raise RuntimeError("直接排开移动了范围外的入口或改变了正文")
    batch, = db.execute("SELECT id FROM change_batch WHERE summary='排开重叠' ORDER BY rowid DESC LIMIT 1").fetchone()
    act("shot", out / "排开后.png")
    act("edit-command", "undo")
    wait_until(lambda: placements()[note]["x"] == old[note]["x"], "⌘Z 未还原位置")
    if {"从整理前版本继续问", "修改明细", "整理图谱"}.intersection(row["label"] for row in act("tree")):
        raise RuntimeError("纯位移仍呈现语义整理动作")
    restored = placements()
    if restored.keys() != old.keys() or any(old[i][k] != r[k] for i, r in restored.items() for k in r if k != "layout_revision"):
        raise RuntimeError("撤回没有恢复原来的画布布局")
    old = restored
    act("press", "PDF 页缩放")
    act("press", "放大 PDF")
    pdf_place_key = "view.map.pdf." + pdf + "." + pins[pdf]
    def zoomed_place():
        value = setting(pdf_place_key)
        if value and value.get("scaleMode") == "fixed":
            return value

    place = wait_until(zoomed_place, "PDF 的独立缩放位置没有写入")
    pointer("drag", shared, y, shared-28, y)
    wait_until(lambda: moved(pdf, old, -28), "重叠处的拖动没有只移动前景 PDF")
    middle = placements()
    # Switch focus on the exposed right edge, then start from the same physical overlap point.
    pointer("click", x+545, y)
    act("wait", hint)
    act("shot", out / "重叠图版.png")
    pointer("drag", shared, y, shared+245, y)
    wait_until(lambda: moved(note, middle, 245), "同一交叠坐标没有随焦点切换到历史 Markdown")
    if hint in [r["label"] for r in act("tree")]:
        raise RuntimeError("分开两张图版后仍然显示重叠提示")
    act("shot", out / "手动分开图版.png")
    current = setting(pdf_place_key)
    if (versions() != text_before or pins != setting("view.map.pdf-versions")
            or note_version != setting("view.map.writing." + note) or current != place):
        raise RuntimeError("移动入口改变了正文版本、固定版本或 PDF 阅读位置")
    return {"canvas_batch": batch,
            "applied_x": applied[note]["x"], "restored_x": restored[note]["x"], "shared_mouse_point": [round(shared), round(y)], "pdf_moved_x": -28, "markdown_moved_x": 245,
            "pdf_entrance": pdf, "markdown_entrance": note, "pdf_place": current, "pdf_version": pins[pdf],
            "markdown_version": note_version["pinnedVersion"], "document_versions_sha256": text_before}
