#!/usr/bin/env bash
# Läuft IM Wegwerf-Container (tests/inst-test.sh startet ihn): Installer-Abläufe gegen Attrappen und Fake-Server.
# /rel/1.0.0, /rel/1.0.1 = signierte Releases, /rel/1.0.2 = signiert, aber das Backend startet nie (Rückweg),
# /rel/kaputt + /rel/falsch = manipuliert, /rel/platzhalter = ohne Image-Digests, /test.pub = Wegwerf-Schlüssel.
set -uo pipefail
FEHLER=0
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
nein() { printf '  \033[31m✕ %s\033[0m\n' "$*"; FEHLER=$((FEHLER + 1)); }
pruef() { local text=$1; shift; if "$@"; then ok "$text"; else nein "$text"; fi; }
rechte() { [ "$(stat -c %a "$1")" = "$2" ]; }
wert() { sed -n "s/^$2='\(.*\)'$/\1/p" "$1"; }

export DISSLXT_LIZENZ_URL=http://127.0.0.1:19199/api/v1/pruefen
export DISSLXT_SIGNATUR_PUB; DISSLXT_SIGNATUR_PUB=$(cat /test.pub)
GUELTIG=DX-AAAAA-BBBBB-CCCCC-00001
ZWEITER=DX-AAAAA-BBBBB-CCCCC-00003
echo "{\"$GUELTIG\": \"gueltig\", \"$ZWEITER\": \"gueltig\"}" > /tmp/lizenzen.json
python3 /attrappen/lizenzserver.py & sleep 0.3
( cd /rel && python3 -m http.server 19198 --bind 127.0.0.1 >/dev/null 2>&1 & ); sleep 0.5
export DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.0
export DISSLXT_START_WARTEN=8     # Attrappe antwortet sofort – nicht 4 Minuten auf die kaputte Version warten
GEMEINSAM=(--domain chat.example.org --mail admin@example.org --ja --ohne-ufw)
ADMIN_PASS='Lange Test-Passphrase 7'

echo "== 1. Manipuliertes Release → get.sh bricht ab"
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/kaputt bash /src/get.sh --lizenz $GUELTIG "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "Abbruch (rc=$rc)" [ $rc -ne 0 ]
pruef "Meldung Signatur" grep -q "Signatur ungültig" <<< "$out"
pruef "nichts installiert" [ ! -e /opt/disslxt ]
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/falsch bash /src/get.sh --lizenz $GUELTIG "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "falsches Archiv → Abbruch wegen Prüfsumme" bash -c '[ "$1" -ne 0 ] && grep -q "Prüfsumme stimmt nicht" <<< "$2"' _ $rc "$out"
pruef "nichts installiert" [ ! -e /opt/disslxt ]

echo "== 2. Release ohne Image-Digests (Platzhalter) → Abbruch vor allem anderen"
: > /tmp/lizenz-anfragen.log
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/platzhalter bash /src/get.sh --lizenz $GUELTIG "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "Abbruch (rc=$rc)" bash -c '[ "$1" -ne 0 ] && grep -q "noch keine fertigen Images" <<< "$2"' _ $rc "$out"
pruef "keine Lizenzanfrage, nichts geschrieben" bash -c '[ ! -s /tmp/lizenz-anfragen.log ] && [ ! -e /opt/disslxt/app.env ]'

echo "== 3. Ungültiger Schlüssel → Abbruch"
out=$(bash /src/get.sh --lizenz DX-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "Abbruch (rc=$rc)" [ $rc -ne 0 ]
pruef "Meldung des Lizenzservers angezeigt" grep -q "gibt es nicht (Fake)" <<< "$out"
pruef "keine app.env, kein Befehl" [ ! -e /opt/disslxt/app.env ] && [ ! -e /usr/local/bin/disslxt ]
out=$(bash /src/get.sh --lizenz "kein-schluessel" "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "falsches Format → Abbruch" [ $rc -ne 0 ]
out=$(bash /src/get.sh --lizenz AG-AAAAA-BBBBB-CCCCC-00001 "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "Agora-Schlüssel (AG-…) → Abbruch" [ $rc -ne 0 ]

echo "== 4. Gültiger Schlüssel → Installation (SMTP, whisper, Rechtstexte, erstes Konto)"
: > /tmp/docker.log; : > /tmp/lizenz-anfragen.log; echo "leer" > /tmp/db-inhalt
# genau wie in der Lizenz-Mail: curl … | sudo bash -s -- --lizenz DX-…  (hier: cat statt curl)
out=$(cat /src/get.sh | DISSLXT_SMTP_PASS='Sehr$geheim"Pass' DISSLXT_ADMIN_PASS="$ADMIN_PASS" bash -s -- --lizenz "dx aaaaa bbbbb ccccc 00001" "${GEMEINSAM[@]}" \
      --admin Anna@Example.org --admin-name anna --whisper --smtp-host smtp.example.org --smtp-user disslxt --smtp-from chat@example.org \
      --impressum https://verein.example.org/impressum --datenschutz 'https://verein.example.org/datenschutz#chat' 2>&1); rc=$?
echo "$out" | sed 's/^/     | /' | tail -10
pruef "Installation erfolgreich (rc=$rc)" [ $rc -eq 0 ]
for f in app.env db.env disslxt.conf lizenz.json; do pruef "$f ist 0600" rechte /opt/disslxt/$f 600; done
pruef "sicherungen ist 0700" rechte /opt/disslxt/sicherungen 700
pruef "daten/db gehört 70 (postgres), 0700" bash -c '[ "$(stat -c %u:%a /opt/disslxt/daten/db)" = 70:700 ]'
pruef "daten/uploads gehört 1000 (node)" [ "$(stat -c %u:%g /opt/disslxt/daten/uploads)" = 1000:1000 ]
A=/opt/disslxt/app.env
pruef "Schlüssel normalisiert in app.env" grep -q "^DISSLXT_LIZENZ='$GUELTIG'$" $A
pruef "PUBLIC_URL und ALLOWED_ORIGINS" bash -c 'grep -q "^PUBLIC_URL='"'"'https://chat.example.org'"'"'$" "$1" && grep -q "^ALLOWED_ORIGINS='"'"'https://chat.example.org'"'"'$" "$1"' _ $A
pruef "SMTP: Transport, Passwort wörtlich, Absender" bash -c 'grep -q "^MAIL_TRANSPORT='"'"'smtp'"'"'" "$1" && grep -qF "SMTP_PASS='"'"'Sehr\$geheim\"Pass'"'"'" "$1" && grep -qF "MAIL_FROM='"'"'disslxt <chat@example.org>'"'"'" "$1" && grep -q "^SMTP_SECURE='"'"'false'"'"'" "$1"' _ $A
DBP=$(wert /opt/disslxt/db.env POSTGRES_PASSWORD); ZF=$(wert $A TWO_FACTOR_KEY); VP=$(wert $A VAPID_PUBLIC_KEY)
pruef "Datenbank-Passwort zufällig (48 Hex) und gleich in DATABASE_URL" bash -c '[[ "$1" =~ ^[0-9a-f]{48}$ ]] && grep -q "^DATABASE_URL='"'"'postgres://disslxt:$1@db:5432/disslxt'"'"'$" "$2"' _ "$DBP" $A
pruef "TWO_FACTOR_KEY: 32 Byte base64" python3 -c "import base64,sys; assert len(base64.b64decode(sys.argv[1])) == 32" "$ZF"
pruef "VAPID-Schlüssel erzeugt (mit Node im Backend-Image, ohne Netz)" bash -c '[ ${#1} -eq 87 ] && grep -q "^VAPID_SUBJECT='"'"'mailto:admin@example.org'"'"'$" "$2" && grep -q "docker run --rm --network none --read-only --cap-drop ALL" /tmp/docker.log' _ "$VP" $A
pruef "Rechtstexte eingetragen, Nutzungsbedingungen leer" bash -c 'grep -q "^DISSLXT_IMPRESSUM_URL='"'"'https://verein.example.org/impressum'"'"'$" "$1" && grep -q "^DISSLXT_DATENSCHUTZ_URL=" "$1" && ! grep -q NUTZUNGSBEDINGUNGEN "$1"' _ $A
pruef "WHISPER_URL gesetzt" grep -q "^WHISPER_URL='http://whisper:8080'$" $A
pruef "keine Geheimnisse in der Ausgabe" bash -c '! grep -qF -e "$1" -e "$2" -e "Sehr\$geheim" -e "$3" -e "$4" <<< "$5"' _ "$DBP" "$ZF" "$VP" "$ADMIN_PASS" "$out"
pruef "Schlüssel in der Ausgabe nur maskiert" bash -c '! grep -qF "$1" <<< "$2"' _ "$GUELTIG" "$out"
C=/opt/disslxt/docker-compose.yml
pruef "Compose: Images mit Digest, Postgres 16" bash -c 'grep -q "image: ghcr.io/slxt47/disslxt-backend:1.0.0@sha256:" "$1" && grep -q "image: ghcr.io/slxt47/disslxt-web:1.0.0@sha256:" "$1" && grep -q "image: postgres:16" "$1"' _ $C
pruef "Compose: Backend nur 127.0.0.1:8120, machine-id nur lesbar" bash -c 'grep -q "ports: \[\"127.0.0.1:8120:3000\"\]" "$1" && grep -q "/etc/machine-id:/etc/machine-id:ro" "$1"' _ $C
pruef "Compose: web mit Domain, Backend-Adresse, ohne trusted_proxies" bash -c 'grep -q "DISSLXT_SITE: \"chat.example.org\"" "$1" && grep -q "DISSLXT_BACKEND: \"127.0.0.1:8120\"" "$1" && grep -q "DISSLXT_TRUSTED_PROXIES: \"\"" "$1" && grep -q "^        email admin@example.org$" "$1" && grep -q "^        admin off$" "$1"' _ $C
pruef "Compose: whisper im internen Netz speech" bash -c 'grep -q "^  whisper:" "$1" && grep -q "speech: { internal: true }" "$1"' _ $C
pruef "Compose gültig (YAML + Härtung)" docker compose --project-directory /opt/disslxt -f $C config -q
pruef "Images geholt (4) und gestartet" bash -c '[ "$(grep -c "^docker pull" /tmp/docker.log)" -eq 4 ] && grep -q "compose .* up -d" /tmp/docker.log'
pruef "erstes Konto: owner anna@example.org anna, Passwort über stdin" grep -q "^owner anna@example.org anna len=${#ADMIN_PASS}$" /tmp/verwaltung.log
pruef "keine Passwort-Datei (Passwort war vorgegeben)" [ ! -e /opt/disslxt/erstes-passwort.txt ]
pruef "Befehl disslxt installiert" [ -x /usr/local/bin/disslxt ]
pruef "tägliche Sicherung (cron, kein systemd im Container)" grep -q "disslxt backup --leise" /etc/cron.d/disslxt-sicherung
pruef "Lizenzanfrage: genau 4 Felder, produkt disslxt, Kennung 32 Hex" python3 - <<'PY'
import json, hashlib
z = [json.loads(l) for l in open('/tmp/lizenz-anfragen.log')][-1]
k = hashlib.sha256(b'disslxt:0123456789abcdef0123456789abcdef').hexdigest()[:32]
assert set(z) == {'schluessel', 'produkt', 'server', 'version'} and z['produkt'] == 'disslxt' and z['server'] == k and z['version'] == '1.0.0', z
PY

echo "== 5. Erneut installieren → Geheimnisse bleiben, eigene Einstellungen bleiben, kein zweites Konto"
echo "STORAGE_LIMIT_GB='10'" >> $A
: > /tmp/verwaltung.log
out=$(bash /src/get.sh "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "zweiter Lauf ok (rc=$rc)" [ $rc -eq 0 ]
pruef "Geheimnisse unverändert" bash -c '[ "$(sed -n "s/^POSTGRES_PASSWORD='"'"'\(.*\)'"'"'$/\1/p" /opt/disslxt/db.env)" = "$1" ] && grep -qF "TWO_FACTOR_KEY='"'"'$2'"'"'" "$3" && grep -qF "VAPID_PUBLIC_KEY='"'"'$4'"'"'" "$3"' _ "$DBP" "$ZF" $A "$VP"
pruef "eigene Einstellung erhalten" grep -q "^STORAGE_LIMIT_GB='10'$" $A
pruef "SMTP, Rechtstexte, whisper erhalten" bash -c 'grep -q "^SMTP_HOST='"'"'smtp.example.org'"'"'$" "$1" && grep -q "^DISSLXT_IMPRESSUM_URL=" "$1" && grep -q "^WHISPER_URL=" "$1"' _ $A
pruef "kein neues Konto angelegt" [ ! -s /tmp/verwaltung.log ]

echo "== 6. disslxt status / backup / admin / bestaetigen / lizenz"
out=$(disslxt status 2>&1); pruef "status zeigt Version + Lizenz" bash -c 'grep -q "disslxt 1.0.0" <<< "$1" && grep -q "Lizenz gültig" <<< "$1"' _ "$out"
echo "stand-1" > /tmp/db-inhalt
disslxt backup >/dev/null 2>&1; B1=$(ls -1t /opt/disslxt/sicherungen/*.tar.gz | head -1)
pruef "Sicherung 0600" rechte "$B1" 600
pruef "Sicherung: Einstellungen, Datenbank-Dump, Uploads – ohne Rohdaten der DB" bash -c 'l=$(tar -tzf "$1"); grep -qx app.env <<< "$l" && grep -qx db.env <<< "$l" && grep -qx daten/sicherung/datenbank.dump <<< "$l" && grep -q "^daten/uploads/" <<< "$l" && ! grep -q "^daten/db" <<< "$l"' _ "$B1"
pruef "Dump enthält den DB-Stand" bash -c 'tar -xzOf "$1" daten/sicherung/datenbank.dump | grep -q "stand-1"' _ "$B1"
out=$(disslxt admin Bob@Example.org 2>&1); rc=$?
pruef "admin: Adresse klein an verwaltung.js" bash -c '[ "$1" -eq 0 ] && grep -q "admin bob@example.org" /tmp/verwaltung.log && grep -q "ist Admin" <<< "$2"' _ $rc "$out"
out=$(disslxt admin niemand@example.org 2>&1); rc=$?
pruef "admin: unbekannte Adresse → Fehler mit Hinweis" bash -c '[ "$1" -ne 0 ] && grep -q "erst auf der Seite registrieren" <<< "$2"' _ $rc "$out"
out=$(disslxt bestaetigen gast@example.org 2>&1); rc=$?
pruef "bestaetigen ok" bash -c '[ "$1" -eq 0 ] && grep -q "freigeschaltet" <<< "$2"' _ $rc "$out"
out=$(disslxt admin 'x; rm -rf /' 2>&1); rc=$?
pruef "admin: keine Mail-Adresse → abgelehnt" [ $rc -ne 0 ]
out=$(disslxt lizenz DX-ZZZZZ-ZZZZZ-ZZZZZ-ZZZZZ 2>&1); rc=$?
pruef "lizenz: ungültiger neuer Schlüssel abgelehnt, alter bleibt" [ $rc -ne 0 ] && grep -q "^DISSLXT_LIZENZ='$GUELTIG'$" $A
disslxt lizenz $ZWEITER >/dev/null 2>&1
pruef "lizenz: neuer Schlüssel in app.env" grep -q "^DISSLXT_LIZENZ='$ZWEITER'$" $A
disslxt lizenz $GUELTIG >/dev/null 2>&1

echo "== 7. disslxt update: gleiche Version → nichts zu tun; neue Version → anhalten, sichern, aktualisieren"
out=$(disslxt update 2>&1); rc=$?
pruef "aktuell (rc=$rc)" bash -c '[ "$1" -eq 0 ] && grep -q "ist aktuell" <<< "$2"' _ $rc "$out"
n_vorher=$(ls /opt/disslxt/sicherungen | wc -l)
: > /tmp/docker.log
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.1 disslxt update 2>&1); rc=$?
echo "$out" | sed 's/^/     | /' | tail -5
pruef "Update ok (rc=$rc)" [ $rc -eq 0 ]
pruef "Version jetzt 1.0.1" grep -q '^DISSLXT_VERSION=1.0.1$' /opt/disslxt/disslxt.conf
pruef "Compose mit neuem Image" grep -q 'ghcr.io/slxt47/disslxt-backend:1.0.1@sha256:' /opt/disslxt/docker-compose.yml
pruef "vor dem Update gesichert" [ "$(ls /opt/disslxt/sicherungen | wc -l)" -gt "$n_vorher" ]
pruef "Reihenfolge: holen → anhalten → sichern (pg_dump) → starten" python3 - <<'PY'
z = open('/tmp/docker.log').read().splitlines()
i = lambda s: next(n for n, l in enumerate(z) if s in l)
assert i('docker pull') < i('stop web backend') < i('pg_dump') < i('up -d --remove-orphans'), z
PY
pruef "Geheimnisse unverändert" grep -qF "TWO_FACTOR_KEY='$ZF'" $A
pruef "keine .vorher-Dateien übrig" bash -c '! ls /opt/disslxt/*.vorher 2>/dev/null'

echo "== 8. Update auf eine Version, die nicht startet → automatisch zurück (Dateien + Datenbank)"
echo "stand-vor-update" > /tmp/db-inhalt
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.2 disslxt update 2>&1); rc=$?
echo "$out" | grep -v '^ *$' | sed 's/^/     | /' | tail -4
pruef "Update schlägt fehl (rc=$rc)" [ $rc -ne 0 ]
pruef "Meldung: zurückgerollt" grep -q "Zurückgerollt: disslxt 1.0.1 läuft wieder" <<< "$out"
pruef "Version wieder 1.0.1, Compose wieder mit 1.0.1" bash -c 'grep -q "^DISSLXT_VERSION=1.0.1$" /opt/disslxt/disslxt.conf && grep -q "disslxt-backend:1.0.1@" /opt/disslxt/docker-compose.yml'
pruef "Datenbank auf den Stand vor dem Update zurückgespielt" [ "$(cat /tmp/db-inhalt)" = "stand-vor-update" ]
pruef "1.0.1 antwortet wieder" bash -c 'curl -fs http://127.0.0.1:8120/api/health | grep -q "\"version\":\"1.0.1\""'
pruef "Geheimnisse unverändert" grep -qF "TWO_FACTOR_KEY='$ZF'" $A

echo "== 9. Abgelaufene Lizenz → disslxt update gesperrt, nichts verändert"
echo "{\"$GUELTIG\": \"abgelaufen\"}" > /tmp/lizenzen.json
sha_vorher=$(sha256sum /opt/disslxt/docker-compose.yml $A | sha256sum)
: > /tmp/docker.log
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.0 disslxt update --erzwingen 2>&1); rc=$?
echo "$out" | sed 's/^/     | /' | tail -3
pruef "Update gesperrt (rc=$rc)" [ $rc -ne 0 ]
pruef "Meldung: gesperrt + Grund vom Server" bash -c 'grep -q "Updates sind gesperrt" <<< "$1" && grep -q "am Vortag abgelaufen" <<< "$1"' _ "$out"
pruef "Dateien unverändert" [ "$(sha256sum /opt/disslxt/docker-compose.yml $A | sha256sum)" = "$sha_vorher" ]
pruef "kein compose up/pull/stop" bash -c '! grep -qE "(compose .* (up|pull|stop))|docker pull" /tmp/docker.log'
out=$(DISSLXT_SERVER_URL=http://127.0.0.1:19198/1.0.1 bash /opt/disslxt/installer/install.sh --update 2>&1); rc=$?
pruef "auch install.sh --update gesperrt (rc=$rc)" [ $rc -ne 0 ]
echo "{\"$GUELTIG\": \"gueltig\"}" > /tmp/lizenzen.json

echo "== 10. restore"
echo "stand-2" > /tmp/db-inhalt
echo "DISSLXT_KAPUTT='1'" >> $A
touch /opt/disslxt/daten/uploads/spaeter.m4a
out=$(disslxt restore "$B1" --ja 2>&1); rc=$?
pruef "restore ok (rc=$rc)" [ $rc -eq 0 ]
pruef "Datenbank aus der Sicherung (stand-1)" [ "$(cat /tmp/db-inhalt)" = "stand-1" ]
pruef "Datenbank neu angelegt, Passwort angeglichen" bash -c 'grep -q "DROP DATABASE IF EXISTS disslxt WITH (FORCE)" /tmp/psql.log && grep -q "ALTER ROLE disslxt PASSWORD" /tmp/psql.log'
pruef "app.env aus der Sicherung (ohne spätere Änderung)" bash -c '! grep -q DISSLXT_KAPUTT /opt/disslxt/app.env'
pruef "Uploads aus der Sicherung (spätere Datei weg)" [ ! -e /opt/disslxt/daten/uploads/spaeter.m4a ]
pruef "Rechte nach restore 0600" rechte $A 600
tar -czf /tmp/boese.tar.gz -C / etc/hostname 2>/dev/null
out=$(disslxt restore /tmp/boese.tar.gz --ja 2>&1); rc=$?
pruef "fremde Pfade in Sicherung → abgelehnt" [ $rc -ne 0 ]
mkdir -p /tmp/b/daten/uploads /tmp/b/daten/sicherung && ln -sf /etc /tmp/b/daten/uploads/x && echo x > /tmp/b/daten/sicherung/datenbank.dump
tar -czf /tmp/link.tar.gz -C /tmp/b daten
out=$(disslxt restore /tmp/link.tar.gz --ja 2>&1); rc=$?
pruef "Verknüpfungen in Sicherung → abgelehnt" bash -c '[ "$1" -ne 0 ] && grep -q "Verknüpfungen" <<< "$2"' _ $rc "$out"

echo "== 11. uninstall --alles"
disslxt uninstall --alles --ja >/dev/null 2>&1
pruef "alles entfernt (Daten, Befehl, cron)" [ ! -e /opt/disslxt ] && [ ! -e /usr/local/bin/disslxt ] && [ ! -e /etc/cron.d/disslxt-sicherung ]

echo "== 12. Ohne SMTP, Englisch, ufw aktiv, Passwort erzeugt"
: > /tmp/ufw.log; rm -f /tmp/owner-da; : > /tmp/verwaltung.log
out=$(bash /src/get.sh --lizenz $GUELTIG --domain chat.example.org --mail admin@example.org --ja --ufw --ohne-smtp --sprache en 2>&1); rc=$?
pruef "Installation (rc=$rc)" [ $rc -eq 0 ]
pruef "Englisch: Ausgabe und SPRACHE=en" bash -c 'grep -q "Done: https://chat.example.org" <<< "$1" && grep -q "^SPRACHE=en$" /opt/disslxt/disslxt.conf' _ "$out"
pruef "MAIL_TRANSPORT off, kein SMTP" bash -c 'grep -q "^MAIL_TRANSPORT='"'"'off'"'"'$" /opt/disslxt/app.env && ! grep -q SMTP_HOST /opt/disslxt/app.env'
pruef "kein whisper ohne --whisper" bash -c '! grep -q "^  whisper:" /opt/disslxt/docker-compose.yml && ! grep -q WHISPER_URL /opt/disslxt/app.env'
pruef "Hinweis ohne SMTP" grep -q "sudo disslxt bestaetigen MAIL" <<< "$out"
pruef "Benutzername aus der Adresse (admin)" grep -q "^owner admin@example.org admin len=24$" /tmp/verwaltung.log
pruef "erzeugtes Passwort in 0600-Datei, nicht in der Ausgabe" bash -c 'rechte() { [ "$(stat -c %a "$1")" = "$2" ]; }; rechte /opt/disslxt/erstes-passwort.txt 600 && p=$(cat /opt/disslxt/erstes-passwort.txt) && [ ${#p} -eq 24 ] && ! grep -qF "$p" <<< "$1" && grep -q "erstes-passwort.txt" <<< "$1"' _ "$out"
pruef "ufw-Regeln 80/443 gesetzt" bash -c 'grep -q "ufw allow 80/tcp" /tmp/ufw.log && grep -q "ufw allow 443/tcp" /tmp/ufw.log'
disslxt uninstall --alles --ja >/dev/null 2>&1

echo "== 13. Schutz: disslxt aus dem Quellcode (Projekt disslxt-repo) → Abbruch"
mkdir -p /home/florian/disslxt && printf 'name: disslxt-repo\nservices: {}\n' > /home/florian/disslxt/docker-compose.yml
out=$(bash /src/get.sh --lizenz $GUELTIG "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "Quellcode-Ordner → Abbruch (rc=$rc)" bash -c '[ "$1" -ne 0 ] && grep -q "aus dem Quellcode" <<< "$2"' _ $rc "$out"
pruef "nichts geschrieben" [ ! -e /opt/disslxt/app.env ]
rm -rf /home/florian
touch /tmp/fremdes-repo
out=$(bash /src/get.sh --lizenz $GUELTIG "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "laufende Container disslxt-repo → Abbruch" bash -c '[ "$1" -ne 0 ] && grep -q "Projekt disslxt-repo" <<< "$2"' _ $rc "$out"
rm -f /tmp/fremdes-repo
out=$(DISSLXT_PROJEKT=disslxt-repo bash /src/get.sh --lizenz $GUELTIG "${GEMEINSAM[@]}" 2>&1); rc=$?
pruef "Projektname disslxt-repo nicht erlaubt" [ $rc -ne 0 ]

echo
if [ $FEHLER -eq 0 ]; then echo "ALLES GRÜN"; else echo "$FEHLER FEHLER"; fi
exit $FEHLER
