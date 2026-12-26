"""Release-window scenario used by living-ui smoke-relation, using the tracked R2 Atlas."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import plistlib
import shutil
import sqlite3
import subprocess
import tempfile
import threading

project = Path(__file__).resolve().parents[1]
app = project / "dist/Living Atlas.app/Contents/MacOS/LivingAtlas"
sample = project / "验证/R2共享画布/样本 Atlas"
ui = project / "Tools/living-ui"
question = "为什么这两个恢复场景可以比较？"
model = "relation-replay"
revised = "修订后的比较说明仅讨论查询条件。"


class Replay(BaseHTTPRequestHandler):
    def do_POST(self):
        data = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path != "/v1/chat/completions" or json.loads(data)["model"] != model:
            self.send_error(400)
            return
        self.server.received.append(data)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for delta, reason in [({"content": "进程结束后，恢复查询条件，再重新请求结果。"}, None), ({}, "stop")]:
            item = {"choices": [{"delta": delta, "finish_reason": reason}]}
            self.wfile.write(("data: " + json.dumps(item) + "\n\n").encode())
        self.wfile.write(b"data: [DONE]\n\n")

    def log_message(self, *_):
        pass


def check(ok, message):
    if not ok:
        raise RuntimeError(message)


def app_preferences():
    result = subprocess.run(["/usr/bin/defaults", "export", "local.livingatlas.mac", "-"], capture_output=True)
    if result.returncode:
        if b"does not exist" in result.stderr:
            return {}
        raise RuntimeError("无法读取正式应用偏好以核对走查隔离")
    return {k: v for k, v in plistlib.loads(result.stdout).items() if not k.startswith("NS")}


def run(out, from_search):
    real_settings = app_preferences()
    binary_hash = hashlib.sha256(app.read_bytes()).hexdigest()
    working = out / "测试 Atlas"
    shutil.copytree(sample, working)
    home = out / "用户环境"
    prefs = home / "Library/Preferences"
    prefs.mkdir(parents=True)
    db = sqlite3.connect((working / "workspace.sqlite").as_uri() + "?mode=ro", uri=True)
    db.row_factory = sqlite3.Row
    edge = db.execute("""SELECT v.* FROM relation_version v JOIN semantic_relation r
        ON r.current_version_id=v.id WHERE v.relation_type='compares' AND r.deleted_at IS NULL""").fetchone()
    quoted = "比较 · 版本 1 · " + edge["explanation"]
    with HTTPServer(("127.0.0.1", 0), Replay) as server:
        server.received = []
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        endpoint = f"http://127.0.0.1:{server.server_port}/v1/chat/completions"
        profile = json.dumps({"endpoint": endpoint, "model": model}).encode()
        (prefs / "local.livingatlas.mac.plist").write_bytes(plistlib.dumps({"modelProfile": profile}))
        def launch():
            return subprocess.Popen([app, "-recentAtlas", working, "-modelProfile", "<" + profile.hex() + ">"],
                                    env={**os.environ, "CFFIXED_USER_HOME": str(home)},
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        def act(*args, optional=False):
            result = subprocess.run([ui, "--pid", str(client.pid), *args], capture_output=True, text=True, timeout=35)
            if optional and result.returncode:
                return None
            if result.returncode:
                raise RuntimeError(result.stderr.strip())
            return json.loads(result.stdout)
        def close():
            if client.poll() is None:
                # Request normal app termination so the canvas saves its camera before reopening.
                subprocess.run(["/usr/bin/swift", "-e",
                    'import AppKit; let id=Int32(ProcessInfo.processInfo.environment["ATLAS_TEST_PID"]!)!; '
                    'if let app=NSRunningApplication(processIdentifier:id), app.bundleIdentifier=="local.livingatlas.mac" '
                    '{ _=app.terminate() }'], env={**os.environ, "ATLAS_TEST_PID": str(client.pid)}, check=True, timeout=15)
                try:
                    client.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    client.terminate()
                    client.wait(timeout=5)
                    raise RuntimeError("测试应用没有正常退出")
        client = launch()
        try:
            act("shortcut", "settings")
            act("wait", "当前服务 · 127.0.0.1 · " + model)
            act("wait", endpoint)
            act("press", "保存配置并返回")
            act("press", "图谱")
            act("shortcut", "fit")
            if from_search:
                def camera():
                    return json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key='view.map.camera'").fetchone()[0])
                def placements():
                    return db.execute("SELECT * FROM placement ORDER BY id").fetchall()
                original_camera, original_placements = camera(), placements()
                act("shortcut", "search")
                act("replace", "搜索文字、代码或记得的关系", "对照")
                act("select-row", "进程恢复实验手册.pdf")
                act("press", "打开来源")
                act("wait", "返回画布")
                check(not any(r["role"] == "AXSheet" for r in act("tree")), "当前版 PDF 未定位到画布入口")
                check(json.loads(db.execute("SELECT value_json FROM workspace_settings WHERE key='view.desktop'").fetchone()[0])["area"] == "全图", "回源离开了画布")
                selected = act("selected")
                check("对照" in selected, "PDF 的系统选区与命中词不符")
                act("shot", out / "PDF命中与返回画布.png")
                act("press", "返回画布")
                act("wait", "图谱")
                check(camera() == original_camera and placements() == original_placements, "返回时画布视口或入口改变")
                act("shortcut", "search")
                act("replace", "搜索文字、代码或记得的关系", "ViewModel")
                act("press", "含历史版本")
                act("select-row", "PDF · 版本 1 · 原文词项匹配")
                act("press", "打开来源")
                act("wait", "返回画布")
                check(any(r["role"] == "AXSheet" for r in act("tree")), "无对应入口的历史版未在临时原件中打开")
                check("ViewModel" in act("selected"), "历史 PDF 的命中词不符")
                act("shot", out / "历史PDF命中与返回画布.png")
                act("press", "返回画布")
                act("wait", "图谱")
                check(camera() == original_camera and placements() == original_placements, "历史回源改变了原来的画布")
                act("shortcut", "search")
                act("replace", "搜索文字、代码或记得的关系", "对照")
                act("select-row", edge["explanation"])
                act("wait", "结合两端依据提问")
                act("shot", out / "00-通过对照找回比较关系.png")
                act("press", "结合两端依据提问")
                act("wait", "收起")
            else:
                act("press", "比较")
                act("press", "就这条关系提问")
            act("press", "本次引用 · 查看关系与两端依据")
            act("wait", "比较 · 版本 1")
            act("shot", out / "01-提交前查看依据.png")
            act("press", "关闭")
            act("type", question)
            act("press", "提交问题")
            act("press", "比较")
            act("replace", "关系说明", revised)
            act("press", "保存说明")
            act("wait", revised)
            revision = db.execute("SELECT current_version_id FROM semantic_relation WHERE id=?", (edge["relation_id"],)).fetchone()[0]
            check(revision != edge["id"], "修改没有产生新版本")
            act("press", "移除连线")
            act("wait", "已移除连线")
            check(db.execute("SELECT deleted_at FROM semantic_relation WHERE id=?", (edge["relation_id"],)).fetchone()[0],
                  "关系仍在画布上")
            act("press", "阅读视图")
            act("press", quoted)
            act("wait", "比较 · 版本 1")
            act("press", "关闭")
            close()
            client = launch()
            act("press", "图谱")
            act("press", quoted)
            act("wait", "比较 · 版本 1")
            labels = {r["label"] for r in act("tree")}
            act("shot", out / "02-移除并重开后查看依据.png")
            act("press", "关闭")
            row = db.execute("""SELECT g.id,g.status,g.material_manifest_json FROM generation_run g
                JOIN inquiry_turn t ON t.id=g.turn_id JOIN content_version q ON q.id=t.question_version_id
                WHERE q.plain_text=? ORDER BY g.rowid DESC LIMIT 1""", (question,)).fetchone()
            check(db.execute("""SELECT count(*) FROM placement p JOIN generation_run g ON g.turn_id=p.turn_id
                WHERE g.id=? AND p.view_id='atlas'""",(row["id"],)).fetchone()[0] == 1, "问题未在当前画布创建入口")
            manifest = json.loads(row["material_manifest_json"])
            materials = manifest["materials"]
            check(row["status"] == "completed" and len(server.received) == 1, "生成次数或结束状态不符")
            wire_hash = hashlib.sha256(server.received[0]).hexdigest()
            check(wire_hash == manifest["request_payload_sha256"], "实际请求与冻结请求不同")
            check([m["selection_kind"] for m in materials] == ["origin", "explicit", "explicit"], "材料角色不符")
            check(materials[0]["source"]["version_id"] == edge["id"], "关系版本不符")
            check(edge["explanation"] in labels and revised not in labels, "重开后关系说明有误")
            for role, material in zip(["from_reference_id","to_reference_id"], materials[1:]):
                ref = db.execute("SELECT content_version_id,quote_snapshot FROM reference_snapshot WHERE id=?",
                                 (edge[role],)).fetchone()
                check(material["source"]["version_id"] == ref[0] and material["provided"]["text"] == ref[1]
                      and ref[1] in labels, "端点版本或原文不匹配")
            check(hashlib.sha256(app.read_bytes()).hexdigest() == binary_hash, "走查期间应用发生了变化，请重新运行")
            close()
            check(real_settings == app_preferences(), "走查覆盖了正式应用的设置")
            isolated = plistlib.loads((prefs / "local.livingatlas.mac.plist").read_bytes())
            check(Path(isolated["recentAtlas"]).resolve() == working.resolve()
                  and json.loads(isolated["lastAPIProfile"])["endpoint"] == endpoint, "未在走查副本保存设置")
            navigation = {"pdf_match":"对照","historical_pdf_match":"ViewModel","restored_camera":original_camera,"unchanged_placements":len(original_placements)} if from_search else {}
            return {"result":"passed", "production_preferences_unchanged":True, **navigation, "entry":"搜索 · 对照" if from_search else "画布关系线", "source":"macOS 发布窗口、辅助功能、独立样本和受控 HTTP 流",
                    "app_sha256":binary_hash, "turn_run":row["id"],
                    "version_1":edge["id"], "version_2":revision, "request_sha256":wire_hash,
                    "materials":[{"version":m["source"]["version_id"], "role":m["selection_kind"],
                                  "quote":m["provided"]["text"]} for m in materials]}
        finally:
            if client.poll() is None:
                client.terminate()
                client.wait(timeout=8)
            server.shutdown()
            thread.join()
            db.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path)
    parser.add_argument("--from-search", action="store_true", help="通过画布搜索找回关系并追问")
    args = parser.parse_args()
    if args.out is None:
        output = Path(tempfile.mkdtemp(prefix="LivingAtlas-Relation-"))
    else:
        output = args.out.resolve()
        check(sample.resolve() not in output.parents, "请指定样本目录之外的新目录")
        output.mkdir(mode=0o700, parents=True, exist_ok=False)
    report = run(output, args.from_search)
    path = output / "运行.json"
    path.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({"result":report["result"], "report":str(path)}, ensure_ascii=False))
