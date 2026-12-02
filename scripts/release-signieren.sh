#!/usr/bin/env bash
# Release signieren und veröffentlichen – nur auf dem Server des Herausgebers; der Signaturschlüssel liegt nie auf GitHub.
#   bash scripts/release-signieren.sh vX.Y.Z [--nur-signieren]
# 1. wartet auf den Release-Workflow des Tags (er legt den Release als ENTWURF an: Archiv, get.sh, SHA256SUMS)
# 2. lädt die Dateien des Entwurfs, prüft SHA256SUMS und vergleicht den Inhalt mit einem lokalen Bau des Tags
#    (so kann auch ein manipulierter Workflow nichts unterschieben, was nicht im Tag steht)
# 3. signiert SHA256SUMS mit ~/.config/disslxt-server/release-signatur (ssh-keygen -Y sign, Namensraum disslxt-server)
#    und prüft die Signatur gegen signatur.pub
# 4. lädt SHA256SUMS.sig hoch und veröffentlicht den Release (--nur-signieren: bleibt Entwurf, z. B. zum Testen)
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=${DISSLXT_SERVER_REPO:-slxt47/disslxt-server}
SCHLUESSEL=${DISSLXT_SIGNATUR_SCHLUESSEL:-$HOME/.config/disslxt-server/release-signatur}
abbruch() { printf '\033[1;31m✕\033[0m %s\n' "$*" >&2; exit 1; }
log() { printf '\033[1;32m▸\033[0m %s\n' "$*"; }
tag=${1:-}; NUR=0; [ "${2:-}" = --nur-signieren ] && NUR=1
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]] || abbruch "Aufruf: bash scripts/release-signieren.sh vX.Y.Z [--nur-signieren]"
[ -f "$SCHLUESSEL" ] || abbruch "Signaturschlüssel fehlt: $SCHLUESSEL"
[ "$(stat -c %a "$SCHLUESSEL")" = 600 ] || abbruch "Signaturschlüssel muss 0600 sein: $SCHLUESSEL"
[ "$(ssh-keygen -y -f "$SCHLUESSEL" | cut -d' ' -f1,2)" = "$(cut -d' ' -f1,2 signatur.pub)" ] \
  || abbruch "Der Schlüssel passt nicht zu signatur.pub"

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT

log "Warte auf den Release-Workflow für $tag …"
run=""
for _ in $(seq 1 60); do
  run=$(gh run list -R "$REPO" -w Release --json databaseId,headBranch -q "map(select(.headBranch == \"$tag\"))[0].databaseId" 2>/dev/null || true)
  [ -n "$run" ] && break
  sleep 5
done
[ -n "$run" ] || abbruch "Kein Workflow-Lauf für $tag gefunden"
gh run watch "$run" -R "$REPO" --exit-status >/dev/null || abbruch "Release-Workflow fehlgeschlagen: gh run view $run -R $REPO --log-failed"
[ "$(gh release view "$tag" -R "$REPO" --json isDraft -q .isDraft)" = true ] || abbruch "$tag ist kein Entwurf (schon veröffentlicht?)"

log "Lade den Entwurf und prüfe ihn …"
mkdir -p "$tmp/entwurf" "$tmp/lokal" "$tmp/a" "$tmp/b"
gh release download "$tag" -R "$REPO" -D "$tmp/entwurf" -p disslxt-server.tar.gz -p get.sh -p SHA256SUMS
( cd "$tmp/entwurf" && sha256sum -c --quiet SHA256SUMS ) || abbruch "SHA256SUMS passt nicht zu den Dateien des Entwurfs"
[ "$(awk '{print $2}' "$tmp/entwurf/SHA256SUMS" | sort | tr '\n' ' ')" = "disslxt-server.tar.gz get.sh " ] \
  || abbruch "SHA256SUMS enthält unerwartete Einträge"
git fetch -q origin tag "$tag" 2>/dev/null || true
git rev-parse -q --verify "refs/tags/$tag" >/dev/null || abbruch "Tag $tag lokal nicht vorhanden (git fetch origin tag $tag)"
git archive "$tag" | tar -x -C "$tmp/lokal"
grep -qE '^[A-Z_]+=.*AUSSTEHEND' "$tmp/lokal/versionen.env" && abbruch "versionen.env im Tag enthält noch Platzhalter"
( cd "$tmp/lokal" && bash scripts/release-bauen.sh "$tmp/lokal/aus" >/dev/null )
tar -xzf "$tmp/entwurf/disslxt-server.tar.gz" -C "$tmp/a"
tar -xzf "$tmp/lokal/aus/disslxt-server.tar.gz" -C "$tmp/b"
diff -r "$tmp/a" "$tmp/b" >/dev/null || abbruch "Archiv des Entwurfs weicht vom lokalen Bau des Tags ab"
cmp -s "$tmp/entwurf/get.sh" "$tmp/lokal/aus/get.sh" || abbruch "get.sh des Entwurfs weicht vom Tag ab"
log "Entwurf entspricht dem Tag $tag."

log "Signiere SHA256SUMS …"
ssh-keygen -q -Y sign -f "$SCHLUESSEL" -n disslxt-server "$tmp/entwurf/SHA256SUMS"
printf 'release@disslxt.slxt.org namespaces="disslxt-server" %s\n' "$(cat signatur.pub)" > "$tmp/erlaubt"
ssh-keygen -Y verify -f "$tmp/erlaubt" -I release@disslxt.slxt.org -n disslxt-server -s "$tmp/entwurf/SHA256SUMS.sig" \
  < "$tmp/entwurf/SHA256SUMS" >/dev/null || abbruch "Signatur lässt sich nicht prüfen"
gh release upload "$tag" -R "$REPO" --clobber "$tmp/entwurf/SHA256SUMS.sig"
if [ $NUR -eq 1 ]; then
  log "Signiert, bleibt Entwurf: $(gh release view "$tag" -R "$REPO" --json url -q .url)"
  exit 0
fi
gh release edit "$tag" -R "$REPO" --draft=false --latest >/dev/null
log "Veröffentlicht: $(gh release view "$tag" -R "$REPO" --json url -q .url)"
log "get.sh: https://github.com/$REPO/releases/latest/download/get.sh"
