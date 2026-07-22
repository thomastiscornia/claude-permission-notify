#!/usr/bin/env python3
"""
claude-permission-notify — listener local (Mac).

Recibe eventos de los hooks de Claude Code que corren en el VPS (llegan por un
tunel SSH inverso) y escribe el estado de cada sesion en disco.

NO muestra notificaciones: de eso se encarga el modulo de Hammerspoon, que vigila
el directorio de estados. Asi hay una sola app pidiendo permisos a macOS.

API:
  GET /event?session=<id>&project=<nombre>&state=<estado>&msg=<texto>

Estados: working | pretool | idle | attention | end
Config por variables de entorno: CPN_PORT, CPN_HOME
"""
import json
import os
import re
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs, unquote

HOST = "127.0.0.1"
PORT = int(os.environ.get("CPN_PORT", "8787"))
BASE = os.path.expanduser(os.environ.get("CPN_HOME", "~/.claude-permission-notify"))
SESSIONS = os.path.join(BASE, "sessions")

os.makedirs(SESSIONS, exist_ok=True)


def safe_id(s):
    """Sanitiza el session id para usarlo como nombre de archivo."""
    return re.sub(r"[^A-Za-z0-9_.-]", "_", s or "unknown")[:80]


def write_state(session, project, state, msg):
    path = os.path.join(SESSIONS, safe_id(session) + ".json")
    data = {"project": project or "sesion", "state": state,
            "msg": msg or "", "ts": time.time()}
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f)
    os.replace(tmp, path)  # escritura atomica


def remove_state(session):
    try:
        os.remove(os.path.join(SESSIONS, safe_id(session) + ".json"))
    except FileNotFoundError:
        pass


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass  # sin ruido en los logs

    def do_GET(self):
        try:
            q = parse_qs(urlparse(self.path).query)
            session = (q.get("session") or ["unknown"])[0]
            project = unquote((q.get("project") or [""])[0])
            state = (q.get("state") or ["working"])[0]
            msg = unquote((q.get("msg") or [""])[0])

            if state == "end":
                remove_state(session)
            else:
                write_state(session, project, state, msg)

            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
        except Exception as e:
            self.send_response(500)
            self.end_headers()
            self.wfile.write(str(e).encode())


if __name__ == "__main__":
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
