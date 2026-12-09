# Changelog

## 1.4.0

- First public release, as `io.github.coryabarnes.nextdns`.
- New `backgroundChecks` setting: turn off every timed and network-change check.
- Parsing moved to `Parse.js`, with tests for hostile answers; the check and
  stats scripts have tests too, run on every push.
