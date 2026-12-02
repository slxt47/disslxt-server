"""Attrappe des Backends: /api/health mit der Version aus argv[2] (wie das echte Backend)."""
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        ok = self.path.startswith('/api/health')
        self.send_response(200 if ok else 404); self.end_headers()
        self.wfile.write(json.dumps({'status': 'ok', 'version': sys.argv[2]}, separators=(',', ':')).encode())
    def log_message(self, *a): pass
HTTPServer(('127.0.0.1', int(sys.argv[1])), H).serve_forever()
