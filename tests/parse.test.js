// Tests for Parse.js, the only way values from check.sh and stats.sh reach the card.
//   node tests/parse.test.js
const assert = require("node:assert")
const path = require("node:path")
const Parse = require(path.join(__dirname, "..", "Parse.js"))

const healthy = [
  "net=connected (global)", "conn=full", "clock=yes", "tls=yes",
  "server=abc123.dns.nextdns.io", "lookup=yes", "ms=23", "nextdns=yes",
  "edge=zepto-chi-1", "proto=DOT", "gw=192.168.1.1",
  "h=1796700000 21 ok", "h=1796700300 0 problem", "h=1796700600 0 offline"
].join("\n")

// A healthy check reads through unchanged.
let r = Parse.parseCheck(healthy)
assert.strictEqual(r.online, true)
assert.deepStrictEqual([r.clock, r.tls, r.lookup, r.nextdns], ["yes", "yes", "yes", "yes"])
assert.strictEqual(r.ms, 23)
assert.strictEqual(r.server, "abc123.dns.nextdns.io")
assert.strictEqual(r.edge, "zepto-chi-1")
assert.strictEqual(r.protocol, "DOT")
assert.strictEqual(r.gateway, "192.168.1.1")
assert.strictEqual(r.connectivity, "full")
assert.deepStrictEqual(r.history.map(s => s.state), ["ok", "problem", "offline"])
assert.strictEqual(Parse.problemKey(r), "")

// Markup-shaped or oversized values never reach the card.
const hostile = [
  "net=connected", "lookup=yes", "nextdns=yes",
  'server=<img src="https://example.invalid/tracker">',
  "edge=<b>bold</b>", "proto=DOT;rm -rf ~", "gw=http://example.invalid/",
  "conn=<i>portal</i>", "ms=99999999",
  "edge=" + "a".repeat(200),
  'h=1796700000 21 ok<img src=x>', "h=notatime 5 ok"
].join("\n")
r = Parse.parseCheck(hostile)
assert.strictEqual(r.server, "")
assert.strictEqual(r.edge, "")
assert.strictEqual(r.protocol, "")
assert.strictEqual(r.gateway, "")
assert.strictEqual(r.connectivity, "")
assert.strictEqual(r.ms, -1)
assert.deepStrictEqual(r.history, [])
assert.strictEqual(Parse.safeName("<script>"), "")
assert.strictEqual(Parse.safeName("dns.nextdns.io"), "dns.nextdns.io")

// Offline is its own state, not a DNS fault.
r = Parse.parseCheck("net=disconnected\nclock=yes\ntls=yes\nlookup=no\nnextdns=no")
assert.strictEqual(r.online, false)
assert.strictEqual(r.lookup, "")
assert.strictEqual(r.nextdns, "")
assert.strictEqual(Parse.problemKey(r), "")

// An outage behind a still-"connected" network (reach=no) is offline too.
r = Parse.parseCheck("net=connected (local only)\nconn=none\nreach=no\nclock=yes\ntls=yes\nlookup=no\nnextdns=no")
assert.strictEqual(r.online, false)
assert.strictEqual(Parse.problemKey(r), "")
// But when the internet answers, failed lookups are a real problem.
r = Parse.parseCheck("net=connected\nconn=limited\nreach=yes\nclock=yes\ntls=yes\nlookup=no\nnextdns=no")
assert.strictEqual(r.online, true)
assert.strictEqual(Parse.problemKey(r), "problem.lookup")

// Problems are reported in order: clock first, then TLS, lookups, NextDNS.
assert.strictEqual(Parse.problemKey({ clock: "no", tls: "no", lookup: "no", nextdns: "no" }), "problem.clock")
assert.strictEqual(Parse.problemKey({ clock: "yes", tls: "no", lookup: "no", nextdns: "no" }), "problem.tls")
assert.strictEqual(Parse.problemKey({ clock: "", tls: "yes", lookup: "no", nextdns: "no" }), "problem.lookup")
assert.strictEqual(Parse.problemKey({ clock: "yes", tls: "yes", lookup: "yes", nextdns: "no" }), "problem.nextdns")

// The edge server and protocol are shown only when NextDNS confirms.
r = Parse.parseCheck("net=connected\nlookup=yes\nnextdns=no\nedge=zepto-chi-1\nproto=DOT")
assert.strictEqual(r.edge, "")
assert.strictEqual(r.protocol, "")

// Stats.
let s = Parse.parseStats("key=yes\nalltotal=5000\nallblocked=900\ndevice=Laptop\ntotal=1200\nblocked=300\nt=ads.example.com 120\nt=track.example.net 80\napi=ok")
assert.strictEqual(s.ok, true)
assert.strictEqual(s.hasKey, true)
assert.strictEqual(s.total, 1200)
assert.strictEqual(s.blocked, 300)
assert.strictEqual(s.allBlocked, 900)
assert.strictEqual(s.device, "Laptop")
assert.deepStrictEqual(s.top, [{ domain: "ads.example.com", count: 120 }, { domain: "track.example.net", count: 80 }])

s = Parse.parseStats('key=yes\ndevice=<b>x</b>\nt=<img src=x> 5\nt=ok.example 1\nt=a.example 1\nt=b.example 1\nt=c.example 1\nblocked=-4\napi=ok')
assert.strictEqual(s.device, "")
assert.strictEqual(s.blocked, 0)
assert.strictEqual(s.top.length, 3)
assert.ok(s.top.every(t => /^[a-z0-9.-]+$/.test(t.domain)))

assert.strictEqual(Parse.parseStats("key=no").ok, false)
assert.strictEqual(Parse.parseStats("key=yes\napi=fail").ok, false)

assert.strictEqual(Parse.protocolLabel("DOT"), "DoT")
assert.strictEqual(Parse.protocolLabel("DOH3"), "DoH3")
assert.strictEqual(Parse.protocolLabel("DOQ"), "DoQ")

console.log("parse tests passed")
