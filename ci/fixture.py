"""Loopback-only Hermes Go Android smoke-test fixture. No agent or credentials."""

import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock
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
COOKIE = "hermes_go_fixture=demo"
SESSION = {"session_id": "preview", "title": "Preview session", "profile": "default"}
STREAM = "preview-stream"
TOKENS = ("Hermes ", "bridge ", "OK")
COUNTS = dict(sends=0, loads=0, watches=0, opened=0)
LOCK = Lock()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass  # Never log request content, headers or query parameters.

    def reply(self, payload, status=200):
        shell = payload is PAGE
        body = PAGE if shell else json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8" if shell else "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if shell:
            self.send_header("Set-Cookie", COOKIE + "; Path=/; SameSite=Strict; HttpOnly")
        self.end_headers()
        self.wfile.write(body)

    def demo(self):
        return COOKIE in self.headers.get("Cookie", "").split("; ")

    def do_GET(self):
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        if url.path == "/":
            return self.reply(PAGE)
        if url.path == "/health":
            with LOCK:
                counts = COUNTS.copy()
            return self.reply(counts)
        if url.path == "/api/auth/status":
            return self.reply({"auth_enabled": True, "logged_in": self.demo()})
        if not self.demo():
            return self.reply({"error": "Fixture cookie missing"}, 401)
        if url.path == "/api/sessions":
            return self.reply({"sessions": [SESSION] if self.server.created else [],
                               "active_profile": "default"})
        if (url.path == "/api/chat/stream" and query.get("stream_id") == [STREAM]
                and COUNTS["sends"]):
            return self.stream()
        if query.get("session_id") == [SESSION["session_id"]] and self.server.created:
            if url.path == "/api/fixture/open":
                with LOCK:
                    COUNTS["opened"] += 1
                return self.reply({"session": SESSION})
            if url.path in ("/api/session", "/api/session/status"):
                with LOCK:
                    if url.path == "/api/session":
                        COUNTS["loads"] += 1
                    messages = []
                    if COUNTS["sends"]:
                        messages.append({"role": "user", "content": "hello"})
                    if self.server.finished:
                        messages.append({"role": "assistant", "content": "".join(TOKENS)})
                    running = COUNTS["sends"] and not self.server.finished
                row = dict(SESSION, messages=messages, active_stream_id=STREAM if running else None)
                return self.reply(row if url.path.endswith("/status") else {"session": row})
        self.reply({"error": "Unknown fixture route"}, 404)

    def do_POST(self):
        if not self.demo():
            return self.reply({"error": "Fixture cookie missing"}, 401)
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 4096:
                raise ValueError
            request = json.loads(self.rfile.read(length))
            if not isinstance(request, dict):
                raise ValueError
        except ValueError:
            return self.reply({"error": "Invalid fixture request"}, 400)
        if self.path == "/api/session/new":
            self.server.created = True
            return self.reply({"session": SESSION})
        if (self.path == "/api/chat/start" and self.server.created
                and request.get("session_id") == SESSION["session_id"]
                and request.get("message") == "hello"):
            with LOCK:
                COUNTS["sends"] += 1
                self.server.finished = False
            return self.reply({"session_id": SESSION["session_id"], "stream_id": STREAM})
        self.reply({"error": "Expected fixture greeting"}, 400)

    def stream(self):
        with LOCK:
            COUNTS["watches"] += 1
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
                    with LOCK:
                        self.server.finished = True
                frame = f"id: {STREAM}:{seq}\nevent: {event}\ndata: {json.dumps(payload)}\n\n"
                self.wfile.write(frame.encode())
                self.wfile.flush()
                if event != "done":
                    time.sleep(0.12)
        except (BrokenPipeError, ConnectionResetError):
            pass


if __name__ == "__main__":
    with ThreadingHTTPServer(("127.0.0.1", 8787), Handler) as server:
        server.created = server.finished = False
        server.serve_forever()
