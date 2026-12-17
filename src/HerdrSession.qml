import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// One Herdr session, read-only, event-driven (spike A1's design):
//   life   : one long-lived connection subscribed to lifecycle events; any of
//            them means "take a snapshot"
//   agents : one long-lived connection subscribed to each agent pane's status
//            (Herdr requires a pane id per subscription); rebuilt whenever the
//            set of agent panes changes
//   snapshot: `herdr api snapshot`, a short process: one per lifecycle burst,
//            and one more as the status subscription (re)starts.
//            Not a socket: Herdr answers one request per connection and then
//            closes it, and Quickshell logs every such close as a warning
//            (a journal line per Herdr event).
// Which tab Herdr shows comes from its tab.focused events (no snapshot).
// Herdr closes a connection that sends anything after subscribing, so each
// role keeps to its own connection. Retries back off (0.5 s doubling to 60 s)
// and the backoff resets only after a connection has stayed up for 10 s.
// Never change a Socket's `connected` inside its own `error` handler: on
// Quickshell 0.3.2 that can crash the whole shell (platform.md).
Item {
  id: root
  visible: false

  required property string socketPath
  property string sessionName: ""

  property var agents: []           // Model.herdrAgents records
  property bool live: false         // life subscribed and the first snapshot in
  property int snapshots: 0
  signal agentsUpdated()

  readonly property bool wanted: socketPath !== ""

  // ------------------------------------------------------------- backoff
  component Backoff: QtObject {
    id: b
    property int delay: 500
    property Timer stable: Timer { interval: 10000; onTriggered: b.delay = 500 }
    function next() { var d = delay; delay = Math.min(delay * 2, 60000); return d }
    function up() { stable.restart() }
    function down() { stable.stop() }
  }

  // ---------------------------------------------------------------- life
  Backoff { id: lifeBackoff }
  Timer { id: lifeRetry; onTriggered: if (root.wanted) life.connected = true }
  function retryLife() {
    if (!wanted || lifeRetry.running || life.connected) return
    lifeRetry.interval = lifeBackoff.next()
    lifeRetry.restart()
  }

  Component.onCompleted: if (wanted) life.connected = true
  function retryNow() {
    lifeBackoff.delay = 500
    agentsBackoff.delay = 500
    // The status socket may be deep in its own backoff (a server that crashed
    // and left its socket): reconnect it now too.
    if (agentsRetry.running) { agentsRetry.stop(); Qt.callLater(function() { if (!status.connected && root.panes.length > 0) status.connected = true }) }
    if (wanted && !life.connected) { lifeRetry.stop(); Qt.callLater(function() { if (!life.connected) life.connected = true }) }
  }
  onSocketPathChanged: if (wanted && !life.connected) Qt.callLater(function() { life.connected = true })

  Socket {
    id: life
    path: root.socketPath
    connected: false
    // Read raw, split into capped lines here (Model.splitLines): a line past
    // the cap drops the connection (reconnected with backoff).
    property string rest: ""
    parser: SplitParser {
      splitMarker: ""
      onRead: function(chunk) {
        var r = Model.splitLines(life.rest, chunk)
        life.rest = r.rest
        r.lines.forEach(life.handle)
        if (r.overflow) Qt.callLater(function() { life.connected = false })
      }
    }
    function handle(data) {
        var m = null
        try { m = JSON.parse(data) } catch (e) { return }
        if (!m) return
        if (m.id === "life" && m.result && m.result.type === "subscription_started") { root.requestSnapshot(); return }
        if (m.id === "life" && m.error) return        // events_lost: Herdr closes; we resubscribe
        var tab = Model.focusEvent(m)
        if (tab !== null) { root.setShownTab(tab); return }
        if (Model.needsSnapshot(m.event)) snapDebounce.restart()
    }
    onConnectedChanged: {
      rest = ""                             // a new connection starts on a new line
      if (connected) {
        lifeBackoff.up()
        write(JSON.stringify({ id: "life", method: "events.subscribe", params: { subscriptions: Model.lifeSubscriptions() } }) + "\n")
        flush()
      } else {
        lifeBackoff.down()
        root.live = false
        // Gone: its agents with it (a server that's back takes a snapshot).
        if (root.agents.length) { root.agents = []; root.agentsUpdated() }
        root.retryLife()
      }
    }
    onError: function(err) { Qt.callLater(root.retryLife) }   // a refused connect never flips `connected`
  }

  Timer { id: snapDebounce; interval: 150; onTriggered: root.requestSnapshot() }

  // ------------------------------------------------------------ snapshots
  property bool snapAgain: false
  Backoff { id: snapBackoff }
  Timer { id: snapRetry; onTriggered: root.requestSnapshot() }

  function requestSnapshot() {
    if (!wanted) return
    if (snapOut || snapRetry.running) { snapAgain = true; return }
    // Status changes kept over the last run's result go with it: this run
    // reads Herdr after them (a failed run's would flip a later state back).
    statusDuringSnap = ({})
    snapOut = true
    snapProc.running = true
  }
  // A snapshot is out from its start until its result is handled (a tick
  // after its exit): a status change in between is still laid over it. Set
  // here, not bound to the Process's `running`, whose change arrives late.
  property bool snapOut: false

  function snapFailed() { snapRetry.interval = snapBackoff.next(); snapRetry.restart() }

  readonly property int maxSnapshot: 16777216
  function takeSnapshot(text) {
    if (text.length > maxSnapshot) return false
    var m = null
    try { m = JSON.parse(text) } catch (e) { return false }
    var s = m && m.result && m.result.snapshot
    // No agents list: not a snapshot this version understands (a Herdr update
    // reshaped it?). Keep what was known and retry, rather than show no agents.
    if (!s || !Array.isArray(s.agents)) return false
    snapBackoff.delay = 500
    var later = statusDuringSnap
    statusDuringSnap = ({})
    agents = Model.herdrAgents(s, sessionName).map(function(a) {
      if (!later[a.paneId] || later[a.paneId] === a.status) return a
      var r = {}
      for (var k in a) r[k] = a[k]
      r.status = later[a.paneId]
      return r
    })
    snapshots++
    live = life.connected
    setPanes(agents.map(function(a) { return a.paneId }))
    agentsUpdated()
    return true
  }

  Run {
    id: snapProc
    // Capped at 16 MB (a full snapshot is ~40 KB with 15 agents): past it the
    // pipe breaks and the run fails, rather than half a snapshot being read.
    // The deadline covers the whole pipeline, its reader too (#16241).
    command: ["timeout", "-k", "2", "5", "bash", "-c", "set -o pipefail; herdr api snapshot | head -c " + (root.maxSnapshot + 1)]
    environment: ({ HERDR_SOCKET_PATH: root.socketPath, HERDR_SESSION: null, HERDR_PANE_ID: null })
    property string text: ""
    stdout: StdioCollector { onStreamFinished: snapProc.text = text }
    onRunningChanged: if (running) text = ""
    onNeverStarted: Qt.callLater(function() { root.snapOut = false; root.snapFailed() })   // no exit will come: a failed snapshot (retried)
    // Its output is used only once the run has exited cleanly: one that
    // printed a whole reply and then failed (or ran out of time) is a
    // failed snapshot. The exit can be reported before the output has been
    // read: judged a tick later.
    onExited: function(code, status) {
      Qt.callLater(function() {
        var ok = code === 0 && root.takeSnapshot(snapProc.text)
        snapProc.text = ""
        root.snapOut = false
        if (!ok) { root.snapFailed(); return }
        if (root.snapAgain) { root.snapAgain = false; root.requestSnapshot() }
      })
    }
  }

  // --------------------------------------------------------------- agents
  property var panes: []             // pane ids subscribed (or about to be)
  property bool rebuild: false       // our own close, to resubscribe with `panes`
  property bool rejected: false
  // Tests widen the gap between connecting and subscribing, to prove a
  // status change inside it isn't lost (tests/herdr-session.test.sh).
  property int subscribeDelay: 0
  Timer { id: subscribeLater; interval: Math.max(1, root.subscribeDelay); onTriggered: root.subscribeStatus() }
  function subscribeStatus() {
    if (!status.connected) return
    status.write(JSON.stringify({ id: "agents", method: "events.subscribe", params: { subscriptions: Model.statusSubscriptions(root.panes) } }) + "\n")
    status.flush()
  }
  Backoff { id: agentsBackoff }
  Timer { id: agentsRetry; onTriggered: if (root.panes.length > 0) status.connected = true }
  Timer { id: rejectRetry; onTriggered: root.requestSnapshot() }

  function setPanes(list) {
    var next = list.filter(Model.isPaneId).sort()
    var same = next.length === panes.length && next.every(function(p, i) { return p === panes[i] })
    if (same && (status.connected || agentsRetry.running)) return
    panes = next
    if (status.connected) { rebuild = true; status.connected = false }
    else if (next.length > 0 && !agentsRetry.running) status.connected = true
  }

  // Herdr now shows this tab: its agents are shown, every other one isn't.
  function setShownTab(tabId) {
    if (snapOut) snapAgain = true                   // a snapshot out read Herdr before this change
    var changed = false
    var list = agents.map(function(a) {
      var shown = a.tabId === tabId
      if (a.shown === shown) return a
      changed = true
      var r = {}
      for (var k in a) r[k] = a[k]
      r.shown = shown
      return r
    })
    if (changed) { agents = list; agentsUpdated() }
  }

  // Status events that landed while a snapshot was out (pane -> status): the
  // snapshot read Herdr before them, so they're laid over its result.
  property var statusDuringSnap: ({})
  function applyStatus(ev) {
    // A snapshot already running read Herdr before this change: take another
    // once it lands, and until then keep this status over its result.
    if (snapOut) {
      snapAgain = true
      var d = {}
      for (var p in statusDuringSnap) d[p] = statusDuringSnap[p]
      d[ev.paneId] = ev.status
      statusDuringSnap = d
    }
    var changed = false
    var list = agents.map(function(a) {
      if (a.paneId !== ev.paneId || a.status === ev.status) return a
      changed = true
      var r = {}
      for (var k in a) r[k] = a[k]
      r.status = ev.status
      return r
    })
    if (changed) { agents = list; agentsUpdated() }
  }

  Socket {
    id: status
    path: root.socketPath
    connected: false
    property string rest: ""
    parser: SplitParser {
      splitMarker: ""
      onRead: function(chunk) {
        var r = Model.splitLines(status.rest, chunk)
        status.rest = r.rest
        r.lines.forEach(status.handle)
        if (r.overflow) Qt.callLater(function() { status.connected = false })
      }
    }
    function handle(data) {
        var m = null
        try { m = JSON.parse(data) } catch (e) { return }
        if (!m) return
        if (m.id === "agents" && m.error) { root.rejected = true; return }   // a pane went away: Herdr closes
        // Subscribed: a status change between the snapshot that found these
        // panes and now sent no event to us; one snapshot catches it. (Same
        // panes again, so it doesn't resubscribe: no loop.)
        if (m.id === "agents" && m.result && m.result.type === "subscription_started") { snapDebounce.restart(); return }
        var ev = Model.statusEvent(m)
        if (ev) root.applyStatus(ev)
    }
    onConnectedChanged: {
      rest = ""                             // a new connection starts on a new line
      if (connected) {
        agentsBackoff.up()
        root.rejected = false
        if (root.subscribeDelay > 0) subscribeLater.restart()
        else root.subscribeStatus()
        return
      }
      agentsBackoff.down()
      if (root.rebuild) { root.rebuild = false; if (root.panes.length > 0) Qt.callLater(function() { status.connected = true }); return }
      if (root.rejected) { root.rejected = false; rejectRetry.interval = agentsBackoff.next(); rejectRetry.restart(); return }   // a fresh pane list, after a backoff
      if (root.panes.length > 0 && root.wanted) { agentsRetry.interval = agentsBackoff.next(); agentsRetry.restart() }
    }
    onError: function(err) {
      if (status.connected) return            // a hang-up; the disconnect follows
      Qt.callLater(function() {
        if (status.connected || agentsRetry.running || root.panes.length === 0) return
        agentsRetry.interval = agentsBackoff.next()
        agentsRetry.restart()
      })
    }
  }
}
