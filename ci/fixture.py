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
TOKENS = ("Hermes ", "bridge ", "OK")


class Fixture(ThreadingHTTPServer):
    def __init__(self, port, *, secure=False):
        self.secure = secure
        self.created = self.finished = False
        self.counts = dict(sends=0, loads=0, watches=0, opened=0, logins=0, writes=0, auth_checks=0)
        self.lock = Lock()
        self.password = secrets.token_hex(8)
        self.cookie = 'hermes_go_fixture=demo'
        self.csrf = secrets.token_hex(32)
        if secure:
            self.rotate_certificate()
            self.cookie = 'hermes_session=' + secrets.token_hex(32)
        super().__init__(('127.0.0.1', port), Handler)

    def rotate_certificate(self):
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
            self.context = context
            der = ssl.PEM_cert_to_DER_cert(cert.read_text(encoding='ascii'))
            self.fingerprint = hashlib.sha256(der).hexdigest()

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
        if url.path == "/api/sessions":
            return self.reply({"sessions": [SESSION] if self.server.created else [],
                               "active_profile": "default"})
        if (url.path == "/api/chat/stream" and query.get("stream_id") == [STREAM]
                and self.server.counts["sends"]):
            return self.stream()
        if query.get("session_id") == [SESSION["session_id"]] and self.server.created:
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
                        messages.append({"role": "user", "content": "hello"})
                    if self.server.finished:
                        messages.append({"role": "assistant", "content": "".join(TOKENS)})
                    running = self.server.counts["sends"] and not self.server.finished
                row = dict(SESSION, messages=messages, active_stream_id=STREAM if running else None)
                return self.reply(row if url.path.endswith("/status") else {"session": row})
        self.reply({"error": "Unknown fixture route"}, 404)

    def do_POST(self):
        try:
            length = int(self.headers.get("Content-Length", "0"))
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
        if self.path == "/api/session/new":
            self.server.created = True
            return self.reply({"session": SESSION})
        if (self.path == "/api/chat/start" and self.server.created
                and request.get("session_id") == SESSION["session_id"]
                and request.get("message") == "hello"):
            if self.server.secure and not self.headers.get("Idempotency-Key"):
                return self.reply({"error": "Missing send key"}, 400)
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
        frames = [("token", {"text": token}) for token in TOKENS]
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
                    time.sleep(0.12)
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    with Fixture(8787) as server:
        server.serve_forever()
