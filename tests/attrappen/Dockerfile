# Wegwerf-Testumgebung für den Installer: debian:12 ohne echten Docker-Daemon (Attrappen statt docker/systemctl/ufw)
FROM debian:12
RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends \
      python3 python3-yaml curl ca-certificates openssh-client iproute2 procps tar cron >/dev/null && rm -rf /var/lib/apt/lists/*
COPY docker systemctl ufw /usr/local/bin/
COPY gesund.py lizenzserver.py /attrappen/
RUN chmod 755 /usr/local/bin/docker /usr/local/bin/systemctl /usr/local/bin/ufw && echo 0123456789abcdef0123456789abcdef > /etc/machine-id
