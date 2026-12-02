# Änderungen / Changelog

## 1.0.0 – Installer für disslxt 1.0.0

- Ein-Zeilen-Installation (`get.sh`): lädt das neueste Release, prüft die ssh-keygen-Signatur und die
  SHA-256-Prüfsumme, erst dann läuft `install.sh`.
- `install.sh` für Debian/Ubuntu (auch RHEL-Familie): Docker mit Compose v2, PostgreSQL 16, Caddy mit
  automatischem HTTPS (Let's Encrypt), zufällige Geheimnisse (Datenbank, TWO_FACTOR_KEY, VAPID),
  SMTP oder ganz ohne Mail, erstes Konto als Owner, Rechtstexte des Betreibers, optional whisper.
- Befehl `disslxt`: status, update (Lizenz + Signatur prüfen, anhalten, sichern, aktualisieren, bei
  Fehlern samt Datenbank zurück), backup, restore, logs, neustart, lizenz, admin, bestaetigen, uninstall.
- Tägliche Sicherung (systemd-Timer bzw. cron), die neuesten 7 bleiben.
- Images fest mit Version und Digest (`versionen.env`); alle Container gehärtet (read-only, ohne
  Capabilities, no-new-privileges, Speichergrenzen); Datenbank und whisper ohne Internet.
- Releases werden auf GitHub nur als Entwurf gebaut und auf dem Server des Herausgebers signiert
  (`scripts/release-signieren.sh`) – kein Signatur-Geheimnis auf GitHub.
