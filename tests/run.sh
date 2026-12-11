#!/bin/bash
# Runs check.sh and stats.sh against fake system tools and fake NextDNS
# answers, and checks that only well-formed values come out.
#   tests/run.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
has() { grep -qxF -- "$2" <<<"$1" || fail "expected '$2' in: $1"; }
hasnt() { ! grep -qF -- "$2" <<<"$1" || fail "did not expect '$2' in: $1"; }

mkdir -p "$tmp/bin" "$tmp/home/.config/nextdns-widget"
fake() { printf '#!/bin/bash\n%s\n' "$2" >"$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
fake nmcli 'case "$*" in *STATE*) echo "connected (global)" ;; *CONNECTIVITY*) echo full ;; esac'
fake timedatectl 'echo yes'
fake busctl 'echo "s \"yes\""'
fake ip 'echo "default via 192.168.1.1 dev wlan0"'
fake resolvectl 'case "$1" in
  dns) echo "Global: 45.90.28.0#Laptop-abc123.dns.nextdns.io" ;;
  query) exit 0 ;;
esac'
fake timeout 'shift; exec "$@"'
export PATH="$tmp/bin:$PATH" HOME="$tmp/home" XDG_STATE_HOME="$tmp/state"

# check.sh with a healthy NextDNS answer.
fake curl 'echo "{\"status\":\"ok\",\"protocol\":\"DOT\",\"server\":\"zepto-chi-1\"}"'
out=$(bash "$here/check.sh")
has "$out" "nextdns=yes"
has "$out" "edge=zepto-chi-1"
has "$out" "proto=DOT"
has "$out" "server=Laptop-abc123.dns.nextdns.io"
has "$out" "gw=192.168.1.1"
grep -qE '^h=[0-9]{10} [0-9]+ ok$' <<<"$out" || fail "no history line: $out"

# check.sh with a hostile answer: markup is stripped, the verdict is "no".
fake curl 'echo "{\"status\":\"ok\",\"protocol\":\"<b>DOT</b>\",\"server\":\"<img src=x onerror=y>\"}"'
out=$(bash "$here/check.sh")
hasnt "$out" "<"
has "$out" "nextdns=no"
has "$out" "edge=imgsrcxonerrory"

# check.sh caps its history at 400 checks.
for _ in $(seq 1 410); do echo "1796700000 20 ok"; done >>"$tmp/state/nextdns-widget/history"
bash "$here/check.sh" >/dev/null
(( $(wc -l <"$tmp/state/nextdns-widget/history") == 400 )) || fail "history not capped"

# check.sh during an outage: "connected" (a VPN is still up) but nothing
# answers, not even the DNS server's address. That is offline, not a problem.
fake nmcli 'case "$*" in *STATE*) echo "connected (local only)" ;; *CONNECTIVITY*) echo none ;; esac'
fake resolvectl 'case "$1" in
  dns) printf "Global: 127.0.0.1#Laptop-abc123.dns.nextdns.io\nLink 3 (tailscale0): 100.100.100.100\n" ;;
  query) exit 1 ;;
esac'
fake curl 'exit 7'
out=$(bash "$here/check.sh")
has "$out" "reach=no"
grep -qE '^h=[0-9]{10} [0-9]+ offline$' <<<"$(tail -n 1 <<<"$out")" || fail "outage not recorded as offline: $out"

# With NetworkManager reporting full connectivity, a DNS failure is a problem.
fake nmcli 'case "$*" in *STATE*) echo "connected (global)" ;; *CONNECTIVITY*) echo full ;; esac'
out=$(bash "$here/check.sh")
has "$out" "reach=yes"
grep -qE '^h=[0-9]{10} [0-9]+ problem$' <<<"$(tail -n 1 <<<"$out")" || fail "DNS failure not recorded as a problem: $out"

# stats.sh without a key says so and asks nothing.
fake curl 'echo CALLED >>"$HOME/curl.log"; exit 1'
out=$(bash "$here/stats.sh")
[[ $out == "key=no" ]] || fail "expected key=no, got: $out"
[[ ! -e $HOME/curl.log ]] || fail "stats.sh called the API without a key"

# stats.sh with a key: this device's numbers, hostile domains cleaned.
printf 'X-Api-Key: %s\n' 0123456789abcdef >"$HOME/.config/nextdns-widget/api-header"
fake curl 'url=${@: -1}
case $url in
  *analytics/devices*) echo "{\"data\":[{\"id\":\"dev1\",\"name\":\"Laptop\"}]}" ;;
  *analytics/status*device=dev1*) echo "{\"data\":[{\"status\":\"default\",\"queries\":900},{\"status\":\"blocked\",\"queries\":100}]}" ;;
  *analytics/status*) echo "{\"data\":[{\"status\":\"default\",\"queries\":4000},{\"status\":\"blocked\",\"queries\":1000}]}" ;;
  *analytics/domains*) echo "{\"data\":[{\"domain\":\"Ads.Example.com\",\"queries\":50},{\"domain\":\"<img src=x>.evil\",\"queries\":3}]}" ;;
esac'
out=$(bash "$here/stats.sh")
has "$out" "key=yes"
has "$out" "device=Laptop"
has "$out" "total=1000"
has "$out" "blocked=100"
has "$out" "allblocked=1000"
has "$out" "t=ads.example.com 50"
has "$out" "t=imgsrcx.evil 3"
has "$out" "api=ok"
hasnt "$out" "0123456789abcdef"

echo "script tests passed"
