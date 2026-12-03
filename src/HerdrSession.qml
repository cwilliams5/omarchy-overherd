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
//   snap   : a fresh connection per snapshot (Herdr answers one request per
//            connection, then closes it)
// Herdr closes a connection that sends anything after subscribing, so each
// role keeps to its own connection. Retries back off (0.5 s doubling to 8 s)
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
  property string lastError: ""
  signal agentsUpdated()

  readonly property bool wanted: socketPath !== ""

  // ------------------------------------------------------------- backoff
  component Backoff: QtObject {
    id: b
    property int delay: 500
    property Timer stable: Timer { interval: 10000; onTriggered: b.delay = 500 }
    function next() { var d = delay; delay = Math.min(delay * 2, 8000); return d }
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

  Socket {
    id: life
    path: root.socketPath
    connected: root.wanted
    parser: SplitParser {
      onRead: function(data) {
        var m = null
        try { m = JSON.parse(data) } catch (e) { return }
        if (!m) return
        if (m.id === "life" && m.result && m.result.type === "subscription_started") { root.requestSnapshot(); return }
        if (m.id === "life" && m.error) { root.lastError = Model.clean(m.error.code || m.error.message, 60); return } // events_lost: Herdr closes; we resubscribe
        if (Model.needsSnapshot(m.event)) snapDebounce.restart()
      }
    }
    onConnectedChanged: {
      if (connected) {
        lifeBackoff.up()
        write(JSON.stringify({ id: "life", method: "events.subscribe", params: { subscriptions: Model.lifeSubscriptions() } }) + "\n")
        flush()
      } else {
        lifeBackoff.down()
        root.live = false
        root.retryLife()
      }
    }
    onError: function(err) { Qt.callLater(root.retryLife) }   // a refused connect never flips `connected`
  }

  Timer { id: snapDebounce; interval: 150; onTriggered: root.requestSnapshot() }

  // ------------------------------------------------------------ snapshots
  property bool snapBusy: false
  property bool snapAgain: false
  property bool snapReplied: false
  Backoff { id: snapBackoff }
  Timer { id: snapRetry; onTriggered: { root.snapBusy = true; snap.connected = true } }

  function requestSnapshot() {
    if (!wanted) return
    if (snapBusy || snap.connected || snapRetry.running) { snapAgain = true; return }
    snapBusy = true
    snap.connected = true
  }

  Socket {
    id: snap
    path: root.socketPath
    connected: false
    parser: SplitParser {
      onRead: function(data) {
        root.snapReplied = true
        var m = null
        try { m = JSON.parse(data) } catch (e) { return }
        var s = m && m.result && m.result.snapshot
        if (!s) return
        snapBackoff.delay = 500
        root.agents = Model.herdrAgents(s, root.sessionName)
        root.snapshots++
        root.live = life.connected
        root.lastError = ""
        root.setPanes(root.agents.map(function(a) { return a.paneId }))
        root.agentsUpdated()
      }
    }
    onConnectedChanged: {
      if (connected) {
        root.snapReplied = false
        write(JSON.stringify({ id: "snap", method: "session.snapshot", params: {} }) + "\n")
        flush()
        return
      }
      root.snapBusy = false
      if (!root.snapReplied) { snapRetry.interval = snapBackoff.next(); snapRetry.restart(); return }
      if (root.snapAgain) { root.snapAgain = false; Qt.callLater(root.requestSnapshot) }
    }
    onError: function(err) {
      // 1 = Herdr closed after replying (normal). A refused connect: retry.
      if (err !== 1 && !snap.connected) Qt.callLater(function() {
        if (snap.connected || snapRetry.running) return
        root.snapBusy = false
        snapRetry.interval = snapBackoff.next()
        snapRetry.restart()
      })
    }
  }

  // --------------------------------------------------------------- agents
  property var panes: []             // pane ids subscribed (or about to be)
  property bool rebuild: false       // our own close, to resubscribe with `panes`
  property bool rejected: false
  Backoff { id: agentsBackoff }
  Timer { id: agentsRetry; onTriggered: if (root.panes.length > 0) status.connected = true }

  function setPanes(list) {
    var next = list.filter(Model.isPaneId).sort()
    var same = next.length === panes.length && next.every(function(p, i) { return p === panes[i] })
    if (same && (status.connected || agentsRetry.running)) return
    panes = next
    if (status.connected) { rebuild = true; status.connected = false }
    else if (next.length > 0 && !agentsRetry.running) status.connected = true
  }

  function applyStatus(ev) {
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
    parser: SplitParser {
      onRead: function(data) {
        var m = null
        try { m = JSON.parse(data) } catch (e) { return }
        if (!m) return
        if (m.id === "agents" && m.error) { root.rejected = true; return }   // a pane went away: Herdr closes
        var ev = Model.statusEvent(m)
        if (ev) root.applyStatus(ev)
      }
    }
    onConnectedChanged: {
      if (connected) {
        agentsBackoff.up()
        root.rejected = false
        write(JSON.stringify({ id: "agents", method: "events.subscribe", params: { subscriptions: Model.statusSubscriptions(root.panes) } }) + "\n")
        flush()
        return
      }
      agentsBackoff.down()
      if (root.rebuild) { root.rebuild = false; if (root.panes.length > 0) Qt.callLater(function() { status.connected = true }); return }
      if (root.rejected) { root.rejected = false; root.requestSnapshot(); return }   // fresh pane list, not the same one again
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
