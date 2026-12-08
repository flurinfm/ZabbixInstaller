# Zabbix Auto-Installer für Debian 13

Installiert und konfiguriert **Zabbix** komplett automatisch auf einer frischen Debian-13-VM (Trixie):

- Zabbix Server (MariaDB) + Web-Frontend (Apache/PHP) + Agent 2
- Datenbank, Schema-Import, Server- und Frontend-Config – **kein Setup-Wizard im Browser nötig**
- Zufällige Passwörter für DB und Web-Login `Admin`, gespeichert in `/root/zabbix-credentials.txt`
- Zeitzone, Sprache (Deutsch) und Locales vorkonfiguriert
- Mehrfach ausführbar: bestehende Datenbank wird nie überschrieben

## Installation auf der VM

```bash
su -                                   # oder sudo -i
apt update && apt install -y git
git clone https://github.com/<DEIN-USER>/zabbix-debian13-installer.git
cd zabbix-debian13-installer
nano config.env                        # optional: Version, Zeitzone, Passwörter
chmod +x *.sh
./install.sh
```

Am Ende zeigt das Skript URL, Benutzer und Passwort an, z. B.:

```
Web-Oberfläche : http://192.168.1.50/zabbix
Benutzer       : Admin
Passwort       : Xk3...
```

Zugangsdaten später nochmal anzeigen: `cat /root/zabbix-credentials.txt`

## Konfiguration (`config.env`)

| Variable | Standard | Bedeutung |
|---|---|---|
| `ZABBIX_VERSION` | `7.0` | Zabbix-Version (7.0 = LTS) |
| `TIMEZONE` | `Europe/Zurich` | PHP-Zeitzone fürs Frontend |
| `ZBX_SERVER_NAME` | `Zabbix UEK` | Name oben im Frontend |
| `DB_PASSWORD` | leer = zufällig | Passwort des DB-Users `zabbix` |
| `ADMIN_PASSWORD` | leer = zufällig | Web-Login `Admin` (`zabbix` = Zabbix-Standard) |
| `ADMIN_LANG` | `de_DE` | Sprache des Admin-Users |
| `OPEN_FIREWALL` | `yes` | Ports 80/10051 in ufw öffnen (falls aktiv) |

## Weitere VMs überwachen (nur Agent)

Auf der zu überwachenden Debian-13-VM:

```bash
./install-agent.sh <IP-des-Zabbix-Servers> [Hostname]
```

Danach im Frontend unter *Datenerfassung → Hosts → Host erstellen* den Host mit Agent-Interface (Port 10050) und Template **Linux by Zabbix agent** anlegen.

## Fehlersuche

| Problem | Prüfen |
|---|---|
| Skript bricht ab | `/var/log/zabbix-installer.log` |
| Server läuft nicht | `journalctl -u zabbix-server -n 50` / `tail /var/log/zabbix/zabbix_server.log` |
| Frontend zeigt DB-Fehler | `/etc/zabbix/web/zabbix.conf.php` |
| Nochmal von vorne | `./uninstall.sh`, dann `./install.sh` |

## Ports

| Port | Dienst |
|---|---|
| 80 | Web-Frontend |
| 10050 | Zabbix Agent (passiv) |
| 10051 | Zabbix Server (Trapper / aktive Agents) |
