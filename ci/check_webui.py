"""Run the app bridge against the pinned WebUI without a model or user data."""

import base64
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from threading import Thread


ROOT = Path(__file__).resolve().parents[1]


def check(home, *, private=False):
    node = shutil.which("node")
    if not private and not node:
        raise RuntimeError("Node.js 22 or newer is required")
    # Do not inherit proxy, agent, model, account, or state configuration.
    allowed = {"SYSTEMROOT", "COMSPEC", "WINDIR", "PATH", "PATHEXT",
               "PROCESSOR_ARCHITECTURE", "NUMBER_OF_PROCESSORS"}
    env = {k: v for k, v in os.environ.items() if k.upper() in allowed}
    for name in ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "TMP", "TEMP"):
        env[name] = str(home)
    env.update(
        HERMES_HOME=str(home / ".hermes"),
        HERMES_WEBUI_STATE_DIR=str(home / "webui"),
        HERMES_WEBUI_HOST="127.0.0.1",
        HERMES_WEBUI_TEST_NETWORK_BLOCK="1",
        HERMES_WEBUI_AGENT_DIR=str(home / "empty-agent"),
        HERMES_WEBUI_DEFAULT_WORKSPACE=str(home / "workspace"),
        NO_PROXY="*",
        PYTHONDONTWRITEBYTECODE="1",
    )
    os.environ.clear()
    os.environ.update(env)
    (home / "workspace").mkdir()
    preview = home / ".hermes" / "cache" / "generated" / "images" / "preview_01.png"
    preview.parent.mkdir(parents=True)
    shutil.copyfile(ROOT / "assets" / "hermes_go.png", preview)
    image_path = base64.b64encode(preview.as_posix().encode()).decode("ascii")
    # Production boot creates this directory before session/update saves.
    (home / "webui" / "sessions").mkdir(parents=True)
    os.chdir(home)
    sys.dont_write_bytecode = True
    if private:
        from fixture import ephemeral_certificate
        context, fingerprint = ephemeral_certificate()
        # Only the local test client supplies an ephemeral password via stdin.
        password = sys.stdin.readline().strip()
        if len(password) != 64:
            raise RuntimeError("Expected local test credentials")
        os.environ["HERMES_WEBUI_PASSWORD"] = password
    sys.path.insert(0, str(ROOT / "upstream" / "webui"))
    # Import the actual request handlers, without the production boot sequence.
    from server import QuietHTTPServer, Handler
    # This fixture has no agent installed. Supply only its skill inventory;
    # the real WebUI still reads and aggregates the temporary usage file.
    from api import routes
    skills = home / ".hermes" / "skills"
    skills.mkdir(parents=True, exist_ok=True)
    (skills / ".usage.json").write_text(
        '{"preview":{"use_count":3,"view_count":1,"patch_count":1}}', encoding="utf-8")
    routes._skills_list_from_dir = lambda directory: {"skills": [{"name": "preview"}]}

    with QuietHTTPServer(("127.0.0.1", 0), Handler) as server:
        if private:
            server.socket = context.wrap_socket(server.socket, server_side=True)
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            if private:
                print(f"READY {server.server_port} {fingerprint} {image_path}", flush=True)
                sys.stdin.readline()
                return
            url = f"http://127.0.0.1:{server.server_port}/"
            subprocess.run(
                [node, "ci/check_webui.cjs", url, image_path], cwd=ROOT,
                env=env, check=True, timeout=45,
            )
        finally:
            server.shutdown()
            thread.join(5)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="hermes-go-contract-") as directory:
        try:
            check(Path(directory), private="--private" in sys.argv[1:])
        finally:
            os.chdir(ROOT)
