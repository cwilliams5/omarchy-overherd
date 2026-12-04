import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Qt.labs.folderlistmodel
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
  visible: false

  required property string codexDir          // e.g. /home/u/.codex; "" = off
  property bool readTranscripts: true
  property bool detailsWanted: false
  property var detailsFor: []                // thread ids of Codex agents in Herdr
  // Windows owned by a process with a `codex` descendant (overherd-jump
  // where): only those count, so another program's title can't pose as Codex.
  property var owned: []
  signal unverified()                        // a Codex-titled window not in `owned`: look again

  property var windows: []                   // [{ address, status, name, folder, threadId }]
  property var details: ({})                 // thread id -> { model, effort, percent }
  signal windowsUpdated()
  signal detailsUpdated()

  // Thread names -> ids: tells an idle Codex title from any "a | b" title.
  property var names: ({})
  property bool installed: false             // Codex has kept a thread index: watch window titles
  FileView {
    path: root.codexDir !== "" ? root.codexDir + "/session_index.jsonl" : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { var t = text(); root.installed = true; root.names = t.length <= 4194304 ? Model.codexIndex(t) : ({}); collectSoon.restart() }
  }
  property var asked: ({})                   // addresses already reported as unverified

  function collect() {
    var r = Model.codexWindowsOf(Hyprland.toplevels.values, names, owned)
    var fresh = r.unverified.filter(function(a) { return !asked[a] })
    fresh.forEach(function(a) { asked[a] = true })
    if (fresh.length) unverified()
    if (JSON.stringify(r.windows) === JSON.stringify(windows)) return
    windows = r.windows
    windowsUpdated()
  }
  Timer { id: collectSoon; interval: 80; onTriggered: root.collect() }
  onOwnedChanged: { asked = ({}); collectSoon.restart() }
  Instantiator {
    model: root.installed ? Hyprland.toplevels : null
    delegate: QtObject {
      required property var modelData
      readonly property string title: modelData ? String(modelData.title || "") : ""
      onTitleChanged: collectSoon.restart()
      Component.onCompleted: collectSoon.restart()
      Component.onDestruction: collectSoon.restart()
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

  // Model names and default efforts, read only while some details are wanted.
  property var catalog: ({})
  FileView {
    path: root.wanted.length > 0 && root.codexDir !== "" ? root.codexDir + "/models_cache.json" : ""
    printErrors: false
    onLoaded: { root.catalog = Model.codexCatalog(text()); root.rereadDetails() }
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
      // The rollout: sessions/<day>/rollout-<time>-<thread id>.jsonl.
      property FolderListModel day: FolderListModel {
        folder: "file://" + root.codexDir + "/sessions/" + th.modelData.day
        nameFilters: ["rollout-*-" + th.modelData.id + ".jsonl"]
        showDirs: false
        onCountChanged: th.read()
        onStatusChanged: th.read()
      }
      function read() {
        if (day.status !== FolderListModel.Ready || day.count === 0 || proc.running) return
        proc.command = ["tail", "-c", "131072", "--", String(day.get(0, "filePath"))]
        proc.running = true
      }
      property Process proc: Process {
        stdout: StdioCollector { onStreamFinished: root.setDetails(th.modelData.id, Model.codexDetails(text, root.catalog)) }
      }
    }
  }
}
