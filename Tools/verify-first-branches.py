"""Record the signed app asking a first question, forking its live answer, and reopening it."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import select
import shutil
import sqlite3
import subprocess
import tempfile
import time

from review_canvas import BRANCHES, PREFIX, QUESTION, stream

ROOT = Path(__file__).resolve().parents[1]
EXECUTABLE = ROOT / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas"


def wait_for(check, description):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        value = check()
        if value:
            return value
        time.sleep(0.12)
    raise RuntimeError(description)


def verify(output, work, branch_count, check_context=False):
    project = output / "走查后 Atlas"
    project.mkdir()
    (project / "workspace.sqlite").touch()
    home = work / "测试用户"
    home.mkdir()
    ui_source = work / "living-ui.swift"
    shutil.copyfile(ROOT / "Tools/living-ui", ui_source)
    ui, movie = work / "ui", work / "movie"
    subprocess.run(["xcrun", "swiftc", ui_source, "-o", ui], check=True)
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", ROOT / "Tools/record-review-window.swift",
                    "-o", movie], check=True)

    with sqlite3.connect(project / "workspace.sqlite") as db, stream() as (profile, playback):
        release, requests, transcript = playback
        previous = json.loads((ROOT / "验证/Codex画布追问/运行.json").read_text())
        transcript.append(previous["runs"][-1]["answer"])

        def launch():
            env = dict(os.environ, CFFIXED_USER_HOME=str(home), LIVING_ATLAS_IPC_DIR=str(work / "ipc"))
            return subprocess.Popen([EXECUTABLE, "-recentAtlas", project, "-modelProfile", "<" + profile.hex() + ">"],
                                    env=env, stdout=subprocess.DEVNULL)

        def act(*args, expect=None):
            result = subprocess.run([ui, "--pid", str(app.pid), *map(str, args)], capture_output=True,
                                    text=True, timeout=35)
            # A successful sheet transition can invalidate the AX element performing the action.
            if expect:
                return act("wait", expect)
            if result.returncode:
                raise RuntimeError(result.stderr.strip())
            return json.loads(result.stdout)

        def labels():
            return {row["label"] for row in act("tree")}

        def take(name):
            act("shot", output / (name + ".png"))
            time.sleep(1.8)

        def run_for(question):
            return db.execute("""
                SELECT g.id,g.turn_id,g.status FROM generation_run g
                JOIN inquiry_turn t ON t.id=g.turn_id JOIN content_version q ON q.id=t.question_version_id
                WHERE q.plain_text=? ORDER BY g.rowid DESC LIMIT 1
            """, (question,)).fetchone()

        def quit_app():
            subprocess.run(["swift", "-e", "import AppKit; _ = NSRunningApplication(processIdentifier: "
                            + str(app.pid) + ")?.terminate()"], check=True, timeout=12)
            app.wait(timeout=15)

        app = launch()
        recording = None
        stop_file = work / "结束录制"
        try:
            act("wait", "图谱")
            take("01 空白画布")
            recording = subprocess.Popen([movie, str(app.pid), output / "连续走查.mp4", stop_file],
                                         stdout=subprocess.PIPE, text=True)
            if not select.select([recording.stdout], [], [], 12)[0] or recording.stdout.readline().strip() != "ready":
                raise RuntimeError("画布窗口未开始录制。")
            time.sleep(2)
            act("type", QUESTION)
            time.sleep(1.3)
            act("press", "连接模型…" if "连接模型…" in labels() else "提交问题")
            if "保存配置并返回" in labels():
                act("press", "保存配置并返回")
                act("press", "提交问题")
            parent = wait_for(lambda: run_for(QUESTION), "首个问题未保存。")
            act("wait", "选句追问")
            take("02 第一问开始回答")
            frozen = []
            prompts = list(BRANCHES)
            if branch_count == 4:
                prompts.extend([(BRANCHES[0][0], "空草稿需要保存吗？"), (BRANCHES[1][0], "查询失败还要重放吗？")])

            def geometry():
                return {row[0]: tuple(row[1:]) for row in db.execute(
                    "SELECT id,x,y,width,height FROM placement WHERE view_id='atlas'")}

            for index, (sentence, question) in enumerate(prompts):
                before = geometry()
                if "固定在图中" in labels():
                    act("press", "回到刚才")
                act("--within", "canvas.entrance.map.turn." + parent[1], "press", "选句追问", expect="回答原句")
                act("select", "回答原句", sentence)
                act("press", "用所选片段追问", expect="输入问题")
                act("type", question)
                time.sleep(1.4)
                act("press", "提交问题")
                wait_for(lambda: run_for(question) and run_for(question)[2] == "completed", "分支未完成。")
                if run_for(QUESTION)[2] != "streaming":
                    raise RuntimeError("打开第二条路之前，父回答已结束。")
                fixed = db.execute("""
                    SELECT s.quote_snapshot,json_extract(a.geometry_json,'$.parentRunID'),v.body_markdown
                    FROM inquiry_reference i JOIN reference_snapshot s ON s.id=i.reference_id
                    JOIN source_anchor a ON a.reference_id=s.id JOIN content_version v ON v.id=s.content_version_id
                    WHERE i.turn_id=? AND i.role='actual_trigger'
                """, (run_for(question)[1],)).fetchone()
                if fixed != (sentence, parent[0], PREFIX):
                    raise RuntimeError("分支引用与选区不一致。")
                frozen.append(dict(question=question, source=sentence, run=run_for(question)[0]))
                after = geometry()
                if any(after.get(key) != rect for key, rect in before.items()) or len(after) != len(before) + 1:
                    raise RuntimeError("创建分支改变了此前已保存的位置或外框。")
                x, y, width, height = after[next(iter(after.keys() - before.keys()))]
                if any(x < a + w and x + width > a and y < b + h and y + height > b for a,b,w,h in before.values()):
                    raise RuntimeError("新读窗覆盖了已有读窗。")
                take(f"{index + 3:02d} 分支")
            release.set()
            wait_for(lambda: run_for(QUESTION)[2] == "completed", "首问未完成。")
            last_quote = prompts[-1][0]
            act("press", last_quote, expect="历史回答")
            if last_quote not in act("selected"):
                raise RuntimeError("原生文本选区与分支引用不一致。")
            take(f"{branch_count + 3:02d} 回到历史回答原句")
            act("press", "关闭")
            if "固定在图中" in labels():
                act("press", "回到刚才")
            take(f"{branch_count + 4:02d} 返回提问处")
            stop_file.touch()
            recording.wait(timeout=8)
            quit_app()
            app = launch()
            act("wait", "图谱")
            take(f"{branch_count + 5:02d} 重开同一图谱")
            if len(requests) != len(prompts) + 1 or db.execute(
                "SELECT count(*) FROM generation_run WHERE status='completed'").fetchone()[0] != len(requests):
                raise RuntimeError("重开后的生成记录不完整。")
            result = dict(binary_sha256=hashlib.sha256(EXECUTABLE.read_bytes()).hexdigest(),
                          parent=parent[0], branches=frozen, matched_system_selection=last_quote,
                          placements=geometry(), http_requests=len(requests), stream="controlled SSE", integrity=db.execute("pragma integrity_check").fetchone()[0])
            if check_context:
                def locate(title):
                    if "回到刚才" in labels():
                        act("press", "回到刚才")
                    act("press", "搜索或执行命令")
                    act("replace", "搜索画布命令和卡片", title)
                    row = next(r["label"] for r in act("tree") if r["role"] == "AXButton" and r["label"].startswith(title + " · "))
                    act("press", row)
                    return ("--within", "canvas.entrance.map.turn." + run_for(title)[1])

                def ask_on(card, quote, question):
                    act(*card, "press", "选句追问", expect="回答原句")
                    act("select", "回答原句", quote)
                    act("press", "用所选片段追问", expect="输入问题")
                    act("type", question)
                    time.sleep(0.8)
                    act("press", "提交问题")
                    return wait_for(lambda: (r := run_for(question)) and r[2] == "completed" and r, "连续追问未完成。")

                # A → B → C in the window, with the other B branch present.
                leaf_question = "这里说的提交记录具体指什么？"
                leaf = ask_on(locate(prompts[0][1]), "实际提交记录", leaf_question)
                wire = [m["content"] for m in requests[-1]["messages"]]
                for value in [QUESTION, prompts[0][1], leaf_question]:
                    if not any(value in text for text in wire):
                        raise RuntimeError("连续分支缺少祖先或当前问题：" + value)
                if any(prompts[1][1] in text for text in wire):
                    raise RuntimeError("连续分支串入另一问题。")

                # Redo A, pick the old run in the actual answer-history menu, then branch.
                root = locate(QUESTION)
                act(*root, "press", "阅读方式")
                act("press", "按当前范围重新回答")
                wait_for(lambda: run_for(QUESTION)[0] != parent[0] and run_for(QUESTION)[2] == "completed", "新回答未完成。")
                root = locate(QUESTION)
                act(*root, "press", "回答历史")
                # Streaming snapshots can consume version ordinals before completion.
                old_ordinal, version, old_body = db.execute("""
                    SELECT cv.ordinal,cv.id,cv.body_markdown FROM generation_run g JOIN content_version cv ON cv.id=g.answer_version_id
                    WHERE g.id=?""", (parent[0],)).fetchone()
                act("press", "版本 " + str(old_ordinal))
                act(*root, "wait", "历史卷")
                old_quote = next(line for line in old_body.splitlines() if 8 <= len(line) <= 60 and old_body.count(line) == 1)
                old_leaf = ask_on(root, old_quote, "旧回答中的这句话如何理解？")
                source = db.execute("""
                    SELECT json_extract(a.geometry_json,'$.parentRunID'),s.content_version_id FROM inquiry_reference i
                    JOIN reference_snapshot s ON s.id=i.reference_id JOIN source_anchor a ON a.reference_id=s.id
                    WHERE i.turn_id=? AND i.role='actual_trigger'""", (old_leaf[1],)).fetchone()
                if source != (parent[0], version):
                    raise RuntimeError("历史追问绑定了错误的源回答或版本。")
                result["context_review"] = dict(three_turn_leaf=leaf[0], old_answer_leaf=old_leaf[0],
                    old_run=source[0], old_version=source[1], current_run=run_for(QUESTION)[0],
                    http_requests=len(requests), captured_messages=[r["messages"] for r in requests])
                take("08 从历史回答再追问")
            (output / "核对.json").write_text(json.dumps(result, ensure_ascii=False, indent=2))
        finally:
            release.set()
            stop_file.touch(exist_ok=True)
            if recording and recording.poll() is None:
                recording.wait(timeout=8)
            if app.poll() is None:
                try:
                    quit_app()
                except subprocess.TimeoutExpired:
                    app.terminate()
                    app.wait(timeout=8)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--branches", type=int, choices=[2, 4], default=2)
    parser.add_argument("--context", action="store_true", help="Also branch twice in sequence and from an older answer version.")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory(prefix="atlas-core-review-") as tmp:
        verify(out, Path(tmp), args.branches, args.context)
