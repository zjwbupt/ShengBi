"""测试用下载服务器：/ok 正常；/cut 每次只发一段就断；/bad 内容错误；/norange 不支持续传；其他 404。"""
import http.server, os, random, re, sys
DATA = random.Random(7).randbytes(3_000_000)
BAD = DATA[:-1] + bytes([DATA[-1] ^ 1])
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_GET(self):
        kind = self.path.strip("/")
        if kind not in ("ok", "cut", "bad", "norange"):
            self.send_response(404); self.send_header("Content-Length", "0"); self.end_headers(); return
        body = BAD if kind == "bad" else DATA
        m = re.match(r"bytes=(\d+)-", self.headers.get("Range", ""))
        start = int(m[1]) if m and kind != "norange" else 0
        self.send_response(206 if m and kind != "norange" else 200)
        self.send_header("Content-Length", str(len(body) - start)); self.end_headers()
        part = body[start:]
        if kind == "cut": part = part[:700_000]
        self.wfile.write(part)
        if kind == "cut": self.wfile.flush(); self.close_connection = True
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
import hashlib; print(s.server_port, len(DATA), hashlib.sha256(DATA).hexdigest(), flush=True)
s.serve_forever()
