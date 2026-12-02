# disslxt-server

Installer und Verwaltung für **disslxt** auf dem eigenen Server – Chat für Communities mit Servern,
Kanälen, Sprachkanälen, Dateien und Mitteilungen. [English below](#english)

```sh
curl -fsSL https://disslxt-info.slxt.org/get.sh | sudo bash -s -- --lizenz DX-XXXXX-XXXXX-XXXXX-XXXXX
```

`get.sh` lädt das neueste Release dieses Repos, prüft die **Signatur** (`ssh-keygen -Y verify` mit dem
eingebauten Schlüssel aus [`signatur.pub`](signatur.pub)) und die SHA-256-Prüfsumme und startet erst
dann `install.sh`. `https://disslxt-info.slxt.org/get.sh` leitet auf
`https://github.com/slxt47/disslxt-server/releases/latest/download/get.sh` weiter.

## Voraussetzungen

- Linux-Server (Debian 12/13, Ubuntu 22.04/24.04; auch RHEL-Familie) mit x86_64 oder arm64,
  mindestens 1 GB RAM (mit Sprachnachrichten-Abschrift 2,5 GB), root-Zugang
- eine Domain mit DNS-Eintrag (A/AAAA) auf den Server, Ports **80** und **443** von außen erreichbar
- ein Lizenzschlüssel `DX-…` – anfragen unter <https://lizenz.slxt.dev/?produkt=disslxt>
- optional ein SMTP-Zugang (Bestätigungsmails, Passwort vergessen); ohne SMTP werden Registrierungen
  mit `sudo disslxt bestaetigen MAIL` freigeschaltet

Docker (mit Compose v2) installiert der Installer auf Nachfrage selbst.

## Installation

Ohne Optionen fragt der Installer alles Nötige ab. Alles auf einmal:

```sh
curl -fsSL https://disslxt-info.slxt.org/get.sh | sudo bash -s -- \
  --lizenz DX-XXXXX-XXXXX-XXXXX-XXXXX --domain chat.example.org --mail admin@example.org \
  --admin-name anna --smtp-host smtp.example.org --smtp-user chat@example.org --smtp-from chat@example.org
```

| Option                                                        | Bedeutung                                                                      |
| ------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| `--lizenz DX-…`                                               | Lizenzschlüssel (oder Umgebungsvariable `DISSLXT_LIZENZ`)                      |
| `--domain chat.example.org`                                   | Adresse der Instanz; Caddy holt das Zertifikat selbst                          |
| `--mail admin@example.org`                                    | E-Mail für Let's Encrypt und das erste Konto                                   |
| `--admin anna@example.org` / `--admin-name anna`              | erstes Konto (Owner), falls abweichend; Passwort per Rückfrage oder `DISSLXT_ADMIN_PASS` |
| `--smtp-host`, `--smtp-port`, `--smtp-user`, `--smtp-from`     | Mailversand (Port 587 = STARTTLS, 465 = TLS); Passwort per Rückfrage oder `DISSLXT_SMTP_PASS` |
| `--ohne-smtp`                                                 | ganz ohne Mailversand                                                          |
| `--whisper` / `--ohne-whisper`                                | Sprachnachrichten auf dem Server abschreiben (whisper.cpp, ~1,5 GB RAM)        |
| `--impressum URL`, `--datenschutz URL`, `--nutzungsbedingungen URL` | eigene Rechtstexte, in disslxt verlinkt (ohne Eintrag erscheint kein Link) |
| `--ufw` / `--ohne-ufw`                                        | Firewall-Regeln für 80/443 setzen bzw. nicht anfassen                          |
| `--docker-installieren`                                       | Docker ohne Rückfrage installieren                                             |
| `--sprache de\|en`                                            | Sprache des Installers                                                         |
| `--ja`                                                        | keine Rückfragen (ohne `DISSLXT_ADMIN_PASS` wird ein Passwort erzeugt und in `/opt/disslxt/erstes-passwort.txt` abgelegt) |
| `--version=X.Y.Z` (nur `get.sh`)                              | ein bestimmtes Installer-Release statt des neuesten                            |

Nach der Installation läuft disslxt unter `https://DOMAIN`; das erste Konto ist Owner und kann sich
sofort anmelden.

## Verwaltung: `sudo disslxt …`

| Befehl                      | Wirkung                                                                                 |
| --------------------------- | --------------------------------------------------------------------------------------- |
| `status`                    | Version, Lizenz, Zustand der Dienste                                                    |
| `update [--erzwingen]`      | Lizenz prüfen, neues Release laden (Signatur!), anhalten, sichern, aktualisieren; startet die neue Version nicht, geht es samt Datenbank automatisch zurück |
| `backup`                    | Sicherung jetzt (Einstellungen, Datenbank per `pg_dump`, Dateien) nach `/opt/disslxt/sicherungen` |
| `restore [DATEI]`           | Sicherung zurückspielen (ohne DATEI: Liste); vorher wird noch einmal gesichert           |
| `logs [DIENST] [-f]`        | Protokoll (`backend`, `web`, `db`, `whisper`)                                           |
| `neustart`                  | alle Dienste neu starten                                                                |
| `lizenz [DX-…]`             | Lizenz anzeigen bzw. neuen Schlüssel eintragen                                          |
| `admin MAIL`                | Konto zum Admin machen (Owner, solange es keinen gibt); offene Registrierung wird bestätigt |
| `bestaetigen MAIL`          | Registrierung ohne Bestätigungsmail freischalten                                        |
| `uninstall [--alles]`       | Dienste und Befehl entfernen; Daten bleiben, außer mit `--alles`                        |

Sicherungen laufen zusätzlich täglich um 03:30 (systemd-Timer `disslxt-sicherung.timer`, sonst cron);
die neuesten 7 bleiben (`DISSLXT_SICHERUNGEN`). Für eine Kopie außer Haus `/opt/disslxt/sicherungen`
regelmäßig wegkopieren.

## Was installiert wird

Alles liegt unter `/opt/disslxt`:

| Pfad                 | Inhalt                                                                                    |
| -------------------- | ----------------------------------------------------------------------------------------- |
| `docker-compose.yml` | Dienste `db` (PostgreSQL 16), `backend`, `web` (Caddy + Oberfläche), optional `whisper`    |
| `app.env` (0600)     | Einstellungen und Geheimnisse der App; eigene Zusätze unter „eigene Einstellungen“ bleiben bei Updates |
| `db.env` (0600)      | Zugang zur Datenbank (zufälliges Passwort)                                                 |
| `disslxt.conf`       | Einstellungen des Installers (Domain, Version, Ports)                                      |
| `lizenz.json` (0600) | letztes Ergebnis der Lizenzprüfung                                                         |
| `daten/`             | Datenbank, hochgeladene Dateien und Sprachnachrichten                                      |
| `caddy/`             | Zertifikate                                                                                |
| `sicherungen/`       | Sicherungen                                                                                |

Öffentlich erreichbar ist nur Caddy (80/443). Das Backend hört nur auf `127.0.0.1:8120`, Datenbank und
whisper hängen in internen Netzen ohne Internet. Alle Images sind mit Version **und** Digest
festgelegt ([`versionen.env`](versionen.env)); alle Container laufen read-only, ohne Capabilities
(außer Caddy: Ports < 1024), mit `no-new-privileges` und Speichergrenzen.

## Lizenz und Datenschutz

disslxt und dieser Installer stehen unter der [Elastic License 2.0](LICENSE). Selbst betreiben ist
erlaubt; nicht erlaubt ist, disslxt Dritten als gehosteten Dienst anzubieten oder die Lizenzprüfung
zu umgehen.

**Was die Lizenzprüfung sendet:** bei der Installation, vor jedem Update, bei `sudo disslxt lizenz`
und einmal täglich aus der App geht eine Anfrage an `https://lizenz.slxt.dev/api/v1/pruefen` mit
genau vier Feldern: dem Lizenzschlüssel, dem Produkt `disslxt`, einer **anonymen Server-Kennung** (die
ersten 32 Zeichen von `sha256("disslxt:" + /etc/machine-id)` – daraus lässt sich die machine-id nicht
zurückrechnen) und der Version. Keine Konten, Nachrichten, Nutzerzahlen oder Domains. Technisch sieht
der Lizenzdienst die IP-Adresse des Servers. Sonst meldet sich disslxt nirgends: keine Analyse,
keine Telemetrie.

**Ohne gültige Lizenz** läuft disslxt unverändert weiter – nur `sudo disslxt update` ist gesperrt, bis
ein gültiger Schlüssel eingetragen ist. Ist der Lizenzdienst nicht erreichbar, gilt das letzte gültige
Ergebnis 14 Tage weiter.

Verbindungen nach außen beim Installieren/Updaten: Docker-Paketquelle, ghcr.io und Docker Hub (Images),
GitHub (Release-Download), Let's Encrypt (Zertifikat), der Lizenzdienst. Im Betrieb zusätzlich, je nach
Funktion: Ihr SMTP-Server, die Push-Dienste der Browser (Mitteilungen), Link-Vorschauen, GIPHY (nur mit
eigenem Schlüssel), STUN/TURN für Sprachkanäle.

## Für Entwickler

```sh
bash tests/inst-test.sh     # Abläufe im Wegwerf-Container mit Attrappen (ohne Docker-Daemon, ohne Netz)
bash tests/voll-test.sh     # echte Installation in einem Wegwerf-Container mit eigenem Docker (Images lokal gebaut)
```

Release (Ablauf ausführlich in `docs/SELBST-HOSTEN.md` im disslxt-Repo):

1. Tag `vX.Y.Z` in slxt47/disslxt → Images auf ghcr.io (amd64 + arm64).
2. `bash scripts/versionen-setzen.sh X.Y.Z` → Digests in `versionen.env`; `INSTALLER_VERSION` und
   `CHANGELOG.md` anpassen, `bash tests/inst-test.sh`, committen, pushen.
3. `git tag vA.B.C && git push origin vA.B.C` → der Workflow baut den Release als **Entwurf** (ohne Signatur).
4. `bash scripts/release-signieren.sh vA.B.C` (nur auf dem Server mit `~/.config/disslxt-server/release-signatur`)
   → vergleicht den Entwurf mit dem Tag, signiert `SHA256SUMS`, lädt `SHA256SUMS.sig` hoch, veröffentlicht.

---

## English

Installer and management command for **disslxt** on your own server.

```sh
curl -fsSL https://disslxt-info.slxt.org/get.sh | sudo bash -s -- --lizenz DX-XXXXX-XXXXX-XXXXX-XXXXX --sprache en
```

`get.sh` downloads the latest release of this repository, verifies its **signature**
(`ssh-keygen -Y verify` with the built-in key from [`signatur.pub`](signatur.pub)) and the SHA-256
checksum, and only then runs `install.sh`.

**Requirements:** a Linux server (Debian 12/13, Ubuntu 22.04/24.04, also the RHEL family; x86_64 or
arm64; at least 1 GB RAM, 2.5 GB with voice message transcription), a domain pointing to it, ports 80
and 443 reachable, and a license key `DX-…` from <https://lizenz.slxt.dev/?produkt=disslxt>. SMTP is
optional; without it, confirm sign-ups with `sudo disslxt bestaetigen MAIL`. The installer can
install Docker for you.

**Options** are the same as in the German table above (`--domain`, `--mail`, `--admin`,
`--admin-name`, `--smtp-*`, `--ohne-smtp`, `--whisper`, `--impressum`/`--datenschutz`/`--nutzungsbedingungen`
for your own legal pages, `--ufw`, `--ja` for no questions, `--sprache en`).

**Management:** `sudo disslxt status | update | backup | restore | logs | neustart | lizenz | admin MAIL |
bestaetigen MAIL | uninstall [--alles]`. `update` checks the license and the release signature, stops
the app, takes a backup and updates; if the new version does not start, it rolls back automatically,
including the database. A backup also runs daily at 03:30; the latest 7 are kept in
`/opt/disslxt/sicherungen`.

**What is installed:** everything lives in `/opt/disslxt` (PostgreSQL 16, backend, Caddy with automatic
HTTPS, optional whisper). Only Caddy is public (80/443); the backend listens on `127.0.0.1:8120` only,
the database and whisper sit on internal networks without internet access. Images are pinned by
version and digest; all containers are read-only, without capabilities (Caddy: low ports only), with
`no-new-privileges` and memory limits.

**License and privacy:** disslxt and this installer are licensed under the
[Elastic License 2.0](LICENSE). The license check (at install time, before each update, on
`sudo disslxt lizenz` and once a day from the app) sends exactly four fields to
`https://lizenz.slxt.dev/api/v1/pruefen`: the license key, the product `disslxt`, an **anonymous server
ID** (the first 32 characters of `sha256("disslxt:" + /etc/machine-id)`, which cannot be reversed) and
the version. No accounts, messages, user counts or domains. The license service technically sees the
server's IP address. There is no analytics or telemetry. Without a valid license disslxt keeps
running – only `sudo disslxt update` is blocked. If the license service is unreachable, the last valid
result stays valid for 14 days.
