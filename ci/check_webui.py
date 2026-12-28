"""Run the app bridge against the pinned WebUI without a model or user data."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from threading import Thread


ROOT = Path(__file__).resolve().parents[1]


def check(home):
    node = shutil.which("node")
    if not node:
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
    os.chdir(home)
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(ROOT / "upstream" / "webui"))
    # Import the actual request handlers, without the production boot sequence.
    from server import QuietHTTPServer, Handler

    with QuietHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            url = f"http://127.0.0.1:{server.server_port}/"
            subprocess.run(
                [node, "ci/check_webui.cjs", url], cwd=ROOT,
                env=env, check=True, timeout=45,
            )
        finally:
            server.shutdown()
            thread.join(5)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="hermes-go-contract-") as directory:
        try:
            check(Path(directory))
        finally:
            os.chdir(ROOT)
