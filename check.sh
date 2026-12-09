#!/bin/bash
# Health check for the NextDNS bar widget. Prints key=value lines, records one
# sample in the history file, and prints the history back as h= lines.
# Takes no arguments and interpolates nothing from outside.
yn() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

net=$(nmcli -t -f STATE general 2>/dev/null | head -n1)
conn=$(nmcli -t -f CONNECTIVITY general 2>/dev/null | head -n1)
clock=$(timedatectl show -p NTPSynchronized --value 2>/dev/null)
tls=$(busctl get-property org.freedesktop.resolve1 /org/freedesktop/resolve1 org.freedesktop.resolve1.Manager DNSOverTLS 2>/dev/null | grep -q '"yes"' && echo yes || echo no)
server=$(resolvectl dns --no-pager 2>/dev/null | sed -n 's/^Global: *[^#]*#\([A-Za-z0-9.-]*\).*/\1/p' | head -c 80)
t0=$(date +%s%N)
lookup=$(yn timeout 6 resolvectl query --cache=no --legend=no nextdns.io)
ms=$(( ($(date +%s%N) - t0) / 1000000 ))
r=$(curl -sL --max-time 8 --max-filesize 4096 https://test.nextdns.io 2>/dev/null)
nextdns=$(printf '%s' "$r" | jq -e '.status == "ok" and (.protocol | test("^DO[TH]"))' >/dev/null 2>&1 && echo yes || echo no)
edge=$(printf '%s' "$r" | jq -r '.server // "" | tostring' 2>/dev/null | tr -cd 'A-Za-z0-9.-' | head -c 40)
proto=$(printf '%s' "$r" | jq -r '.protocol // "" | tostring' 2>/dev/null | tr -cd 'A-Za-z0-9' | head -c 12)
gw=$(ip -4 route show default 2>/dev/null | awk '{print $3; exit}' | tr -cd '0-9.' | head -c 15)

printf '%s\n' "net=$net" "conn=$conn" "clock=$clock" "tls=$tls" "server=$server" \
  "lookup=$lookup" "ms=$ms" "nextdns=$nextdns" "edge=$edge" "proto=$proto" "gw=$gw"

# One line per check: when, how long the lookup took, and the verdict.
state=ok
case $net in
  connected*) if [[ $clock == no || $tls == no || $lookup == no || $nextdns == no ]]; then state=problem; fi ;;
  *) state=offline ;;
esac
dir="${XDG_STATE_HOME:-$HOME/.local/state}/nextdns-widget"
mkdir -p "$dir"
echo "$(date +%s) $ms $state" >>"$dir/history"
tail -n 400 "$dir/history" >"$dir/history.tmp" && mv -f "$dir/history.tmp" "$dir/history"
sed 's/^/h=/' "$dir/history"
