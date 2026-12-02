#!/usr/bin/env bash
# Läuft IM privilegierten Wegwerf-Container (tests/voll-test.sh startet ihn): echte Installation mit get.sh.
# /images = lokal gebaute Images (docker save), /repo = dieser Installer, /test-schluessel = Wegwerf-Signaturschlüssel.
set -uo pipefail
FEHLER=0
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
nein() { printf '  \033[31m✕ %s\033[0m\n' "$*"; FEHLER=$((FEHLER + 1)); }
pruef() { local text=$1; shift; if "$@"; then ok "$text"; else nein "$text"; fi; }
D=chat.test.example; H=19181
K=DX-AAAAA-BBBBB-CCCCC-00001
PASS='Voll-Test Passphrase 2026'
api() { curl -sk --max-time 20 --resolve "$D:$H:127.0.0.1" -H "Origin: https://$D" "$@"; }
login() {   # login MAIL PASSWORT [COOKIEDATEI] → HTTP-Status
  api -o /tmp/login.json -w '%{http_code}' -c "${3:-/tmp/keks}" -H 'content-type: application/json' \
    -d "$(python3 -c 'import json,sys; print(json.dumps({"email": sys.argv[1], "password": sys.argv[2]}))' "$1" "$2")" \
    "https://$D:$H/api/auth/login"
}
health() { curl -fs --max-time 5 http://127.0.0.1:19120/api/health; }
export -f login api; export D H
CA=/opt/disslxt/caddy/data/caddy/pki/authorities/local/root.crt

echo "== 0. Vorbereitung: cgroup für den eigenen Docker, Registry mit den lokalen Images, Releases, Fake-Server"
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then   # wie docker:dind – Prozesse in eine Untergruppe, Controller freigeben
  mkdir -p /sys/fs/cgroup/init
  xargs -rn1 < /sys/fs/cgroup/cgroup.procs > /sys/fs/cgroup/init/cgroup.procs 2>/dev/null || :
  sed -e 's/ / +/g' -e 's/^/+/' < /sys/fs/cgroup/cgroup.controllers > /sys/fs/cgroup/cgroup.subtree_control 2>/dev/null || :
fi
tr -d - < /proc/sys/kernel/random/uuid > /etc/machine-id
IP=$(hostname -I | awk '{print $1}')
mkdir -p /reg && printf 'version: 0.1\nstorage:\n  filesystem:\n    rootdirectory: /reg/daten\nhttp:\n  addr: 127.0.0.1:19150\n' > /reg/config.yml
REG=$(command -v docker-registry || echo /usr/bin/docker-registry)
"$REG" serve /reg/config.yml >/tmp/registry.log 2>&1 &
for _ in $(seq 1 20); do curl -fs http://127.0.0.1:19150/v2/ >/dev/null && break; sleep 0.5; done
push() { skopeo copy -q --dest-tls-verify=false --digestfile /tmp/digest "docker-archive:$1" "docker://127.0.0.1:19150/$2" >/dev/null && cat /tmp/digest; }
B0=$(push /images/backend-1.0.0.tar disslxt-backend:1.0.0); B1=$(push /images/backend-1.0.1.tar disslxt-backend:1.0.1)
B2=$(push /images/backend-1.0.2.tar disslxt-backend:1.0.2); W=$(push /images/web.tar disslxt-web:1.0.0)
WH=""; [ -n "${MIT_WHISPER:-}" ] && WH=$(push /images/whisper.tar disslxt-whisper:1.0.0)
pruef "Images in der lokalen Registry (mit Digest)" bash -c '[[ "$1$2$3$4" =~ ^(sha256:[0-9a-f]{64}){4}$ ]]' _ "$B0" "$B1" "$B2" "$W"
rm -rf /images
release() {   # release VERSION BACKEND-DIGEST
  local v=$1 r=127.0.0.1:19150
  mkdir -p "/src-$v"; cp -r /repo/. "/src-$v/"
  sed -i "s/^DISSLXT_VERSION=.*/DISSLXT_VERSION=$v/; s/^INSTALLER_VERSION=.*/INSTALLER_VERSION=$v/
          s|^DISSLXT_BACKEND_IMAGE=.*|DISSLXT_BACKEND_IMAGE=$r/disslxt-backend:$v@$2|
          s|^DISSLXT_WEB_IMAGE=.*|DISSLXT_WEB_IMAGE=$r/disslxt-web:1.0.0@$W|
          s|^DISSLXT_WHISPER_IMAGE=.*|DISSLXT_WHISPER_IMAGE=$r/disslxt-whisper:1.0.0@${WH:-$W}|" "/src-$v/versionen.env"
  ( cd "/src-$v" && bash scripts/release-bauen.sh "/rel/$v" /test-schluessel >/dev/null )
}
release 1.0.0 "$B0"; release 1.0.1 "$B1"; release 1.0.2 "$B2"
( cd /rel && python3 -m http.server 19198 --bind 127.0.0.1 >/dev/null 2>&1 & )
echo "{\"$K\": \"gueltig\"}" > /tmp/lizenzen.json
python3 /lizenzserver.py "$IP:19199" &   # auch für das Backend im Container erreichbar (Adresse dieses Wegwerf-Servers)
sleep 1

echo "== 1. Installation mit get.sh: Docker wird installiert, signiertes Release, echte Images, HTTPS (interne CA)"
export DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.0 DISSLXT_SIGNATUR_PUB; DISSLXT_SIGNATUR_PUB=$(cat /test.pub)
export DISSLXT_LIZENZ_URL="http://$IP:19199/api/v1/pruefen" DISSLXT_TLS=intern DISSLXT_HTTP_PORT=19180 DISSLXT_HTTPS_PORT=$H DISSLXT_APP_PORT=19120
export DISSLXT_START_WARTEN=150
start=$(date +%s)
out=$(DISSLXT_ADMIN_PASS="$PASS" bash /repo/get.sh --lizenz $K --domain $D --mail admin@example.org --admin-name chef --ohne-smtp \
      ${MIT_WHISPER:+--whisper} --impressum https://verein.example.org/impressum --ja --ohne-ufw --docker-installieren 2>&1); rc=$?
echo "$out" | sed 's/^/     | /' | tail -12
pruef "Installation erfolgreich (rc=$rc, $(( $(date +%s) - start )) s)" [ $rc -eq 0 ]
[ $rc -eq 0 ] || { docker compose -p disslxt logs --tail 40 2>&1 | tail -40; echo "$FEHLER FEHLER"; exit 1; }
pruef "Docker vom Installer installiert, Compose v2" docker compose version
DIENSTE="db backend web${MIT_WHISPER:+ whisper}"
pruef "alle Dienste laufen ($DIENSTE)" bash -c 'for s in $1; do docker compose -p disslxt ps --status running --services | grep -qx "$s" || exit 1; done' _ "$DIENSTE"
pruef "backend gesund (Docker-Healthcheck)" bash -c '[ "$(docker inspect -f "{{.State.Health.Status}}" "$(docker compose -p disslxt ps -q backend)")" = healthy ]'

echo "== 2. Härtung und Netze"
pruef "alle Container read-only, ohne Capabilities, no-new-privileges" bash -c '
  for c in $(docker compose -p disslxt ps -q); do
    docker inspect -f "{{.HostConfig.ReadonlyRootfs}} {{.HostConfig.CapDrop}} {{.HostConfig.SecurityOpt}}" "$c" | grep -qx "true \[ALL\] \[no-new-privileges:true\]" || exit 1
  done'
pruef "Backend nur auf 127.0.0.1:19120" bash -c '[ "$(docker port "$(docker compose -p disslxt ps -q backend)")" = "3000/tcp -> 127.0.0.1:19120" ]'
pruef "Datenbank nur im internen Netz, ohne Port" bash -c 'c=$(docker compose -p disslxt ps -q db); [ "$(docker inspect -f "{{range \$k, \$v := .NetworkSettings.Networks}}{{\$k}} {{end}}" "$c")" = "disslxt_intern " ] && [ -z "$(docker port "$c")" ]'
pruef "Datenbank erreicht das Internet nicht" bash -c '! docker compose -p disslxt exec -T db sh -c "nc -z -w 3 1.1.1.1 443 || wget -q -T 3 -O /dev/null http://1.1.1.1" >/dev/null 2>&1'
if [ -n "${MIT_WHISPER:-}" ]; then
  pruef "whisper: Backend erreicht es, whisper selbst kein Internet" bash -c '
    docker compose -p disslxt exec -T backend node -e "fetch(\"http://whisper:8080/\").then(()=>process.exit(0)).catch(()=>process.exit(1))" &&
    ! docker compose -p disslxt exec -T whisper bash -c "timeout 3 bash -c \"</dev/tcp/1.1.1.1/443\"" >/dev/null 2>&1'
fi
pruef "machine-id nur lesbar im Backend" bash -c 'docker compose -p disslxt exec -T backend sh -c "cat /etc/machine-id && ! touch /etc/machine-id 2>/dev/null" | grep -qx "$(cat /etc/machine-id)"'
pruef "VAPID-Schlüsselpaar passt zusammen (P-256)" docker compose -p disslxt exec -T backend node -e '
  const e = require("crypto").createECDH("prime256v1");
  e.setPrivateKey(Buffer.from(process.env.VAPID_PRIVATE_KEY, "base64url"));
  process.exit(e.getPublicKey("base64url") === process.env.VAPID_PUBLIC_KEY ? 0 : 1);'

echo "== 3. HTTPS, Oberfläche, API"
pruef "HTTP → HTTPS" bash -c 'curl -s -o /dev/null -w "%{http_code} %{redirect_url}" --resolve "$1:19180:127.0.0.1" "http://$1:19180/" | grep -q "^30[18] https://$1"' _ $D
pruef "Oberfläche über HTTPS, Zertifikat gültig für die Domain (interne CA von Caddy)" bash -c 'curl -s --cacert "$3" --resolve "$1:$2:127.0.0.1" "https://$1:$2/" | grep -q "id=\"root\""' _ $D $H "$CA"
pruef "Sicherheits-Header (CSP) aus dem Caddyfile" bash -c 'curl -skI --resolve "$1:$2:127.0.0.1" "https://$1:$2/" | grep -qi "^content-security-policy:"' _ $D $H
pruef "/api/health: Version 1.0.0" bash -c 'curl -sk --resolve "$1:$2:127.0.0.1" "https://$1:$2/api/health" | grep -q "\"version\":\"1.0.0\""' _ $D $H
pruef "/api/instance: selbst gehostet, Impressum des Betreibers" bash -c 'curl -sk --resolve "$1:$2:127.0.0.1" "https://$1:$2/api/instance" | python3 -c "
import json, sys; d = json.load(sys.stdin)
assert d[\"selfHosted\"] is True and d[\"legal\"] == {\"imprint\": \"https://verein.example.org/impressum\", \"privacy\": None, \"terms\": None}, d"' _ $D $H

echo "== 4. Erstes Konto (Owner) und Lizenz im Admin-Bereich"
pruef "Owner chef meldet sich an" bash -c '[ "$(login admin@example.org "$1")" = 200 ] && python3 -c "import json; u=json.load(open(\"/tmp/login.json\"))[\"user\"]; assert u[\"username\"]==\"chef\" and u[\"role\"]==\"owner\", u"' _ "$PASS"
lizenz_json() { api -b /tmp/keks "https://$D:$H/api/admin/license"; }
for _ in $(seq 1 45); do lizenz_json | grep -q '"checkedAt":"' && break; sleep 2; done
pruef "Lizenz: aktiv, gültig, Inhaber, Schlüssel maskiert (erste Prüfung 30 s nach dem Start)" bash -c 'python3 -c "
import json, sys; l = json.loads(sys.argv[1])[\"license\"]
assert l[\"active\"] and l[\"valid\"] and l[\"name\"] == \"Test e. V.\" and l[\"key\"] == \"DX-AAAAA…00001\" and l[\"version\"] == \"1.0.0\", l" "$1"' _ "$(lizenz_json)"
pruef "Lizenzanfragen von Installer und App: 4 Felder, gleiche anonyme Kennung" python3 - <<'PY'
import json, hashlib
z = [json.loads(l) for l in open('/tmp/lizenz-anfragen.log')]
k = hashlib.sha256(('disslxt:' + open('/etc/machine-id').read().strip()).encode()).hexdigest()[:32]
assert len(z) >= 2, z
assert all(set(a) == {'schluessel', 'produkt', 'server', 'version'} and a['produkt'] == 'disslxt' and a['server'] == k for a in z), z
PY
pruef "ohne Anmeldung keine Lizenzdaten (401)" bash -c '[ "$(api -o /dev/null -w "%{http_code}" "https://$D:$H/api/admin/license")" = 401 ]'

echo "== 5. Ohne SMTP: Registrierung bestätigen, Admin vergeben"
reg() { api -o /dev/null -w '%{http_code}' -H 'content-type: application/json' \
  -d "{\"email\":\"$1\",\"username\":\"$2\",\"password\":\"$PASS\"}" "https://$D:$H/api/auth/register"; }
pruef "Registrierung angenommen (202)" [ "$(reg gast@example.org gast)" = 202 ]
pruef "Anmeldung vor der Bestätigung abgelehnt" bash -c '[ "$(login gast@example.org "$1" /tmp/k2)" = 403 ]' _ "$PASS"
pruef "sudo disslxt bestaetigen" bash -c 'disslxt bestaetigen gast@example.org | grep -q freigeschaltet'
pruef "danach Anmeldung ok" bash -c '[ "$(login gast@example.org "$1" /tmp/k2)" = 200 ]' _ "$PASS"
pruef "normale Nutzer sehen die Lizenz nicht (403)" bash -c '[ "$(api -o /dev/null -w "%{http_code}" -b /tmp/k2 "https://$D:$H/api/admin/license")" = 403 ]'
pruef "sudo disslxt admin → Rolle admin" bash -c 'disslxt admin gast@example.org | grep -q "ist Admin" && login gast@example.org "$1" /tmp/k2 >/dev/null && grep -q "\"role\":\"admin\"" /tmp/login.json' _ "$PASS"

echo "== 6. Sicherung und Wiederherstellung (echte Datenbank)"
disslxt backup >/dev/null 2>&1; B=$(ls -1t /opt/disslxt/sicherungen/*.tar.gz | head -1)
pruef "Sicherung mit pg_dump (PGDMP)" bash -c 'tar -xzOf "$1" daten/sicherung/datenbank.dump | head -c 5 | grep -q PGDMP' _ "$B"
reg spaeter@example.org spaeter >/dev/null; disslxt bestaetigen spaeter@example.org >/dev/null
pruef "neues Konto nach der Sicherung meldet sich an" bash -c '[ "$(login spaeter@example.org "$1" /tmp/k3)" = 200 ]' _ "$PASS"
out=$(disslxt restore "$B" --ja 2>&1); rc=$?
pruef "restore ok (rc=$rc)" [ $rc -eq 0 ]
for _ in $(seq 1 60); do health >/dev/null && break; sleep 2; done
pruef "nach restore: späteres Konto weg, früheres da" bash -c '[ "$(login spaeter@example.org "$1" /tmp/k3)" = 401 ] && [ "$(login gast@example.org "$1" /tmp/k2)" = 200 ]' _ "$PASS"

echo "== 7. Update auf 1.0.1 (Lizenz, Signatur, anhalten, sichern, neue Images)"
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.1 disslxt update 2>&1); rc=$?
echo "$out" | sed 's/^/     | /' | tail -4
pruef "Update ok (rc=$rc)" [ $rc -eq 0 ]
pruef "läuft als 1.0.1" bash -c 'curl -fs http://127.0.0.1:19120/api/health | grep -q "\"version\":\"1.0.1\""'
pruef "Daten erhalten (Owner meldet sich an)" bash -c '[ "$(login admin@example.org "$1")" = 200 ]' _ "$PASS"

echo "== 8. Update auf 1.0.2, die nicht startet → automatisch zurück auf 1.0.1"
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.2 disslxt update 2>&1); rc=$?
echo "$out" | grep -E "Zurückgerollt|startet nicht|antwortet" | sed 's/^/     | /'
pruef "Update schlägt fehl (rc=$rc)" [ $rc -ne 0 ]
pruef "zurückgerollt: 1.0.1 antwortet" bash -c 'grep -q "Zurückgerollt" <<< "$1" && curl -fs http://127.0.0.1:19120/api/health | grep -q "\"version\":\"1.0.1\""' _ "$out"
pruef "Daten erhalten (Owner und gast melden sich an)" bash -c '[ "$(login admin@example.org "$1")" = 200 ] && [ "$(login gast@example.org "$1" /tmp/k2)" = 200 ]' _ "$PASS"
pruef "HTTPS wieder erreichbar" bash -c 'for _ in $(seq 1 30); do curl -sk --resolve "$1:$2:127.0.0.1" "https://$1:$2/api/health" | grep -q 1.0.1 && exit 0; sleep 2; done; exit 1' _ $D $H

echo "== 9. status, uninstall"
pruef "status: Version, Lizenz, Dienste" bash -c 'o=$(disslxt status 2>&1); grep -q "disslxt 1.0.1" <<< "$o" && grep -q "Lizenz gültig" <<< "$o" && grep -q backend <<< "$o"'
disslxt uninstall --alles --ja >/dev/null 2>&1
pruef "alles entfernt (Container, Netze, /opt/disslxt, Befehl)" bash -c '[ -z "$(docker ps -aq --filter label=com.docker.compose.project=disslxt)" ] && [ ! -e /opt/disslxt ] && [ ! -e /usr/local/bin/disslxt ]'

echo
if [ $FEHLER -eq 0 ]; then echo "ALLES GRÜN"; else echo "$FEHLER FEHLER"; fi
exit $FEHLER
