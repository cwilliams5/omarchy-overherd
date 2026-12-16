import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "Model.js" as Model

// Codex outside Herdr, from its terminal title (Codex 0.173 keeps no registry
// of open sessions: its app-server daemon outlives the TUI and keeps every
// thread's lock). Hyprland pushes window titles as they change; a window
// whose title is Codex's (Model.codexTitle) is a Codex row: working,
// blocked ("Action Required") or idle (a known thread name). Needs a terminal
// that passes the program's title to its window (a Codex inside tmux or
// zellij outside Herdr isn't seen). No file is read for the state.
//
// Also the details (model, effort, exact context %) of Codex threads, from
// the end of each one's rollout: the windows' threads and `detailsFor` (Codex
// agents in Herdr), only while a panel is open in "transcripts" mode with
// readTranscripts on.
Item {
  id: root
  property string readHelper: ""            // bin/overherd-read (the service sets it)
  visible: false

  required property string codexDir          // e.g. /home/u/.codex; "" = off
  property bool readTranscripts: true
  property bool detailsWanted: false
  property var detailsFor: []                // thread ids of Codex agents in Herdr

  property var windows: []                   // [{ address, status, name, folder, threadId }]
  property var details: ({})                 // thread id -> { model, effort, percent }
  signal windowsUpdated()
  signal detailsUpdated()

  // Thread names -> ids: tells an idle Codex title from any "a | b" title.
  property var names: ({})
  property bool installed: false             // Codex has kept a thread index: watch window titles
  // Codex appends to its index (a line per thread), so it's never read
  // whole into the shell: its last 1 MB (the recent threads; a cut first line
  // is skipped), by a capped `tail`, at start and when it changes.
  FileView {
    path: root.codexDir !== "" ? root.codexDir + "/session_index.jsonl" : ""
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: root.readIndex()
  }
  onCodexDirChanged: readIndex()
  Component.onCompleted: readIndex()
  property bool indexAgain: false
  property bool indexRead: false            // this run's tail came back
  function readIndex() {
    if (codexDir === "") { names = ({}); installed = false; return }
    if (indexProc.running) { indexAgain = true; return }
    indexRead = false
    indexProc.read(codexDir + "/session_index.jsonl", 1048576)
  }
  TailRead {
    helper: root.readHelper
    id: indexProc
    onDone: function(text) { root.indexRead = true; root.installed = true; root.names = Model.codexIndex(text); root.collectSoon() }
    onEnded: {
      if (!root.indexRead) root.installed = false     // no index (Codex not installed): no windows watched
      root.collectSoon()
      if (root.indexAgain) { root.indexAgain = false; Qt.callLater(root.readIndex) }
    }
  }

  function collect() {
    var list = Model.codexWindowsOf(Hyprland.toplevels.values, names)
    if (JSON.stringify(list) === JSON.stringify(windows)) return
    windows = list
    windowsUpdated()
  }
  // Started, never restarted: a window retitling faster than this (a
  // terminal's spinner) can't hold the collect back.
  Timer { id: collectTimer; interval: 80; onTriggered: root.collect() }
  function collectSoon() { if (!collectTimer.running) collectTimer.start() }
  // Only Codex windows matter: a title change of one, or a window becoming
  // or ceasing to be one. Every other window's titles change for nothing.
  Instantiator {
    model: root.installed ? Hyprland.toplevels : null
    delegate: QtObject {
      required property var modelData
      readonly property string title: modelData ? String(modelData.title || "") : ""
      readonly property bool codex: Model.codexTitle(title, root.names) !== null
      onTitleChanged: if (codex) root.collectSoon()
      onCodexChanged: root.collectSoon()
      Component.onCompleted: if (codex) root.collectSoon()
      Component.onDestruction: if (codex) root.collectSoon()
    }
  }

  // ------------------------------------------------------------- details
  readonly property var wanted: {
    if (!detailsWanted || !readTranscripts) return []
    var ids = {}
    windows.forEach(function(w) { if (w.threadId) ids[w.threadId] = true })
    ;(detailsFor || []).forEach(function(id) { if (Model.isUuid(id)) ids[String(id).toLowerCase()] = true })
    return Object.keys(ids).sort().map(function(id) { return { id: id, day: Model.codexDayFolder(id) } })
      .filter(function(x) { return x.day !== "" })
  }
  onReadTranscriptsChanged: if (!readTranscripts) { details = ({}); detailsUpdated() }

  // Model names and default efforts, read only while some details are wanted,
  // through a bounded read (4 MB), each time details start being wanted.
  property var catalog: ({})
  readonly property bool catalogWanted: wanted.length > 0 && codexDir !== ""
  onCatalogWantedChanged: if (catalogWanted) catalogReader.read([codexDir + "/models_cache.json"])
  BoundedRead {
    helper: root.readHelper
    id: catalogReader
    cap: 4194304
    total: 4194304
    onDone: function(paths, results) { if (results[0].code === 0) { root.catalog = Model.codexCatalog(results[0].text); root.rereadDetails() } }
  }
  function rereadDetails() { for (var i = 0; i < threads.count; i++) { var o = threads.objectAt(i); if (o) o.read() } }

  function setDetails(id, d) {
    if (!readTranscripts) return
    var m = {}
    for (var k in details) m[k] = details[k]
    if (d) m[id] = d
    else delete m[id]
    if (JSON.stringify(m) === JSON.stringify(details)) return
    details = m
    detailsUpdated()
  }

  Instantiator {
    id: threads
    model: ScriptModel { values: root.wanted; objectProp: "id" }
    delegate: QtObject {
      id: th
      required property var modelData
      // The rollout: sessions/<day>/rollout-<time>-<thread id>.jsonl, found
      // by the helper looking at no more than 10,000 of that day's entries
      // (a day folder holds every rollout of the day: the limit applies
      // while it's read, #18178, #18233), its name kept once found; not
      // found yet, looked for again at the next read.
      property string rollout: ""
      readonly property string dayDir: root.codexDir + "/sessions/" + th.modelData.day
      property Process finder: Process {
        property string text: ""
        stdout: StdioCollector { onStreamFinished: th.finder.text = text }
        onExited: function(code, status) {
          var name = th.finder.text
          Qt.callLater(function() {
            if (code === 0 && /^rollout-[^\/\n]*\.jsonl$/.test(name)) { th.rollout = th.dayDir + "/" + name; th.read() }
          })
        }
      }
      function find() {
        if (finder.running || root.readHelper === "" || root.codexDir === "") return
        finder.text = ""
        finder.environment = { OVERHERD_DIR: dayDir, OVERHERD_PREFIX: "rollout-", OVERHERD_SUFFIX: "-" + th.modelData.id + ".jsonl" }
        finder.command = ["timeout", "-k", "1", "3", root.readHelper, "--find", "10000"]
        finder.running = true
      }
      Component.onCompleted: find()
      function read() {
        if (rollout === "") { find(); return }
        if (proc.running) return
        proc.read(rollout, 131072)
      }
      property TailRead proc: TailRead {
        helper: root.readHelper
        onDone: function(text) { root.setDetails(th.modelData.id, Model.codexDetails(text, root.catalog)) }
      }
    }
  }
}
