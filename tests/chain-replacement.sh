#!/usr/bin/env bash
# Exercise both menus against real configuration generators in a private database.
set -e
source "$(dirname "$0")/lib/core-fixture.sh"
trap 'rm -rf "$fixture"' EXIT
init_db
fail() { printf 'FAIL %s\n' "$*" >&2; exit 1; }
_header() { :; }
_pause() { :; }
_listen_addr() { echo 127.0.0.1; }
_flush_core_traffic() { :; }
mkdir() {
    if [[ "$*" == '-p /var/log/xray' ]]; then command mkdir -p "$fixture/log"; else command mkdir "$@"; fi
}
svc() {
    case "$1" in
        status) [[ -f "$fixture/$2.running" ]] ;;
        is-enabled) return 1 ;;
        restart)
            echo "$2" >> "$fixture/restarts"
            if [[ "$2" == vless-singbox && -f "$fixture/fail-restart" ]]; then rm "$fixture/fail-restart"; return 1; fi ;;
        *) fail "unexpected service action $1" ;;
    esac
}
_pick_latency_core() { echo xray; }
_with_probe_proxy() {
    jq -er '[.name,.type,.server,.port,.via_warp] | @tsv' <<< "$2" >> "$fixture/probes"
    [[ ! -f "$fixture/no-ip" ]] && echo '{"ip":"198.51.100.7"}'
}
gen_xray_warp_outbound() { echo '{"protocol":"socks","tag":"warp","settings":{"servers":[{"address":"127.0.0.1","port":41000}]}}'; }
gen_singbox_warp_outbound() { echo '{"type":"socks","tag":"warp","server":"127.0.0.1","server_port":41000}'; }
export NATIVE_XRAY="${XRAY_BIN:-}" NATIVE_SINGBOX="${SINGBOX_TEST_BIN:-}" CHECK_FIXTURE="$fixture"
cat > "$fixture/xray" <<'CHECK'
#!/usr/bin/env bash
[[ ! -f "$CHECK_FIXTURE/fail-${0##*/}" ]] || exit 1
if [[ -x "$NATIVE_XRAY" && ${0##*/} == xray ]]; then
    jq '.log={loglevel:"none"}' "${@: -1}" > "$CHECK_FIXTURE/xray-test.json" || exit 1
    exec "$NATIVE_XRAY" run -test -c "$CHECK_FIXTURE/xray-test.json"
fi
if [[ -x "$NATIVE_SINGBOX" && ${0##*/} == singbox ]]; then exec "$NATIVE_SINGBOX" "$@"; fi
jq empty "${@: -1}"
CHECK
cp "$fixture/xray" "$fixture/singbox"
chmod +x "$fixture/xray" "$fixture/singbox"
XRAY_BIN="$fixture/xray" SINGBOX_BIN="$fixture/singbox"
touch "$fixture/vless-reality.running" "$fixture/vless-singbox.running"
_db_apply '
    {port:24199,method:"2022-blake3-aes-128-gcm",password:"MDEyMzQ1Njc4OWFiY2RlZg==",multi_user:true,
      users:[{name:"alice",uuid:"MTIzNDU2Nzg5MGFiY2RlZg==",used:33,enabled:true,routing:"chain:landing"}]} as $port |
    .xray.ss2022=[$port] | .singbox.ss2022=($port|.port=24300) |
    .chain_proxy={active:"landing",nodes:[{name:"other",type:"socks",server:"127.0.0.1",port:1000},
        {name:"landing",type:"trojan",server:"127.0.0.1",port:1080,password:"old-secret",sni:"old.test",via_warp:true}]} |
    .routing_rules=[{type:"custom",domains:"one.example",outbound:"chain:landing"},
        {type:"custom",domains:"two.example",outbound:"balancer:FO"}] |
    .balancer_groups=[{name:"FO",strategy:"failover",nodes:["other","landing"]}] |
    .port_routing=[{core:"xray",protocol:"ss2022",port:24199,outbound:"chain:landing"}]'
original=$(db_get_chain_node landing)
bindings() { jq -Sc 'del(.meta.updated,.chain_proxy.nodes[1])' "$DB_FILE"; }
before=$(bindings)
render() {
    XRAY_CONFIG_OUTPUT="$CFG/config.json" generate_xray_config >/dev/null || return 1
    SINGBOX_CONFIG_OUTPUT="$CFG/singbox.json" generate_singbox_config >/dev/null || return 1
}
render
snapshot() { sha256sum "$DB_FILE" "$CFG/config.json" "$CFG/singbox.json"; }
original_snapshot=$(snapshot)
link='socks5://user:new-secret@127.0.0.1:2090#new-name'
menu() { manage_chain_proxy > "$fixture/menu" 2>&1 <<< "$1" || fail 'menu failed'; }
check_output() { grep -Fq "$1" "$fixture/menu" || fail "missing output $1"; }
touch "$fixture/no-ip"
menu "$(printf '10\n2\nr\n%s\nn\n0' "$link")"
check_output '线路可用性尚未确认'
[[ $(snapshot) == "$original_snapshot" && ! -f "$fixture/restarts" ]]
rm "$fixture/no-ip"
menu "$(printf '13\n2\n%s\ny\n0' "$link")"
check_output '新节点实测出口 IP  198.51.100.7'
check_output '优先级 2'
check_output '全局规则 1 条，端口绑定 1 个，用户绑定 2 个'
! grep -Eq 'old-secret|new-secret' "$fixture/menu" || fail 'credentials appeared in preview'
grep -Fxq $'landing\tsocks\t127.0.0.1\t2090\ttrue' "$fixture/probes"
[[ $(bindings) == "$before" && $(wc -l < "$fixture/restarts") == 2 ]]
jq -e '.chain_proxy.nodes[1] == {name:"landing",type:"socks",server:"127.0.0.1",port:2090,username:"user",password:"new-secret",via_warp:true}' "$DB_FILE" >/dev/null
jq -e '[.outbounds[]|select(.tag=="chain-landing-prefer-ipv4" or .tag=="port-route-xray-ss2022-24199")] |
    length==2 and all(.[]; .settings.servers[0].port==2090 and .streamSettings.sockopt.dialerProxy=="warp")' "$CFG/config.json" >/dev/null
jq -e 'any(.outbounds[]; .tag=="balancer-FO" and .outbounds==["chain-other-prefer-ipv4","chain-landing-prefer-ipv4","direct"]) and
    ([.outbounds[]|select(.tag=="chain-landing" or .tag=="chain-landing-prefer-ipv4")] |
        length==2 and all(.[]; .server_port==2090 and .detour=="warp"))' "$CFG/singbox.json" >/dev/null
echo 'PASS different link name and protocol, bindings, failover priority, WARP in both core configs and isolated probe'

current=$(db_get_chain_node landing)
new=$(jq '.port=2088' <<< "$current")
saved=$(snapshot)
: > "$fixture/restarts"
if _apply_routing_change db_replace_chain_node landing "$original" "$new"; then fail 'stale preview'; fi
touch "$fixture/fail-singbox"
if _apply_routing_change db_replace_chain_node landing "$current" "$new"; then fail 'failed validation accepted'; fi
rm "$fixture/fail-singbox"
if _apply_routing_change db_replace_chain_node landing "$current" "$(jq '.type="naive"' <<< "$new")"; then fail 'Xray lost its original outbound'; fi
[[ $(snapshot) == "$saved" && ! -s "$fixture/restarts" ]]
touch "$fixture/fail-restart"
if _apply_routing_change db_replace_chain_node landing "$current" "$new"; then fail 'failed restart accepted'; fi
[[ $(snapshot) == "$saved" && $(wc -l < "$fixture/restarts") == 4 ]]
echo 'PASS concurrent edit, unsupported protocol, validation failure and second-core restart rollback'

: > "$fixture/restarts"
rm "$fixture/vless-singbox.running"
menu $'1\nsocks://127.0.0.1:3090#landing\n\ny\n0'
jq -e '.chain_proxy.nodes[1] | .port==3090 and .username==null and .password==null and .via_warp' "$DB_FILE" >/dev/null
[[ $(bindings) == "$before" && $(cat "$fixture/restarts") == vless-reality ]]
: > "$fixture/restarts"
menu $'13\n2\nsocks://127.0.0.1:3090#landing\ny\n0'
[[ ! -s "$fixture/restarts" && ! -f "$fixture/vless-singbox.running" ]]
echo 'PASS same-name add, removed old credentials, stopped core and unchanged configuration'

# With only a balancer rule, Xray can silently discard an unsupported member.
_db_apply '.port_routing=[] | .routing_rules=[.routing_rules[1]] |
    del(.xray.ss2022[0].users[0].routing, .singbox.ss2022.users[0].routing)'
render
saved=$(snapshot)
current=$(db_get_chain_node landing)
if _apply_routing_change db_replace_chain_node landing "$current" "$(jq '.type="naive"' <<< "$current")"; then
    fail 'unsupported balancer member silently disappeared'
fi
[[ $(snapshot) == "$saved" && ! -s "$fixture/restarts" ]]
_db_apply '.routing_rules=[] | .balancer_groups=[] | .chain_proxy.nodes[1].name="JP home" |
    .xray.ss2022[0].users[0].routing="chain:JP home"'
render
touch "$fixture/vless-singbox.running"
menu $'13\n2\nsocks://127.0.0.1:4090#reinstalled\ny\n0'
jq -e 'any(.outbounds[]; .tag=="chain-JP home-prefer-ipv4" and .settings.servers[0].port==4090)' "$CFG/config.json" >/dev/null
[[ $(cat "$fixture/restarts") == vless-reality ]]
echo 'PASS group-only protocol incompatibility, spaces in user-only alias and no restart for unrelated core'

_db_apply '.routing.warp_mode="disabled"'
for core in xray singbox; do
    "gen_${core}_chain_outbound" 'JP home' check | jq -e '
        .tag=="check" and .streamSettings.sockopt.dialerProxy==null and .detour==null' >/dev/null
done
jq -e '.chain_proxy.nodes[1].via_warp==true' "$DB_FILE" >/dev/null
echo 'PASS explicitly disabled WARP stays disabled while the node keeps its setting'
