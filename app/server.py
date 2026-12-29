"""Private Cloud SOC lab web application. No real user accounts or secrets in logs."""
import hmac
import json
import os
import re
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

import psycopg

TOKEN = os.environ["LAB_LOGIN_TOKEN"]
DB = {"host": os.environ.get("DB_HOST", "postgres"), "dbname": "soclab", "user": "socapp", "password": os.environ["DB_PASSWORD"], "connect_timeout": 3}

HOME = b'''<!doctype html><html lang="fr"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>SOC Cloud Lab</title><style>body{font:16px system-ui;background:#f3f6fa;color:#132238;max-width:560px;margin:64px auto;padding:24px}form{background:white;padding:24px;border:1px solid #dbe3ed;border-radius:10px}label{display:block;margin:12px 0 6px}input,button{box-sizing:border-box;width:100%;padding:10px}button{margin-top:18px;background:#1763a6;color:white;border:0;border-radius:5px}output{display:block;margin-top:16px}</style><h1>SOC Cloud Lab</h1><p>Authentification de laboratoire</p><form id="login"><label for="u">Utilisateur</label><input id="u" value="lab-user" required><label for="p">Jeton de test</label><input id="p" type="password" required><button>Connexion</button><output id="result"></output></form><script>document.querySelector('form').addEventListener('submit',async(e)=>{e.preventDefault();let r=await fetch('/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({username:document.querySelector('#u').value,password:document.querySelector('#p').value})});document.querySelector('#result').textContent=r.ok?'Connexion reussie':r.status===401?'Connexion refusee':'Service indisponible';document.querySelector('#p').value=''})</script></html>'''


def event(kind, **fields):
    print(json.dumps({"event": kind, "epoch": int(time.time()), **fields}, separators=(",", ":")), flush=True)


def safe_name(value):
    if not isinstance(value, str) or not re.fullmatch(r"[A-Za-z0-9_.-]{1,48}", value):
        return "invalid-user"
    return value


def verify_login(username, secret):
    return username == "lab-user" and isinstance(secret, str) and hmac.compare_digest(secret.encode("utf-8"), TOKEN.encode("utf-8"))


def record(username, source, outcome):
    with psycopg.connect(**DB) as conn:
        conn.execute("INSERT INTO login_audit (username, source_ip, outcome) VALUES (%s, %s, %s)", (username, source, outcome))


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    server_version = "SOCLab"
    sys_version = ""

    def setup(self):
        super().setup()
        self.connection.settimeout(8)

    def log_message(self, *_args):
        # Avoid logging raw query strings or request bodies.
        pass

    def response(self, status, payload, content_type="application/json"):
        if isinstance(payload, dict):
            payload = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        path = urlparse(self.path).path
        if path == "/":
            self.response(200, HOME, "text/html; charset=utf-8")
        elif path == "/healthz":
            self.response(200, {"status": "ok"})
        elif path == "/readyz":
            try:
                with psycopg.connect(**DB) as conn:
                    conn.execute("SELECT 1 FROM login_audit LIMIT 1")
                self.response(200, {"database": "ready"})
            except psycopg.Error:
                self.response(503, {"database": "unavailable"})
        else:
            event("http_not_found", source_ip=self.client_address[0], status=404)
            self.response(404, {"error": "not found"})

    def do_POST(self):
        if urlparse(self.path).path != "/login":
            self.response(404, {"error": "not found"})
            return
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 1 <= size <= 2048 or self.headers.get_content_type() != "application/json":
                raise ValueError
            data = json.loads(self.rfile.read(size))
            if not isinstance(data, dict):
                raise ValueError
        except (ValueError, UnicodeError, TimeoutError):
            self.response(400, {"error": "invalid request"})
            return
        username = safe_name(data.get("username"))
        source = self.client_address[0]
        success = verify_login(username, data.get("password"))
        result = "success" if success else "failure"
        try:
            record(username, source, result)
        except psycopg.Error:
            event("database_error", operation="login_audit", source_ip=source)
            self.response(503, {"error": "service unavailable"})
            return
        event("login", username=username, source_ip=source, outcome=result, status=200 if success else 401)
        self.response(200 if success else 401, {"status": result})


if __name__ == "__main__":
    event("startup", port=8080)
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
