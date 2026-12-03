// Spike A1 (v2): can Quickshell talk to Herdr's socket directly (no helper)?
// Run only through run.sh, against a throwaway Herdr server. Logs every
// line it gets as "SPIKE <conn> ...". Nothing here is product code.
//
// Design under test: three connections, one subscription each (Herdr closes
// a connection that sends a second request after subscribing).
//   life   : global lifecycle events -> trigger a debounced snapshot
//   snap   : session.snapshot requests -> the agent pane list
//   agents : pane.agent_status_changed for each agent pane; rebuilt (new
//            connection) whenever the agent pane set changes
// plus a one-shot probe that sends a second subscribe to confirm the close.
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  id: root

  readonly property string sockPath: Quickshell.env("OVERHERD_SPIKE_SOCK") || ""
  property var agentPanes: []      // pane ids currently subscribed (or about to be)
  property var wantedPanes: []     // pane ids from the latest snapshot
  property int snapSeq: 0
  property bool snapBusy: false
  property bool snapAgain: false

  function log(tag, msg) { console.log("SPIKE " + tag + " " + msg) }
  function short(data) { var s = String(data); return "len=" + s.length + " " + s.slice(0, 220).replace(/\n/g, "\\n") }

  // ---- reconnect with backoff; backoff resets only after 10 s connected
  component Retry: QtObject {
    id: r
    required property var sock
    required property string tag
    property int backoff: 500
    property bool wanted: true
    property Timer timer: Timer {
      repeat: false
      onTriggered: { root.log(r.tag, "retry after " + interval + "ms"); r.sock.connected = true }
    }
    property Timer stable: Timer { interval: 10000; repeat: false; onTriggered: r.backoff = 500 }
    function connectedChanged(c) {
      if (c) { stable.restart(); return }
      stable.stop()
      if (wanted) schedule()
    }
    function failed() { if (wanted && !sock.connected && !timer.running) schedule() }
    function schedule() {
      timer.interval = backoff
      backoff = Math.min(backoff * 2, 8000)
      timer.restart()
    }
  }

  // ---- life
  Retry { id: lifeRetry; sock: life; tag: "life" }
  Socket {
    id: life
    path: root.sockPath
    connected: root.sockPath !== ""
    parser: SplitParser {
      onRead: function(data) {
        root.log("life", root.short(data))
        var m = null
        try { m = JSON.parse(data) } catch (e) { root.log("life", "PARSE-ERROR " + e); return }
        if (m && (m.event || (m.result && m.result.type === "subscription_started"))) debounce.restart()
      }
    }
    onConnectedChanged: {
      root.log("life", "connected=" + connected)
      lifeRetry.connectedChanged(connected)
      if (!connected) return
      write(JSON.stringify({ id: "life", method: "events.subscribe", params: { subscriptions: [
        { type: "pane.created" }, { type: "pane.closed" }, { type: "pane.updated" },
        { type: "pane.agent_detected" }, { type: "pane.exited" },
        { type: "workspace.created" }, { type: "workspace.closed" },
        { type: "tab.created" }, { type: "tab.closed" }
      ] } }) + "\n")
      flush()
    }
    onError: function(err) { root.log("life", "error=" + err); lifeRetry.failed() }
  }
  Timer { id: debounce; interval: 150; repeat: false; onTriggered: root.requestSnapshot() }

  // ---- snap: Herdr answers one request per connection and then closes it,
  // so each snapshot opens a fresh connection; the close after a reply is
  // normal, only a failure before the reply backs off.
  property bool snapGotReply: false
  property int snapBackoff: 500
  Timer { id: snapRetryTimer; repeat: false; onTriggered: { root.log("snap", "retry after " + interval + "ms"); snap.connected = true } }
  Socket {
    id: snap
    path: root.sockPath
    connected: false
    parser: SplitParser {
      onRead: function(data) {
        var s = String(data)
        root.snapGotReply = true
        root.snapBackoff = 500
        var m = null
        try { m = JSON.parse(s) } catch (e) { root.log("snap", "PARSE-ERROR len=" + s.length); return }
        var snapshot = m && m.result && m.result.snapshot
        if (!snapshot) { root.log("snap", root.short(s)); return }
        var panes = (snapshot.agents || []).map(function(a) { return a.pane_id }).sort()
        var states = (snapshot.agents || []).map(function(a) { return a.pane_id + ":" + a.agent_status + (a.agent_session ? "+sid" : "") })
        root.log("snap", "len=" + s.length + " agents=" + states.join(",") + " workspaces=" + (snapshot.workspaces || []).length)
        root.setWantedPanes(panes)
      }
    }
    onConnectedChanged: {
      if (connected) {
        root.snapGotReply = false
        root.snapSeq++
        write(JSON.stringify({ id: "snap-" + root.snapSeq, method: "session.snapshot", params: {} }) + "\n")
        flush()
        return
      }
      root.snapBusy = false
      if (!root.snapGotReply) {          // failed before a reply: back off
        snapRetryTimer.interval = root.snapBackoff
        root.snapBackoff = Math.min(root.snapBackoff * 2, 8000)
        root.snapBusy = true
        snapRetryTimer.restart()
      } else if (root.snapAgain) {
        root.snapAgain = false
        root.requestSnapshot()
      }
    }
    onError: function(err) { if (err !== 1) root.log("snap", "error=" + err) }   // 1 = peer closed (normal)
  }

  function requestSnapshot() {
    if (snapBusy || snap.connected) { snapAgain = true; return }
    snapBusy = true
    snap.connected = true
  }

  function setWantedPanes(panes) {
    wantedPanes = panes
    if (JSON.stringify(panes) === JSON.stringify(agentPanes)) return
    log("agents", "pane set changed: [" + agentPanes.join(",") + "] -> [" + panes.join(",") + "]")
    agentPanes = panes
    if (agents.connected) agents.connected = false   // onConnectedChanged reconnects with the new set
    else if (panes.length > 0) agents.connected = true
  }

  // ---- agents
  Retry { id: agentsRetry; sock: agents; tag: "agents"; wanted: root.agentPanes.length > 0 }
  Socket {
    id: agents
    path: root.sockPath
    connected: false
    parser: SplitParser { onRead: function(data) { root.log("agents", root.short(data)) } }
    onConnectedChanged: {
      root.log("agents", "connected=" + connected)
      if (!connected) {
        // Our own reset (pane set changed) reconnects at once; a drop backs off.
        if (root.agentPanes.length > 0 && !agentsRetry.timer.running) agents.connected = true
        return
      }
      agentsRetry.connectedChanged(true)
      var subs = root.agentPanes.map(function(p) { return { type: "pane.agent_status_changed", pane_id: p } })
      write(JSON.stringify({ id: "agents", method: "events.subscribe", params: { subscriptions: subs } }) + "\n")
      flush()
    }
    onError: function(err) { root.log("agents", "error=" + err); agentsRetry.failed() }
  }

  // ---- probe: a second subscribe on a subscribed connection
  Socket {
    id: probe
    path: root.sockPath
    connected: root.sockPath !== ""
    property int lines: 0
    parser: SplitParser {
      onRead: function(data) {
        root.log("probe", root.short(data))
        probe.lines++
        if (probe.lines === 1) {
          probe.write(JSON.stringify({ id: "probe-2", method: "events.subscribe", params: { subscriptions: [{ type: "tab.renamed" }] } }) + "\n")
          probe.flush()
        }
      }
    }
    onConnectedChanged: {
      root.log("probe", "connected=" + connected)
      if (connected && lines === 0) {
        write(JSON.stringify({ id: "probe-1", method: "events.subscribe", params: { subscriptions: [{ type: "tab.renamed" }] } }) + "\n")
        flush()
      }
    }
    onError: function(err) { root.log("probe", "error=" + err) }
  }

  Component.onCompleted: log("boot", "sock=" + sockPath)
}
