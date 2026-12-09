import QtQuick
import Quickshell.Io
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Parse.js" as Parse

// Shows whether DNS is going to NextDNS over DNS-over-TLS.
//
// check.sh looks at clock sync, resolved's DoT mode, a timed test lookup, and
// NextDNS's own https://test.nextdns.io report: every five minutes while
// healthy, every thirty seconds while something is wrong, and a few seconds
// after the network changes. Each check is kept in a small history file, which
// draws the lookup-speed graph and the "last problem" line. Offline is its own
// quiet state, not an alarm. A notification is sent when protection breaks and
// when it comes back.
//
// stats.sh asks the NextDNS API for today's blocked count, if an API key has
// been saved (see that file). Without a key that part of the card stays hidden.
//
// With "backgroundChecks": false in this widget's shell.json entry, nothing
// runs on a timer or on network changes: checks happen only when the card is
// opened or the icon is right-clicked.
BarWidget {
  id: root
  moduleName: "io.github.coryabarnes.nextdns"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property bool backgroundChecks: String(setting("backgroundChecks", true)) !== "false"
  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")

  // "checking", "ok", "problem" or "offline"
  property string health: "checking"
  property string clockOk: ""
  property string tlsOk: ""
  property string lookupOk: ""
  property string nextdnsOk: ""
  property int lookupMs: -1
  property string serverHost: ""   // what resolved is set to use
  property string edgeServer: ""   // the NextDNS server that answered
  property string protocol: ""
  property string gateway: ""      // the router, for a Wi-Fi sign-in page
  property string connectivity: "" // NetworkManager's view: full, limited, portal, none
  property date checkedAt: new Date(0)
  property bool popupOpen: false
  function close() { popupOpen = false }

  // Past checks, oldest first: { t: seconds, ms: lookup time, state: "ok" | "problem" | "offline" }
  property var history: []
  readonly property int graphBars: 48
  readonly property var graphSamples: history.slice(Math.max(0, history.length - graphBars))
  readonly property int graphPeak: {
    var peak = 50
    for (var i = 0; i < graphSamples.length; i++)
      if (graphSamples[i].state === "ok" && graphSamples[i].ms > peak) peak = graphSamples[i].ms
    return peak
  }
  readonly property int graphAverage: {
    var sum = 0, n = 0
    for (var i = 0; i < graphSamples.length; i++)
      if (graphSamples[i].state === "ok") { sum += graphSamples[i].ms; n++ }
    return n > 0 ? Math.round(sum / n) : -1
  }
  // The most recent run of failed checks: { start, end, ongoing }, or null.
  readonly property var lastOutage: {
    var end = -1
    for (var i = history.length - 1; i >= 0; i--) {
      if (history[i].state === "problem") { end = i; break }
    }
    if (end < 0) return null
    var start = end
    while (start > 0 && history[start - 1].state === "problem") start--
    var ongoing = end === history.length - 1
    // It ended somewhere between the last bad check and the next good one.
    var endTime = ongoing ? Date.now() / 1000 : history[end + 1].t
    return { start: history[start].t, end: endTime, ongoing: ongoing }
  }

  // Today's numbers from the NextDNS API (stats.sh).
  property bool hasApiKey: false
  property bool statsOk: false
  property int totalQueries: 0
  property int blockedQueries: 0
  property var topBlocked: []      // [{ domain, count }]
  property string deviceName: ""   // set when the numbers above are this device's alone
  property int allBlocked: 0       // every device on the profile
  property date statsAt: new Date(0)

  readonly property bool busy: checkProc.running
  readonly property string problemKey: Parse.problemKey({ clock: clockOk, tls: tlsOk, lookup: lookupOk, nextdns: nextdnsOk })
  // Connected to a network, but nothing resolves: the usual sign of a hotel or
  // café Wi-Fi that wants a sign-in first. Strict DoT can't load that page.
  readonly property bool maybeSignIn: health === "problem" && clockOk !== "no" && tlsOk !== "no"
      && (connectivity === "portal" || lookupOk === "no")

  function refresh() {
    if (!checkProc.running) checkProc.running = true
  }
  function refreshStats() {
    if (!statsProc.running) statsProc.running = true
  }

  function timeLabel(seconds) {
    var when = new Date(seconds * 1000)
    var locale = Qt.locale(Commons.I18n.formatLocale)
    var sameDay = when.toDateString() === new Date().toDateString()
    return sameDay ? locale.toString(when, locale.timeFormat(Locale.ShortFormat))
                   : locale.toString(when, Locale.ShortFormat)
  }

  function durationLabel(seconds) {
    if (seconds < 90) return strings.t("outage.underMinute")
    var minutes = Math.round(seconds / 60)
    if (minutes < 90) return strings.tn("outage.minutes", minutes).arg(Commons.I18n.formatNumber(minutes))
    var hours = Math.round(minutes / 60)
    return strings.tn("outage.hours", hours).arg(Commons.I18n.formatNumber(hours))
  }

  function notify(headlineKey, bodyKey, urgency) {
    if (!root.bar) return
    // Both strings are this plugin's own; single quotes are still escaped.
    function q(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }
    root.bar.run("omarchy-notification-send --app-name NextDNS -u " + urgency + " "
      + q(strings.t(headlineKey)) + " " + q(strings.t(bodyKey)))
  }

  function parse(text) {
    var r = Parse.parseCheck(text)
    var before = root.health
    root.clockOk = r.clock
    root.tlsOk = r.tls
    root.lookupOk = r.lookup
    root.nextdnsOk = r.nextdns
    root.lookupMs = r.ms
    root.serverHost = r.server
    root.edgeServer = r.edge
    root.protocol = r.protocol
    root.gateway = r.gateway
    root.connectivity = r.connectivity
    root.history = r.history
    root.checkedAt = new Date()
    root.health = !r.online ? "offline" : (root.problemKey === "" ? "ok" : "problem")

    if (root.health === "problem") {
      if (before !== "problem") confirmProblem.restart()
    } else {
      confirmProblem.stop()
      if (root.health === "ok") {
        if (root.warned) notify("notify.back", "summary.ok", "low")
        root.warned = false
      }
    }
  }

  function parseStats(text) {
    var r = Parse.parseStats(text)
    root.hasApiKey = r.hasKey
    if (!r.ok) {
      root.statsOk = false
      return
    }
    root.totalQueries = r.total
    root.blockedQueries = r.blocked
    root.topBlocked = r.top
    root.deviceName = r.device
    root.allBlocked = r.allBlocked
    root.statsAt = new Date()
    root.statsOk = true
  }

  // A problem is only announced if it is still there twenty seconds later, so
  // a blip while Wi-Fi reconnects stays quiet.
  property bool warned: false
  property bool confirming: false
  Timer {
    id: confirmProblem
    interval: 20000
    onTriggered: {
      root.confirming = true
      root.refresh()
    }
  }

  Process {
    id: checkProc
    command: ["bash", root.pluginDir + "/check.sh"]
    stdout: StdioCollector { id: out; waitForEnd: true }
    onExited: {
      root.parse(out.text)
      if (root.confirming) {
        root.confirming = false
        if (root.health === "problem" && !root.warned) {
          root.warned = true
          root.notify("notify.broken", root.problemKey, "critical")
        }
      }
    }
  }

  Process {
    id: statsProc
    command: ["bash", root.pluginDir + "/stats.sh"]
    stdout: StdioCollector { id: statsOut; waitForEnd: true }
    onExited: root.parseStats(statsOut.text)
  }

  // Always one check at start, so the icon isn't stuck on "checking".
  Component.onCompleted: {
    refresh()
    refreshStats()
  }
  Timer {
    interval: root.health === "ok" ? 300000 : 30000
    running: root.backgroundChecks
    repeat: true
    onTriggered: root.refresh()
  }
  Timer {
    interval: 900000
    running: root.backgroundChecks
    repeat: true
    onTriggered: root.refreshStats()
  }

  // Recheck shortly after Wi-Fi, VPN or cable changes instead of waiting.
  Process {
    id: networkWatch
    command: ["nmcli", "monitor"]
    running: root.backgroundChecks
    stdout: SplitParser { onRead: networkSettled.restart() }
  }
  Timer { id: networkSettled; interval: 4000; onTriggered: root.refresh() }
  Timer { id: retryLater; interval: 3000; onTriggered: root.refresh() }

  // Opening the card shows fresh numbers if the last ones are getting old.
  onPopupOpenChanged: {
    if (!popupOpen) return
    if (Date.now() - checkedAt.getTime() > 60000) refresh()
    if (Date.now() - statsAt.getTime() > 120000) refreshStats()
  }

  readonly property string glyph:
      health === "problem" ? "\u{F0ECC}"
    : health === "offline" ? "\u{F099E}"
    : health === "checking" ? "\u{F0499}"
    : "\u{F0565}"

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.glyph
    active: root.health === "problem"
    dimmed: root.health === "offline" || root.health === "checking"
    tooltipText: root.health === "ok"
        ? (root.statsOk ? strings.t("tooltip.okBlocked").arg(Commons.I18n.formatNumber(root.blockedQueries))
           : root.lookupMs >= 0 ? strings.t("tooltip.okMs").arg(Commons.I18n.formatNumber(root.lookupMs))
           : strings.t("tooltip.ok"))
      : root.health === "problem" ? strings.t("tooltip.problem").arg(strings.t(root.problemKey))
      : root.health === "offline" ? strings.t("tooltip.offline")
      : strings.t("tooltip.checking")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.refresh()
      else if (mouseButton === Qt.MiddleButton) root.bar.run("xdg-open https://my.nextdns.io")
      else root.popupOpen = !root.popupOpen
    }
  }

  readonly property color textColor: Commons.Color.popups.text
  readonly property color quietColor: Qt.rgba(textColor.r, textColor.g, textColor.b, 0.6)
  readonly property color faintColor: Qt.rgba(textColor.r, textColor.g, textColor.b, 0.22)

  component Quiet: Text {
    textFormat: Text.PlainText
    color: root.quietColor
    font.family: Style.font.family
    font.pixelSize: Style.font.bodySmall
  }

  // One line with something on each side: a check, a blocked domain, a caption.
  component StatusRow: Item {
    id: row
    property string label: ""
    property string value: "none"   // "yes", "no", "" (not known) or "none" (no mark)
    property string detail: ""
    property bool small: false
    width: parent ? parent.width : 0
    implicitHeight: Math.max(labelText.implicitHeight, detailText.implicitHeight)

    Text {
      id: mark
      visible: row.value !== "none"
      width: visible ? implicitWidth : 0
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: row.value === "yes" ? "\u{F012C}" : (row.value === "no" ? "\u{F0156}" : "\u{F0374}")
      color: row.value === "no" ? Commons.Color.urgent
           : row.value === "yes" ? Commons.Color.accent : root.quietColor
      font.family: Style.font.family
      font.pixelSize: Style.font.body
    }
    Text {
      id: labelText
      anchors.left: mark.right
      anchors.leftMargin: mark.visible ? Style.space(8) : 0
      anchors.right: detailText.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      elide: Text.ElideMiddle
      textFormat: Text.PlainText
      text: row.label
      color: row.small ? root.quietColor : root.textColor
      font.family: Style.font.family
      font.pixelSize: row.small ? Style.font.bodySmall : Style.font.body
    }
    Text {
      id: detailText
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: row.detail
      color: root.quietColor
      font.family: Style.font.family
      font.pixelSize: Style.font.bodySmall
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(8)

      // Header: a large shield beside the verdict.
      Item {
        width: parent.width
        implicitHeight: Math.max(shield.implicitHeight, verdict.implicitHeight)

        Text {
          id: shield
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: root.glyph
          color: root.health === "problem" ? Commons.Color.urgent
               : root.health === "ok" ? Commons.Color.accent : root.quietColor
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle * 2.1
          opacity: root.busy ? 0.55 : 1
          Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
        }
        Column {
          id: verdict
          anchors.left: shield.right
          anchors.leftMargin: Style.space(12)
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: strings.t("headline." + root.health)
            color: root.health === "problem" ? Commons.Color.urgent : root.textColor
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
            elide: Text.ElideRight
          }
          Quiet {
            width: parent.width
            wrapMode: Text.WordWrap
            text: root.health === "problem" && root.problemKey !== ""
                ? strings.t("summary.problemWhy").arg(strings.t(root.problemKey))
                : strings.t("summary." + root.health)
          }
        }
      }

      // Public Wi-Fi that wants a sign-in first.
      Column {
        visible: root.maybeSignIn
        width: parent.width
        spacing: Style.space(6)

        PanelSeparator { width: parent.width }
        Quiet {
          width: parent.width
          wrapMode: Text.WordWrap
          color: root.textColor
          text: strings.t("signin.hint")
        }
        Button {
          visible: root.gateway !== ""
          text: strings.t("signin.open")
          foreground: root.bar ? root.bar.foreground : Commons.Color.foreground
          bordered: true
          onClicked: {
            // The router by its address: that needs no DNS, and most sign-in
            // pages answer or redirect from there.
            root.bar.run("xdg-open http://" + root.gateway + "/")
            root.close()
          }
        }
      }

      PanelSeparator { width: parent.width }

      StatusRow { label: strings.t("row.clock"); value: root.clockOk }
      StatusRow {
        label: strings.t("row.tls"); value: root.tlsOk
        detail: root.tlsOk === "yes" ? strings.t("detail.strict") : ""
      }
      StatusRow {
        label: strings.t("row.lookup"); value: root.lookupOk
        detail: root.lookupMs >= 0 ? strings.t("detail.ms").arg(Commons.I18n.formatNumber(root.lookupMs)) : ""
      }
      StatusRow {
        label: strings.t("row.nextdns"); value: root.nextdnsOk
        detail: Parse.protocolLabel(root.protocol)
      }

      // Lookup speed over the last checks: one bar each, red where a check failed.
      Column {
        visible: root.graphSamples.length >= 3
        width: parent.width
        spacing: Style.space(4)

        PanelSeparator { width: parent.width }
        StatusRow {
          small: true
          label: strings.t("graph.title")
          detail: root.graphAverage >= 0
              ? strings.t("graph.average").arg(Commons.I18n.formatNumber(root.graphAverage)) : ""
        }
        Row {
          id: graph
          width: parent.width
          height: Style.space(30)
          spacing: 2
          readonly property real barWidth: Math.max(1, (width - spacing * (root.graphBars - 1)) / root.graphBars)

          Repeater {
            model: root.graphSamples
            Item {
              required property var modelData
              width: graph.barWidth
              height: graph.height
              Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                radius: Math.min(1.5, width / 2)
                height: modelData.state === "problem" ? parent.height
                      : modelData.state === "offline" ? 2
                      : Math.max(2, parent.height * Math.min(1, modelData.ms / root.graphPeak))
                color: modelData.state === "problem" ? Commons.Color.urgent
                     : modelData.state === "offline" ? root.faintColor
                     : Commons.Color.accent
                opacity: modelData.state === "ok" ? 0.85 : 1
              }
            }
          }
        }
        Quiet {
          width: parent.width
          wrapMode: Text.WordWrap
          color: root.lastOutage && root.lastOutage.ongoing ? Commons.Color.urgent : root.quietColor
          text: !root.lastOutage ? strings.t("outage.none")
              : root.lastOutage.ongoing ? strings.t("outage.ongoing").arg(root.timeLabel(root.lastOutage.start))
              : strings.t("outage.last").arg(root.timeLabel(root.lastOutage.start))
                  .arg(root.durationLabel(root.lastOutage.end - root.lastOutage.start))
        }
      }

      // Today's blocked count, from the NextDNS API.
      Column {
        visible: root.statsOk
        width: parent.width
        spacing: Style.space(4)

        PanelSeparator { width: parent.width }
        Item {
          width: parent.width
          implicitHeight: blockedNumber.implicitHeight

          Text {
            id: blockedNumber
            textFormat: Text.PlainText
            text: Commons.I18n.formatNumber(root.blockedQueries)
            color: root.textColor
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle * 1.5
            font.bold: true
          }
          Column {
            anchors.left: blockedNumber.right
            anchors.leftMargin: Style.space(10)
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            Text {
              width: parent.width
              elide: Text.ElideRight
              textFormat: Text.PlainText
              text: root.deviceName !== "" ? strings.t("stats.blockedHere").arg(root.deviceName)
                                           : strings.t("stats.blockedToday")
              color: root.textColor
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }
            Quiet {
              width: parent.width
              elide: Text.ElideRight
              text: strings.t("stats.share")
                  .arg(Commons.I18n.formatNumber(root.totalQueries > 0 ? Math.round(100 * root.blockedQueries / root.totalQueries) : 0))
                  .arg(Commons.I18n.formatNumber(root.totalQueries))
            }
          }
        }
        // How much of today's lookups were blocked, as a bar.
        Rectangle {
          width: parent.width
          height: 4
          radius: 2
          color: root.faintColor
          Rectangle {
            height: parent.height
            radius: 2
            color: Commons.Color.accent
            width: root.totalQueries > 0 ? parent.width * Math.min(1, root.blockedQueries / root.totalQueries) : 0
          }
        }
        Quiet {
          visible: root.deviceName !== ""
          width: parent.width
          elide: Text.ElideRight
          text: strings.t("stats.allDevices").arg(Commons.I18n.formatNumber(root.allBlocked))
        }
        Quiet {
          visible: root.topBlocked.length > 0
          topPadding: Style.space(2)
          text: strings.t("stats.top")
        }
        Repeater {
          model: root.topBlocked
          StatusRow {
            required property var modelData
            small: true
            label: modelData.domain
            detail: Commons.I18n.formatNumber(modelData.count)
          }
        }
      }

      PanelSeparator { width: parent.width }

      StatusRow {
        small: true
        label: root.edgeServer !== "" ? strings.t("answeredBy").arg(root.edgeServer)
             : root.serverHost !== "" ? strings.t("server").arg(root.serverHost) : ""
        detail: root.busy ? strings.t("summary.checking")
              : root.checkedAt.getTime() > 0 ? strings.t("checked").arg(root.timeLabel(root.checkedAt.getTime() / 1000)) : ""
      }

      Row {
        spacing: Style.space(6)
        Button {
          text: strings.t("action.recheck")
          foreground: root.bar ? root.bar.foreground : Commons.Color.foreground
          bordered: true
          enabled: !root.busy
          onClicked: {
            root.refresh()
            root.refreshStats()
          }
        }
        Button {
          text: strings.t("action.retry")
          foreground: root.bar ? root.bar.foreground : Commons.Color.foreground
          bordered: true
          visible: root.health === "problem"
          onClicked: {
            root.bar.run("resolvectl reset-server-features; resolvectl flush-caches")
            retryLater.restart()
          }
        }
        Button {
          text: strings.t("action.logs")
          foreground: root.bar ? root.bar.foreground : Commons.Color.foreground
          bordered: true
          onClicked: {
            root.bar.run("xdg-open https://my.nextdns.io")
            root.close()
          }
        }
      }
    }
  }
}
