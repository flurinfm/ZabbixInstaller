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

## Netz (ÜK)

| Host | IP | Typ in `hosts.conf` |
|---|---|---|
| DNS-01 | 192.168.10.10 | linux |
| DNS-02 | 192.168.10.11 | linux |
| DHCP-01 | 192.168.10.15 | linux |
| file-01 | 192.168.10.20 | linux |
| web-01 | 192.168.10.25 | linux |
| **mon-01** (Zabbix-Server) | 192.168.10.30 | – |
| firewall | 192.168.10.254 | ping |

`install.sh` legt diese Hosts am Schluss automatisch im Frontend an (Gruppe *ÜK Server*, Templates *Linux by Zabbix agent* + *ICMP Ping*). Wenn Zabbix schon installiert ist, auf mon-01 einfach:

```bash
cd ZabbixInstaller && git pull && ./add-hosts.sh
```

Ist ein Server Windows statt Linux, in `hosts.conf` den Typ auf `windows` ändern.

## Weitere VMs überwachen (Agent)

Auf jeder zu überwachenden Linux-VM (DNS-01, DNS-02, …) – ohne Repo:

```bash
su -
wget -qO- https://raw.githubusercontent.com/flurinfm/ZabbixInstaller/main/install-agent.sh | bash -s -- 192.168.10.30 DNS-01
```

Den Namen (`DNS-01`) jeweils so wählen wie in `hosts.conf`.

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
