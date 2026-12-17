import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "Model.js" as Model

// The windows Overherd knows, for "is this agent in view?" (Model.onScreenOf):
// - what's in view now, from Quickshell's Hyprland and Wayland state (no
//   process): the seenWhen setting, any visible window or only the focused one;
// - which windows are each agent's: `overherd-jump where` (the jump's own
//   process walk), run only when the service asks (a decision needs it), never
//   on a window event or a timer. Its answer is kept: marking a finish waits
//   for a fresh one, seeing an agent later uses the kept one (a terminal's
//   window keeps its address while it's open; a closed window leaves the
//   answer, since Hyprland gives its address to the next window). A failed
//   lookup decides nothing: the old answer stays, and it's tried once more.
Item {
  id: root
  visible: false

  property bool active: false               // the service's working copy only
  property string jumpPath: ""
  property var pids: []                     // agents outside Herdr to ask about (Claude, Grok)
  property string seenWhen: "visible"
  // Tests set this (offscreen there's no Hyprland): { windows: [{ address,
  // active, shown, covered }], titles: { address: title } }.
  property var override: null

  property var info: ({ clients: {}, pids: {} })   // the kept answer
  property bool ok: false                   // a lookup has answered at least once
  property double looked: 0                 // when the last answered lookup started
  property double started: 0
  property bool again: false
  property bool answered: false             // the running lookup answered
  property bool retried: false              // a failed lookup was tried again (once)

  signal lookupEnded()                      // answered or not: the service decides again
  signal viewChanged()                      // what's in view may have changed
  signal opened()                           // a window opened

  // A lookup now (a decision needs it), or in 1.5 s (a window just opened:
  // a Herdr client needs a moment to attach).
  function ask() { if (active) soon.restart() }
  function askLater() { if (active) later.restart() }
  Timer { id: soon; interval: 50; onTriggered: root.run() }
  Timer { id: later; interval: 1500; onTriggered: root.ask() }
  // A lookup is out from its start until its answer is handled (a tick
  // after its exit): another started in between would take its place.
  property bool ending: false
  function run() {
    if (proc.running || ending) { again = true; return }
    var seen = {}
    ;(pids || []).forEach(function(p) { if (Model.isPid(p)) seen[p] = true })
    // Under one deadline with its reader, its answer capped at 1 MB (a few
    // hundred bytes a window in practice): past it, the run fails.
    proc.command = ["timeout", "-k", "2", "5", "bash", "-c", 'set -o pipefail; "$0" where "$@" | head -c 1048577', jumpPath]
      .concat(Object.keys(seen).slice(0, 200))
    started = Date.now()
    answered = false
    proc.running = true
  }
  Run {
    id: proc
    property string text: ""
    stdout: StdioCollector { onStreamFinished: proc.text = text }
    onRunningChanged: if (running) text = ""
    onNeverStarted: ended(-1)                     // no exit will come: a failed lookup
    // Its answer is used only once the run has exited cleanly (one that
    // answered and then failed is a failed lookup). The exit can be reported
    // before the output has been read: a tick later.
    onExited: function(code, status) { ended(code) }
    function ended(code) {
      var startedAt = root.started
      root.ending = true
      Qt.callLater(function() {
        root.ending = false
        if (code === 0) root.take(proc.text)
        proc.text = ""
        if (root.answered) { root.looked = startedAt; root.retried = false }
        else if (!root.retried) { root.retried = true; root.again = true }
        root.lookupEnded()
        if (root.again) { root.again = false; soon.restart() }
      })
    }
  }

  function take(text) {
    var d = null
    if (text.length <= 1048576) { try { d = JSON.parse(text) } catch (e) { d = null } }
    if (!d || d.ok !== true) return                 // failed: the kept answer stands
    info = { clients: d.clients && typeof d.clients === "object" ? d.clients : {},
             pids: d.pids && typeof d.pids === "object" ? d.pids : {} }
    ok = true
    answered = true
  }

  function addressOf(t) { var a = t ? String(t.address || "") : ""; return a === "" ? "" : (a.indexOf("0x") === 0 ? a : "0x" + a) }
  // The facts Model.onScreenOf decides from, as they are now.
  function facts() {
    var wins = [], titles = {}
    if (override) {
      wins = override.windows || []
      titles = override.titles || {}
    } else {
      var activeAddr = addressOf(Hyprland.activeToplevel)
      Hyprland.toplevels.values.forEach(function(t) {
        var addr = root.addressOf(t), ws = t.workspace, wl = t.wayland
        titles[addr] = String(t.title || "")
        wins.push(Model.windowRecord({ address: addr, active: addr !== "" && addr === activeAddr,
                                       workspaceShown: !!(ws && ws.active), workspaceHasFullscreen: !!(ws && ws.hasFullscreen),
                                       fullscreen: !!(wl && wl.fullscreen), maximized: !!(wl && wl.maximized), minimized: !!(wl && wl.minimized) }))
      })
    }
    return { visible: Model.visibleWindows(wins, seenWhen), titles: titles, mapped: ok,
             clients: info.clients, pids: info.pids }
  }

  readonly property var viewEvents: ["workspacev2", "focusedmonv2", "movewindowv2", "moveworkspacev2", "fullscreen",
                                     "openwindow", "closewindow", "activespecial"]
  Connections {
    target: Hyprland
    enabled: root.active
    function onActiveToplevelChanged() { root.viewChanged() }
    function onRawEvent(ev) { if (ev) root.event(ev.name, ev.data) }
  }
  onSeenWhenChanged: viewChanged()
  // One of Hyprland's events (the tests call this directly: offscreen there
  // are none). Data: the window's address first.
  function event(name, data) {
    var addr = String(data || "").split(",")[0]
    if (name === "closewindow" && addr !== "") forget(addressOf({ address: addr }))
    if (name === "openwindow") opened()
    if (viewEvents.indexOf(name) >= 0) viewChanged()
  }
  // A closed window leaves the kept answer.
  function forget(addr) {
    var c = {}, p = {}, gone = false, k
    var drop = function(list) { var l = (list || []).filter(function(w) { return w !== addr }); gone = gone || l.length !== (list || []).length; return l }
    for (k in info.clients) c[k] = drop(info.clients[k])
    for (k in info.pids) p[k] = { windows: drop(info.pids[k] && info.pids[k].windows) }
    if (gone) info = { clients: c, pids: p }
  }
}
