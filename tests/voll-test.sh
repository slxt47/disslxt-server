#!/usr/bin/env bash
# Volle Installation in einem Wegwerf-Container: Debian 12 mit eigenem Docker-Daemon (privilegiert, Docker in Docker),
# echte Images (lokal aus dem disslxt-Quellcode gebaut), lokale Registry für die Digests, Fake-Lizenzserver,
# HTTPS mit interner CA. Auf dem Host wird nichts installiert und kein Port geöffnet; alles endet mit dem Container.
#   bash tests/voll-test.sh [DISSLXT_QUELLCODE]          (Vorgabe: ~/disslxt)
# Fertige Images statt Bau: DISSLXT_TEST_BACKEND, DISSLXT_TEST_WEB; whisper nur mit DISSLXT_TEST_WHISPER.
# Ablauf im Container: tests/voll-ablauf.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
QUELLE=${1:-$HOME/disslxt}
NAME="disslxt-voll-test-$$"; tmp=$(mktemp -d)
aufraeumen() {
  docker rm -f -v "$NAME" >/dev/null 2>&1 || true
  docker rmi -f disslxt-voll-test/backend:1.0.1 disslxt-voll-test/backend:1.0.2 >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap aufraeumen EXIT

BACKEND=${DISSLXT_TEST_BACKEND:-}; WEB=${DISSLXT_TEST_WEB:-}; WHISPER=${DISSLXT_TEST_WHISPER:-}
if [ -z "$BACKEND" ]; then
  echo "▸ baue Backend aus $QUELLE …"
  docker build -q --build-arg DISSLXT_VERSION=1.0.0 -f "$QUELLE/backend/Dockerfile" -t disslxt-voll-test/backend:1.0.0 "$QUELLE" >/dev/null
  BACKEND=disslxt-voll-test/backend:1.0.0
fi
if [ -z "$WEB" ]; then
  echo "▸ baue Web (Caddy + Oberfläche) aus $QUELLE …"
  docker build -q -f "$QUELLE/deploy/caddy.Dockerfile" -t disslxt-voll-test/web:1.0.0 "$QUELLE" >/dev/null
  WEB=disslxt-voll-test/web:1.0.0
fi
# Varianten: 1.0.1 (Update) und 1.0.2 (startet nie → Rückweg)
printf 'FROM %s\nENV DISSLXT_VERSION=1.0.1\n' "$BACKEND" | docker build -q -t disslxt-voll-test/backend:1.0.1 - >/dev/null
printf 'FROM %s\nENV DISSLXT_VERSION=1.0.2\nCMD ["node", "-e", "process.exit(1)"]\n' "$BACKEND" | docker build -q -t disslxt-voll-test/backend:1.0.2 - >/dev/null
echo "▸ exportiere Images …"
mkdir -p "$tmp/images"
docker save -o "$tmp/images/backend-1.0.0.tar" "$BACKEND"
docker save -o "$tmp/images/backend-1.0.1.tar" disslxt-voll-test/backend:1.0.1
docker save -o "$tmp/images/backend-1.0.2.tar" disslxt-voll-test/backend:1.0.2
docker save -o "$tmp/images/web.tar" "$WEB"
[ -z "$WHISPER" ] || docker save -o "$tmp/images/whisper.tar" "$WHISPER"

docker build -q -t disslxt-voll-test:1 tests/voll >/dev/null
ssh-keygen -q -t ed25519 -N '' -C test -f "$tmp/test-schluessel"
mkdir -p "$tmp/repo"; cp -r install.sh get.sh disslxt lizenz.py versionen.env README.md LICENSE CHANGELOG.md signatur.pub scripts "$tmp/repo/"

# privilegiert: eigener Docker-Daemon im Container; /var/lib/docker als anonymes Volume (overlay2), kein veröffentlichter Port
docker run -d --name "$NAME" --privileged --hostname voll-test -v /var/lib/docker --memory 3g disslxt-voll-test:1 sleep infinity >/dev/null
docker cp "$tmp/images" "$NAME:/images"
docker cp "$tmp/repo" "$NAME:/repo"
docker cp "$tmp/test-schluessel" "$NAME:/test-schluessel"
docker cp "$tmp/test-schluessel.pub" "$NAME:/test.pub"
docker cp tests/attrappen/lizenzserver.py "$NAME:/lizenzserver.py"
docker cp tests/voll-ablauf.sh "$NAME:/voll-ablauf.sh"
rm -rf "$tmp/images"
rc=0; docker exec -e MIT_WHISPER="${WHISPER:+1}" "$NAME" bash /voll-ablauf.sh || rc=$?
[ $rc -eq 0 ] && echo "VOLL-TEST GRÜN" || { echo "VOLL-TEST ROT"; docker exec "$NAME" sh -c 'tail -20 /var/log/docker.log 2>/dev/null' || true; }
exit $rc
