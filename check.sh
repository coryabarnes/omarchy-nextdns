#!/bin/bash
# Health check for the NextDNS bar widget. Prints key=value lines, records one
# sample in the history file, and prints the history back as h= lines.
# Takes no arguments and interpolates nothing from outside.
yn() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }

net=$(nmcli -t -f STATE general 2>/dev/null | head -n1)
conn=$(nmcli -t -f CONNECTIVITY general 2>/dev/null | head -n1)
# Is the internet reachable at all? When NetworkManager's own check says
# "full", yes. Otherwise knock on the DNS-over-TLS servers' addresses (no
# lookup needed): if none answers, this is an outage, not a DNS fault. Covers a
# VPN keeping the laptop "connected" after Wi-Fi drops, and a router that is
# back before its internet is.
reach=yes
if [[ $net == connected* && $conn != full ]]; then
  reach=no
  for ip in $(resolvectl dns --no-pager 2>/dev/null | awk '/^Global:/{g=1} /^Link /{g=0} g' \
      | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}#' | tr -d '#' | head -n 4); do
    if timeout 3 bash -c 'exec 3<>"/dev/tcp/$1/853"' _ "$ip" 2>/dev/null; then reach=yes; break; fi
  done
fi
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

printf '%s\n' "net=$net" "conn=$conn" "reach=$reach" "clock=$clock" "tls=$tls" "server=$server" \
  "lookup=$lookup" "ms=$ms" "nextdns=$nextdns" "edge=$edge" "proto=$proto" "gw=$gw"

# One line per check: when, how long the lookup took, and the verdict.
state=ok
case $net in
  connected*) if [[ $reach == no ]]; then state=offline; elif [[ $clock == no || $tls == no || $lookup == no || $nextdns == no ]]; then state=problem; fi ;;
  *) state=offline ;;
esac
dir="${XDG_STATE_HOME:-$HOME/.local/state}/nextdns-widget"
mkdir -p "$dir"
echo "$(date +%s) $ms $state" >>"$dir/history"
tail -n 400 "$dir/history" >"$dir/history.tmp" && mv -f "$dir/history.tmp" "$dir/history"
sed 's/^/h=/' "$dir/history"
