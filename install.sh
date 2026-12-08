#!/usr/bin/env bash
# ==================================================================
#  Zabbix Auto-Installer für Debian 13 (Trixie)
#  Server + Web-Frontend (Apache/PHP) + MariaDB + Agent 2
#  Fertig konfiguriert – kein Setup-Wizard im Browser nötig.
#
#  Aufruf:  sudo ./install.sh
#  Mehrfach ausführbar (idempotent): bestehende DB wird nicht überschrieben.
# ==================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG="/var/log/zabbix-installer.log"
CRED_FILE="/root/zabbix-credentials.txt"

# ---------- Ausgabe-Helfer ----------
c_ok="\e[32m"; c_info="\e[36m"; c_warn="\e[33m"; c_err="\e[31m"; c_off="\e[0m"
step() { echo -e "\n${c_info}==> $*${c_off}"; }
ok()   { echo -e "${c_ok}    ✔ $*${c_off}"; }
warn() { echo -e "${c_warn}    ! $*${c_off}"; }
die()  { echo -e "${c_err}FEHLER: $*${c_off}" >&2; exit 1; }
trap 'echo -e "${c_err}Abbruch in Zeile $LINENO (Befehl: $BASH_COMMAND). Log: $LOG${c_off}" >&2' ERR

gen_pw() { openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | cut -c1-24; }

# ---------- Vorprüfungen ----------
[[ $EUID -eq 0 ]] || die "Bitte als root ausführen:  sudo ./install.sh"

mkdir -p "$(dirname "$LOG")"
exec > >(tee -a "$LOG") 2>&1
echo "----- Zabbix-Installer gestartet: $(date) -----"

# Konfiguration laden
[[ -f "$SCRIPT_DIR/config.env" ]] && source "$SCRIPT_DIR/config.env"
ZABBIX_VERSION="${ZABBIX_VERSION:-7.0}"
TIMEZONE="${TIMEZONE:-Europe/Zurich}"
ZBX_SERVER_NAME="${ZBX_SERVER_NAME:-Zabbix}"
ZBX_SERVER_NAME="${ZBX_SERVER_NAME//\'/}"     # keine Hochkommas (PHP-Config)
DB_NAME="${DB_NAME:-zabbix}"
DB_USER="${DB_USER:-zabbix}"
DB_PASSWORD="${DB_PASSWORD:-}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-}"
ADMIN_LANG="${ADMIN_LANG:-en_US}"
OPEN_FIREWALL="${OPEN_FIREWALL:-yes}"

# Bei erneutem Lauf: bereits generierte Passwörter wiederverwenden
if [[ -f "$CRED_FILE" ]]; then
    # shellcheck disable=SC1090
    source <(grep -E '^(DB_PASSWORD|ADMIN_PASSWORD)=' "$CRED_FILE")
    [[ "$ADMIN_PASSWORD" != "(unverändert)" ]] || ADMIN_PASSWORD=""
fi

source /etc/os-release
if [[ "${ID:-}" != "debian" || "${VERSION_ID:-}" != "13" ]]; then
    warn "Erwartet Debian 13, gefunden: ${PRETTY_NAME:-unbekannt}"
    [[ "${FORCE:-no}" == "yes" ]] || die "Abbruch. Mit FORCE=yes ./install.sh trotzdem starten."
fi
CODENAME="${VERSION_CODENAME:-trixie}"
export DEBIAN_FRONTEND=noninteractive

# ---------- 1. Grundpakete ----------
step "1/9  Systempakete aktualisieren & Grundpakete installieren"
apt-get update -q
apt-get install -y -q curl ca-certificates gnupg openssl locales lsb-release
ok "Grundpakete bereit"

# ---------- 2. Locales (Frontend-Sprachen) ----------
step "2/9  Locales erzeugen (en_US, de_DE, de_CH)"
for loc in en_US.UTF-8 de_DE.UTF-8 de_CH.UTF-8; do
    sed -i "s/^# *\(${loc} UTF-8\)/\1/" /etc/locale.gen
    grep -q "^${loc} UTF-8" /etc/locale.gen || echo "${loc} UTF-8" >> /etc/locale.gen
done
locale-gen >/dev/null
ok "Locales erzeugt"

# ---------- 3. Zabbix-Repository ----------
step "3/9  Offizielles Zabbix ${ZABBIX_VERSION} Repository einbinden"
if dpkg -s zabbix-release >/dev/null 2>&1 && grep -rqs "zabbix/${ZABBIX_VERSION}" /etc/apt/sources.list.d/; then
    ok "Repository bereits vorhanden"
else
    TMP_DEB="$(mktemp --suffix=.deb)"
    BASE="https://repo.zabbix.com/zabbix/${ZABBIX_VERSION}"
    CANDIDATES=(
        "${BASE}/release/debian/pool/main/z/zabbix-release/zabbix-release_latest_${ZABBIX_VERSION}+debian13_all.deb"
        "${BASE}/debian/pool/main/z/zabbix-release/zabbix-release_latest_${ZABBIX_VERSION}+debian13_all.deb"
        "${BASE}/debian/pool/main/z/zabbix-release/zabbix-release_latest+debian13_all.deb"
    )
    FOUND=""
    for url in "${CANDIDATES[@]}"; do
        if curl -fsSL -o "$TMP_DEB" "$url"; then FOUND="$url"; break; fi
    done
    [[ -n "$FOUND" ]] || die "Kein zabbix-release-Paket für Debian 13 / Zabbix ${ZABBIX_VERSION} gefunden. Version in config.env prüfen."
    ok "Gefunden: $FOUND"
    dpkg -i "$TMP_DEB"
    rm -f "$TMP_DEB"
fi
apt-get update -q
ok "Repository aktiv"

# ---------- 4. Pakete ----------
step "4/9  Zabbix Server, Frontend, Agent 2, MariaDB, Apache installieren"
apt-get install -y -q \
    mariadb-server \
    zabbix-server-mysql zabbix-frontend-php zabbix-apache-conf \
    zabbix-sql-scripts zabbix-agent2 php-cli fping jq
systemctl enable --now mariadb >/dev/null
ok "Pakete installiert"

# MariaDB-Client (neuere Versionen heissen 'mariadb' statt 'mysql')
SQL="$(command -v mariadb || command -v mysql)"

# ---------- 5. Datenbank ----------
step "5/9  Datenbank '${DB_NAME}' einrichten"
[[ -n "$DB_PASSWORD" ]] || DB_PASSWORD="$(gen_pw)"
"$SQL" <<SQLEOF
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASSWORD}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASSWORD}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQLEOF

TABLES="$("$SQL" -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';")"
FRESH_DB="no"
if [[ "$TABLES" -eq 0 ]]; then
    SCHEMA=""
    for f in /usr/share/zabbix/sql-scripts/mysql/server.sql.gz \
             /usr/share/zabbix-sql-scripts/mysql/server.sql.gz; do
        if [[ -f "$f" ]]; then SCHEMA="$f"; break; fi
    done
    [[ -n "$SCHEMA" ]] || die "server.sql.gz nicht gefunden (Paket zabbix-sql-scripts?)"
    echo "    Importiere Schema – dauert 1–3 Minuten ..."
    "$SQL" -e "SET GLOBAL log_bin_trust_function_creators = 1;"
    zcat "$SCHEMA" | "$SQL" --default-character-set=utf8mb4 "$DB_NAME"
    "$SQL" -e "SET GLOBAL log_bin_trust_function_creators = 0;"
    FRESH_DB="yes"
    ok "Schema importiert"
else
    ok "Datenbank enthält bereits ${TABLES} Tabellen – Import übersprungen"
fi

# ---------- 6. Zabbix-Server-Konfiguration ----------
step "6/9  zabbix_server.conf konfigurieren"
ZSC=/etc/zabbix/zabbix_server.conf
set_conf() {   # set_conf <datei> <key> <wert>
    local file="$1" key="$2" val="$3"
    if grep -qE "^[#[:space:]]*${key}=" "$file"; then
        sed -i -E "0,/^[#[:space:]]*${key}=.*/s||${key}=${val}|" "$file"
        # weitere aktive Duplikate entfernen
        awk -v k="${key}=" 'index($0,k)==1 { if (seen++) next } { print }' "$file" > "$file.tmp" && cat "$file.tmp" > "$file" && rm -f "$file.tmp"
    else
        echo "${key}=${val}" >> "$file"
    fi
}
set_conf "$ZSC" DBHost     localhost
set_conf "$ZSC" DBName     "$DB_NAME"
set_conf "$ZSC" DBUser     "$DB_USER"
set_conf "$ZSC" DBPassword "$DB_PASSWORD"
FPING_BIN="$(command -v fping || true)"
[[ -z "$FPING_BIN" ]] || set_conf "$ZSC" FpingLocation "$FPING_BIN"
chmod 640 "$ZSC"; chown root:zabbix "$ZSC"
ok "Server-Konfiguration gesetzt"

# ---------- 7. Web-Frontend (ohne Setup-Wizard) ----------
step "7/9  Web-Frontend vorkonfigurieren"
WEBCONF=/etc/zabbix/web/zabbix.conf.php
mkdir -p /etc/zabbix/web
EXAMPLE="$(find /usr/share/zabbix -name 'zabbix.conf.php.example' 2>/dev/null | head -n1 || true)"
if [[ -n "$EXAMPLE" ]]; then
    cp "$EXAMPLE" "$WEBCONF"
    php_set() { sed -i -E "s|^(\\\$${1}[[:space:]]*=).*|\\1 '${2}';|" "$WEBCONF"; }
    php_set "DB\['TYPE'\]"      "MYSQL"
    php_set "DB\['SERVER'\]"    "localhost"
    php_set "DB\['PORT'\]"      "0"
    php_set "DB\['DATABASE'\]"  "$DB_NAME"
    php_set "DB\['USER'\]"      "$DB_USER"
    php_set "DB\['PASSWORD'\]"  "$DB_PASSWORD"
    php_set "ZBX_SERVER_NAME"   "$ZBX_SERVER_NAME"
else
    warn "Beispiel-Config nicht gefunden – schreibe Minimal-Config"
    cat > "$WEBCONF" <<PHPEOF
<?php
\$DB['TYPE']     = 'MYSQL';
\$DB['SERVER']   = 'localhost';
\$DB['PORT']     = '0';
\$DB['DATABASE'] = '${DB_NAME}';
\$DB['USER']     = '${DB_USER}';
\$DB['PASSWORD'] = '${DB_PASSWORD}';
\$DB['SCHEMA']   = '';
\$DB['ENCRYPTION'] = false;
\$DB['DOUBLE_IEEE754'] = true;
\$ZBX_SERVER_NAME = '${ZBX_SERVER_NAME}';
\$IMAGE_FORMAT_DEFAULT = IMAGE_FORMAT_PNG;
PHPEOF
fi
chown www-data:www-data "$WEBCONF"; chmod 600 "$WEBCONF"

# PHP-Zeitzone
for d in /etc/php/*/apache2/conf.d; do
    if [[ -d "$d" ]]; then echo "date.timezone = ${TIMEZONE}" > "$d/99-zabbix-timezone.ini"; fi
done
[[ -f /etc/zabbix/apache.conf ]] && \
    sed -i -E "s|^([[:space:]]*)#?[[:space:]]*php_value date.timezone .*|\1php_value date.timezone ${TIMEZONE}|" /etc/zabbix/apache.conf

# http://<ip>/ direkt auf Zabbix umleiten
cat > /var/www/html/index.html <<'HTMLEOF'
<!DOCTYPE html><meta http-equiv="refresh" content="0; url=/zabbix/"><a href="/zabbix/">Zabbix</a>
HTMLEOF
ok "Frontend konfiguriert (Zeitzone ${TIMEZONE})"

# ---------- 8. Admin-Passwort & Sprache ----------
step "8/9  Web-Login 'Admin' einrichten"
if [[ "$FRESH_DB" == "yes" ]]; then
    [[ -n "$ADMIN_PASSWORD" ]] || ADMIN_PASSWORD="$(gen_pw)"
    HASH="$(php -r 'echo password_hash($argv[1], PASSWORD_BCRYPT);' -- "$ADMIN_PASSWORD")"
    "$SQL" "$DB_NAME" -e "UPDATE users SET passwd='${HASH}', lang='${ADMIN_LANG}' WHERE username='Admin';"
    ok "Admin-Passwort gesetzt, Sprache ${ADMIN_LANG}"
else
    ok "Bestehende DB – Admin-Passwort unverändert"
fi

# ---------- 9. Dienste & Firewall ----------
step "9/9  Dienste starten"
systemctl enable zabbix-server zabbix-agent2 apache2 >/dev/null
systemctl restart zabbix-server zabbix-agent2 apache2

if [[ "$OPEN_FIREWALL" == "yes" ]] && command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
    ufw allow 80/tcp    >/dev/null
    ufw allow 10051/tcp >/dev/null
    ok "ufw: Ports 80 und 10051 geöffnet"
fi

sleep 3
for svc in mariadb zabbix-server zabbix-agent2 apache2; do
    if systemctl is-active --quiet "$svc"; then ok "$svc läuft"; else warn "$svc läuft NICHT – siehe: journalctl -u $svc"; fi
done

# ---------- Zugangsdaten sichern ----------
IP="$(hostname -I | awk '{print $1}')"
umask 077
cat > "$CRED_FILE" <<CREDEOF
# Zabbix-Zugangsdaten – erstellt $(date)
WEB_URL="http://${IP}/zabbix"
WEB_USER="Admin"
ADMIN_PASSWORD="${ADMIN_PASSWORD:-(unverändert)}"
DB_NAME="${DB_NAME}"
DB_USER="${DB_USER}"
DB_PASSWORD="${DB_PASSWORD}"
CREDEOF

echo
echo -e "${c_ok}=====================================================${c_off}"
echo -e "${c_ok}  Zabbix ${ZABBIX_VERSION} ist installiert und konfiguriert!${c_off}"
echo -e "${c_ok}=====================================================${c_off}"
echo    "  Web-Oberfläche : http://${IP}/zabbix"
echo    "  Benutzer       : Admin"
echo    "  Passwort       : ${ADMIN_PASSWORD:-(unverändert)}"
echo    "  Zugangsdaten   : ${CRED_FILE}  (nur root lesbar)"
echo    "  Log            : ${LOG}"
echo

# ---------- Hosts aus hosts.conf eintragen ----------
if [[ -f "$SCRIPT_DIR/hosts.conf" && -x "$SCRIPT_DIR/add-hosts.sh" && "$ADMIN_PASSWORD" != "" ]]; then
    step "Hosts aus hosts.conf im Frontend anlegen"
    sleep 5   # Frontend/API kurz Zeit geben
    ADMIN_PASSWORD="$ADMIN_PASSWORD" "$SCRIPT_DIR/add-hosts.sh" || warn "add-hosts.sh fehlgeschlagen – später manuell starten: ./add-hosts.sh"
fi
