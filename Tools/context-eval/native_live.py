#!/usr/bin/env python3
"""Opt-in paid end-to-end smoke. Operates only a fresh synthetic review atlas."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
BINARY = ROOT / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas"


def walk(output, provider, model, stop_retry=False):
    output.mkdir(parents=True, exist_ok=False)
    endpoint = "codex-cli://local" if provider == "cli" else "https://api.deepseek.com/chat/completions"
    profile = json.dumps({"model": model, "endpoint": endpoint}).encode()
    with tempfile.TemporaryDirectory(prefix="atlas-native-live-") as temp:
        work = Path(temp)
        home = work / "user"
        project = work / "图谱"
        home.mkdir()
        project.mkdir()
        db = sqlite3.connect(project / "workspace.sqlite")
        shutil.copyfile(ROOT / "Tools/living-ui", work / "review.swift")
        subprocess.run(["xcrun", "swiftc", work / "review.swift", "-o", work / "ui"], check=True)
        app = subprocess.Popen([BINARY, "-recentAtlas", project, "-modelProfile", "<" + profile.hex() + ">"],
                               env=dict(os.environ, CFFIXED_USER_HOME=str(home), LIVING_ATLAS_IPC_DIR=str(work / "ipc")),
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

        def act(*args):
            return json.loads(subprocess.check_output([work / "ui", "--pid", str(app.pid), *map(str, args)], timeout=35))

        def wait_run(question, after=None):
            until = time.monotonic() + 180
            while time.monotonic() < until:
                row = db.execute("""SELECT g.id,g.turn_id,g.status,cv.body_markdown,g.config_json,g.usage_json,
                                    g.material_manifest_json,g.terminal_reason FROM generation_run g
                                    JOIN inquiry_turn t ON t.id=g.turn_id JOIN content_version q ON q.id=t.question_version_id
                                    LEFT JOIN content_version cv ON cv.id=g.answer_version_id
                                    WHERE q.body_markdown=? ORDER BY g.rowid DESC LIMIT 1""", (question,)).fetchone()
                if row and row[0] == after:
                    time.sleep(.1)
                    continue
                if row and row[2] == "completed":
                    config = json.loads(row[4])
                    return dict(run=row[0], turn=row[1], question=question, answer=row[3], status=row[2],
                                request_body_json=base64.b64decode(config["request_body"]).decode(),
                                cli_input=config.get("cli_input"), usage=json.loads(row[5] or "null"),
                                metrics=config.get("metrics"), manifest=json.loads(row[6]))
                if row and row[2] in ("interrupted", "failed", "cancelled"):
                    raise RuntimeError(row[2] + ": " + str(row[-1]))
                time.sleep(0.3)
            raise TimeoutError("Native window did not finish: " + question)

        def send_question(question):
            act("replace", "输入问题", question)
            time.sleep(.6)
            button = next(row["label"] for row in act("tree")
                          if row["role"] == "AXButton" and "提交问题" in row["label"])
            act("press", button)

        def submit(question):
            send_question(question)
            return wait_run(question)

        def check_stop_retry():
            question = "请用约六百字写一份 Android 状态恢复实验。分四步说明观察指标，给一个反例和一段 Kotlin 示例。"
            if provider == "cli":
                # Some CLI runs deliver short answers in a single final update.
                question = "请写一份 Android 状态恢复实验讲义。分八个步骤逐一解释，给出观察指标、反例和 Kotlin 示例。"

            def versions():
                return db.execute("""SELECT g.id, g.status, coalesce(v.plain_text,d.body_text,''),g.answer_version_id,
                          g.retry_of_run_id,g.turn_id,g.terminal_reason FROM generation_run g
                          LEFT JOIN draft d ON d.generation_run_id=g.id LEFT JOIN content_version v ON v.id=g.answer_version_id
                          ORDER BY g.rowid""").fetchall()

            send_question(question)
            limit = time.monotonic() + 100
            while time.monotonic() < limit:
                runs = versions()
                if runs and runs[0][1] in ("interrupted","failed","completed"):
                    raise RuntimeError("停止前结束：" + str((runs[0][1],runs[0][-1])))
                if runs and len(runs[0][2]) >= 10:
                    break
                time.sleep(.05)
            else:
                raise TimeoutError("未收到首段，请核对模型配置及系统授权")
            act("press", "停止")
            act("wait", "重试")
            stopped, = versions()
            assert stopped[1] == "cancelled" and stopped[2] and stopped[3]
            act("shot", output / "停止保留首段.png")
            act("press", "重试")
            final = wait_run(question, after=stopped[0])
            rows = versions()
            assert len(rows) == 2 and rows[0] == stopped and rows[1][4] == stopped[0] and rows[1][5] == stopped[5]
            assert rows[1][3] != stopped[3] and rows[1][1] == "completed"
            act("shot", output / "重试完成.png")
            report = dict(provider=provider, model=model, endpoint=endpoint,
                binary_sha256=hashlib.sha256(BINARY.read_bytes()).hexdigest(),
                requests=2, partial_chars=len(stopped[2]), answer_chars=len(rows[1][2]), original_preserved=True,
                stopped_run=stopped[0], retry_run=rows[1][0], usage=final["usage"],
                integrity=db.execute("PRAGMA integrity_check").fetchone()[0])
            (output/"停止与重试.json").write_text(json.dumps(report,ensure_ascii=False,indent=2))

        try:
            act("wait", "全图")
            act("wait", "输入问题")
            time.sleep(1)
            if stop_retry:
                check_stop_retry()
                return
            root = submit("苔原驯鹿的鼻腔为什么能减少呼吸时的热量和水分损失？请简短解释。")
            current = root
            records = [root]
            for question in ["这种交换有什么用？", "那为什么冬天更重要？"]:
                card = ("--within", "canvas.entrance.map.turn." + current["turn"])
                try:
                    act(*card, "press", "选句追问")
                except subprocess.CalledProcessError:
                    act("wait", "回答原句")
                body = current["answer"]
                # Choose an actual unique passage in the received response. Preserve its punctuation.
                index = next((body.index(word) for word in ["热量", "水分", "呼吸"] if word in body), 0)
                for width in (8, 16, 32, 64, len(body)):
                    quote = body[max(0, index - width // 2):index + width]
                    if body.count(quote) == 1:
                        break
                act("select", "回答原句", quote)
                try:
                    act("press", "用所选片段追问")
                except subprocess.CalledProcessError:
                    act("wait", "输入问题")
                current = submit(question)
                current["selected_from_parent"] = quote
                records.append(current)
            messages = json.loads(current["request_body_json"])["messages"]
            assert any(root["question"] in m["content"] for m in messages)
            assert messages[-1]["content"] == current["question"]
            act("shot", output / "连续追问.png")
            report = dict(provider=provider, model=model, binary_sha256=hashlib.sha256(BINARY.read_bytes()).hexdigest(),
                          commit=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip(),
                          records=records)
            (output / "native.json").write_text(json.dumps(report, ensure_ascii=False, indent=2))
        except Exception:
            state = db.execute("SELECT status,terminal_reason FROM generation_run ORDER BY rowid").fetchall()
            print("Window PID", app.pid, "exit status", app.poll(), "run states", state, flush=True)
            raise
        finally:
            db.close()
            app.terminate()
            app.wait(timeout=15)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--provider", required=True, choices=["cli", "deepseek"])
    parser.add_argument("--model", required=True)
    parser.add_argument("--stop-retry", action="store_true", help="停止真实首段，重试一次并核对两个版本。")
    args = parser.parse_args()
    walk(args.output.resolve(), args.provider, args.model, args.stop_retry)
