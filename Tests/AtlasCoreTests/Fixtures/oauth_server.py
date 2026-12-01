"""Disposable loopback OAuth issuer. Its only key is generated inside the test directory."""
import base64
import hashlib
import json
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qsl, urlencode, urlsplit

def b64(data):
    return base64.urlsafe_b64encode(data).decode().rstrip("=")

key = sys.argv[1]
client = sys.argv[2]
subprocess.run(["/usr/bin/openssl", "genrsa", "-out", key, "2048"], check=True, stderr=subprocess.DEVNULL)
modulus = subprocess.check_output(["/usr/bin/openssl", "rsa", "-in", key, "-noout", "-modulus"])
n = b64(bytes.fromhex(modulus.decode().strip().split("=")[1]))
scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

class Mock(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, data, kind="application/json", status=200):
        if not isinstance(data, bytes):
            data = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        target = urlsplit(self.path)
        if target.path == "/jwks":
            self.reply({"keys": [{"kty":"RSA", "kid":"mock", "n":n, "e":"AQAB"}]})
        elif target.path == "/authorize":
            q = dict(parse_qsl(target.query))
            self.server.attempt = q
            self.send_response(302)
            self.send_header("Location", q["redirect_uri"] + "?" + urlencode(
                {"state": q["state"], "code":"one+&", "client_id":client}))
            self.end_headers()
        else:
            self.send_error(404)

    def do_POST(self):
        data = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path == "/responses":
            if self.headers.get("Authorization") != "Bearer refreshed" or json.loads(data)["model"] != "mock":
                return self.reply({}, status=403)
            return self.reply(b'data: {"type":"response.output_text.delta","delta":"OK"}\n\ndata: {"type":"response.completed"}\n\n', "text/event-stream")
        form = dict(parse_qsl(data.decode()))
        if form.get("client_id") != client:
            return self.reply({}, status=400)
        if self.path == "/revoke":
            return self.reply({}, status=200 if form.get("token") == "rotated" else 400)
        if self.path != "/token" or form.get("resource") != "https://api.openai.com/v1":
            return self.reply({}, status=400)
        if form.get("grant_type") == "refresh_token":
            if form.get("refresh_token") != "refresh":
                return self.reply({"error":"invalid_grant"}, status=400)
            return self.reply(dict(access_token="refreshed", refresh_token="rotated", expires_in=3600, token_type="Bearer"))
        q = self.server.attempt
        challenge = b64(hashlib.sha256(form["code_verifier"].encode()).digest())
        if (form.get("grant_type"), challenge, form.get("code"), form.get("redirect_uri")) != (
                "authorization_code", q["code_challenge"], "one+&", q["redirect_uri"]):
            return self.reply({}, status=400)
        claims = dict(iss="https://auth.openai.com", sub="mock", aud=client, exp=time.time()+120,
                      nonce=q["nonce"], email="mock@example.invalid")
        jwt = b64(b'{"alg":"RS256","kid":"mock"}') + "." + b64(json.dumps(claims).encode())
        sig = subprocess.check_output(["/usr/bin/openssl","dgst","-sha256","-sign",key],input=jwt.encode())
        self.reply(dict(access_token="expiring", refresh_token="refresh", id_token=jwt+"."+b64(sig),
                        scope=scope, token_type="Bearer", expires_in=1))

server = HTTPServer(("127.0.0.1", 0), Mock)
print(server.server_port, flush=True)
server.serve_forever()
