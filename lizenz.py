#!/usr/bin/env python3
"""disslxt – Lizenz für Installer und den Befehl `disslxt lizenz` (nur Standardbibliothek).

  lizenz.py                    Status anzeigen
  lizenz.py SCHLÜSSEL          Schlüssel prüfen und eintragen
  lizenz.py --pruefen          eingetragenen Schlüssel erneut prüfen (vor jedem Update)
  lizenz.py --installer [S]    für install.sh: Schlüssel erfragen (über /dev/tty), prüfen, eintragen
  lizenz.py --schluessel       eingetragenen Schlüssel ausgeben (nur für install.sh → app.env, nie ins Protokoll)
Exit 0 = gültig, 1 = ungültig/abgebrochen, 2 = Lizenzserver nicht erreichbar.

Geprüft wird bei lizenz.slxt.dev. Übertragen werden genau vier Felder: Schlüssel, Produkt „disslxt“, eine anonyme
Server-Kennung (sha256 aus „disslxt:“ + /etc/machine-id, die ersten 32 Zeichen) und die Version. Sonst nichts.
Dieselbe Kennung berechnet die App (backend/src/services/license.service.ts), die /etc/machine-id nur
lesbar eingebunden bekommt. Ergebnis: /opt/disslxt/lizenz.json (0600).
"""
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

URL = os.environ.get("DISSLXT_LIZENZ_URL", "https://lizenz.slxt.dev/api/v1/pruefen")
ANFRAGE = "https://lizenz.slxt.dev/?produkt=disslxt"
PRODUKT = "disslxt"
ZIEL = os.environ.get("DISSLXT_ZIEL", "/opt/disslxt")
DATEI = os.environ.get("DISSLXT_LIZENZ_DATEI") or os.path.join(ZIEL, "lizenz.json")
FORM = re.compile(r"(DX)?[0-9A-Z]{20}")
_ALPHA = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

T = {
    "de": {"frage": "Lizenzschlüssel (DX-XXXXX-…)", "keine": "Ohne Lizenzschlüssel geht es nicht weiter.",
           "anfragen": "Lizenz anfragen", "ok": "Lizenz gültig", "bis": "bis", "unbegrenzt": "unbegrenzt",
           "unbekannt": "Diesen Schlüssel gibt es nicht.", "format": "Das ist kein gültiger Schlüssel (Form DX-XXXXX-XXXXX-XXXXX-XXXXX).",
           "gesperrt": "Dieser Schlüssel ist gesperrt.", "abgelaufen": "Diese Lizenz ist abgelaufen – bitte verlängern.",
           "zu_viele_server": "Dieser Schlüssel ist schon auf der erlaubten Zahl von Servern aktiv.",
           "netz": "Lizenzserver nicht erreichbar – Internetverbindung prüfen und erneut versuchen.",
           "zu_viele_anfragen": "Zu viele Versuche – bitte kurz warten.", "fuer": "für", "nicht_eingetragen": "Keine Lizenz eingetragen.",
           "eintragen": "Eintragen: sudo disslxt lizenz DX-XXXXX-XXXXX-XXXXX-XXXXX", "andere": "Der Lizenzserver lehnt den Schlüssel ab"},
    "en": {"frage": "License key (DX-XXXXX-…)", "keine": "A license key is required to continue.",
           "anfragen": "Request a license", "ok": "License valid", "bis": "until", "unbegrenzt": "unlimited",
           "unbekannt": "This key does not exist.", "format": "This is not a valid key (form DX-XXXXX-XXXXX-XXXXX-XXXXX).",
           "gesperrt": "This key has been revoked.", "abgelaufen": "This license has expired – please renew it.",
           "zu_viele_server": "This key is already active on the allowed number of servers.",
           "netz": "License server not reachable – check the internet connection and try again.",
           "zu_viele_anfragen": "Too many attempts – please wait a moment.", "fuer": "for", "nicht_eingetragen": "No license entered.",
           "eintragen": "Enter one: sudo disslxt lizenz DX-XXXXX-XXXXX-XXXXX-XXXXX", "andere": "The license server rejects the key"},
}


def sprache():
    s = os.environ.get("DISSLXT_SPRACHE", "")
    if not s:
        try:
            with open(os.path.join(ZIEL, "disslxt.conf"), encoding="utf-8") as fh:
                s = next((z.split("=", 1)[1].strip().strip('"') for z in fh if z.startswith("SPRACHE=")), "")
        except OSError:
            s = ""
    return s if s in T else "de"


def server_kennung():
    """Gleiche Formel wie die App (backend/src/services/license.service.ts)."""
    for p in ("/etc/machine-id", "/var/lib/dbus/machine-id"):
        try:
            with open(p, encoding="utf-8") as fh:
                mid = fh.read().strip()
            if mid:
                return hashlib.sha256(f"{PRODUKT}:{mid}".encode()).hexdigest()[:32]
        except OSError:
            continue
    return hashlib.sha256(f"{PRODUKT}:{os.uname().nodename}".encode()).hexdigest()[:32]


def version():
    v = os.environ.get("DISSLXT_VERSION_NEU", "")
    if v:
        return v
    for p in (os.path.join(ZIEL, "disslxt.conf"), os.path.join(os.path.dirname(os.path.abspath(__file__)), "versionen.env")):
        try:
            with open(p, encoding="utf-8") as fh:
                for z in fh:
                    if z.startswith("DISSLXT_VERSION="):
                        return z.split("=", 1)[1].strip().strip('"')
        except OSError:
            pass
    return ""


def normal(s):
    s = re.sub(r"[^0-9A-Za-z]", "", str(s or "")).upper()
    if not FORM.fullmatch(s):
        return None
    s = s[2:] if len(s) == 22 else s
    s = s.replace("O", "0").replace("I", "1").replace("L", "1")
    if any(ch not in _ALPHA for ch in s):
        return None
    return "DX-" + "-".join(s[i:i + 5] for i in range(0, 20, 5))


def maske(k):
    return k[:8] + "…" + k[-5:] if k and len(k) > 13 else (k or "")


def lesen():
    try:
        with open(DATEI, encoding="utf-8") as fh:
            d = json.load(fh)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def schreiben(d):
    os.makedirs(os.path.dirname(DATEI), exist_ok=True)
    tmp = DATEI + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(d, fh, indent=1)
    os.replace(tmp, DATEI)


def anfragen(schluessel, server):
    body = json.dumps({"schluessel": schluessel, "produkt": PRODUKT, "server": server, "version": version()}).encode()
    req = urllib.request.Request(URL, data=body, method="POST",
                                 headers={"Content-Type": "application/json", "User-Agent": "disslxt-installer"})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            antwort = json.load(r)
    except urllib.error.HTTPError as e:
        try:
            antwort = json.load(e)
        except ValueError:
            return None
    except Exception:  # noqa: BLE001 – Netz, DNS, TLS
        return None
    if not isinstance(antwort, dict) or antwort.get("grund") == "zu_viele_anfragen":
        return None
    return antwort


def pruefen(schluessel=None):
    """Prüft (neuen oder eingetragenen) Schlüssel, speichert das Ergebnis, gibt den Status zurück."""
    alt = lesen()
    k = schluessel or alt.get("schluessel")
    if not k:
        return status()
    jetzt = int(time.time())
    r = anfragen(k, server_kennung())
    if r is None:
        if schluessel and schluessel != alt.get("schluessel"):
            return {"vorhanden": bool(alt), "gueltig": False, "grund": "netz"}
        return {**status(), "gueltig": False, "grund": "netz"}
    if not r.get("gueltig") and schluessel and alt.get("gueltig") and schluessel != alt.get("schluessel"):
        return {**status(), "neu_abgelehnt": r.get("grund"), **_server_text(r)}     # alter gültiger Schlüssel bleibt
    bis = r.get("bis") if isinstance(r.get("bis"), int) else None
    if not r.get("gueltig") and schluessel and schluessel != alt.get("schluessel"):
        # neuer, abgelehnter Schlüssel: nichts speichern (auch kein altes ungültiges Ergebnis überschreiben)
        return {"vorhanden": bool(alt), "gueltig": False, "grund": str(r.get("grund") or "")[:40], **_server_text(r)}
    schreiben({"schluessel": k, "gueltig": r.get("gueltig") is True, "grund": str(r.get("grund") or "")[:40],
               "name": str(r.get("name") or "")[:200], "bis": bis, "geprueft": jetzt, **_server_text(r)})
    return status()


def _server_text(r):
    """Begründung des Lizenzservers bei Ablehnungen (meldung = Deutsch, message = Englisch)."""
    return {"meldung": str(r.get("meldung") or "")[:300], "message": str(r.get("message") or "")[:300]}


def status():
    d = lesen()
    if not d.get("schluessel"):
        return {"vorhanden": False, "gueltig": False, "grund": "keine"}
    gueltig, grund = bool(d.get("gueltig")), d.get("grund") or ""
    if d.get("bis") and d["bis"] < time.time():
        gueltig, grund = False, "abgelaufen"
    return {"vorhanden": True, "gueltig": gueltig, "grund": "ok" if gueltig else grund, "name": d.get("name"),
            "bis": d.get("bis"), "schluessel": maske(d["schluessel"]), "meldung": d.get("meldung"), "message": d.get("message")}


def grund_text(g, t, s=None):
    s = s or {}
    vom_server = (s.get("message") or s.get("meldung")) if t is T["en"] else (s.get("meldung") or s.get("message"))
    if vom_server and g not in ("netz", "abgelaufen_lokal"):
        return vom_server
    return t.get(g) or f"{t['andere']} ({g})"


def text(s, t):
    if not s.get("vorhanden"):
        return f"{t['nicht_eingetragen']}\n{t['eintragen']}\n{t['anfragen']}: {ANFRAGE}"
    if s.get("gueltig"):
        bis = f"{t['bis']} " + time.strftime("%d.%m.%Y", time.localtime(s["bis"])) if s.get("bis") else t["unbegrenzt"]
        return f"✓ {t['ok']} {t['fuer']} {s.get('name') or '–'} – {bis} ({s['schluessel']})"
    return f"✕ {grund_text(s.get('grund'), t, s)}\n{t['anfragen']}: {ANFRAGE}"


def tty_frage(frage):
    with open("/dev/tty", "w") as aus, open("/dev/tty") as ein:
        aus.write(frage)
        aus.flush()
        return ein.readline().strip()


def main(argv):
    t = T[sprache()]
    if not argv:
        s = status()
        print(text(s, t))
        return 0 if s.get("gueltig") else 1
    if argv[0] == "--schluessel":
        k = lesen().get("schluessel")
        if not k:
            return 1
        print(k)
        return 0
    if argv[0] == "--pruefen":
        s = pruefen()
        if s.get("grund") == "netz":
            print(t["netz"], file=sys.stderr)
            return 2
        print(text(s, t), file=sys.stdout if s.get("gueltig") else sys.stderr)
        return 0 if s.get("gueltig") else 1
    if argv[0] == "--installer":
        k = argv[1] if len(argv) > 1 and argv[1] else os.environ.get("DISSLXT_LIZENZ", "")
        if not k:
            s = status()
            if s.get("vorhanden"):                       # erneute Installation: eingetragenen Schlüssel neu prüfen
                s = pruefen()
                if s.get("gueltig"):
                    print(text(s, t))
                    return 0
                if s.get("grund") == "netz":
                    print(t["netz"], file=sys.stderr)
                    return 2
                print(grund_text(s.get("grund"), t, s), file=sys.stderr)
        for _ in range(3):
            if not k:
                try:
                    k = tty_frage(f"\n{t['anfragen']}: {ANFRAGE}\n{t['frage']}: ")
                except OSError:
                    print(f"{t['keine']}\n{t['anfragen']}: {ANFRAGE}\n… | sudo bash -s -- --lizenz DX-XXXXX-XXXXX-XXXXX-XXXXX", file=sys.stderr)
                    return 1
                if not k:
                    print(f"{t['keine']} {t['anfragen']}: {ANFRAGE}", file=sys.stderr)
                    return 1
            n = normal(k)
            if not n:
                print(t["format"], file=sys.stderr)
                k = ""
                continue
            s = pruefen(n)
            if s.get("gueltig") and not s.get("neu_abgelehnt"):
                print(text(s, t))
                return 0
            grund = s.get("neu_abgelehnt") or s.get("grund")
            print(grund_text(grund, t, s), file=sys.stderr)
            if grund == "netz":
                return 2
            k = ""
            if os.environ.get("DISSLXT_LIZENZ"):          # mitgegebener Schlüssel ungültig: nicht endlos fragen
                return 1
        return 1
    n = normal(argv[0])
    if not n:
        print(t["format"], file=sys.stderr)
        return 1
    s = pruefen(n)
    if s.get("neu_abgelehnt"):
        print(grund_text(s["neu_abgelehnt"], t, s), file=sys.stderr)
        return 1
    if s.get("grund") == "netz":
        print(t["netz"], file=sys.stderr)
        return 2
    print(text(s, t))
    return 0 if s.get("gueltig") else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
