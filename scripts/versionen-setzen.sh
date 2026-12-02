#!/usr/bin/env bash
# Trägt eine disslxt-Version mit den Digests ihrer Images von ghcr.io in versionen.env ein.
#   bash scripts/versionen-setzen.sh X.Y.Z
# Prüft, dass jedes Image (backend, web, whisper) ein Multi-Arch-Index mit linux/amd64 und linux/arm64 ist.
# Vor dem ersten Release sind die Pakete privat: dann vorher `gh auth token | docker login ghcr.io -u slxt47 --password-stdin`.
set -euo pipefail
cd "$(dirname "$0")/.."
v=${1:-}
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Aufruf: bash scripts/versionen-setzen.sh X.Y.Z" >&2; exit 1; }
for name in backend web whisper; do
  ref="ghcr.io/slxt47/disslxt-$name:$v"
  json=$(docker buildx imagetools inspect "$ref" --format '{{json .Manifest}}') || { echo "✕ $ref nicht gefunden" >&2; exit 1; }
  digest=$(python3 -c '
import json, sys
m = json.loads(sys.argv[1])
plattformen = {(x.get("platform") or {}).get("os", "") + "/" + (x.get("platform") or {}).get("architecture", "") for x in m.get("manifests", [])}
fehlt = {"linux/amd64", "linux/arm64"} - plattformen
if fehlt:
    sys.exit("fehlende Architekturen: " + ", ".join(sorted(fehlt)))
print(m["digest"])' "$json") || { echo "✕ $ref: $digest" >&2; exit 1; }
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "✕ $ref: Digest $digest" >&2; exit 1; }
  gross=$(printf '%s' "$name" | tr a-z A-Z)
  sed -i "s|^DISSLXT_${gross}_IMAGE=.*|DISSLXT_${gross}_IMAGE=$ref@$digest|" versionen.env
  echo "✓ DISSLXT_${gross}_IMAGE=$ref@$digest"
done
sed -i "s|^DISSLXT_VERSION=.*|DISSLXT_VERSION=$v|" versionen.env
if ! grep -qE '^[A-Z_]+=.*AUSSTEHEND' versionen.env; then
  sed -i '/^#$/,/^# Platzhalter verweigert/d' versionen.env
fi
echo "versionen.env: DISSLXT_VERSION=$v – INSTALLER_VERSION und CHANGELOG.md noch von Hand anpassen."
