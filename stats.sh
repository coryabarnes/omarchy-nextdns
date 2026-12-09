#!/bin/bash
# Today's totals from the NextDNS API for the bar widget. Needs an API key
# (my.nextdns.io > Account) saved as a curl header file that only you can read:
#   ~/.config/nextdns-widget/api-header   containing   X-Api-Key: <your key>
# The key is read by curl from that file, so it never appears on a command line.
#
# If this machine names itself to NextDNS (a "Name-" in front of the profile in
# resolved's server name, as in Laptop-abc123.dns.nextdns.io), the blocked
# count and the top domains are for this device alone, and the all-devices
# totals are printed beside them.
hdr="$HOME/.config/nextdns-widget/api-header"
[[ -r $hdr ]] || { echo key=no; exit 0; }
echo key=yes

host=$(resolvectl dns --no-pager 2>/dev/null | sed -n 's/^Global: *[^#]*#\([A-Za-z0-9-]\{1,60\}\)\.dns\.nextdns\.io.*/\1/p' | head -n1)
prof=${host##*-}
name=""
[[ $host == *-* ]] && name=${host%-*}
[[ $prof =~ ^[a-z0-9]{1,12}$ ]] || { echo api=fail; exit 0; }
from=$(date -d 'today 00:00' +%s)
get() {
  curl -fsS --proto '=https' --max-time 10 --max-filesize 65536 -H @"$hdr" \
    "https://api.nextdns.io/profiles/$prof/$1" 2>/dev/null
}
count() { jq "$1" <<<"$2" 2>/dev/null; }
total='[.data[].queries] | add // 0 | floor'
blocked='[.data[] | select(.status == "blocked").queries] | add // 0 | floor'

all=$(get "analytics/status?from=$from") || { echo api=fail; exit 0; }
echo "alltotal=$(count "$total" "$all")"
echo "allblocked=$(count "$blocked" "$all")"

# This device's id, looked up by the name it gives itself.
dev=""
if [[ -n $name ]]; then
  devices=$(get "analytics/devices?from=$from") &&
    dev=$(jq -r --arg n "$name" '[.data[] | select(.name == $n) | .id][0] // ""' <<<"$devices" 2>/dev/null | tr -cd 'A-Za-z0-9' | head -c 16)
fi

filter=""
if [[ -n $dev ]]; then
  filter="&device=$dev"
  echo "device=$(tr -cd 'A-Za-z0-9' <<<"$name" | head -c 12)"
  mine=$(get "analytics/status?from=$from$filter") || { echo api=fail; exit 0; }
  echo "total=$(count "$total" "$mine")"
  echo "blocked=$(count "$blocked" "$mine")"
else
  echo "total=$(count "$total" "$all")"
  echo "blocked=$(count "$blocked" "$all")"
fi
if d=$(get "analytics/domains?status=blocked&from=$from&limit=3$filter"); then
  jq -r '.data[:3][] | "t=\(.domain | tostring | ascii_downcase | gsub("[^a-z0-9.-]"; "") | .[:60]) \(.queries | floor)"' <<<"$d" 2>/dev/null
fi
echo api=ok
