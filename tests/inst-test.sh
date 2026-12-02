#!/usr/bin/env bash
# Installer-Test im Wegwerf-Container (debian:12 mit Docker-/systemctl-/ufw-Attrappen) – der echte Docker-Daemon wird
# nur zum Starten des Testcontainers benutzt, der Container bekommt KEINEN Docker-Socket und kein Netz nach außen nötig.
#   bash tests/inst-test.sh
# Ablauf: Wegwerf-Signaturschlüssel → signierte Releases 1.0.0/1.0.1/1.0.2 (kaputt) + manipulierte Releases →
# tests/inst-ablauf.sh im Container (Fake-Lizenzserver, Fake-Release-Server) → Schutz-Test mit dem Hostname des
# Entwicklungsservers (nur als Prüfsumme im Installer) → erzeugte Compose-Datei mit dem echten `docker compose config`.
# Die volle Installation mit echtem Docker, echten Images und HTTPS prüft tests/voll-test.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d); NAME="disslxt-inst-test-$$"
trap 'docker rm -f "$NAME" "$NAME-p" >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT

docker build -q -t disslxt-inst-test:1 tests/attrappen >/dev/null
ssh-keygen -q -t ed25519 -N '' -C test -f "$tmp/test-schluessel"
D=$(printf 'sha256:%064d' 0)
release() {   # release VERSION BACKEND-TAG
  local v=$1 b=$2
  mkdir -p "$tmp/src-$v"; cp -r install.sh get.sh disslxt lizenz.py versionen.env README.md LICENSE CHANGELOG.md signatur.pub scripts "$tmp/src-$v/"
  sed -i "s/^DISSLXT_VERSION=.*/DISSLXT_VERSION=$v/; s/^INSTALLER_VERSION=.*/INSTALLER_VERSION=$v/
          s|^DISSLXT_BACKEND_IMAGE=.*|DISSLXT_BACKEND_IMAGE=ghcr.io/slxt47/disslxt-backend:$b@$D|
          s|^DISSLXT_WEB_IMAGE=.*|DISSLXT_WEB_IMAGE=ghcr.io/slxt47/disslxt-web:$v@$D|
          s|^DISSLXT_WHISPER_IMAGE=.*|DISSLXT_WHISPER_IMAGE=ghcr.io/slxt47/disslxt-whisper:$v@$D|" "$tmp/src-$v/versionen.env"
  ( cd "$tmp/src-$v" && bash scripts/release-bauen.sh "$tmp/rel/$v" "$tmp/test-schluessel" >/dev/null )
}
release 1.0.0 1.0.0; release 1.0.1 1.0.1; release 1.0.2 1.0.2-kaputt
# Release mit Platzhaltern (wie vor dem ersten Image-Release)
mkdir -p "$tmp/src-platzhalter"; cp -r install.sh get.sh disslxt lizenz.py versionen.env README.md LICENSE CHANGELOG.md signatur.pub scripts "$tmp/src-platzhalter/"
sed -i 's|@sha256:.*|@sha256:AUSSTEHEND|' "$tmp/src-platzhalter/versionen.env"
( cd "$tmp/src-platzhalter" && bash scripts/release-bauen.sh "$tmp/rel/platzhalter" "$tmp/test-schluessel" >/dev/null )
# manipuliert (a): anderes Archiv samt passender Prüfsumme, aber die Signatur von 1.0.0 → Signatur ungültig
mkdir -p "$tmp/rel/kaputt"; cp "$tmp/rel/1.0.1/disslxt-server.tar.gz" "$tmp/rel/1.0.1/SHA256SUMS" "$tmp/rel/kaputt/"
cp "$tmp/rel/1.0.0/SHA256SUMS.sig" "$tmp/rel/kaputt/"
# manipuliert (b): Signatur und Prüfsummen von 1.0.0, aber das Archiv von 1.0.1 → Prüfsumme stimmt nicht
mkdir -p "$tmp/rel/falsch"; cp "$tmp/rel/1.0.0/SHA256SUMS" "$tmp/rel/1.0.0/SHA256SUMS.sig" "$tmp/rel/falsch/"
cp "$tmp/rel/1.0.1/disslxt-server.tar.gz" "$tmp/rel/falsch/"

docker run -d --name "$NAME" --network none --hostname testserver disslxt-inst-test:1 sleep infinity >/dev/null
docker cp "$tmp/rel" "$NAME:/rel"
docker cp "$tmp/test-schluessel.pub" "$NAME:/test.pub"
docker exec "$NAME" mkdir -p /src
docker cp get.sh "$NAME:/src/get.sh"
docker cp tests/inst-ablauf.sh "$NAME:/inst-ablauf.sh"
rc=0; docker exec "$NAME" bash /inst-ablauf.sh || rc=$?

# Der Installer kennt den Entwicklungsserver nur als Prüfsumme. Prüfbar ist das nur dort: DISSLXT_SCHUTZ_HOST=$(hostname)
if [ -n "${DISSLXT_SCHUTZ_HOST:-}" ]; then
echo "== 14. Schutz: Hostname des Entwicklungsservers → Abbruch"
docker run -d --name "$NAME-p" --network none --hostname "$DISSLXT_SCHUTZ_HOST" disslxt-inst-test:1 sleep infinity >/dev/null
docker cp "$tmp/rel" "$NAME-p:/rel"
out=$(docker exec "$NAME-p" bash -c 'tar -xzf /rel/1.0.0/disslxt-server.tar.gz -C /tmp && bash /tmp/disslxt-server/install.sh --lizenz DX-AAAAA-BBBBB-CCCCC-00001 --domain a.example.org --mail a@example.org --ja 2>&1') && p=0 || p=$?
if [ $p -ne 0 ] && grep -q "NIE ausgeführt" <<< "$out" && ! docker exec "$NAME-p" test -e /opt/disslxt/app.env; then echo "  ✓ Abbruch auf dem Entwicklungsserver"; else echo "  ✕ kein Abbruch auf dem Entwicklungsserver"; rc=1; fi
else
echo "== 14. Schutz-Hostname: übersprungen (DISSLXT_SCHUTZ_HOST nicht gesetzt)"
fi

echo "== 15. Erzeugte Compose-Datei mit dem echten docker compose prüfen"
docker exec "$NAME" bash -c 'export DISSLXT_LIZENZ_URL=http://127.0.0.1:19199/api/v1/pruefen DISSLXT_SIGNATUR_PUB="$(cat /test.pub)" DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.0
  pgrep -f lizenzserver.py >/dev/null || { python3 /attrappen/lizenzserver.py & sleep 0.3; }
  pgrep -f "http.server 19198" >/dev/null || { (cd /rel && python3 -m http.server 19198 --bind 127.0.0.1 >/dev/null 2>&1 &); sleep 0.5; }
  echo "{\"DX-AAAAA-BBBBB-CCCCC-00001\": \"gueltig\"}" > /tmp/lizenzen.json
  DISSLXT_ADMIN_PASS=Lange-Test-Passphrase-1 bash /src/get.sh --lizenz DX-AAAAA-BBBBB-CCCCC-00001 --domain chat.example.org --mail admin@example.org --ja --ohne-ufw --whisper >/dev/null 2>&1' || { echo "  ✕ Installation für Compose-Prüfung"; rc=1; }
mkdir -p "$tmp/erzeugt"; docker cp "$NAME:/opt/disslxt/." "$tmp/erzeugt/" >/dev/null
if docker compose --project-directory "$tmp/erzeugt" -f "$tmp/erzeugt/docker-compose.yml" config -q; then echo "  ✓ docker compose config (echt) ohne Fehler"; else echo "  ✕ docker compose config"; rc=1; fi
docker compose --project-directory "$tmp/erzeugt" -f "$tmp/erzeugt/docker-compose.yml" config --services | tr '\n' ' '; echo
[ -n "${AUSGABE:-}" ] && { rm -rf "$AUSGABE"; cp -r "$tmp/erzeugt" "$AUSGABE"; echo "  Kopie der erzeugten Dateien: $AUSGABE"; }
[ $rc -eq 0 ] && echo "INSTALLER-TEST GRÜN" || echo "INSTALLER-TEST ROT"
exit $rc
