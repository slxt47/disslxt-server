# Wegwerf-Server für tests/voll-test.sh: nacktes Debian 12 – Docker installiert der Installer selbst.
# skopeo + docker-registry stellen die lokal gebauten Images vorher in eine Registry auf 127.0.0.1 (mit Digest).
FROM debian:12
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      ca-certificates curl python3 openssh-client iproute2 procps tar gzip skopeo docker-registry >/dev/null \
    && rm -rf /var/lib/apt/lists/*
