"""Single-user development workspace for the 2.0 beta. No production imports."""
import argparse
from contextlib import closing
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import hmac
import json
import os
from pathlib import Path
import secrets
import sqlite3

COLLECTIONS = ("areas", "projects", "tasks", "sessions", "segments", "breaks", "activities", "intervals")
MAX_BYTES = 16 * 1024 * 1024


def validate(data):
    # Refuse snapshots in the legacy database format, unversioned clients and
    # incomplete documents. The server stores only the exported v2 JSON model.
    try:
        doc = json.loads(data.decode("utf-8"))
    except (ValueError, RecursionError):
        return False
    if not isinstance(doc, dict) or set(doc) != set(COLLECTIONS) | {"version"} or doc["version"] != 2:
        return False
    for name in COLLECTIONS:
        if not isinstance(doc[name], list):
            return False
        if any(not isinstance(item, dict) for item in doc[name]):
            return False
    return True


class API(BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(12)

    def log_message(self, *args):
        pass

    def reply(self, status, body=b"", revision=None):
        self.send_response(status)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Type", "application/json")
        if revision is not None:
            self.send_header("ETag", f'"{revision}"')
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            return self.reply(200, b'{"service":"thruflow-beta","version":2}')
        self.workspace(False)

    def do_PUT(self):
        self.workspace(True)

    def workspace(self, writing):
        if self.path != "/v2/workspace":
            return self.reply(404)
        if not hmac.compare_digest(self.headers.get("Authorization", "").encode(), self.server.authorization):
            return self.reply(401)
        if writing:
            length = self.headers.get("Content-Length", "")
            if not length.isascii() or not length.isdigit() or len(length) > 8 or int(length) > MAX_BYTES:
                return self.reply(413)
            incoming = self.rfile.read(int(length))
            if len(incoming) != int(length) or not validate(incoming):
                return self.reply(422)

        with closing(sqlite3.connect(self.server.path)) as db, db:
            db.execute("BEGIN IMMEDIATE" if writing else "BEGIN")
            row = db.execute("SELECT revision, document FROM workspace WHERE id=1").fetchone()
            revision, body = row if row else (0, self.server.empty)
            if writing:
                if self.headers.get("If-Match") != f'"{revision}"':
                    return self.reply(412)
                revision += 1
                body = incoming
                db.execute("INSERT OR REPLACE INTO workspace VALUES(1, ?, ?)", (revision, body))
        self.reply(200, b"{}" if writing else body, revision)


def create_server(directory, port):
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    token_file = directory / "client-token"
    if not token_file.exists():
        with open(token_file, "x", encoding="ascii", opener=lambda p, f: os.open(p, f, 0o600)) as f:
            f.write(secrets.token_urlsafe(32))
    token = token_file.read_text(encoding="ascii").strip()
    if len(token) < 32:
        raise ValueError("Invalid beta token")
    path = directory / "workspace.sqlite"
    with closing(sqlite3.connect(path)) as db:
        db.execute("CREATE TABLE IF NOT EXISTS workspace(id INTEGER PRIMARY KEY CHECK (id=1), "
                   "revision INTEGER NOT NULL, document BLOB NOT NULL)")
    server = ThreadingHTTPServer(("127.0.0.1", port), API)
    server.authorization = b"Bearer " + token.encode("ascii")
    server.path = path
    server.empty = json.dumps({"version": 2, **{key: [] for key in COLLECTIONS}}).encode()
    return server


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", default=8272, type=int)
    parser.add_argument("--directory", type=Path,
                        default=Path.home() / "Library/Application Support/ThruFlow-Beta-Server")
    args = parser.parse_args()
    os.umask(0o077)
    with create_server(args.directory, args.port) as http:
        http.serve_forever()
