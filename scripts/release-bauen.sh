#!/usr/bin/env bash
# Release-Dateien bauen: disslxt-server.tar.gz + get.sh + SHA256SUMS (+ SHA256SUMS.sig, wenn ein Schlüssel angegeben ist).
#   bash scripts/release-bauen.sh AUSGABE [PRIVATER_SCHLÜSSEL]
# Die CI (.github/workflows/release.yml) baut ohne Schlüssel (Entwurf); signiert wird nur auf dem Server des
# Herausgebers mit scripts/release-signieren.sh. tests/inst-test.sh signiert mit einem Wegwerf-Schlüssel.
# Das Archiv ist reproduzierbar (feste Reihenfolge, Besitzer, Zeitstempel; gzip -n).
set -euo pipefail
cd "$(dirname "$0")/.."
aus=$1; schluessel=${2:-}
mkdir -p "$aus"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/disslxt-server"
for f in install.sh get.sh disslxt lizenz.py versionen.env README.md LICENSE CHANGELOG.md signatur.pub; do cp "$f" "$tmp/disslxt-server/$f"; done
chmod 644 "$tmp/disslxt-server/"*
chmod 755 "$tmp/disslxt-server/install.sh" "$tmp/disslxt-server/get.sh" "$tmp/disslxt-server/disslxt"
tar --sort=name --owner=0 --group=0 --numeric-owner --mtime='2026-01-01 00:00Z' -cf - -C "$tmp" disslxt-server \
  | gzip -n -9 > "$aus/disslxt-server.tar.gz"
cp get.sh "$aus/get.sh"
( cd "$aus" && sha256sum disslxt-server.tar.gz get.sh > SHA256SUMS )
if [ -n "$schluessel" ]; then
  rm -f "$aus/SHA256SUMS.sig"
  ssh-keygen -q -Y sign -f "$schluessel" -n disslxt-server "$aus/SHA256SUMS"
fi
ls -l "$aus"
