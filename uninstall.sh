#!/usr/bin/env bash
# Entfernt Zabbix komplett inkl. Datenbank (für einen sauberen Neustart).
set -Eeuo pipefail
[[ $EUID -eq 0 ]] || { echo "Bitte als root ausführen."; exit 1; }

read -r -p "Zabbix inkl. Datenbank wirklich LÖSCHEN? (ja/nein) " a
[[ "$a" == "ja" ]] || { echo "Abgebrochen."; exit 0; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
[[ -f "$SCRIPT_DIR/config.env" ]] && source "$SCRIPT_DIR/config.env"
DB_NAME="${DB_NAME:-zabbix}"; DB_USER="${DB_USER:-zabbix}"

systemctl stop zabbix-server zabbix-agent2 2>/dev/null || true
SQL="$(command -v mariadb || command -v mysql || true)"
if [[ -n "$SQL" ]]; then
    "$SQL" -e "DROP DATABASE IF EXISTS \`${DB_NAME}\`; DROP USER IF EXISTS '${DB_USER}'@'localhost';" || true
fi
apt-get purge -y 'zabbix-*' || true
apt-get autoremove -y
rm -rf /etc/zabbix /root/zabbix-credentials.txt
echo "Zabbix entfernt. MariaDB und Apache sind noch installiert."
