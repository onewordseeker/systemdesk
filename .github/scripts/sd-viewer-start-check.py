#!/usr/bin/env python3
"""Starts the SystemDesk Viewer (a debug build) against a stand-in portal: the window opens, a second Connect link
becomes a second tab of the same window, and the page and the window talk both ways. Run from the repository root."""

import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

PORT = 8765
# says which computer it is for, then waits for go(), like the portal's own page
PAGE = b"""<!doctype html><meta charset="utf-8"><body>stand-in portal<script>
const ticket = location.hash.slice(1);
if (ticket) {
  window.sdmShell = { go() { fetch('/went?' + ticket); }, active() {}, key() {} };
  window.ipc.postMessage(JSON.stringify({ cmd: 'computer', device: ticket, name: 'OFFICE-PC-0' + ticket[0] }));
}
</script>"""

went = set()


class Portal(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path.startswith("/went?"):
            went.add(self.path.split("?", 1)[1])
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(PAGE)

    def log_message(self, *args):
        pass


def wait_for(ticket, failure):
    end = time.time() + 90
    while time.time() < end:
        if ticket in went:
            return
        time.sleep(0.5)
    sys.exit(f"FAIL: {failure}")


def main():
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Portal)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    name = "SystemDeskViewer.exe" if os.name == "nt" else "SystemDeskViewer"
    viewer = str(Path("sd-viewer/target/debug", name).resolve())
    env = dict(os.environ, SD_VIEWER_PORTAL=f"http://127.0.0.1:{PORT}")
    first, second = "1" + "a" * 31, "2" + "b" * 31

    window = subprocess.Popen([viewer, f"systemdesk://connect?session_token={first}"], env=env)
    try:
        wait_for(first, "the first tab did not load, or the page and the window do not talk")
        other = subprocess.run([viewer, f"systemdesk://connect?session_token={second}"], env=env, timeout=30)
        if other.returncode != 0:
            sys.exit(f"FAIL: the second start ended with {other.returncode}")
        wait_for(second, "the second link did not become a tab")
        if window.poll() is not None:
            sys.exit("FAIL: the window closed")
    finally:
        window.kill()
    print("OK: one window, two tabs, the page and the window talk both ways")


if __name__ == "__main__":
    main()
