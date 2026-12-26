"""Drive native arrow keys across a layout selection and a Chinese Markdown editor."""
import json
import time


def walk(act, db, window, pdf, fixture, placements):
    note = fixture["followPlacement"]
    before = placements()

    def versions():
        return [tuple(r) for r in db.execute("SELECT id,ordinal,plain_text FROM document_version WHERE document_id=? ORDER BY ordinal",
                                             (fixture["markdown"],))]

    published = versions()

    def expect_shift(deltas, message):
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            after = placements()
            if after.keys() == before.keys() and all(
                row["x"] == before[i]["x"] + deltas.get(i, (0, 0))[0]
                and row["y"] == before[i]["y"] + deltas.get(i, (0, 0))[1]
                and all(row[k] == v for k, v in before[i].items() if k not in ("x", "y", "layout_revision"))
                for i, row in after.items()
            ):
                return after
            time.sleep(0.1)
        raise RuntimeError(message)

    def title(label):
        row = next(r for r in act("tree") if r["label"] == label and r["role"] == "AXStaticText")
        x, y, _, h = row["screen_rect"]
        return round(x-window[0]+5), round(y-window[1]+h/2)

    def pointer(verb, *points):
        act(verb, *map(str, points))

    act("wait", "版本 1 · 已固定")
    px, py = title("进程恢复实验手册.pdf")
    nx, ny = title("我的状态恢复理解")
    pointer("click", px, py)
    act("arrow", "right")
    single = expect_shift({pdf: (1, 0)}, "点击 PDF 标题后右移不是一个画布点")
    act("arrow", "left")
    expect_shift({}, "左键未回到原来的横坐标")
    pointer("drag", px-38, py-58, nx+36, ny+18)
    act("arrow", "up", "shift")
    group = expect_shift({pdf: (0, -10), note: (0, -10)}, "框选后 Shift 上键没有同时移动两个入口")
    batch = db.execute("SELECT id FROM change_batch ORDER BY rowid DESC LIMIT 1").fetchone()[0]
    operations = [{"entrance": row[0], "before": json.loads(row[1]), "after": json.loads(row[2])}
                  for row in db.execute("SELECT target_id,before_json,after_json FROM change_operation WHERE batch_id=? ORDER BY ordinal", (batch,))]
    if len(operations) != 2 or {item["entrance"] for item in operations} != {pdf, note}:
        raise RuntimeError("两处入口的位移没有记录在同一批次")
    act("edit-command", "undo")
    expect_shift({}, "一次撤销没有同时恢复两个入口")
    act("edit-command", "redo")
    expect_shift({pdf: (0, -10), note: (0, -10)}, "一次重做没有恢复整个键盘位移")

    pointer("click", nx, ny-8)
    if any(r["label"] == "编辑 Markdown" for r in act("tree")):
        act("press", "编辑 Markdown")
    def expect_caret(location, length):
        deadline = time.monotonic() + 4
        while True:
            actual = act("text-range", "编辑原文")
            if actual == {"location": location, "length": length, "focused": True}:
                return
            if time.monotonic() >= deadline:
                raise RuntimeError(f"编辑器应在 {location} 选中 {length} 个字符，实际为 {actual}")
            time.sleep(0.08)

    act("replace", "编辑原文", "恢复草稿")
    expect_caret(4, 0)
    act("arrow", "left")
    expect_caret(3, 0)
    act("arrow", "left", "shift")
    expect_caret(2, 1)
    selected = act("selected")
    if "草" not in selected:
        raise RuntimeError("中文编辑器没有在光标左侧选中「草」")
    expect_shift({pdf: (0, -10), note: (0, -10)}, "编辑文字时方向键移动了画布入口")
    pointer("click", nx, ny-8)
    act("arrow", "down")
    expect_shift({pdf: (0, -10), note: (0, -9)}, "离开正文再点标题，方向键没有只移动所选 Markdown")
    if versions() != published:
        raise RuntimeError("移动入口或编辑草稿改变了已发布的 Markdown 版本")
    parent, child = fixture["historyRegion"], fixture["keyboardChildRegion"]

    def regions():
        return {r["id"]: dict(r) for r in db.execute("SELECT * FROM region WHERE view_id='atlas'")}

    initial_regions = regions()
    members = {i for i, row in before.items() if row["parent_region_id"] in (parent, child)}
    if not all(any(row["parent_region_id"] == r for row in before.values()) for r in (parent, child)):
        raise RuntimeError("缺少验证父地域和子地域所需的入口")
    heading = next(r for r in act("tree") if r["label"] == "展开分组 历史版本核对")
    x, y, _, _ = heading["screen_rect"]
    pointer("click", round(x-window[0]+54), round(y-window[1]+12))
    act("arrow", "down", "shift")
    deltas = {pdf: (0, -10), note: (0, -9), **{i: (0, 10) for i in members}}
    expect_shift(deltas, "移动折叠地域没有正确处理隐含的子地域和入口")
    for i, r in regions().items():
        initial = initial_regions[i]
        if (r["y"] != initial["y"] + (10 if i in (parent, child) else 0)
                or any(r[k] != v for k, v in initial.items() if k not in ("y", "revision"))):
            raise RuntimeError("微调地域后的位置、嵌套或折叠状态错误")
    return {"moved_regions": [parent, child], "moved_region_entrances": sorted(members), "pdf": pdf, "markdown": note, "single_move_x": single[pdf]["x"] - before[pdf]["x"],
            "group_move_y": group[note]["y"] - before[note]["y"], "batch": batch, "operations": operations,
            "group_undo_redo": True, "resumed_layout_from_editor": True, "editor_selection": selected,
            "placements_checked": len(before)}
