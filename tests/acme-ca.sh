#!/usr/bin/env bash
set -e
source "$(dirname "$0")/lib/core-fixture.sh"
trap 'rm -rf "$fixture"' EXIT
export HOME="$fixture/home"
mkdir -p "$HOME/.acme.sh"
check_domain_dns() { :; }
get_ipv4() { echo 192.0.2.1; }
svc() { return 1; }
create_fake_website() { :; }
diagnose_certificate() { :; }

# Simulate an existing acme.sh installation whose default CA is ZeroSSL.
cat > "$HOME/.acme.sh/acme.sh" <<'MOCK'
#!/usr/bin/env bash
set -e
echo "$1" >> "$HOME/calls"
if [[ "$1" != --install-cert && " $* " != *" --server letsencrypt "* ]]; then
    echo '[mock] ZeroSSL refused to create EAB credentials'
    exit 1
fi
case "$1" in
    --register-account) exit 0 ;;
    --issue)
        if [[ "$*" == *--standalone* && -s "$HOME/http-failure" ]]; then
            : > "$HOME/http-failure"
            echo '[mock] HTTP error'
            exit 1
        fi
        if [[ "$*" == *"--dns --yes-"* ]]; then
            echo "TXT value: 'test-record'"
            exit 1
        fi
        echo '[mock] Cert success' ;;
    --renew) echo '[mock] Cert success' ;;
    --install-cert)
        while (( $# )); do
            case "$1" in
                --key-file|--fullchain-file) echo mock > "$2" ;;
            esac
            shift
        done ;;
    *) exit 1 ;;
esac
MOCK
chmod 700 "$HOME/.acme.sh/acme.sh"
echo "DEFAULT_ACME_SERVER='https://acme.zerossl.com/v2/DV90'" > "$HOME/.acme.sh/account.conf"
get_acme_cert http.test <<< 1 > "$fixture/output"
[[ $(cat "$HOME/calls") == $'--register-account\n--issue\n--install-cert' ]]
grep -Fxq "DEFAULT_ACME_SERVER='https://acme.zerossl.com/v2/DV90'" "$HOME/.acme.sh/account.conf"
echo 'PASS HTTP registration and issuance use Let’s Encrypt'

sed -i "s/^ACCOUNT_EMAIL=.*/ACCOUNT_EMAIL='owner@example.org'/" "$HOME/.acme.sh/account.conf"
cp "$HOME/.acme.sh/account.conf" "$fixture/account.before"
: > "$HOME/calls"
echo once > "$HOME/http-failure"
get_acme_cert retry.test <<< $'1\n1\n1' > "$fixture/output" 2>&1
[[ $(cat "$HOME/calls") == $'--issue\n--issue\n--install-cert' ]]
echo 'PASS HTTP retry uses Let’s Encrypt with an existing account'

: > "$HOME/calls"
echo once > "$HOME/http-failure"
get_acme_cert fallback.test <<< $'1\n2\n1\nmock-token' > "$fixture/output" 2>&1
[[ $(cat "$HOME/calls") == $'--issue\n--issue\n--install-cert' ]]
[[ "${CF_Token:-}" == mock-token ]]
[[ $(cat "$CFG/cert_domain") == fallback.test ]]
echo 'PASS failed HTTP challenge switches to DNS API'

: > "$HOME/calls"
get_acme_cert manual.test <<< $'2\n4\n' > "$fixture/output" 2>&1
[[ $(cat "$HOME/calls") == $'--issue\n--renew\n--install-cert' ]]
grep -q test-record "$fixture/output"
cmp "$fixture/account.before" "$HOME/.acme.sh/account.conf"
echo 'PASS manual DNS uses the same CA and preserves account settings'
