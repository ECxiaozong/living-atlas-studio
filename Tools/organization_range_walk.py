"""Exercise editable organization scope and its canvas round trip in the release app."""
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import subprocess
import threading
import time

description = "选择历史版本核对里的 Markdown 和 PDF，排除版本 2 的 Markdown。"
unsupported = "只选择昨天仍未解决的问题。"
model = "organization-range-replay"
follow_question = "根据送审的旧版实验手册，如何分辨进程重建和配置变化？"


@contextmanager
def replay(pdf_review=False):
    calls = []

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            raw = self.rfile.read(int(self.headers["Content-Length"]))
            packet = json.loads(raw)
            messages = packet["messages"]
            query = messages[1]["content"].removeprefix("所选材料：\n")
            following = pdf_review and messages[-1]["content"] == follow_question
            if (self.path != "/v1/chat/completions" or packet["model"] != model or len(messages) != 3
                    or [m["role"] for m in messages] != ["system", "user", "user"]
                    or (query not in (description, unsupported) and not following and not (pdf_review and query.startswith("{")))):
                self.send_error(400)
                return
            response = {"include": [{"region": "历史版本核对", "type": kind} for kind in ("markdown", "pdf")],
                        "exclude": [{"type": "markdown", "version": 2}]} if query == description else {"unsupported": True}
            if following:
                calls.append({"quote": query, "request_sha256": hashlib.sha256(raw).hexdigest()})
                response = "先比较进程标识，再检查查询键能否从保存状态恢复。"
            elif query.startswith("{"):
                materials = json.loads(query)["materials"]
                sent = next(item for item in materials if "pdfTextByFilePage" in item)
                peer = next(item for item in materials if item["id"] != sent["id"])
                response = {"schema_version": "organize-plan/1", "summary": "对照 PDF 旧版和当时的笔记",
                            "coverage": ["两份版本固定的材料"], "open_questions": [],
                            "operations": [{"id": "pair", "op": "layout_intent", "target": sent["id"],
                                            "peer": peer["id"], "reason": "把两份旧版材料放在一起复核。"}]}
                calls.append(materials)
            else:
                calls.append(query)
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            delta = {"choices": [{"delta": {"content": response if following else json.dumps(response, ensure_ascii=False)}, "finish_reason": None}]}
            self.wfile.write(("data: " + json.dumps(delta) + "\n\n").encode())
            self.wfile.write(b'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n')

        def log_message(self, *_):
            pass

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield (json.dumps({"endpoint": f"http://127.0.0.1:{server.server_port}/v1/chat/completions",
                               "model": model}).encode(), calls)
        finally:
            server.shutdown()
            thread.join()


def review_pdf(act, db, ids, out, calls):
    pdf_id = "map.document." + ids["pdf"]
    version, digest = db.execute("SELECT id,original_asset_sha256 FROM document_version WHERE document_id=? AND ordinal=1",
                                 (ids["pdf"],)).fetchone()
    original = Path(db.execute("PRAGMA database_list").fetchone()[2]).parent / "assets" / digest[:2] / digest
    extract = """import Foundation
import PDFKit
let pdf = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments.last!))!
let pages = (0..<pdf.pageCount).map { pdf.page(at: $0)!.string }
FileHandle.standardOutput.write(try JSONEncoder().encode(pages))"""
    pages = json.loads(subprocess.check_output(["/usr/bin/swift", "-e", extract, str(original)], timeout=45))
    act("press", "分析所选材料", expected_after="应用选中修改")
    sent = {item["id"]: item for item in calls[-1]}
    if (set(sent) != {pdf_id, ids["historyPlacement"]} or sent[pdf_id]["version"] != version
            or sent[pdf_id]["pdfTextByFilePage"] != pages or sent[ids["historyPlacement"]]["version"] != ids["historicalVersion"]):
        raise RuntimeError("模型实际收到的 PDF 页、笔记版本或入口不一致")
    raw, = db.execute("SELECT read_scope_json FROM change_batch WHERE status='reviewable' ORDER BY rowid DESC LIMIT 1").fetchone()
    saved = next(item for item in json.loads(raw)["objects"] if item["id"] == pdf_id)
    if saved["version"] != version or saved["pdfTextByFilePage"] != pages:
        raise RuntimeError("提案保存的 PDF 与请求不同")
    page_count = sum(p is not None for p in pages)
    act("press", f"《进程恢复实验手册.pdf》送审原文 · {page_count}/{len(pages)} 页有文字")
    act("wait", "文件第 1 页")
    act("shot", out / "提案中的PDF原文.png")
    act("press", "放弃提案", expected_after="已放弃")
    act("press", "返回整理范围", expected_after="可读取的材料 · 已选 2 张卡片")
    held = original.with_suffix(".test-held")
    original.rename(held)
    call_count = len(calls)
    plans = db.execute("SELECT count(*) FROM change_batch").fetchone()[0]
    try:
        act("press", "分析所选材料", expected_after="《进程恢复实验手册.pdf》：找不到此版本保存的 PDF 原件。")
        if len(calls) != call_count or db.execute("SELECT count(*) FROM change_batch").fetchone()[0] != plans:
            raise RuntimeError("原件缺失后仍然发送了材料或保存了提案")
    finally:
        held.rename(original)
    return {"version": version, "file_sha256": digest, "missing_asset_blocked_before_request": True,
            "page_sha256": [hashlib.sha256(p.encode()).hexdigest() if p is not None else None for p in pages],
            "page_characters": [len(p) if p is not None else 0 for p in pages], "same_in_request_and_plan": True}


def walk(act, db, ids, out, calls, pdf_review=False):
    old, current = ids["historyPlacement"], ids["followPlacement"]
    pdf = "map.document." + ids["pdf"]

    def check(ok, message):
        if not ok:
            raise RuntimeError(message)

    def checked():
        return {r["identifier"].split("organization.placement.", 1)[1]: r["label"] for r in act("tree")
                if r.get("checked") and r.get("identifier", "").startswith("organization.placement.")}

    def layout():
        return list(map(tuple, db.execute("SELECT id,x,y,parent_region_id FROM placement ORDER BY id")))

    before = layout()
    act("shortcut", "settings")
    act("wait", "当前服务 · 127.0.0.1 · " + model)
    act("press", "保存配置并返回")
    act("wait", "图谱")
    act("press", "测试 Atlas")
    act("press", "整理所选材料…", expected_after="可读取的材料 · 已选 0 张卡片")
    act("press", "选择整个 Atlas")
    act("wait", "已匹配 15 张卡片，涉及 12 份材料，可继续调整。")
    act("press", "按描述选择…")
    act("replace", "整理范围描述", "我的状态恢复理解")
    act("press", "匹配并勾选")
    act("wait", "已匹配 2 张卡片，涉及 1 份材料，可继续调整。")
    check(set(checked()) == {old, current} and not calls, "完整标题没有在本机匹配到双入口")
    act("replace", "整理范围描述", description)
    act("press", "匹配并勾选")
    act("wait", "已匹配 2 张卡片，涉及 2 份材料，可继续调整。")
    matched = checked()
    check(set(matched) == {old, pdf}, "范围遗漏材料或混入了新版入口")
    act("shot", out / "按描述匹配两个入口.png")
    act("replace", "整理范围描述", unsupported)
    act("press", "匹配并勾选")
    act("wait", "无法完整匹配这段描述。可指定分组、材料标题、类型或版本，再试一次。")
    check(checked() == matched and calls == [description, unsupported], "无法解释的条件改变了勾选或意外请求了模型")
    pdf_record = review_pdf(act, db, ids, out, calls) if pdf_review else None
    act("press", matched[pdf])
    act("wait", "可读取的材料 · 已选 1 张卡片")
    act("press", "在画布标出所选卡片", expected_after="返回")
    act("shot", out / "标出旧版入口.png")
    act("press", "更多卡片操作")
    act("press", "整理画布选区…", expected_after="可读取的材料 · 已选 1 张卡片")
    check(set(checked()) == {old}, "画布高亮与修正后的范围不一致")
    act("press", "手动拟案")
    act("replace", "为什么需要这项修改", "给历史版本入口留出阅读空间。")
    act("press", "加入提案")
    act("press", "查看整理对照", expected_after="应用选中修改")
    raw, = db.execute("SELECT read_scope_json FROM change_batch WHERE status='reviewable' ORDER BY rowid DESC LIMIT 1").fetchone()
    scope = json.loads(raw)
    body, = db.execute("SELECT plain_text FROM document_version WHERE id=?", (ids["historicalVersion"],)).fetchone()
    check([(o["id"], o["version"], o["body"]) for o in scope["objects"]] == [(old, ids["historicalVersion"], body)]
          and scope["allowed"] == ["move"] and not scope["regions"], "提案没有保留修正后的旧版范围")
    act("press", "放弃提案", expected_after="已放弃")
    act("press", "关闭")
    act("press", "返回")
    act("press", "测试 Atlas")
    act("press", "整理所选材料…", expected_after="可读取的材料 · 已选 0 张卡片")
    act("press", "关闭")
    check(before == layout() and db.execute("SELECT collapsed FROM region WHERE id=?",
          (ids["historyRegion"],)).fetchone()[0] == 1, "定位后布局或折叠状态改变")
    return {"description": description, "matched": sorted(matched), "remaining": old, "version": ids["historicalVersion"],
            "source_sha256": hashlib.sha256(body.encode()).hexdigest(), "layout_unchanged": len(before),
            "fold_restored": True, "local_title_matched": [old, current], "unsupported_retained_checks": True,
            **({"pdf_review": pdf_record} if pdf_record else {}), "replay_calls": len(calls), "external_model_calls": 0}

def directory_entry(act, title):
    act("press", "搜索或执行命令")
    act("replace", "搜索画布命令和卡片", title)
    matches = [r["label"] for r in act("tree") if r["role"] == "AXButton" and r["label"].startswith(title + " · ")]
    if len(matches) != 1:
        raise RuntimeError("画布目录未找到唯一的入口：" + title)
    act("press", matches[0])


def open_reviewed_pdf(act, quote, out, temporary):
    act("press", quote, expected_after="进程恢复实验手册.pdf · 版本 1")
    tree = act("tree")
    if any(r["role"] == "AXSheet" for r in tree) != temporary:
        raise RuntimeError("版本 1 原件打开方式与现有入口不符")
    act("shot", out / ("重开后临时查看版本1.png" if temporary else "在匹配入口查看送审原件.png"))
    act("press", "返回提问处", expected_after=quote)


def follow_review(act, db, ids, out, calls):
    act("press", "测试 Atlas")
    act("press", "整理所选材料…", expected_after="整理图谱")
    act("press", "对照 PDF 旧版和当时的笔记 · 已放弃", expected_after="从整理前版本继续问")
    act("press", "从整理前版本继续问", expected_after="引自 进程恢复实验手册.pdf · 版本 1 · 整份文档")
    act("type", follow_question)
    draft = next(json.loads(r[0]) for r in db.execute("SELECT value_json FROM workspace_settings WHERE key LIKE 'canvas.question.%'")
                 if json.loads(r[0])["text"] == follow_question)
    if draft["sourcePlacementID"] != "map.document." + ids["pdf"] or draft["regionID"] != ids["region"]:
        raise RuntimeError("追问没有从所选 PDF 入口和地域开始")
    act("shot", out / "从送审版本在画布追问.png")
    act("press", "提交问题")
    run = None
    for _ in range(80):
        run = db.execute("""SELECT g.id,g.turn_id,g.status,g.material_manifest_json FROM generation_run g
          JOIN inquiry_turn t ON g.turn_id=t.id JOIN content_version q ON q.id=t.question_version_id
          WHERE q.plain_text=? AND g.status='completed'""", (follow_question,)).fetchone()
        if run:
            break
        time.sleep(0.12)
    if not run:
        raise RuntimeError("画布追问没有完成或模型未收到预期的消息")
    manifest = json.loads(run["material_manifest_json"])
    version, quote = db.execute("""SELECT s.document_version_id,s.quote_snapshot FROM inquiry_reference i
        JOIN reference_snapshot s ON s.id=i.reference_id WHERE i.turn_id=? AND i.role='actual_trigger' AND i.ordinal=0""",
        (run["turn_id"],)).fetchone()
    old, = db.execute("SELECT id FROM document_version WHERE document_id=? AND ordinal=1", (ids["pdf"],)).fetchone()
    item, = manifest["materials"]
    if version != old or item["source"]["version_id"] != old or manifest["request_payload_sha256"] != calls[-1]["request_sha256"] or calls[-1]["quote"] != quote or quote != draft["quote"]:
        raise RuntimeError("草稿、来源、提交清单和实发请求不一致")
    placement, parent = db.execute("SELECT id,parent_region_id FROM placement WHERE view_id='atlas' AND turn_id=?", (run["turn_id"],)).fetchone()
    if parent != draft["regionID"]:
        raise RuntimeError("新问答入口没有保留目标地域")
    directory_entry(act, follow_question)
    open_reviewed_pdf(act, quote, out, temporary=False)
    directory_entry(act, "进程恢复实验手册.pdf")
    act("press", "版本 1 · 已固定")
    act("press", "自动同步最新版", expected_after="版本 2 · 自动同步最新版")
    act("press", "返回")
    return {"question": follow_question, "turn": run["turn_id"], "entrance": placement, "source_version": version,
            "source_entrance": draft["sourcePlacementID"], "region": parent, "quote_sha256": hashlib.sha256(quote.encode()).hexdigest(),
            "request_sha256": calls[-1]["request_sha256"]}, quote
