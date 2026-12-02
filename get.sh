#!/usr/bin/env bash
# disslxt – Ein-Zeilen-Installation (eigener Chat-Server):
#
#   curl -fsSL https://disslxt-info.slxt.org/get.sh | sudo bash
#   curl -fsSL https://disslxt-info.slxt.org/get.sh | sudo bash -s -- --lizenz DX-XXXXX-XXXXX-XXXXX-XXXXX --sprache en
#
# https://disslxt-info.slxt.org/get.sh leitet auf …/releases/latest/download/get.sh dieses Repos weiter.
#
# Lädt das neueste Release von github.com/slxt47/disslxt-server (disslxt-server.tar.gz), prüft die Signatur
# (ssh-keygen -Y verify mit dem unten eingetragenen Schlüssel) und die SHA-256-Prüfsumme und startet install.sh.
# Alle Optionen werden an install.sh durchgereicht (siehe README.md). Ohne gültige Signatur wird nichts ausgeführt.
set -euo pipefail
umask 077

RELEASES=${DISSLXT_SERVER_URL:-https://github.com/slxt47/disslxt-server/releases/latest/download}
for a in "$@"; do case "$a" in --version=*) RELEASES="https://github.com/slxt47/disslxt-server/releases/download/v${a#--version=}" ;; esac; done
# Öffentlicher Schlüssel der Releases (gleich in disslxt und signatur.pub; die CI prüft, dass alle drei übereinstimmen).
# Signiert wird nur auf dem Server des Herausgebers (scripts/release-signieren.sh), nie auf GitHub.
SIGNATUR_PUB=${DISSLXT_SIGNATUR_PUB:-"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIG2Y+7EO19rYwBOL4Pp9kUo5jtV+VgXMwM/325kNsRO/ disslxt-server release"}

rot() { printf '\033[1;31m%s\033[0m\n' "$*" >&2; }
EN=0; vorher=""; for a in "$@"; do { [ "$vorher" = --sprache ] || [ "$vorher" = --language ]; } && [ "$a" = en ] && EN=1; vorher=$a; done
t() { if [ $EN -eq 1 ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

[ "$(id -u)" -eq 0 ] || { rot "$(t 'Bitte mit sudo ausführen:' 'Please run with sudo:')  curl -fsSL https://disslxt-info.slxt.org/get.sh | sudo bash"; exit 1; }
[ "$(uname -s)" = Linux ] || { rot "$(t 'disslxt läuft auf Linux-Servern.' 'disslxt runs on Linux servers.')"; exit 1; }
case "$(uname -m)" in x86_64|amd64|aarch64|arm64) ;; *) rot "$(t 'Nicht unterstützte Architektur' 'Unsupported architecture'): $(uname -m)"; exit 1 ;; esac

paket() {
  if command -v apt-get >/dev/null; then DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@" >/dev/null
  elif command -v dnf >/dev/null; then dnf install -y -q "$@" >/dev/null
  elif command -v yum >/dev/null; then yum install -y -q "$@" >/dev/null
  elif command -v pacman >/dev/null; then pacman -Sy --noconfirm --needed "$@" >/dev/null
  elif command -v zypper >/dev/null; then zypper --non-interactive install "$@" >/dev/null
  else rot "$(t 'Bitte von Hand installieren:' 'Please install by hand:') $*"; exit 1; fi
}
command -v curl >/dev/null || paket curl
command -v tar >/dev/null || paket tar
command -v sha256sum >/dev/null || paket coreutils
command -v python3 >/dev/null || paket python3
if ! command -v ssh-keygen >/dev/null; then
  if command -v apt-get >/dev/null; then paket openssh-client; elif command -v pacman >/dev/null; then paket openssh; else paket openssh-clients || paket openssh; fi
fi
{ ssh-keygen -Y verify 2>&1 || true; } | grep -qi 'usage\|too few\|missing' || { rot "$(t 'ssh-keygen ist zu alt (OpenSSH ≥ 8.1 nötig).' 'ssh-keygen is too old (OpenSSH ≥ 8.1 needed).')"; exit 1; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
printf '\033[1;32m▸\033[0m %s\n' "$(t 'Lade den disslxt-Installer …' 'Downloading the disslxt installer …')"
for f in disslxt-server.tar.gz SHA256SUMS SHA256SUMS.sig; do
  curl -fsSL --max-time 120 -o "$tmp/$f" "$RELEASES/$f" || { rot "$(t 'Download fehlgeschlagen' 'Download failed'): $RELEASES/$f"; exit 1; }
done
printf 'release@disslxt.slxt.org namespaces="disslxt-server" %s\n' "$SIGNATUR_PUB" > "$tmp/erlaubt"
if ! ssh-keygen -Y verify -f "$tmp/erlaubt" -I release@disslxt.slxt.org -n disslxt-server -s "$tmp/SHA256SUMS.sig" < "$tmp/SHA256SUMS" >/dev/null 2>&1; then
  rot "$(t 'Signatur ungültig – der Download stammt nicht aus einem disslxt-Release. Nichts wurde ausgeführt.' 'Invalid signature – the download is not a disslxt release. Nothing was executed.')"; exit 1
fi
( cd "$tmp" && grep ' disslxt-server.tar.gz$' SHA256SUMS | sha256sum -c --status ) \
  || { rot "$(t 'Prüfsumme stimmt nicht – nichts wurde ausgeführt.' 'Checksum mismatch – nothing was executed.')"; exit 1; }
printf '\033[1;32m▸\033[0m %s\n' "$(t 'Signatur und Prüfsumme in Ordnung.' 'Signature and checksum OK.')"
tar -xzf "$tmp/disslxt-server.tar.gz" -C "$tmp" --no-same-owner

ARGS=(); for a in "$@"; do case "$a" in --version=*) ;; *) ARGS+=("$a") ;; esac; done
rc=0; bash "$tmp/disslxt-server/install.sh" ${ARGS[@]+"${ARGS[@]}"} || rc=$?
exit $rc
