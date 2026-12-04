#!/usr/bin/env bash
# Reopen the production menu against an isolated mixed-format SS2022 database.
set -e
source "$(dirname "$0")/lib/core-fixture.sh"
trap 'rm -rf "$fixture"' EXIT
init_db
svc() { return 1; }
_listen_addr() { echo 127.0.0.1; }
warp_status() { return 0; }
_ok() { printf '%s\n' "$*"; }
mkdir() {
    if [[ "$*" == '-p /var/log/xray' ]]; then command mkdir -p "$fixture/log"; else command mkdir "$@"; fi
}
# The native suite separately exercises the running core. Here the transaction
# uses the production renderer and a controllable candidate validator.
printf '#!/bin/sh\njq -e ".inbounds | length > 0" "$4"\n' > "$fixture/validate"
chmod +x "$fixture/validate"
XRAY_BIN="$fixture/validate"
jq -n '
    {port:40134,method:"2022-blake3-aes-128-gcm",password:"MDEyMzQ1Njc4OWFiY2RlZg=="} as $row |
    {xray:{ss2022:[($row | .port=40000 | .users=[{name:"default",uuid:.password,used:71}]),
                   $row, ($row | .port=49642 | .users=[])]}, singbox:{},
     chain_proxy:{nodes:[{name:"exit",type:"socks",server:"127.0.0.1",port:1081},
                         {name:"backup",type:"socks",server:"127.0.0.1",port:1082}]},
     balancer_groups:[{name:"FO",strategy:"failover",nodes:["exit","backup"]}],routing_rules:[],meta:{}}' > "$DB_FILE"
jq '.xray.ss2022 | [.[0],.[2]]' "$DB_FILE" > "$fixture/siblings"
[[ $(db_count_users xray ss2022) == 3 ]]
_set_user_routing xray ss2022 <<< $'2\n7' > "$fixture/menu" 2>&1
grep -Fq '用户 default-40134 路由已设置为: 负载→FO' "$fixture/menu"
_set_user_routing xray ss2022 <<< 0 > "$fixture/reopened" 2>&1
grep -Eq 'default-40134 .*当前: 负载→FO' "$fixture/reopened"
grep -Eq 'default-49642 .*当前: 全局规则' "$fixture/reopened"
[[ $(db_get_user_routing xray ss2022 default-40134) == balancer:FO ]]
jq -e '.xray.ss2022[1] | .multi_user != true and (.users | length) == 1 and .users[0].uuid == .password' "$DB_FILE" >/dev/null
cmp "$fixture/siblings" <(jq '.xray.ss2022 | [.[0],.[2]]' "$DB_FILE")
jq -e '
    (.inbounds[] | select(.port == 40134) | .settings) as $ss |
    $ss.email == "default-40134@ss2022" and $ss.clients == null and
    all(.inbounds[] | select(.port == 40000 or .port == 49642); .settings.email == null) and
    any(.routing.rules[]; .user == [$ss.email] and .balancerTag == "balancer-FO") and
    any(.routing.balancers[]; .tag == "balancer-FO")' "$CFG/config.json" >/dev/null

_set_user_routing xray ss2022 <<< $'2\n1' > "$fixture/clear" 2>&1
[[ -z $(db_get_user_routing xray ss2022 default-40134) ]]
jq -e 'all(.routing.rules[]; .user == null) and
    all(.inbounds[] | select(.protocol == "shadowsocks"); .settings.email == null)' "$CFG/config.json" >/dev/null
cp "$DB_FILE" "$fixture/before"
cp "$CFG/config.json" "$fixture/active"
if XRAY_BIN=/bin/false _set_user_routing xray ss2022 <<< $'3\n7' > "$fixture/failed" 2>&1; then exit 1; fi
if grep -Fq '路由已设置为' "$fixture/failed"; then exit 1; fi
cmp "$DB_FILE" "$fixture/before"
cmp "$CFG/config.json" "$fixture/active"
for missing in default-99999 alice; do
    if db_set_user_routing xray ss2022 "$missing" direct; then exit 1; fi
    cmp "$DB_FILE" "$fixture/before"
done
_db_apply '.xray.ss2022[0].users[0].name="default-49642"'
cp "$DB_FILE" "$fixture/ambiguous"
if db_set_user_routing xray ss2022 default-49642 direct; then exit 1; fi
cmp "$DB_FILE" "$fixture/ambiguous"

# A legacy single object uses "default", with the same single-key contract.
_db_apply '.xray.ss2022 = .xray.ss2022[2]'
XRAY_CONFIG_OUTPUT="$CFG/config.json" generate_xray_config || exit 1
db_set_user_routing xray ss2022 default direct
[[ $(db_get_user_routing xray ss2022 default) == direct ]]
jq -e 'any(.inbounds[]; .settings.email == "default@ss2022" and .settings.clients == null) and
    any(.routing.rules[]; .user == ["default@ss2022"] and .outboundTag == "direct")' "$CFG/config.json" >/dev/null
echo 'PASS SS2022 default user menu, mixed-port count, single key, failover binding, reset, rollback and ambiguous/missing users'
