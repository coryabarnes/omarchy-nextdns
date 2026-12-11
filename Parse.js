// Reads what check.sh and stats.sh print. Everything they report comes from
// the network or from system tools, so every value is checked against a
// narrow shape here, and anything else is dropped before it reaches the card.
// Tested by tests/parse.test.js.

var HOST = /^[A-Za-z0-9.-]{0,80}$/
var IPV4 = /^(\d{1,3}\.){3}\d{1,3}$/
var CONNECTIVITY = /^(full|limited|portal|none|unknown)$/

// A host name, or "" if it isn't one.
function safeName(value) {
  return HOST.test(value || "") ? (value || "") : ""
}

// check.sh: key=value lines, then h=<time> <ms> <state> lines of history.
function parseCheck(text) {
  var values = {}
  var samples = []
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length && i < 500; i++) {
    var line = lines[i].trim()
    var h = /^h=(\d{9,11}) (\d{1,6}) (ok|problem|offline)$/.exec(line)
    if (h) {
      samples.push({ t: parseInt(h[1], 10), ms: parseInt(h[2], 10), state: h[3] })
      continue
    }
    var m = /^([a-z]+)=(.{0,80})$/.exec(line)
    if (m) values[m[1]] = m[2]
  }
  // Connected to a network, and the internet answers (check.sh says reach=no
  // when it doesn't: an outage, not a DNS fault).
  var online = /^connected/.test(values.net || "") && values.reach !== "no"
  var nextdns = values.nextdns === "yes" ? "yes" : "no"
  var lookup = values.lookup === "yes" ? "yes" : "no"
  var ms = parseInt(values.ms, 10)
  var result = {
    online: online,
    clock: values.clock === "yes" ? "yes" : (values.clock === "no" ? "no" : ""),
    tls: values.tls === "yes" ? "yes" : "no",
    lookup: lookup,
    nextdns: nextdns,
    ms: (lookup === "yes" && ms >= 0 && ms < 60000) ? ms : -1,
    server: safeName(values.server),
    edge: nextdns === "yes" ? safeName(values.edge) : "",
    protocol: nextdns === "yes" ? safeName(values.proto) : "",
    gateway: IPV4.test(values.gw || "") ? values.gw : "",
    connectivity: CONNECTIVITY.test(values.conn || "") ? values.conn : "",
    history: samples
  }
  if (!online) {
    // No network: lookups can't work, and that isn't a DNS fault.
    result.lookup = ""
    result.nextdns = ""
  }
  return result
}

// The first thing that's wrong, as a translation key, or "".
function problemKey(r) {
  return r.clock === "no" ? "problem.clock"
    : r.tls === "no" ? "problem.tls"
    : r.lookup === "no" ? "problem.lookup"
    : r.nextdns === "no" ? "problem.nextdns"
    : ""
}

// stats.sh: key=value lines and up to three t=<domain> <count> lines.
function parseStats(text) {
  var values = {}
  var top = []
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length && i < 20; i++) {
    var line = lines[i].trim()
    var t = /^t=([a-z0-9.-]{1,60}) (\d{1,9})$/.exec(line)
    if (t) {
      if (top.length < 3) top.push({ domain: t[1], count: parseInt(t[2], 10) })
      continue
    }
    var m = /^([a-z]+)=([A-Za-z0-9]{0,12})$/.exec(line)
    if (m) values[m[1]] = m[2]
  }
  function count(v) {
    var n = parseInt(v, 10)
    return n >= 0 ? n : 0
  }
  return {
    hasKey: values.key === "yes",
    ok: values.api === "ok",
    total: count(values.total),
    blocked: count(values.blocked),
    allBlocked: count(values.allblocked),
    device: values.device || "",
    top: top
  }
}

// "DOT" reads better as "DoT"; anything unexpected is shown as it came.
function protocolLabel(value) {
  if (value === "DOT") return "DoT"
  if (/^DOH/.test(value)) return "DoH" + value.slice(3)
  if (value === "DOQ") return "DoQ"
  return value
}

if (typeof module !== "undefined") {
  module.exports = {
    safeName: safeName,
    parseCheck: parseCheck,
    problemKey: problemKey,
    parseStats: parseStats,
    protocolLabel: protocolLabel
  }
}
