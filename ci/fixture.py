"""Loopback-only Android fixtures. No real account, server or agent."""

import hashlib
import json
import secrets
import ssl
import subprocess
import time
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Lock, Thread
from urllib.parse import parse_qs, urlsplit


PAGE = b"""<!doctype html>
<html lang="en"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Hermes Go CI</title>
<body><h1>WEBUI_READY</h1><p id="title"></p><textarea id="msg"></textarea>
<script>
  window.__HERMES_CONFIG__ = {};
  window.__HERMES_WEBUI_BUNDLE_VERSION__ = 'fixture';
  const S = {session: null, activeProfile: 'default'};
  async function loadSession(id) {
    const response = await fetch('/api/fixture/open?session_id=' + encodeURIComponent(id));
    if (!response.ok) throw Error('Unknown test session');
    S.session = (await response.json()).session;
    document.getElementById('title').textContent = S.session.title;
  }
</script></body></html>"""
SESSION = {"session_id": "preview", "title": "Preview session", "profile": "default"}
STREAM = "preview-stream"
IMAGE = Path(__file__).resolve().parents[1].joinpath("assets/hermes_go.png").read_bytes()
MEDIA_PATH = "/tmp/fixture/cache/generated/images/preview_01.png"
SNAP = hashlib.sha256(IMAGE).hexdigest()
TOKENS = ("ME", "DIA:" + MEDIA_PATH, "\n\nHermes ", "bridge ", "OK")
MODEL_DATA = dict(active_provider="custom:fixture", default_model="standard", groups=[
    dict(provider="Preview", provider_id="custom:fixture",
         models=[dict(id="standard", label="Standard")],
         extra_models=[dict(id="extra", label="Extended")]),
    dict(provider="Second", provider_id="second", models=[dict(id="standard", label="Other Standard")]),
])


def ephemeral_certificate():
    # Retain only the TLS context and fingerprint. The key never enters
    # the source checkout, workflow logs or uploaded test artifacts.
    with TemporaryDirectory() as tmp:
        cert = Path(tmp, 'fixture.pem')
        key = Path(tmp, 'key.pem')
        subprocess.run([
            'openssl', 'req', '-new', '-x509', '-newkey', 'rsa:2048',
            '-nodes', '-sha256', '-days', '1', '-subj', '/CN=127.0.0.1',
            '-addext', 'subjectAltName=IP:127.0.0.1',
            '-addext', 'basicConstraints=critical,CA:FALSE',
            '-addext', 'keyUsage=critical,digitalSignature,keyEncipherment',
            '-addext', 'extendedKeyUsage=serverAuth',
            '-keyout', key, '-out', cert,
        ], check=True, timeout=15, stderr=subprocess.PIPE)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        der = ssl.PEM_cert_to_DER_cert(cert.read_text(encoding='ascii'))
        return context, hashlib.sha256(der).hexdigest()


class Fixture(ThreadingHTTPServer):
    def __init__(self, port, *, secure=False):
        self.secure = secure
        self.created = self.finished = False
        self.voices = 0
        self.voice_name = ''
        self.clip = None
        self.replays = 0
        self.model = "standard"
        self.provider = "custom:fixture"
        self.counts = dict(sends=0, loads=0, watches=0, opened=0, logins=0, writes=0, auth_checks=0, images=0, snapshots=0)
        self.lock = Lock()
        self.password = secrets.token_hex(8)
        self.cookie = 'hermes_go_fixture=demo'
        self.csrf = secrets.token_hex(32)
        if secure:
            self.rotate_certificate()
            self.cookie = 'hermes_session=' + secrets.token_hex(32)
        super().__init__(('127.0.0.1', port), Handler)

    def rotate_certificate(self):
        self.context, self.fingerprint = ephemeral_certificate()

    def get_request(self):
        connection, address = super().get_request()
        if self.secure:
            connection.settimeout(8)
            connection = self.context.wrap_socket(connection, server_side=True)
        return connection, address

    def stats(self):
        with self.lock:
            return self.counts.copy()


@contextmanager
def serving(port, *, secure=False):
    with Fixture(port, secure=secure) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield server
        finally:
            server.shutdown()
            thread.join(timeout=10)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass  # Never log request content, headers or query parameters.

    def reply(self, payload, status=200, *, set_cookie=False):
        shell = isinstance(payload, bytes)
        body = payload if shell else json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8" if shell else "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if set_cookie:
            suffix = "; Secure" if self.server.secure else ""
            self.send_header("Set-Cookie", self.server.cookie + "; Path=/; SameSite=Strict; HttpOnly" + suffix)
        self.end_headers()
        self.wfile.write(body)

    def demo(self):
        return self.server.cookie in self.headers.get("Cookie", "").split("; ")

    def do_GET(self):
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        if url.path == "/":
            if not self.server.secure:
                return self.reply(PAGE, set_cookie=True)
            if not self.demo():
                self.send_response(302)
                self.send_header("Location", "/login")
                self.end_headers()
                return
            # Match the inline config in upstream/webui/static/index.html.
            config = b'{maxUploadBytes:1048576,csrfToken:"' + self.server.csrf.encode() + b'",imgSrcExtra:[]}'
            return self.reply(PAGE.replace(b"__HERMES_CONFIG__ = {};", b"__HERMES_CONFIG__=" + config + b";"))
        if url.path == "/login":
            return self.reply(b'<!doctype html><form id="login-form"></form>')
        if url.path == "/health":
            return self.reply(self.server.stats())
        if url.path == "/api/auth/status":
            with self.server.lock:
                self.server.counts["auth_checks"] += 1
            return self.reply({"auth_enabled": True, "logged_in": self.demo(),
                               "password_auth_enabled": True, "passwordless_enabled": False,
                               "oidc_enabled": False, "passkeys_enabled": False})
        if not self.demo():
            return self.reply({"error": "Fixture cookie missing"}, 401)
        if (url.path == "/api/file/raw" and self.server.clip and
                query.get("session_id") == [SESSION["session_id"]] and query.get("path") == [self.server.voice_name]):
            self.server.replays += 1
            self.send_response(200)
            self.send_header("Content-Type","audio/mp4")
            self.send_header("Content-Length", str(len(self.server.clip)))
            self.end_headers()
            self.wfile.write(self.server.clip)
            return
        if url.path == "/api/transcribe/capability":
            return self.reply({"ok":True, "available":True, "provider":"local"})
        if url.path == "/api/skills/usage":
            return self.reply(dict(total_invocations=12, unique_skills_used=1,
                                   usage={"research": dict(use_count=10, view_count=2, patch_count=0)}))
        if url.path == "/api/insights":
            from datetime import date, timedelta
            days = int(query['days'][0])
            daily = []
            for i in reversed(range(days)):
                n = (i * 17 + 7) % 23 + 3
                daily.append(dict(date=str(date.today()-timedelta(days=i)), input_tokens=n*800,
                                  output_tokens=n*200, total_tokens=n*1000, cache_read_tokens=n*400,
                                  cost=n*.003))
            t = sum(r['total_tokens'] for r in daily)
            models = [dict(model=name, total_tokens=t*k//10, input_tokens=t*k*8//100,
                           output_tokens=t*k*2//100, cost=t*k*.0000003, sessions=days,
                           cache_hit_percent=50) for name, k in [('Standard', 7), ('Extended', 3)]]
            return self.reply(dict(total_sessions=days*2, total_messages=days*9,
                total_input_tokens=t*8//10, total_output_tokens=t*2//10, total_tokens=t,
                total_cache_read_tokens=t*4//10, total_cache_hit_percent=50, total_cost=t*.000003,
                period_days=days, daily_tokens=daily, models=models,
                activity_by_hour=[dict(hour=i, sessions=sum(j%15+7 == i for j in range(days*2))) for i in range(24)],
                activity_by_day=[dict(day=d, sessions=sum((date.today()-timedelta(days=j)).weekday()==i for j in range(days))*2)
                                 for i,d in enumerate('Mon Tue Wed Thu Fri Sat Sun'.split())]))
        if url.path == "/api/models":
            return self.reply(MODEL_DATA)
        if url.path == "/api/models/live" and query.get("provider") == ["custom:fixture"]:
            return self.reply({"models": [{"id": "live", "label": "Live Model"}]})
        if url.path == "/api/sessions":
            return self.reply({"sessions": [SESSION, dict(SESSION, session_id="alpha", title="Research A", active_stream_id="alpha-stream", is_streaming=True)] if self.server.created else [],
                               "active_profile": "default"})
        if (url.path == "/api/chat/stream" and query.get("stream_id") == [STREAM]
                and self.server.counts["sends"]):
            return self.stream()
        if query.get("session_id") == [SESSION["session_id"]] and self.server.created:
            if url.path == "/api/media" and query.get("path") == [MEDIA_PATH]:
                if "snap" in query and query["snap"] != [SNAP]:
                    return self.reply({"error": "Unknown snapshot"}, 404)
                with self.server.lock:
                    self.server.counts["images"] += 1
                    if "snap" in query:
                        self.server.counts["snapshots"] += 1
                self.send_response(200)
                self.send_header("Content-Type", "image/png")
                self.send_header("Content-Length", str(len(IMAGE)))
                self.end_headers()
                return self.wfile.write(IMAGE)
            if url.path == "/api/fixture/open":
                with self.server.lock:
                    self.server.counts["opened"] += 1
                return self.reply({"session": SESSION})
            if url.path in ("/api/session", "/api/session/status"):
                with self.server.lock:
                    if url.path == "/api/session":
                        self.server.counts["loads"] += 1
                    messages = []
                    if self.server.counts["sends"]:
                        messages.append({"role": "user", "content": "检查 Login 方法", "attachments":[self.server.voice_name] if self.server.voice_name else []})
                    if self.server.finished:
                        messages.extend([{"role":"assistant","content":"","tool_calls":[
                            {"id":"shell1","function":{"name":"terminal","arguments":json.dumps({"command":"pwd"})}}]},
                            {"role":"tool","tool_call_id":"shell1","content":"/workspace/demo"}])
                        messages.append({"role": "assistant", "content": "".join(TOKENS),
                                         "_media_snapshots": {MEDIA_PATH: SNAP}})
                    running = self.server.counts["sends"] and not self.server.finished
                row = dict(SESSION, messages=messages, active_stream_id=STREAM if running else None,
                           model=self.server.model, model_provider=self.server.provider)
                if self.server.finished:
                    row.update(input_tokens=1234, output_tokens=266, cache_read_tokens=800, cache_write_tokens=10)
                return self.reply(row if url.path.endswith("/status") else {"session": row})
        self.reply({"error": "Unknown fixture route"}, 404)

    def do_POST(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if self.path == "/api/upload":
                import re
                if not self.demo() or not 0 < length < 2001000:
                    raise ValueError
                payload = self.rfile.read(length)
                match = re.search(rb'filename="(go-voice-\d+-\d+\.m4a)"',payload)
                if not match or b'name="session_id"\r\n\r\npreview' not in payload:
                    raise ValueError
                self.server.voice_name = match[1].decode()
                self.server.clip = payload[match.end():].split(b'\r\n\r\n',1)[1].rsplit(b'\r\n--',1)[0]
                if b'ftyp' not in self.server.clip:
                    raise ValueError
                return self.reply(dict(filename=self.server.voice_name,path='/fixture/'+self.server.voice_name,
                                       mime='audio/mp4',size=len(self.server.clip),is_image=False))
            if self.path == "/api/transcribe":
                if not self.demo() or (self.server.secure and self.headers.get("X-Hermes-CSRF-Token") != self.server.csrf):
                    return self.reply({"error":"Unauthenticated"},403)
                if not 0 < length < 1001000 or "multipart/form-data" not in self.headers.get("Content-Type",""):
                    raise ValueError
                payload = self.rfile.read(length)
                if not all(part in payload for part in [b'name="file"', b'voice.m4a', b'ftyp', b'mdat', b'moov']):
                    raise ValueError
                self.server.voices += 1
                print("Verified authenticated M4A upload", length, flush=True)
                if self.server.secure and self.server.voices == 1:
                    return self.reply({"error":"Retry fixture"},503)
                return self.reply({"ok":True,"transcript":"检查 Login 方法"})
            if not 0 < length <= 4096:
                raise ValueError
            request = json.loads(self.rfile.read(length))
            if not isinstance(request, dict):
                raise ValueError
        except ValueError:
            return self.reply({"error": "Invalid fixture request"}, 400)
        if self.server.secure and self.path == "/api/auth/login":
            if request.get("password") != self.server.password:
                return self.reply({"error": "Invalid fixture password"}, 401)
            with self.server.lock:
                self.server.counts["logins"] += 1
            return self.reply({"ok": True}, set_cookie=True)
        if not self.demo():
            return self.reply({"error": "Fixture cookie missing"}, 401)
        if self.server.secure:
            if self.headers.get("X-Hermes-CSRF-Token") != self.server.csrf:
                return self.reply({"error": "Missing or incorrect CSRF token"}, 403)
            with self.server.lock:
                self.server.counts["writes"] += 1
        if self.path in ("/api/session/new", "/api/session/update"):
            if self.path == "/api/session/update" and request.get("session_id") != SESSION["session_id"]:
                return self.reply({"error": "Expected current session"}, 400)
            if self.server.secure:
                expected = "extra" if self.path.endswith("new") else "live"
                if request.get("model") != expected or request.get("model_provider") != self.server.provider:
                    return self.reply({"error": "Incorrect model selection"}, 400)
                self.server.model = expected
            self.server.created = True
            return self.reply({"session": dict(SESSION, model=self.server.model, model_provider=self.server.provider)})
        if (self.path == "/api/chat/start" and self.server.created
                and request.get("session_id") == SESSION["session_id"]
                and request.get("message") == "检查 Login 方法"):
            if not self.server.secure and (not self.server.voice_name or request.get("attachments",[{}])[0].get("name") != self.server.voice_name):
                return self.reply({"error":"Expected voice attachment"},400)
            if self.server.secure and not self.headers.get("Idempotency-Key"):
                return self.reply({"error": "Missing send key"}, 400)
            if self.server.secure and (request.get("model") != self.server.model or
                                       request.get("model_provider") != self.server.provider):
                return self.reply({"error": "Send route differs from chosen model"}, 400)
            with self.server.lock:
                self.server.counts["sends"] += 1
                self.server.finished = False
            return self.reply({"session_id": SESSION["session_id"], "stream_id": STREAM})
        self.reply({"error": "Expected fixture greeting"}, 400)

    def stream(self):
        with self.server.lock:
            self.server.counts["watches"] += 1
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        frames = []
        for name, args in [('skill_view', {'name':'coding-agent'}), ('read_file', {'path':'README.md'}), ('terminal',{'command':'pwd'})]:
            frames.append(('tool', dict(name=name,args=args)))
            frames.append(('tool_complete',dict(name=name,args=args,duration=0.12,is_error=False)))
        frames.extend(("token", {"text": token}) for token in TOKENS)
        frames.append(("done", {"session": SESSION}))
        try:
            for seq, (event, payload) in enumerate(frames, 1):
                if event == "done":
                    with self.server.lock:
                        self.server.finished = True
                frame = f"id: {STREAM}:{seq}\nevent: {event}\ndata: {json.dumps(payload)}\n\n"
                self.wfile.write(frame.encode())
                self.wfile.flush()
                if event != "done":
                    time.sleep(16 if event=="tool" and payload["name"]=="terminal" and not self.server.secure else 0.12)
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    with Fixture(8787) as server:
        server.serve_forever()
