#!/usr/bin/env bash
# ==================================================================
#  Legt alle Hosts aus hosts.conf per Zabbix-API im Frontend an
#  (Hostgruppe, Interface, Templates). Auf mon-01 ausführen.
#
#  Aufruf:  sudo ./add-hosts.sh
#  Mehrfach ausführbar: vorhandene Hosts werden übersprungen.
# ==================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOSTS_FILE="${HOSTS_FILE:-$SCRIPT_DIR/hosts.conf}"
CRED_FILE="/root/zabbix-credentials.txt"
API="http://127.0.0.1/zabbix/api_jsonrpc.php"
GROUP_NAME="${GROUP_NAME:-ÜK Server}"
SERVER_VISIBLE_NAME="${SERVER_VISIBLE_NAME:-mon-01}"

c_ok="\e[32m"; c_warn="\e[33m"; c_err="\e[31m"; c_off="\e[0m"
ok()   { echo -e "${c_ok}  ✔ $*${c_off}"; }
warn() { echo -e "${c_warn}  ! $*${c_off}"; }
die()  { echo -e "${c_err}FEHLER: $*${c_off}" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Bitte als root ausführen."
[[ -f "$HOSTS_FILE" ]] || die "$HOSTS_FILE nicht gefunden."
command -v jq >/dev/null || { apt-get install -y -q jq >/dev/null || die "jq konnte nicht installiert werden."; }

# ---------- Admin-Passwort ----------
ADMIN_PASSWORD="${ADMIN_PASSWORD:-}"
if [[ -z "$ADMIN_PASSWORD" && -f "$CRED_FILE" ]]; then
    ADMIN_PASSWORD="$(grep -E '^ADMIN_PASSWORD=' "$CRED_FILE" | cut -d'"' -f2 || true)"
fi
if [[ -z "$ADMIN_PASSWORD" || "$ADMIN_PASSWORD" == "(unverändert)" ]]; then
    read -r -s -p "Passwort für Zabbix-Benutzer 'Admin': " ADMIN_PASSWORD; echo
fi

# ---------- API-Helfer ----------
TOKEN=""
api() {   # api <methode> <params-json>
    local body resp
    body="$(jq -nc --arg m "$1" --argjson p "$2" '{jsonrpc:"2.0",method:$m,params:$p,id:1}')"
    if [[ -n "$TOKEN" ]]; then
        resp="$(curl -fsS -H 'Content-Type: application/json-rpc' -H "Authorization: Bearer $TOKEN" -d "$body" "$API")"
    else
        resp="$(curl -fsS -H 'Content-Type: application/json-rpc' -d "$body" "$API")"
    fi
    [[ -n "$resp" ]] || { echo -e "${c_err}Keine Antwort von $API${c_off}" >&2; return 1; }
    if [[ "$(jq 'has("error")' <<<"$resp")" == "true" ]]; then
        echo -e "${c_err}API-Fehler bei $1: $(jq -r '.error.data // .error.message' <<<"$resp")${c_off}" >&2
        return 1
    fi
    jq -c '.result' <<<"$resp"
}

TOKEN="$(api user.login "$(jq -nc --arg p "$ADMIN_PASSWORD" '{username:"Admin",password:$p}')" | jq -r .)" \
    || die "Login fehlgeschlagen (Passwort falsch oder Frontend nicht erreichbar)."
ok "An Zabbix-API angemeldet"

# ---------- Hostgruppe ----------
GROUP_ID="$(api hostgroup.get "$(jq -nc --arg n "$GROUP_NAME" '{filter:{name:[$n]}}')" | jq -r '.[0].groupid // empty')"
if [[ -z "$GROUP_ID" ]]; then
    GROUP_ID="$(api hostgroup.create "$(jq -nc --arg n "$GROUP_NAME" '{name:$n}')" | jq -r '.groupids[0]')"
    ok "Hostgruppe '$GROUP_NAME' erstellt"
fi

# ---------- Templates ----------
tpl_id() {
    api template.get "$(jq -nc --arg n "$1" '{output:["templateid"],filter:{host:[$n]}}')" | jq -r '.[0].templateid // empty'
}
TPL_LINUX="$(tpl_id 'Linux by Zabbix agent')"
TPL_WIN="$(tpl_id 'Windows by Zabbix agent')"
TPL_PING="$(tpl_id 'ICMP Ping')"
[[ -n "$TPL_LINUX" && -n "$TPL_PING" ]] || die "Standard-Templates nicht gefunden."

# ---------- Zabbix-Server selbst umbenennen (Anzeigename) ----------
SRV_ID="$(api host.get '{"output":["hostid"],"filter":{"host":["Zabbix server"]}}' | jq -r '.[0].hostid // empty')"
if [[ -n "$SRV_ID" ]]; then
    api host.update "$(jq -nc --arg id "$SRV_ID" --arg n "$SERVER_VISIBLE_NAME" '{hostid:$id,name:$n}')" >/dev/null
    ok "Zabbix server wird als '$SERVER_VISIBLE_NAME' angezeigt"
fi

# ---------- Hosts anlegen ----------
CREATED=0; SKIPPED=0
while IFS=';' read -r NAME IP TYPE; do
    NAME="$(echo "$NAME" | xargs)"; IP="$(echo "${IP:-}" | xargs)"; TYPE="$(echo "${TYPE:-linux}" | xargs)"
    [[ -z "$NAME" || "$NAME" == \#* ]] && continue

    if [[ -n "$(api host.get "$(jq -nc --arg n "$NAME" '{output:["hostid"],filter:{host:[$n]}}')" | jq -r '.[0].hostid // empty')" ]]; then
        warn "$NAME existiert bereits – übersprungen"; SKIPPED=$((SKIPPED+1)); continue
    fi

    case "$TYPE" in
        linux)   TPLS="$(jq -nc --arg a "$TPL_LINUX" --arg b "$TPL_PING" '[{templateid:$a},{templateid:$b}]')" ;;
        windows) [[ -n "$TPL_WIN" ]] || die "Template 'Windows by Zabbix agent' fehlt."
                 TPLS="$(jq -nc --arg a "$TPL_WIN" --arg b "$TPL_PING" '[{templateid:$a},{templateid:$b}]')" ;;
        ping)    TPLS="$(jq -nc --arg b "$TPL_PING" '[{templateid:$b}]')" ;;
        *)       warn "$NAME: unbekannter Typ '$TYPE' – übersprungen"; continue ;;
    esac

    PARAMS="$(jq -nc --arg n "$NAME" --arg ip "$IP" --arg g "$GROUP_ID" --argjson t "$TPLS" '{
        host:$n,
        groups:[{groupid:$g}],
        templates:$t,
        interfaces:[{type:1,main:1,useip:1,ip:$ip,dns:"",port:"10050"}]
    }')"
    if api host.create "$PARAMS" >/dev/null; then
        ok "$NAME ($IP, $TYPE) angelegt"; CREATED=$((CREATED+1))
    fi
done < "$HOSTS_FILE"

api user.logout '[]' >/dev/null || true
echo
echo "Fertig: $CREATED angelegt, $SKIPPED übersprungen."
echo "Im Frontend: Überwachung → Hosts (Gruppe '$GROUP_NAME')"
