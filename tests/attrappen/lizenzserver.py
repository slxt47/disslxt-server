"""Fake-Lizenzserver: Antworten je Schlüssel aus /tmp/lizenzen.json; jede Anfrage landet in /tmp/lizenz-anfragen.log.
Adresse: 127.0.0.1:19199 (oder argv[1] als host:port)."""
import json, sys, time
from http.server import BaseHTTPRequestHandler, HTTPServer
class H(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get('content-length') or 0)))
        with open('/tmp/lizenz-anfragen.log', 'a') as f:
            f.write(json.dumps(body, sort_keys=True) + '\n')
        try:
            liste = json.load(open('/tmp/lizenzen.json'))
        except OSError:
            liste = {}
        z = liste.get(body.get('schluessel'))
        if body.get('produkt') != 'disslxt':
            a = {'gueltig': False, 'grund': 'falsches_produkt', 'meldung': 'Falsches Produkt.', 'message': 'Wrong product.'}
        elif z == 'gueltig':
            a = {'gueltig': True, 'grund': 'ok', 'name': 'Test e. V.', 'bis': int(time.time()) + 365 * 86400, 'max_server': 1,
                 'produkt': 'disslxt', 'tage_rest': 365, 'meldung': None, 'message': None}
        elif z == 'abgelaufen':
            a = {'gueltig': False, 'grund': 'abgelaufen', 'name': 'Test e. V.', 'bis': int(time.time()) - 86400,
                 'meldung': 'Diese Lizenz ist am Vortag abgelaufen.', 'message': 'This license expired yesterday.'}
        else:
            a = {'gueltig': False, 'grund': 'unbekannt', 'meldung': 'Diesen Schlüssel gibt es nicht (Fake).', 'message': 'Unknown key (fake).'}
        b = json.dumps(a).encode()
        self.send_response(200); self.send_header('Content-Type', 'application/json'); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
host, port = (sys.argv[1] if len(sys.argv) > 1 else '127.0.0.1:19199').rsplit(':', 1)
HTTPServer((host, int(port)), H).serve_forever()
