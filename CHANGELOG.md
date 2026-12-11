# Changelog

## 1.4.1

- A power or internet outage now shows as Offline instead of a NextDNS
  problem, even when a VPN keeps the laptop "connected" or the router comes
  back before its internet does. When NetworkManager doesn't report full
  connectivity, the check knocks on the DNS-over-TLS servers' own addresses;
  if none answers, it's an outage.

## 1.4.0

- First public release, as `io.github.coryabarnes.nextdns`.
- New `backgroundChecks` setting: turn off every timed and network-change check.
- Parsing moved to `Parse.js`, with tests for hostile answers; the check and
  stats scripts have tests too, run on every push.
