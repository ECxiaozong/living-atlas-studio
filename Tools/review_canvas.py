"""One release window, one working copy and three controlled HTTP streams."""

import hashlib
import json
import select
import subprocess
import threading
import time
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PREFIX = "未提交的输入属于草稿。已提交的查询可以重新执行。"
QUESTION = "进程恢复时怎样区分草稿和查询？"
BRANCHES = [
    ("未提交的输入属于草稿。", "草稿何时恢复？"),
    ("已提交的查询可以重新执行。", "执行时怎样去重？"),
]
WIDE_EXAMPLE = """
|恢复对象|保存时机|恢复操作|是否触发查询|原文版本|核对方式|
|---|---|---|---|---|---|
|输入草稿|每次输入|还原文字|否|v1|检查输入框|
|已提交查询|确认提交|按条件重查|是|v1|检查请求次数|

```kotlin
val queryDraft = savedStateHandle.get<String>("queryDraft").orEmpty()
val lastSubmittedQuery = savedStateHandle.get<String>("lastSubmittedQuery").orEmpty()
val searchState = SearchState(draft = queryDraft, submittedQuery = lastSubmittedQuery, sortOrder = savedStateHandle.get<String>("sortOrder") ?: "recent")
```
"""


@contextmanager
def recording(recorder, pid, out, stop):
    process = subprocess.Popen([recorder, str(pid), out, stop], stdout=subprocess.PIPE)
    try:
        if not select.select([process.stdout], [], [], 12)[0] or process.stdout.readline().strip() != b"ready":
            raise RuntimeError("未开始录制测试窗口")
        yield
        time.sleep(1)
    finally:
        stop.touch()
        process.wait(12)
        if process.returncode:
            raise RuntimeError("录制没有正常退出")



@contextmanager
def stream():
    release = threading.Event()
    requests = []
    transcript = []

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            packet = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            index = len(requests)
            requests.append(packet)
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()

            def emit(text):
                event = {"choices": [{"delta": {"content": text}}]}
                self.wfile.write(("data: " + json.dumps(event) + "\n\n").encode())
                self.wfile.flush()

            try:
                if index == 0:
                    emit(PREFIX)
                    release.wait(300)
                    emit("\n\n" + WIDE_EXAMPLE + "\n\n" + transcript[0])
                else:
                    emit("根据所选原句，可以分别核对输入状态与实际提交记录。")
                self.wfile.write(b"data: [DONE]\n\n")
                self.wfile.flush()
            except (ConnectionError, BrokenPipeError):
                pass

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            profile = {
                "endpoint": f"http://127.0.0.1:{server.server_port}/v1/chat/completions",
                "model": "review-sse",
            }
            yield json.dumps(profile).encode(), (release, requests, transcript)
        finally:
            release.set()
            server.shutdown()


def walk(act, db, window, ids, pdf, camera, placements, out, reopen, service):
    release, requests, transcript = service
    historical_answer = db.execute(
        """SELECT v.body_markdown FROM generation_run g JOIN content_version v
        ON v.id=g.answer_version_id WHERE g.id=?""",
        (ids["deepseekRun"],),
    ).fetchone()[0]
    transcript.append(historical_answer)
    old, follow = ids["historyPlacement"], ids["followPlacement"]
    notes = []
    sample_digest = hashlib.sha256(
        (out / "测试 Atlas/workspace.sqlite").read_bytes()
    ).hexdigest()

    def expect(condition, label):
        if not condition:
            raise RuntimeError(label)

    def until(read, label):
        end = time.monotonic() + 9
        while time.monotonic() < end:
            value = read()
            if value:
                return value
            time.sleep(0.08)
        raise RuntimeError(label)

    def step(label):
        notes.append(label)
        (out / "步骤.txt").write_text("\n".join(notes))

    def card(entry, *args, **options):
        return act("--within", "canvas.entrance." + entry, *args, **options)

    def title_click(entry, title):
        rows = card(entry, "tree")
        x, y, w, h = next(
            r["screen_rect"]
            for r in rows
            if r["role"] == "AXStaticText" and r["label"] == title
        )
        act("click", str(x - window[0] + min(14, w / 2)), str(y - window[1] + h / 2))

    def visit(title, entry):
        if not card(entry, "tree"):
            act("press", "搜索或执行命令")
            act("replace", "搜索画布命令和卡片", title)
            row = next(
                r
                for r in act("tree")
                if r["role"] == "AXButton" and r["label"].startswith(title + " · ")
            )
            act("press", row["label"])
        if any(r["label"] == "展开" for r in card(entry, "tree")):
            card(entry, "press", "展开")

    def frozen_draft(question=QUESTION):
        return db.execute(
            """SELECT json_extract(w.value_json,'$.text'),s.document_version_id,s.quote_snapshot
          FROM workspace_settings w JOIN reference_snapshot s ON s.id=json_extract(w.value_json,'$.referenceID')
          WHERE w.key LIKE 'canvas.question.%' AND json_extract(w.value_json,'$.text')=?""",
            (question,),
        ).fetchone()

    def run(question):
        return db.execute(
            """SELECT g.id,g.turn_id,g.status FROM generation_run g JOIN inquiry_turn t ON t.id=g.turn_id
          JOIN content_version q ON q.id=t.question_version_id WHERE q.plain_text=? ORDER BY g.rowid DESC LIMIT 1""",
            (question,),
        ).fetchone()

    expect(
        {"历史 · v1", "2 张卡片共用正文"} <= {r["label"] for r in card(old, "tree")},
        "未显示固定的历史入口",
    )
    expect(
        any(r["label"].startswith("最新 · v2") for r in card(follow, "tree")),
        "未显示跟随当前版的入口",
    )
    act("shot", out / "01 两个同名入口.png")
    step("同一 Markdown 的历史 v1 和跟随 v2 均可辨认")
    card(old, "press", "展开")
    act("wait", ids["historicalQuote"])

    def ask_from_sentence():
        title_click(old, "我的状态恢复理解")
        row = next(r for r in card(old, "tree") if r["label"] == ids["historicalQuote"])
        x, y, w, h = row["screen_rect"]
        act(
            "drag",
            str(x - window[0] + 0.2),
            str(y - window[1] + 3),
            str(x - window[0] + w - 1),
            str(y - window[1] + h - 4),
        )
        card(old, "press", "追问")

    ask_from_sentence()
    act("type", QUESTION)
    draft = until(frozen_draft, "未保存带原句的草稿")
    quote = draft[2]
    expect(
        draft[1] == ids["historicalVersion"] and quote == ids["historicalQuote"],
        "草稿原句不是版本 1",
    )
    act("press", "收起")
    before = camera()
    act("press", "概览视图")
    act("wait", "返回阅读位置")
    region = "状态恢复工作台"
    overview = camera()
    act("shortcut", "palette")
    act("replace", "搜索画布命令和卡片", region)
    row = next(r for r in act("tree") if r["role"] == "AXButton"
               and r["label"].startswith((region + " · 分组 · ", region + " · 已折叠 · ")))
    act("press", row["label"])
    until(lambda: camera() != overview, "地域定位未生效")
    act("press", "返回阅读位置")
    card(old, "wait", "历史 · 版本 1")
    expect(
        camera() == before and tuple(frozen_draft()) == tuple(draft), "相机或草稿未恢复"
    )
    card(old, "wait", "追问")
    step("从旧版选句并留草稿，定位另一地域后回到原入口")
    card(old, "press", "收起")
    a = card(old, "tree")[0]["screen_rect"]
    b = card(pdf, "tree")[0]["screen_rect"]
    act(
        "drag",
        str(a[0] - window[0] - 14),
        str(a[1] - window[1] + 24),
        str(b[0] - window[0] + 16),
        str(b[1] - window[1] + b[3] - 8),
    )
    act("press", "建立连线", expected_after="相关")
    act("press", "相关")
    act("press", "比较")
    reason = "对照旧笔记与实验手册对进程退出的描述。"
    act("replace", "关系说明", reason)
    act("press", "保存说明")
    act("press", "查看关系依据")
    act("wait", reason)
    act("shot", out / "02 关系和两端依据.png")
    for side in ["第一项依据", "第二项依据"]:
        act("press", "打开" + side + "原文")
        act("wait", "版本 1")
        act("wait", ids["historicalQuote"])
        act("press", "返回关系")
        act("wait", reason)
    act("press", "关闭")
    relation = db.execute(
        """SELECT va.selector_type,vb.selector_type,a.document_version_id,b.document_version_id
      FROM relation_version v JOIN reference_snapshot a ON a.id=v.from_reference_id JOIN reference_snapshot b ON b.id=v.to_reference_id
      JOIN source_anchor va ON va.reference_id=a.id JOIN source_anchor vb ON vb.reference_id=b.id WHERE v.explanation=?""",
        (reason,),
    ).fetchone()
    expect(
        relation
        and ids["historicalVersion"] in tuple(relation)[2:]
        and len(set(tuple(relation)[2:])) == 2,
        "端点没有固定两份旧文档",
    )
    step("打开两端旧原文，分别返回同一条关系")
    draft_menu = next(
        r["label"] for r in act("tree") if r["label"].startswith("草稿（")
    )
    act("press", draft_menu)
    act("press", QUESTION)
    act("wait", quote)
    act("shot", out / "原句与恢复的草稿.png")
    act("press", "连接模型…" if any(r["label"] == "连接模型…" for r in act("tree")) else "提交问题")
    if any(r["label"] == "保存配置并返回" for r in act("tree")):
        act("press", "保存配置并返回")
        act("wait", "提交问题")
        act("press", "提交问题")
    parent = until(lambda: run(QUESTION), "未创建主问题")
    parent_entry = "map.turn." + parent[1]
    visit(QUESTION, parent_entry)
    card(parent_entry, "wait", "选句追问")
    for sentence, question in BRANCHES:
        visit(QUESTION, parent_entry)
        card(parent_entry, "press", "选句追问", expected_after="回答原句")
        act("select", "回答原句", sentence)
        act("press", "用所选片段追问", expected_after="输入问题")
        act("type", question)
        act("press", "提交问题")
        until(lambda: run(question) and run(question)[2] == "completed", "分支没有完成")
    act("shot", out / "父回答等待续流时的双分支.png")
    release.set()
    until(lambda: run(QUESTION)[2] == "completed", "主回答没有完成")
    visit(QUESTION, parent_entry)
    step("流式首段分别开两条分支，父回答随后继续增长")
    rows = card(parent_entry, "tree")
    expect(any(r["role"] == "AXTable" for r in rows), "长回答表格未渲染")
    expect(
        any("val queryDraft" in r["label"] for r in rows), "代码没有出现在原生阅读器中"
    )
    reading_camera = camera()

    def horizontal(prefix):
        def ink():
            matches = [
                r["screen_rect"]
                for r in card(parent_entry, "tree")
                if r["role"] == "AXStaticText" and r["label"].startswith(prefix)
            ]
            return matches[0]

        x, y, w, h = ink()
        outer = card(parent_entry, "tree")[0]["screen_rect"]
        px = min(x + 12, outer[0] + outer[2] - 20) - window[0]
        py = y - window[1] + 6
        act("wheel", str(px), str(py), "-110", "0")
        until(lambda: ink()[0] < x - 3, "横移未进入回答中的内容：" + prefix)
        expect(camera() == reading_camera, "横向阅读移动了画布")
        return round(x - ink()[0], 1)

    scrolls = {"table": horizontal("恢复对象"), "code": horizontal("val queryDraft")}
    card(parent_entry, "press", "阅读方式")
    card_or_menu = act("tree")
    mode = next(
        r["label"] for r in card_or_menu if r["label"] in ("固定阅读窗", "随回答长高")
    )
    act("press", mode)
    act("shot", out / "03 长回答与阅读窗.png")
    card(parent_entry, "press", "阅读方式")
    act("press", "随回答长高")
    step("阅读既有技术长答，分别横向查看表格和代码，固定阅读窗再恢复自然高度")
    visit("进程恢复实验手册.pdf", pdf)
    visit("我的状态恢复理解", old)
    title_click(pdf, "进程恢复实验手册.pdf")
    positions = lambda: {
        k: (r["x"], r["y"], r["display_mode"]) for k, r in placements().items()
    }
    original = positions()
    act("press", "排开重叠", expected_after="已排开重叠")
    act("shot", out / "04 直接排开.png")
    expect(positions() != original, "排开没有移动入口")
    act("edit-command", "undo")
    until(lambda: positions() == original, "撤销未精确返回原位置")
    step("直接排开重叠后使用 ⌘Z 还原")
    pending = "再核对未提交输入的恢复时机。"
    ask_from_sentence()
    act("type", pending)
    saved = until(lambda: frozen_draft(pending), "未保留另一条未提交草稿")
    expect(
        saved[1] == ids["historicalVersion"] and saved[2] == ids["historicalQuote"],
        "布局刷新后，历史阅读器引用了错误的文档版本",
    )
    act("press", "收起")
    card(old, "press", "收起")
    title_click(old, "我的状态恢复理解")
    pre = set(placements())
    act("press", "更多卡片操作")
    act("press", "复制卡片引用")
    duplicates = until(lambda: set(placements()) - pre, "未复制历史入口")
    expect(len(duplicates) == 1, "复制产生了多个入口")
    duplicate = duplicates.pop()

    def pin():
        r = db.execute(
            "SELECT json_extract(value_json,'$.pinnedVersion') FROM workspace_settings WHERE key=?",
            ("view.map.writing." + duplicate,),
        ).fetchone()
        return r and r[0]

    expect(pin() == ids["historicalVersion"], "新入口丢失固定版本")
    last_camera = camera()
    reopen()
    expect(
        camera() == last_camera and tuple(frozen_draft(pending)) == tuple(saved),
        "重开改变了相机或未提交草稿",
    )
    expect(
        {"历史 · v1", "3 张卡片共用正文"} <= {r["label"] for r in card(duplicate, "tree")},
        "重开后复制入口的可见身份不匹配",
    )
    expect(
        pin() == ids["historicalVersion"]
        and placements()[duplicate]["document_id"] == ids["markdown"],
        "重开后复制关系改变",
    )
    branch_sources = []
    for text, question in BRANCHES:
        row = db.execute(
            """SELECT s.quote_snapshot,s.content_version_id,json_extract(a.geometry_json,'$.parentRunID'),
                            c.body_markdown FROM inquiry_reference i JOIN reference_snapshot s ON s.id=i.reference_id
                            JOIN source_anchor a ON a.reference_id=s.id JOIN content_version c ON c.id=s.content_version_id
                            WHERE i.role='actual_trigger' AND i.turn_id=?""",
            (run(question)[1],),
        ).fetchone()
        expect(
            row and row[0] == text and row[2] == parent[0] and row[3] == PREFIX,
            "分支来源被迟到的长回答改写",
        )
        branch_sources.append(
            {"question": question, "quote": text, "version": row[1], "parent": row[2]}
        )
    expect(
        len(requests) == 3 and all(run(q)[2] == "completed" for _, q in BRANCHES),
        "请求数量或分支状态错误",
    )
    expect(
        db.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
        and not db.execute("PRAGMA foreign_key_check").fetchone(),
        "项目完整性异常",
    )
    act("shot", out / "05 重开同一项目.png")
    step("复制 v1 入口，关闭并重开同一个项目")
    return {
        "result": "passed",
        "steps": notes,
        "source_quote": quote,
        "source_version": draft[1],
        "endpoint_scopes": list(relation),
        "window_points": window[2:],
        "initial_database_sha256": sample_digest,
        "parent": parent[0],
        "branches": branch_sources,
        "horizontal_shift_points": scrolls,
        "replayed_historical_answer": ids["deepseekRun"],
        "stream": "controlled SSE",
        "requests": len(requests),
        "copied_entrance": duplicate,
        "retained_draft": {"text": pending, "quote": saved[2], "version": saved[1]},
        "reopened_camera": last_camera,
    }
