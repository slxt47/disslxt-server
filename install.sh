#!/usr/bin/env bash
#
# install.sh – disslxt selbst installieren: Chat-Server mit PostgreSQL, Caddy mit automatischem HTTPS, Sicherungen.
# Schnellster Weg:  curl -fsSL https://disslxt-info.slxt.org/get.sh | sudo bash -s -- --lizenz DX-…
#
#   sudo ./install.sh                    Erstinstallation (fragt das Nötige ab)
#   sudo ./install.sh --update           Update (prüft die Lizenz, sichert vorher, rollt bei Fehlern zurück)
#   sudo ./install.sh --status           installierte Version anzeigen
#
# Optionen (sonst wird gefragt):
#   --sprache de|en                Sprache des Installers (language)
#   --lizenz DX-XXXXX-XXXXX-XXXXX-XXXXX
#   --domain chat.example.org      Adresse, unter der disslxt erreichbar sein soll (DNS-Eintrag auf diesen Server)
#   --mail admin@example.org       E-Mail für Let's Encrypt und das erste Konto (--admin für eine andere Adresse)
#   --admin anna@example.org       erstes Konto (Owner); Passwort per Rückfrage oder DISSLXT_ADMIN_PASS
#   --admin-name anna              Benutzername des ersten Kontos (sonst aus der Adresse)
#   --smtp-host H --smtp-port 587 --smtp-user U --smtp-from F   (Passwort nur über DISSLXT_SMTP_PASS oder die Rückfrage)
#   --ohne-smtp                    ohne Mailversand (Registrierungen dann mit `sudo disslxt bestaetigen MAIL` freischalten)
#   --whisper | --ohne-whisper     Sprachnachrichten auf dem Server abschreiben (whisper.cpp, ~1,5 GB RAM)
#   --impressum URL --datenschutz URL --nutzungsbedingungen URL   eigene Rechtstexte (werden in disslxt verlinkt)
#   --ufw | --ohne-ufw             Firewall-Regeln (ufw) setzen bzw. nicht anfassen
#   --docker-installieren          Docker ohne Rückfrage installieren, falls es fehlt
#   --ja                           keine Rückfragen (Lizenz, Domain und Mail müssen dann angegeben sein)
#   --kein-start                   Dateien schreiben, Images nicht holen und nichts starten
#
# Datenschutz: Installer und App melden sich nur beim Lizenzserver (Schlüssel, Produkt, anonyme Server-Kennung,
# Version). Keine Analyse, keine weiteren Verbindungen nach Hause. Details: README.md.
set -euo pipefail
umask 077

HIER=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ZIEL=${DISSLXT_ZIEL:-/opt/disslxt}
# shellcheck source=versionen.env
. "$HIER/versionen.env"

# ─── Optionen ───────────────────────────────────────────────────────────────
MODE=install; JA=0; KEIN_START=0; DOCKER_JA=0; UFW=""; WHISPER_OPT=""
OPT_SPRACHE=""; OPT_LIZENZ=${DISSLXT_LIZENZ:-}; OPT_DOMAIN=""; OPT_MAIL=""; OPT_ADMIN=""; OPT_ADMIN_NAME=""
SMTP_HOST=""; SMTP_PORT=""; SMTP_USER=""; SMTP_FROM=""; SMTP_PASS=${DISSLXT_SMTP_PASS:-}; OHNE_SMTP=0
OPT_IMPRESSUM="-"; OPT_DATENSCHUTZ="-"; OPT_NUTZUNG="-"
while [ $# -gt 0 ]; do
  case "$1" in
    --update) MODE=update ;;
    --status) MODE=status ;;
    --ja|-y|--yes) JA=1 ;;
    --kein-start|--no-start) KEIN_START=1 ;;
    --docker-installieren|--install-docker) DOCKER_JA=1 ;;
    --ufw) UFW=ja ;;
    --ohne-ufw|--no-ufw) UFW=nein ;;
    --ohne-smtp|--no-smtp) OHNE_SMTP=1 ;;
    --whisper) WHISPER_OPT=1 ;;
    --ohne-whisper|--no-whisper) WHISPER_OPT=0 ;;
    --sprache|--language) OPT_SPRACHE=${2:-}; shift ;;
    --lizenz|--license) OPT_LIZENZ=${2:-}; shift ;;
    --domain) OPT_DOMAIN=${2:-}; shift ;;
    --mail|--email) OPT_MAIL=${2:-}; shift ;;
    --admin) OPT_ADMIN=${2:-}; shift ;;
    --admin-name) OPT_ADMIN_NAME=${2:-}; shift ;;
    --smtp-host) SMTP_HOST=${2:-}; shift ;;
    --smtp-port) SMTP_PORT=${2:-}; shift ;;
    --smtp-user) SMTP_USER=${2:-}; shift ;;
    --smtp-from) SMTP_FROM=${2:-}; shift ;;
    --impressum|--imprint) OPT_IMPRESSUM=${2:-}; shift ;;
    --datenschutz|--privacy) OPT_DATENSCHUTZ=${2:-}; shift ;;
    --nutzungsbedingungen|--terms) OPT_NUTZUNG=${2:-}; shift ;;
    -h|--help|--hilfe) sed -n '2,30p' "$0"; exit 0 ;;
    *) printf 'Unbekannte Option / unknown option: %s\n' "$1" >&2; exit 1 ;;
  esac
  shift
done

# ─── Sprache, Ausgabe ───────────────────────────────────────────────────────
tty_da() { { : </dev/tty; } 2>/dev/null; }
SPRACHE=$OPT_SPRACHE
[ -z "$SPRACHE" ] && SPRACHE=$(sed -n 's/^SPRACHE=//p' "$ZIEL/disslxt.conf" 2>/dev/null | head -1 || true)
if [ -z "$SPRACHE" ] && [ $JA -eq 0 ] && [ "$MODE" = install ] && tty_da; then
  printf '\nSprache / Language:  1) Deutsch  2) English  [1]: ' >/dev/tty; read -r _s </dev/tty || true
  case "${_s:-}" in 2|en|EN|e) SPRACHE=en ;; *) SPRACHE=de ;; esac
fi
case "$SPRACHE" in en) ;; *) SPRACHE=de ;; esac
t() { if [ "$SPRACHE" = en ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }
log()  { printf '\033[1;32m▸\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m✕\033[0m %s\n' "$*" >&2; }
abbruch() { err "$*"; exit 1; }

frage() {   # frage VAR "Text" [Vorgabe] [geheim]
  local _var=$1 _text=$2 _std=${3:-} _a=""
  if [ $JA -eq 1 ] || ! tty_da; then printf -v "$_var" '%s' "$_std"; return 0; fi
  if [ "${4:-}" = geheim ]; then
    printf '%s ' "$_text" >/dev/tty; IFS= read -rs _a </dev/tty || true; printf '\n' >/dev/tty
  else
    printf '%s%s ' "$_text" "${_std:+ [$_std]}" >/dev/tty; IFS= read -r _a </dev/tty || true
  fi
  printf -v "$_var" '%s' "${_a:-$_std}"
}
ja_nein() {  # ja_nein "Frage" j|n   → 0 = ja
  local _std=$2 _a=""
  if [ $JA -eq 1 ] || ! tty_da; then [ "$_std" = j ]; return; fi
  printf '%s %s ' "$1" "$( [ "$_std" = j ] && t '[J/n]' '[Y/n]' || t '[j/N]' '[y/N]')" >/dev/tty
  IFS= read -r _a </dev/tty || true
  case "${_a:-$_std}" in j|J|y|Y|ja|yes) return 0 ;; *) return 1 ;; esac
}

# ─── Grundprüfungen ─────────────────────────────────────────────────────────
[ "$(id -u)" -eq 0 ] || abbruch "$(t 'Bitte mit sudo ausführen.' 'Please run with sudo.')"
[ "$(uname -s)" = Linux ] || abbruch "$(t 'disslxt läuft auf Linux-Servern.' 'disslxt runs on Linux servers.')"
case "$(uname -m)" in x86_64|amd64|aarch64|arm64) ;; *) abbruch "$(t 'Nicht unterstützte Architektur' 'Unsupported architecture'): $(uname -m) (x86_64, arm64)" ;; esac

if [ "$MODE" = status ]; then
  if [ -f "$ZIEL/disslxt.conf" ]; then
    echo "disslxt $(sed -n 's/^DISSLXT_VERSION=//p' "$ZIEL/disslxt.conf") · Installer $(sed -n 's/^INSTALLER_VERSION=//p' "$ZIEL/disslxt.conf") · https://$(sed -n 's/^DOMAIN=//p' "$ZIEL/disslxt.conf")"
  else
    echo "$(t 'disslxt ist nicht installiert' 'disslxt is not installed') ($ZIEL)."; exit 1
  fi
  exit 0
fi

# Schutz: NIE den Server ersetzen, auf dem disslxt.slxt.org aus dem Quellcode läuft (Compose-Projekt disslxt-repo).
schutz_pruefen() {
  # Prüfsumme statt Klartext-Hostname (der Name des Entwicklungsservers gehört nicht ins öffentliche Repo)
  if [ "$(printf '%s' "$(hostname -s 2>/dev/null || hostname)" | sha256sum | cut -c1-16)" = b1e0e3f4f79349b5 ]; then
    abbruch "$(t 'Dieser Server betreibt disslxt.slxt.org aus dem Quellcode – hier wird der Installer NIE ausgeführt.' 'This server runs disslxt.slxt.org from source – the installer is NEVER run here.')"
  fi
  local d
  for d in /root/disslxt /home/*/disslxt; do
    if [ -f "$d/docker-compose.yml" ] && grep -qE '^name:[[:space:]]*disslxt-repo[[:space:]]*$' "$d/docker-compose.yml" 2>/dev/null; then
      abbruch "$(t "Hier gibt es eine disslxt-Installation aus dem Quellcode ($d). Der Installer würde sie stören – Abbruch." "There is a disslxt installation from source here ($d). The installer would interfere with it – aborting.")"
    fi
  done
  if command -v docker >/dev/null 2>&1; then
    if [ -n "$(docker ps -aq --filter label=com.docker.compose.project=disslxt-repo 2>/dev/null || true)" ]; then
      abbruch "$(t 'Auf diesem Server läuft disslxt aus dem Quellcode (Projekt disslxt-repo) – Abbruch.' 'disslxt from source (project disslxt-repo) runs on this server – aborting.')"
    fi
    local c wd
    for c in $(docker ps -aq --filter "label=com.docker.compose.project=${PROJEKT:-disslxt}" 2>/dev/null || true); do
      wd=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$c" 2>/dev/null || true)
      if [ -n "$wd" ] && [ "$wd" != "$ZIEL" ]; then
        abbruch "$(t "Auf diesem Server läuft schon disslxt aus $wd – es wird NICHT ersetzt." "disslxt from $wd is already running on this server – it is NOT replaced.")"
      fi
    done
  fi
}

# ─── Werkzeuge ──────────────────────────────────────────────────────────────
detect_pm() {
  if   command -v apt-get >/dev/null 2>&1; then echo apt
  elif command -v dnf     >/dev/null 2>&1; then echo dnf
  elif command -v yum     >/dev/null 2>&1; then echo yum
  else echo unknown; fi
}
PM=$(detect_pm)
paket() {
  case "$PM" in
    apt) DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@" >/dev/null ;;
    dnf|yum) $PM install -y -q "$@" >/dev/null ;;
    *) abbruch "$(t 'Bitte von Hand installieren:' 'Please install by hand:') $*" ;;
  esac
}
command -v python3 >/dev/null 2>&1 || paket python3
command -v curl >/dev/null 2>&1 || paket curl

zufall_hex() { python3 -c "import secrets,sys; print(secrets.token_hex(int(sys.argv[1])))" "$1"; }
zufall_b64() { python3 -c "import secrets,base64,sys; print(base64.b64encode(secrets.token_bytes(int(sys.argv[1]))).decode())" "$1"; }
compose() { docker compose --project-directory "$ZIEL" -f "$ZIEL/docker-compose.yml" "$@"; }

# Werte für Konfigurationsdateien: nur einfache, sichere Zeichen (keine Anführungszeichen, keine Zeilenumbrüche)
gueltige_domain() { [[ "$1" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]; }
gueltige_mail()   { [[ "$1" =~ ^[A-Za-z0-9._%+-]+@([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]; }
gueltige_ipv4()   { [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }
gueltiger_host()  { [[ "$1" =~ ^[A-Za-z0-9.-]{1,253}$ ]]; }
gueltige_url()    { [[ "$1" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~%/?=\&#+,:@!-]*)?$ ]]; }
gueltiges_image() { [[ "$1" =~ ^[a-z0-9][a-z0-9._/:-]*(:[A-Za-z0-9._-]+)?@sha256:[0-9a-f]{64}$ ]]; }
sicherer_text()   { [[ "$1" != *"'"* && "$1" != *$'\n'* && "$1" != *$'\r'* && "$1" != *\\* ]]; }
env_lesen() {   # env_lesen DATEI SCHLÜSSEL → Wert (ohne einfache Anführungszeichen)
  local z; z=$(grep -m1 "^$2=" "$1" 2>/dev/null || true); z=${z#*=}; z=${z#\'}; z=${z%\'}; printf '%s' "$z"
}
conf_lesen() { { sed -n "s/^$1=//p" "$ZIEL/disslxt.conf" 2>/dev/null || true; } | head -1; }

# ─── Bestehende Installation / Modus ────────────────────────────────────────
NEU=1; [ -f "$ZIEL/disslxt.conf" ] && NEU=0
if [ "$MODE" = update ] && [ $NEU -eq 1 ]; then
  abbruch "$(t "Keine Installation in $ZIEL gefunden – erst installieren." "No installation found in $ZIEL – install first.")"
fi
PROJEKT=$(conf_lesen PROJEKT); PROJEKT=${PROJEKT:-${DISSLXT_PROJEKT:-disslxt}}
[[ "$PROJEKT" =~ ^[a-z0-9][a-z0-9_-]{0,40}$ ]] && [ "$PROJEKT" != disslxt-repo ] || abbruch "PROJEKT: $PROJEKT"
schutz_pruefen

# Images dieses Releases: nur mit Digest (Platzhalter = Release noch nicht fertig)
for _v in DISSLXT_BACKEND_IMAGE DISSLXT_WEB_IMAGE DISSLXT_WHISPER_IMAGE POSTGRES_IMAGE; do
  gueltiges_image "${!_v}" || abbruch "$(t "Dieses Installer-Release enthält noch keine fertigen Images ($_v). Bitte das neueste Release verwenden." "This installer release does not contain finished images yet ($_v). Please use the latest release.")"
done

ALT_VERSION=$(conf_lesen DISSLXT_VERSION)
if [ "$MODE" = update ]; then
  log "$(t 'Update' 'Update') disslxt ${ALT_VERSION:-?} → $DISSLXT_VERSION ($(t 'Installer' 'installer') $INSTALLER_VERSION)"
elif [ $NEU -eq 0 ]; then
  log "$(t 'Vorhandene Installation gefunden – Einstellungen und Geheimnisse bleiben, Dateien werden neu geschrieben.' 'Existing installation found – settings and secrets are kept, files are rewritten.')"
else
  log "$(t 'disslxt installieren' 'Installing disslxt') $DISSLXT_VERSION → $ZIEL"
fi

# ─── Lizenz (vor allem anderen; ohne gültige Lizenz keine Installation und kein Update) ─────────
mkdir -p "$ZIEL"; chmod 0711 "$ZIEL"
if [ "$MODE" = update ]; then
  rc=0; DISSLXT_ZIEL=$ZIEL DISSLXT_SPRACHE=$SPRACHE DISSLXT_VERSION_NEU=$DISSLXT_VERSION python3 "$HIER/lizenz.py" --pruefen || rc=$?
else
  rc=0; DISSLXT_ZIEL=$ZIEL DISSLXT_SPRACHE=$SPRACHE DISSLXT_VERSION_NEU=$DISSLXT_VERSION DISSLXT_LIZENZ="$OPT_LIZENZ" python3 "$HIER/lizenz.py" --installer "$OPT_LIZENZ" || rc=$?
fi
if [ $rc -ne 0 ]; then
  if [ "$MODE" = update ]; then
    err "$(t 'Updates sind gesperrt, solange die Lizenz nicht gültig ist. disslxt läuft unverändert weiter.' 'Updates are blocked while the license is not valid. disslxt keeps running unchanged.')"
    err "$(t 'Neuen Schlüssel eintragen: sudo disslxt lizenz DX-…   Verlängern' 'Enter a new key: sudo disslxt lizenz DX-…   Renew'): https://lizenz.slxt.dev/?produkt=disslxt"
  else
    err "$(t 'Ohne gültige Lizenz wird nicht installiert.' 'Without a valid license nothing is installed.')"
    err "$(t 'Lizenz anfragen' 'Request a license'): https://lizenz.slxt.dev/?produkt=disslxt"
  fi
  exit 1
fi
LIZENZ=$(DISSLXT_ZIEL=$ZIEL python3 "$HIER/lizenz.py" --schluessel)

# ─── Fragen (nur Erstinstallation; bei erneuter Installation gelten die gespeicherten Werte) ───────
if [ $NEU -eq 0 ]; then
  DOMAIN=$(conf_lesen DOMAIN); ACME_MAIL=$(conf_lesen ACME_MAIL); WHISPER=$(conf_lesen WHISPER)
  [ -n "$WHISPER_OPT" ] && WHISPER=$WHISPER_OPT
  ADMIN_MAIL=""; ADMIN_NAME=""
else
  DOMAIN=$OPT_DOMAIN
  while ! gueltige_domain "$DOMAIN"; do
    [ -n "$DOMAIN" ] && warn "$(t 'Keine gültige Domain' 'Not a valid domain'): $DOMAIN"
    { [ $JA -eq 1 ] || ! tty_da; } && abbruch "$(t 'Domain fehlt: --domain chat.example.org' 'Domain missing: --domain chat.example.org')"
    frage DOMAIN "$(t 'Domain für disslxt (z. B. chat.example.org):' 'Domain for disslxt (e.g. chat.example.org):')"
  done
  DOMAIN=${DOMAIN,,}
  ACME_MAIL=$OPT_MAIL
  while ! gueltige_mail "$ACME_MAIL"; do
    [ -n "$ACME_MAIL" ] && warn "$(t 'Keine gültige E-Mail-Adresse' 'Not a valid email address'): $ACME_MAIL"
    { [ $JA -eq 1 ] || ! tty_da; } && abbruch "$(t 'E-Mail fehlt: --mail admin@example.org' 'Email missing: --mail admin@example.org')"
    frage ACME_MAIL "$(t "E-Mail für Let's Encrypt (Zertifikat) und das erste Konto:" "Email for Let's Encrypt (certificate) and the first account:")"
  done
  ACME_MAIL=${ACME_MAIL,,}
  ADMIN_MAIL=${OPT_ADMIN:-$ACME_MAIL}; ADMIN_MAIL=${ADMIN_MAIL,,}
  gueltige_mail "$ADMIN_MAIL" || abbruch "$(t 'Keine gültige Admin-Adresse' 'Not a valid admin address'): $ADMIN_MAIL"
  # Benutzername: 3–32 Zeichen aus Buchstaben, Ziffern und _ (wie bei der Registrierung)
  _vorschlag=$(printf '%s' "${ADMIN_MAIL%%@*}" | tr -c 'A-Za-z0-9_' '_' | cut -c1-32); [ ${#_vorschlag} -ge 3 ] || _vorschlag="admin"
  ADMIN_NAME=$OPT_ADMIN_NAME
  [ -n "$ADMIN_NAME" ] || frage ADMIN_NAME "$(t 'Benutzername des ersten Kontos:' 'Username of the first account:')" "$_vorschlag"
  [[ "$ADMIN_NAME" =~ ^[A-Za-z0-9_]{3,32}$ ]] || abbruch "$(t 'Benutzername: 3–32 Zeichen, nur Buchstaben, Ziffern und _' 'Username: 3–32 characters, letters, digits and _ only'): $ADMIN_NAME"
  WHISPER=$WHISPER_OPT
  if [ -z "$WHISPER" ]; then
    WHISPER=0
    ja_nein "$(t 'Sprachnachrichten auf dem Server abschreiben (whisper.cpp, braucht ~1,5 GB RAM)?' 'Transcribe voice messages on the server (whisper.cpp, needs ~1.5 GB RAM)?')" n && WHISPER=1
  fi
fi
[ "$WHISPER" = 1 ] || WHISPER=0

# SMTP (optional) – bestehende Werte bleiben, wenn nichts Neues angegeben ist
if [ $NEU -eq 0 ] && [ -z "$SMTP_HOST" ] && [ $OHNE_SMTP -eq 0 ]; then
  SMTP_HOST=$(env_lesen "$ZIEL/app.env" SMTP_HOST); SMTP_PORT=$(env_lesen "$ZIEL/app.env" SMTP_PORT)
  SMTP_USER=$(env_lesen "$ZIEL/app.env" SMTP_USER); SMTP_FROM=$(conf_lesen SMTP_FROM)
  [ -n "$SMTP_PASS" ] || SMTP_PASS=$(env_lesen "$ZIEL/app.env" SMTP_PASS)
elif [ $NEU -eq 1 ] && [ -z "$SMTP_HOST" ] && [ $OHNE_SMTP -eq 0 ] && [ $JA -eq 0 ] && tty_da; then
  echo "$(t 'Mailversand (SMTP) für Bestätigungen und Passwort-Links – leer lassen = ohne Mail.' 'Email sending (SMTP) for confirmations and password links – leave empty = no email.')" >/dev/tty
  frage SMTP_HOST "$(t 'SMTP-Server (z. B. smtp.example.org):' 'SMTP server (e.g. smtp.example.org):')"
  if [ -n "$SMTP_HOST" ]; then
    frage SMTP_PORT "$(t 'SMTP-Port (587 = STARTTLS, 465 = TLS):' 'SMTP port (587 = STARTTLS, 465 = TLS):')" 587
    frage SMTP_USER "$(t 'SMTP-Benutzer:' 'SMTP user:')"
    [ -n "$SMTP_PASS" ] || frage SMTP_PASS "$(t 'SMTP-Passwort (wird nicht angezeigt):' 'SMTP password (hidden):')" "" geheim
    frage SMTP_FROM "$(t 'Absender-Adresse:' 'Sender address:')" "disslxt@${DOMAIN}"
  fi
fi
[ $OHNE_SMTP -eq 1 ] && { SMTP_HOST=""; SMTP_PASS=""; }
if [ -n "$SMTP_HOST" ]; then
  SMTP_PORT=${SMTP_PORT:-587}; SMTP_FROM=${SMTP_FROM:-disslxt@$DOMAIN}
  gueltiger_host "$SMTP_HOST" || abbruch "SMTP-Server: $SMTP_HOST"
  [[ "$SMTP_PORT" =~ ^[0-9]{1,5}$ ]] || abbruch "SMTP-Port: $SMTP_PORT"
  gueltige_mail "$SMTP_FROM" || abbruch "$(t 'Absender' 'Sender'): $SMTP_FROM"
  [ -n "$SMTP_USER" ] && [ -n "$SMTP_PASS" ] || abbruch "$(t 'SMTP braucht Benutzer und Passwort (oder --ohne-smtp).' 'SMTP needs a user and a password (or --ohne-smtp).')"
  sicherer_text "$SMTP_USER" || abbruch "$(t 'SMTP-Benutzer enthält nicht erlaubte Zeichen' 'SMTP user contains characters that are not allowed') (' \\)"
  sicherer_text "$SMTP_PASS" || abbruch "$(t 'Das SMTP-Passwort darf kein einfaches Anführungszeichen, keinen Backslash und keinen Zeilenumbruch enthalten.' 'The SMTP password must not contain a single quote, backslash or line break.')"
fi

# Rechtstexte des Betreibers (selbst gehostet zeigt disslxt nur diese)
rechtstext() {   # rechtstext OPTION ENV-NAME → Wert
  local w=$1
  [ "$w" = "-" ] && w=$(env_lesen "$ZIEL/app.env" "$2")
  [ -z "$w" ] || gueltige_url "$w" || abbruch "$(t 'Keine gültige Adresse' 'Not a valid address') ($2): $w"
  printf '%s' "$w"
}
IMPRESSUM=$(rechtstext "$OPT_IMPRESSUM" DISSLXT_IMPRESSUM_URL)
DATENSCHUTZ=$(rechtstext "$OPT_DATENSCHUTZ" DISSLXT_DATENSCHUTZ_URL)
NUTZUNG=$(rechtstext "$OPT_NUTZUNG" DISSLXT_NUTZUNGSBEDINGUNGEN_URL)

# Erweiterte Einstellungen (nur für Tests/Sonderfälle über Umgebungsvariablen; gespeichert in disslxt.conf)
lies_port() { local v; v=$(conf_lesen "$1"); v=${v:-$2}; [[ "$v" =~ ^[0-9]{2,5}$ ]] || abbruch "$1: $v"; printf '%s' "$v"; }
APP_PORT=$(lies_port APP_PORT "${DISSLXT_APP_PORT:-8120}")
HTTP_PORT=$(lies_port HTTP_PORT "${DISSLXT_HTTP_PORT:-80}")
HTTPS_PORT=$(lies_port HTTPS_PORT "${DISSLXT_HTTPS_PORT:-443}")
TLS=$(conf_lesen TLS); TLS=${TLS:-${DISSLXT_TLS:-acme}}; case "$TLS" in acme|intern) ;; *) abbruch "TLS: $TLS" ;; esac
BIND=$(conf_lesen BIND); BIND=${BIND:-${DISSLXT_BIND:-}}; [ -z "$BIND" ] || gueltige_ipv4 "$BIND" || abbruch "BIND: $BIND"
LIZENZ_URL=$(conf_lesen LIZENZ_URL); LIZENZ_URL=${LIZENZ_URL:-${DISSLXT_LIZENZ_URL:-}}
[ -z "$LIZENZ_URL" ] || gueltige_url "$LIZENZ_URL" || abbruch "DISSLXT_LIZENZ_URL: $LIZENZ_URL"

# ─── Docker ─────────────────────────────────────────────────────────────────
docker_installieren() {
  log "$(t 'Docker wird installiert …' 'Installing Docker …')"
  case "$PM" in
    apt)
      local id codename
      id=$(. /etc/os-release; echo "$ID"); codename=$(. /etc/os-release; echo "${VERSION_CODENAME:-}")
      paket ca-certificates curl gnupg
      install -m 0755 -d /etc/apt/keyrings
      if [ ! -f /etc/apt/keyrings/docker.gpg ] && [ -n "$codename" ]; then
        curl -fsSL "https://download.docker.com/linux/${id}/gpg" | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
        chmod a+r /etc/apt/keyrings/docker.gpg
        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/${id} ${codename} stable" \
          > /etc/apt/sources.list.d/docker.list
      fi
      paket docker-ce docker-ce-cli containerd.io docker-compose-plugin \
        || { warn "$(t 'Docker-CE-Paketquelle fehlgeschlagen – nutze Distributionspakete.' 'Docker CE repository failed – using distribution packages.')"; paket docker.io docker-compose-v2; } ;;
    dnf|yum)
      $PM install -y -q dnf-plugins-core >/dev/null 2>&1 || true
      $PM config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo >/dev/null 2>&1 \
        || $PM config-manager addrepo --from-repofile=https://download.docker.com/linux/centos/docker-ce.repo >/dev/null 2>&1 || true
      paket docker-ce docker-ce-cli containerd.io docker-compose-plugin ;;
    *) abbruch "$(t 'Docker bitte von Hand installieren:' 'Please install Docker by hand:') https://docs.docker.com/engine/install/" ;;
  esac
  systemctl enable --now docker >/dev/null 2>&1 || service docker start >/dev/null 2>&1 || true
}
if ! command -v docker >/dev/null 2>&1; then
  if [ $DOCKER_JA -eq 1 ] || ja_nein "$(t 'Docker fehlt. Jetzt installieren?' 'Docker is missing. Install it now?')" j; then
    docker_installieren
  else
    abbruch "$(t 'disslxt braucht Docker mit Compose v2.' 'disslxt needs Docker with Compose v2.')"
  fi
fi
docker compose version >/dev/null 2>&1 || {
  warn "$(t 'Docker Compose v2 fehlt – wird nachinstalliert.' 'Docker Compose v2 is missing – installing it.')"
  paket docker-compose-plugin 2>/dev/null || paket docker-compose-v2 2>/dev/null || true
  docker compose version >/dev/null 2>&1 || abbruch "$(t "'docker compose' (v2) wird benötigt." "'docker compose' (v2) is required.")"
}
if ! docker info >/dev/null 2>&1; then
  systemctl start docker >/dev/null 2>&1 || service docker start >/dev/null 2>&1 || true
  for _ in $(seq 1 30); do docker info >/dev/null 2>&1 && break; sleep 1; done
  docker info >/dev/null 2>&1 || abbruch "$(t 'Docker läuft nicht.' 'Docker is not running.')"
fi

# ─── Ports (nur wenn disslxt noch nicht läuft – sonst belegt es sie selbst) ─────────────────────
port_belegt() { ss -Hlnt "sport = :$1" 2>/dev/null | grep -q .; }
LAEUFT=0; [ -n "$(docker ps -q --filter "label=com.docker.compose.project=$PROJEKT" 2>/dev/null || true)" ] && LAEUFT=1
if [ $LAEUFT -eq 0 ]; then
  if command -v ss >/dev/null 2>&1; then
    belegt=""
    for p in "$HTTP_PORT" "$HTTPS_PORT" "$APP_PORT"; do port_belegt "$p" && belegt="$belegt $p/tcp"; done
    [ -z "$belegt" ] || abbruch "$(t 'Diese Ports sind schon belegt:' 'These ports are already in use:')$belegt $(t '(z. B. ein anderer Webserver auf 80/443)' '(e.g. another web server on 80/443)')"
  else
    warn "$(t "'ss' fehlt – freie Ports nicht geprüft." "'ss' is missing – free ports not checked.")"
  fi
fi

# ─── DNS (nur Hinweis; Caddy versucht das Zertifikat selbst erneut) ─────────────────────────
if [ "$TLS" = acme ] && [ -z "$(getent ahosts "$DOMAIN" 2>/dev/null | head -1 || true)" ]; then
  warn "$(t "$DOMAIN hat (noch) keinen DNS-Eintrag. Ohne ihn bekommt Caddy kein Zertifikat – A/AAAA-Eintrag auf diesen Server setzen, Caddy versucht es dann selbst erneut." "$DOMAIN has no DNS record (yet). Without it Caddy gets no certificate – point an A/AAAA record to this server, Caddy then retries by itself.")"
fi

# ─── Images holen (vor dem Anhalten – beim Update läuft die alte Version so lange weiter) ────────
IMAGES=("$POSTGRES_IMAGE" "$DISSLXT_BACKEND_IMAGE" "$DISSLXT_WEB_IMAGE")
if [ "$WHISPER" = 1 ]; then IMAGES+=("$DISSLXT_WHISPER_IMAGE"); fi
if [ $KEIN_START -eq 0 ]; then
  log "$(t 'Lade Images …' 'Pulling images …')"
  for i in "${IMAGES[@]}"; do
    docker pull -q "$i" >/dev/null || abbruch "$(t 'Image nicht ladbar' 'Cannot pull image'): $i"
  done
fi

# ─── Geheimnisse: vorhandene bleiben (TWO_FACTOR_KEY nie ändern – sonst gehen Zwei-Faktor-Konten nicht mehr) ─────
DB_PASS=$(env_lesen "$ZIEL/db.env" POSTGRES_PASSWORD); [ -n "$DB_PASS" ] || DB_PASS=$(zufall_hex 24)
ZWEI_FAKTOR=$(env_lesen "$ZIEL/app.env" TWO_FACTOR_KEY); [ -n "$ZWEI_FAKTOR" ] || ZWEI_FAKTOR=$(zufall_b64 32)
VAPID_PUB=$(env_lesen "$ZIEL/app.env" VAPID_PUBLIC_KEY); VAPID_PRIV=$(env_lesen "$ZIEL/app.env" VAPID_PRIVATE_KEY)
if { [ -z "$VAPID_PUB" ] || [ -z "$VAPID_PRIV" ]; } && [ $KEIN_START -eq 0 ]; then
  # Schlüsselpaar für Web Push (P-256) mit Node aus dem Backend-Image – ohne Netz, ohne Rechte
  _vapid=$(docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges:true --user 1000:1000 \
    --entrypoint node "$DISSLXT_BACKEND_IMAGE" -e '
      const { generateKeyPairSync } = require("crypto");
      const j = generateKeyPairSync("ec", { namedCurve: "prime256v1" }).privateKey.export({ format: "jwk" });
      const b = (s) => Buffer.from(s, "base64url");
      console.log(Buffer.concat([Buffer.from([4]), b(j.x), b(j.y)]).toString("base64url") + " " + j.d);' 2>/dev/null || true)
  VAPID_PUB=${_vapid%% *}; VAPID_PRIV=${_vapid#* }
  if ! [[ "$VAPID_PUB" =~ ^[A-Za-z0-9_-]{87}$ && "$VAPID_PRIV" =~ ^[A-Za-z0-9_-]{43}$ ]]; then
    VAPID_PUB=""; VAPID_PRIV=""
    warn "$(t 'Schlüssel für Mitteilungen (Web Push) nicht erzeugt – Mitteilungen bleiben aus.' 'Keys for notifications (web push) not generated – notifications stay off.')"
  fi
fi
[[ "$DB_PASS" =~ ^[0-9a-f]{32,128}$ ]] || abbruch "POSTGRES_PASSWORD in $ZIEL/db.env?"
# Eigene Zusätze in app.env (Zeilen unter der Markierung) bleiben bei jedem Neuschreiben erhalten
EIGENE=""; [ -f "$ZIEL/app.env" ] && EIGENE=$(sed -n '/^# ---- eigene Einstellungen/,$p' "$ZIEL/app.env" | tail -n +2)

# ─── Vor dem Update: anhalten und sichern (Datenbank konsistent, keine Schreibzugriffe mehr) ────
if [ "$MODE" = update ] && [ $KEIN_START -eq 0 ]; then
  for f in docker-compose.yml disslxt.conf app.env db.env; do cp -p "$ZIEL/$f" "$ZIEL/$f.vorher" 2>/dev/null || true; done
  log "$(t 'Halte disslxt an und sichere …' 'Stopping disslxt and taking a backup …')"
  compose stop web backend >/dev/null 2>&1 || true
  if ! DISSLXT_ZIEL=$ZIEL bash "$HIER/disslxt" backup; then
    compose up -d >/dev/null 2>&1 || true
    abbruch "$(t 'Sicherung fehlgeschlagen – Update abgebrochen, nichts verändert.' 'Backup failed – update aborted, nothing changed.')"
  fi
fi

# ─── Dateien ────────────────────────────────────────────────────────────────
log "$(t 'Schreibe Konfiguration nach' 'Writing configuration to') $ZIEL …"
mkdir -p "$ZIEL/daten/db" "$ZIEL/daten/uploads" "$ZIEL/daten/sicherung" "$ZIEL/caddy/data" "$ZIEL/caddy/config" "$ZIEL/sicherungen" "$ZIEL/installer"
chmod 0700 "$ZIEL/sicherungen" "$ZIEL/installer" "$ZIEL/daten/sicherung"
chown 70:70 "$ZIEL/daten/db"; chmod 0700 "$ZIEL/daten/db"            # postgres (alpine) läuft als 70
chown 1000:1000 "$ZIEL/daten/uploads"; chmod 0750 "$ZIEL/daten/uploads"  # backend läuft als node (1000)
chmod 0711 "$ZIEL/daten"

datei_schreiben() {   # datei_schreiben ZIEL MODUS  (Inhalt von stdin; erst .neu, dann umbenennen)
  local z=$1 m=$2
  cat > "$z.neu"; chmod "$m" "$z.neu"; chown root:root "$z.neu"; mv -f "$z.neu" "$z"
}

{
  echo "# PostgreSQL – Zugang (geschrieben von install.sh; 0600). Passwort nie von Hand ändern."
  echo "POSTGRES_USER='disslxt'"
  echo "POSTGRES_PASSWORD='$DB_PASS'"
  echo "POSTGRES_DB='disslxt'"
} | datei_schreiben "$ZIEL/db.env" 0600

{
  echo "# disslxt – App-Einstellungen (geschrieben von install.sh $INSTALLER_VERSION; 0600, enthält Geheimnisse)"
  echo "# Eigene Einstellungen unten unter „eigene Einstellungen“ eintragen – sie bleiben bei Updates erhalten."
  echo "PUBLIC_URL='https://$DOMAIN'"
  echo "ALLOWED_ORIGINS='https://$DOMAIN'"
  echo "DATABASE_URL='postgres://disslxt:$DB_PASS@db:5432/disslxt'"
  echo "TWO_FACTOR_KEY='$ZWEI_FAKTOR'"
  echo "DISSLXT_LIZENZ='$LIZENZ'"
  [ -z "$LIZENZ_URL" ] || echo "DISSLXT_LIZENZ_URL='$LIZENZ_URL'"
  if [ -n "$VAPID_PUB" ]; then
    echo "VAPID_PUBLIC_KEY='$VAPID_PUB'"; echo "VAPID_PRIVATE_KEY='$VAPID_PRIV'"; echo "VAPID_SUBJECT='mailto:$ACME_MAIL'"
  fi
  if [ -n "$SMTP_HOST" ]; then
    echo "MAIL_TRANSPORT='smtp'"
    echo "SMTP_HOST='$SMTP_HOST'"; echo "SMTP_PORT='$SMTP_PORT'"
    if [ "$SMTP_PORT" = 465 ]; then echo "SMTP_SECURE='true'"; else echo "SMTP_SECURE='false'"; fi
    echo "SMTP_USER='$SMTP_USER'"; echo "SMTP_PASS='$SMTP_PASS'"; echo "MAIL_FROM='disslxt <$SMTP_FROM>'"
  else
    echo "MAIL_TRANSPORT='off'"
  fi
  [ -z "$IMPRESSUM" ] || echo "DISSLXT_IMPRESSUM_URL='$IMPRESSUM'"
  [ -z "$DATENSCHUTZ" ] || echo "DISSLXT_DATENSCHUTZ_URL='$DATENSCHUTZ'"
  [ -z "$NUTZUNG" ] || echo "DISSLXT_NUTZUNGSBEDINGUNGEN_URL='$NUTZUNG'"
  if [ "$WHISPER" = 1 ]; then echo "WHISPER_URL='http://whisper:8080'"; fi
  echo "# ---- eigene Einstellungen (bleiben bei Updates erhalten; Variablen: docs/SELBST-HOSTEN.md im disslxt-Repo) ----"
  [ -z "$EIGENE" ] || printf '%s\n' "$EIGENE"
} | datei_schreiben "$ZIEL/app.env" 0600

CPUS=$(nproc 2>/dev/null || echo 2); [ "$CPUS" -gt 4 ] && CPUS=4
LOGGING='    logging: { driver: json-file, options: { max-size: "10m", max-file: "3" } }'
HART='    read_only: true
    cap_drop: [ALL]
    security_opt: ["no-new-privileges:true"]'
# Globale Caddy-Optionen (eine Zeile je Option; das Caddyfile im Web-Image setzt sie an den Anfang)
CADDY_GLOBAL="email $ACME_MAIL"$'\n'"admin off"
[ "$HTTP_PORT" = 80 ] || CADDY_GLOBAL+=$'\n'"http_port $HTTP_PORT"
[ "$HTTPS_PORT" = 443 ] || CADDY_GLOBAL+=$'\n'"https_port $HTTPS_PORT"
[ -z "$BIND" ] || CADDY_GLOBAL+=$'\n'"default_bind $BIND"
if [ "$TLS" = intern ]; then CADDY_GLOBAL+=$'\n'"local_certs"; fi
BACKEND_NETZE="intern, netz"; if [ "$WHISPER" = 1 ]; then BACKEND_NETZE+=", speech"; fi
{
  cat <<EOF
# disslxt – geschrieben von install.sh $INSTALLER_VERSION (nicht von Hand ändern: \`sudo disslxt update\` schreibt sie neu).
# Öffentlich ist nur web (Caddy, 80/443, automatisches HTTPS). Das Backend hört nur auf 127.0.0.1:$APP_PORT,
# die Datenbank (und whisper) nur in internen Netzen ohne Internet. Images fest mit Version und Digest.
name: $PROJEKT

services:
  db:
    image: $POSTGRES_IMAGE
    restart: unless-stopped
    env_file: db.env
    user: "70:70"
    volumes:
      - ./daten/db:/var/lib/postgresql/data
    networks: [intern]
$HART
    tmpfs: ["/var/run/postgresql:size=1m,uid=70,gid=70,mode=0775", "/tmp:size=64m,mode=1777"]
    mem_limit: 512m
    pids_limit: 200
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U disslxt -d disslxt"]
      interval: 5s
      timeout: 5s
      retries: 30
$LOGGING

  backend:
    image: $DISSLXT_BACKEND_IMAGE
    restart: unless-stopped
    env_file: app.env
    environment:
      NODE_ENV: production
      PORT: "3000"
      HOST: 0.0.0.0
      COOKIE_SECURE: "true"
      TRUST_PROXY: "true"
      UPLOAD_DIR: /data/uploads
      VOICE_TRANSCODE: ffmpeg
    ports: ["127.0.0.1:$APP_PORT:3000"]
    volumes:
      - ./daten/uploads:/data/uploads
      - /etc/machine-id:/etc/machine-id:ro      # nur für die anonyme Kennung der Lizenzprüfung
    networks: [$BACKEND_NETZE]
$HART
    tmpfs: ["/tmp:size=256m,mode=1777"]
    mem_limit: 768m
    pids_limit: 300
    healthcheck:
      test: ["CMD", "node", "-e", "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
      interval: 10s
      timeout: 5s
      retries: 30
      start_period: 20s
$LOGGING
    depends_on:
      db: { condition: service_healthy }

  web:
    image: $DISSLXT_WEB_IMAGE
    restart: unless-stopped
    network_mode: host
    environment:
      DISSLXT_SITE: "$DOMAIN"
      DISSLXT_BACKEND: "127.0.0.1:$APP_PORT"
      DISSLXT_TRUSTED_PROXIES: ""
      DISSLXT_CADDY_GLOBAL: |
$(printf '%s\n' "$CADDY_GLOBAL" | sed 's/^/        /')
    volumes:
      - ./caddy/data:/data
      - ./caddy/config:/config
$HART
    cap_add: [NET_BIND_SERVICE]
    tmpfs: ["/tmp:size=16m"]
    mem_limit: 256m
    pids_limit: 200
$LOGGING
    depends_on:
      backend: { condition: service_healthy }
EOF
  if [ "$WHISPER" = 1 ]; then
    cat <<EOF

  whisper:
    image: $DISSLXT_WHISPER_IMAGE
    restart: unless-stopped
    networks: [speech]
$HART
    mem_limit: 1500m
    cpus: $CPUS
    pids_limit: 100
$LOGGING
EOF
  fi
  cat <<EOF

networks:
  intern: { internal: true }
  netz: {}
EOF
  if [ "$WHISPER" = 1 ]; then echo "  speech: { internal: true }"; fi
} | datei_schreiben "$ZIEL/docker-compose.yml" 0644

{
  echo "# disslxt – Einstellungen des Installers (nicht geheim; Geheimnisse stehen in app.env/db.env)"
  echo "SPRACHE=$SPRACHE"
  echo "DOMAIN=$DOMAIN"
  echo "ACME_MAIL=$ACME_MAIL"
  echo "SMTP_FROM=$SMTP_FROM"
  echo "WHISPER=$WHISPER"
  echo "PROJEKT=$PROJEKT"
  echo "DISSLXT_VERSION=$DISSLXT_VERSION"
  echo "INSTALLER_VERSION=$INSTALLER_VERSION"
  echo "APP_PORT=$APP_PORT"; echo "HTTP_PORT=$HTTP_PORT"; echo "HTTPS_PORT=$HTTPS_PORT"; echo "TLS=$TLS"; echo "BIND=$BIND"
  [ -z "$LIZENZ_URL" ] || echo "LIZENZ_URL=$LIZENZ_URL"
} | datei_schreiben "$ZIEL/disslxt.conf" 0600

docker compose --project-directory "$ZIEL" -f "$ZIEL/docker-compose.yml" config -q \
  || abbruch "$(t 'Die erzeugte docker-compose.yml ist fehlerhaft.' 'The generated docker-compose.yml is invalid.')"

# Installer-Dateien für `disslxt update`/`disslxt lizenz` und der Befehl `disslxt`
for f in install.sh disslxt lizenz.py versionen.env README.md LICENSE CHANGELOG.md; do
  [ -f "$HIER/$f" ] && install -m 0700 "$HIER/$f" "$ZIEL/installer/$f"
done
chmod 0600 "$ZIEL/installer/versionen.env"
install -m 0755 "$HIER/disslxt" /usr/local/bin/disslxt

# Tägliche Sicherung (03:30, die neuesten 7 bleiben): systemd-Timer, sonst cron
if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
  printf '%s\n' "[Unit]" "Description=disslxt – tägliche Sicherung" "After=docker.service" "" "[Service]" "Type=oneshot" \
    "ExecStart=/usr/local/bin/disslxt backup --leise" | datei_schreiben /etc/systemd/system/disslxt-sicherung.service 0644
  printf '%s\n' "[Unit]" "Description=disslxt – tägliche Sicherung" "" "[Timer]" "OnCalendar=*-*-* 03:30:00" "RandomizedDelaySec=20m" \
    "Persistent=true" "" "[Install]" "WantedBy=timers.target" | datei_schreiben /etc/systemd/system/disslxt-sicherung.timer 0644
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl enable --now disslxt-sicherung.timer >/dev/null 2>&1 || warn "$(t 'Timer für die tägliche Sicherung nicht aktiviert.' 'Timer for the daily backup not enabled.')"
elif [ -d /etc/cron.d ]; then
  echo "30 3 * * * root /usr/local/bin/disslxt backup --leise >/dev/null 2>&1" | datei_schreiben /etc/cron.d/disslxt-sicherung 0644
else
  warn "$(t 'Weder systemd noch cron – tägliche Sicherung bitte selbst einrichten: sudo disslxt backup' 'Neither systemd nor cron – please schedule the daily backup yourself: sudo disslxt backup')"
fi

# ─── Starten ────────────────────────────────────────────────────────────────
WARTEN=${DISSLXT_START_WARTEN:-240}; [[ "$WARTEN" =~ ^[0-9]{1,4}$ ]] || WARTEN=240
gesund_warten() {   # gesund_warten SEKUNDEN VERSION → 0, wenn /api/health mit dieser Version antwortet
  local _ antwort
  for _ in $(seq 1 "$1"); do
    antwort=$(curl -fsS --max-time 3 "http://127.0.0.1:$APP_PORT/api/health" 2>/dev/null || true)
    [[ "$antwort" == *'"status":"ok"'* && "$antwort" == *"\"version\":\"$2\""* ]] && return 0
    sleep 1
  done
  return 1
}
zurueckrollen() {
  err "$(t 'Die neue Version startet nicht – zurück zur vorherigen.' 'The new version does not start – rolling back.')"
  local f
  for f in docker-compose.yml disslxt.conf app.env db.env; do [ -f "$ZIEL/$f.vorher" ] && mv -f "$ZIEL/$f.vorher" "$ZIEL/$f"; done
  compose stop web backend >/dev/null 2>&1 || true
  # Die neue Version kann die Datenbank schon umgestellt haben: Stand von eben (vor dem Update) zurückspielen
  DISSLXT_ZIEL=$ZIEL bash "$HIER/disslxt" --db-einspielen "$ZIEL/daten/sicherung/datenbank.dump" \
    || err "$(t 'Datenbank nicht zurückgespielt – von Hand: sudo disslxt restore' 'Database not restored – by hand: sudo disslxt restore')"
  timeout "$((WARTEN + 60))" docker compose --project-directory "$ZIEL" -f "$ZIEL/docker-compose.yml" up -d --remove-orphans >/dev/null 2>&1 || true
  if gesund_warten "$WARTEN" "$ALT_VERSION"; then
    err "$(t "Zurückgerollt: disslxt $ALT_VERSION läuft wieder. Protokoll der neuen Version oben bzw. mit sudo disslxt logs backend." "Rolled back: disslxt $ALT_VERSION is running again. Log of the new version above or with sudo disslxt logs backend.")"
  else
    err "$(t 'Auch die vorherige Version antwortet nicht – sudo disslxt logs backend, Sicherungen in' 'The previous version does not respond either – sudo disslxt logs backend, backups in') $ZIEL/sicherungen"
  fi
  exit 1
}
if [ $KEIN_START -eq 0 ]; then
  log "$(t 'Starte disslxt …' 'Starting disslxt …')"
  # Zeitgrenze: startet ein Dienst immer wieder neu, würde compose sonst ewig auf „gesund“ warten
  if ! timeout "$((WARTEN + 60))" docker compose --project-directory "$ZIEL" -f "$ZIEL/docker-compose.yml" up -d --remove-orphans; then
    [ "$MODE" = update ] && zurueckrollen
    abbruch "$(t 'Start fehlgeschlagen – Protokoll: sudo disslxt logs' 'Start failed – log: sudo disslxt logs')"
  fi
  if gesund_warten "$WARTEN" "$DISSLXT_VERSION"; then
    log "$(t 'disslxt antwortet.' 'disslxt is responding.')"
  elif [ "$MODE" = update ]; then
    compose logs --tail 30 backend >&2 2>/dev/null || true
    zurueckrollen
  else
    abbruch "$(t 'disslxt antwortet nicht – Protokoll: sudo disslxt logs backend' 'disslxt is not responding – log: sudo disslxt logs backend')"
  fi
fi
rm -f "$ZIEL"/*.vorher

# ─── Erstes Konto (Owner) ───────────────────────────────────────────────────
ADMIN_HINWEIS=""
if [ $NEU -eq 1 ] && [ $KEIN_START -eq 0 ] && [ -n "$ADMIN_MAIL" ]; then
  PASS=${DISSLXT_ADMIN_PASS:-}; PASS_DATEI=""
  if [ -z "$PASS" ] && [ $JA -eq 0 ] && tty_da; then
    for _ in 1 2 3; do
      frage PASS "$(t "Passwort für $ADMIN_NAME (mind. 10 Zeichen, wird nicht angezeigt):" "Password for $ADMIN_NAME (at least 10 characters, hidden):")" "" geheim
      frage _pass2 "$(t 'Passwort wiederholen:' 'Repeat the password:')" "" geheim
      [ -n "$PASS" ] && [ "$PASS" = "$_pass2" ] && [ ${#PASS} -ge 10 ] && break
      warn "$(t 'Passwörter leer, zu kurz oder verschieden.' 'Passwords empty, too short or different.')"; PASS=""
    done
  fi
  if [ -z "$PASS" ]; then
    PASS=$(python3 -c "import secrets; print(secrets.token_urlsafe(18))")
    PASS_DATEI="$ZIEL/erstes-passwort.txt"
    printf '%s\n' "$PASS" | datei_schreiben "$PASS_DATEI" 0600
  fi
  rc=0; ausgabe=$(printf '%s\n' "$PASS" | compose exec -T backend node dist/verwaltung.js owner "$ADMIN_MAIL" "$ADMIN_NAME" 2>&1) || rc=$?
  PASS=""; _pass2=""
  case $rc in
    0) ADMIN_HINWEIS="$(t "Erstes Konto (Owner): $ADMIN_NAME <$ADMIN_MAIL>" "First account (owner): $ADMIN_NAME <$ADMIN_MAIL>")"
       [ -z "$PASS_DATEI" ] || ADMIN_HINWEIS="$ADMIN_HINWEIS – $(t "Passwort in $PASS_DATEI (nach dem ersten Anmelden ändern und die Datei löschen)" "password in $PASS_DATEI (change it after the first sign-in and delete the file)")" ;;
    3) rm -f "$PASS_DATEI"; ADMIN_HINWEIS="$(t 'Es gibt schon einen Owner – kein neues Konto angelegt.' 'There is already an owner – no new account created.')" ;;
    *) rm -f "$PASS_DATEI"
       warn "$(t 'Erstes Konto nicht angelegt' 'First account not created'): ${ausgabe##*$'\n'}"
       ADMIN_HINWEIS="$(t "Konto auf der Seite registrieren, dann: sudo disslxt admin $ADMIN_MAIL" "Sign up on the site, then: sudo disslxt admin $ADMIN_MAIL")" ;;
  esac
fi

# ─── Firewall ───────────────────────────────────────────────────────────────
REGELN=("$HTTP_PORT/tcp" "$HTTPS_PORT/tcp")
if [ "$MODE" = update ]; then
  :   # Firewall nur bei der Installation
elif command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
  if [ "$UFW" = ja ] || { [ -z "$UFW" ] && ja_nein "$(t 'ufw ist aktiv. Regeln für disslxt setzen' 'ufw is active. Add rules for disslxt') (${REGELN[*]})?" j; }; then
    for r in "${REGELN[@]}"; do ufw allow "$r" comment 'disslxt' >/dev/null; done
    log "$(t 'ufw-Regeln gesetzt' 'ufw rules added'): ${REGELN[*]}"
  else
    warn "$(t 'Firewall nicht geändert. Nötig sind:' 'Firewall not changed. Required:') ${REGELN[*]}"
  fi
else
  echo "$(t 'Firewall: Diese Ports müssen von außen erreichbar sein' 'Firewall: these ports must be reachable from outside'): ${REGELN[*]}"
fi

# ─── Fertig ─────────────────────────────────────────────────────────────────
if [ "$MODE" = update ]; then
  log "$(t 'Update fertig' 'Update done'): disslxt ${ALT_VERSION:-?} → $DISSLXT_VERSION · https://$DOMAIN"
  exit 0
fi
echo
log "$(t 'Fertig' 'Done'): https://$DOMAIN   (disslxt $DISSLXT_VERSION)"
[ -z "$ADMIN_HINWEIS" ] || echo "  $ADMIN_HINWEIS"
if [ -z "$SMTP_HOST" ]; then
  echo "  $(t 'Ohne SMTP kommen keine Bestätigungsmails. Registrierungen freischalten:' 'Without SMTP no confirmation emails are sent. Confirm sign-ups:') sudo disslxt bestaetigen MAIL"
fi
echo "  sudo disslxt status | update | backup | restore | logs | admin | lizenz | uninstall"
echo "  $(t 'Daten und Einstellungen' 'Data and settings'): $ZIEL  ·  $(t 'Datenschutz: außer der täglichen Lizenzprüfung keine Verbindungen nach Hause.' 'Privacy: apart from the daily license check, no phoning home.')"
