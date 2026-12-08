#!/usr/bin/env bash
# ==================================================================
#  Nur Zabbix Agent 2 installieren (für weitere Debian-13-VMs,
#  die vom Zabbix-Server überwacht werden sollen).
#
#  Aufruf:  sudo ./install-agent.sh <IP-des-Zabbix-Servers> [Hostname]
#  Beispiel: sudo ./install-agent.sh 192.168.1.50 webserver01
# ==================================================================
set -Eeuo pipefail

ZABBIX_VERSION="${ZABBIX_VERSION:-7.0}"
SERVER_IP="${1:-}"
AGENT_HOSTNAME="${2:-$(hostname)}"

[[ $EUID -eq 0 ]] || { echo "Bitte als root ausführen."; exit 1; }
[[ -n "$SERVER_IP" ]] || { echo "Aufruf: sudo $0 <IP-des-Zabbix-Servers> [Hostname]"; exit 1; }

export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q curl ca-certificates

if ! dpkg -s zabbix-release >/dev/null 2>&1; then
    TMP_DEB="$(mktemp --suffix=.deb)"
    BASE="https://repo.zabbix.com/zabbix/${ZABBIX_VERSION}"
    FOUND=""
    for url in \
        "${BASE}/release/debian/pool/main/z/zabbix-release/zabbix-release_latest_${ZABBIX_VERSION}+debian13_all.deb" \
        "${BASE}/debian/pool/main/z/zabbix-release/zabbix-release_latest_${ZABBIX_VERSION}+debian13_all.deb" \
        "${BASE}/debian/pool/main/z/zabbix-release/zabbix-release_latest+debian13_all.deb"; do
        if curl -fsSL -o "$TMP_DEB" "$url"; then FOUND="$url"; break; fi
    done
    [[ -n "$FOUND" ]] || { echo "Kein zabbix-release-Paket gefunden."; exit 1; }
    dpkg -i "$TMP_DEB"; rm -f "$TMP_DEB"
    apt-get update -q
fi

apt-get install -y -q zabbix-agent2

CONF=/etc/zabbix/zabbix_agent2.conf
set_conf() {   # aktive Zeile ersetzen oder anhängen (Kommentare bleiben)
    if grep -qE "^${1}=" "$CONF"; then sed -i -E "s|^${1}=.*|${1}=${2}|" "$CONF"
    else echo "${1}=${2}" >> "$CONF"; fi
}
set_conf Server       "$SERVER_IP"
set_conf ServerActive "$SERVER_IP"
set_conf Hostname     "$AGENT_HOSTNAME"

systemctl enable zabbix-agent2 >/dev/null
systemctl restart zabbix-agent2

if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
    ufw allow from "$SERVER_IP" to any port 10050 proto tcp >/dev/null
fi

echo
echo "Agent 2 läuft. Im Zabbix-Frontend jetzt einen Host anlegen:"
echo "  Hostname : ${AGENT_HOSTNAME}"
echo "  Interface: Agent, IP $(hostname -I | awk '{print $1}'), Port 10050"
echo "  Template : Linux by Zabbix agent"
