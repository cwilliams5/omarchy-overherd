import QtQuick
import Quickshell
import Quickshell.Io
import "Model.js" as Model

// Grok sessions, from Grok's own files (found live, Grok 1.0.100):
//   <grok>/active_sessions.json   the running sessions (pid, start time, cwd),
//                                 an entry removed on exit: watched
//   sessions/<cwd>/<id>/events.jsonl  the session's event log: watched for
//                                 changes without being loaded; one small tail
//                                 read once it's quiet (and at most every 2 s
//                                 while it keeps changing) tells working /
//                                 blocked / idle from its own records
//   summary.json                  its title (and model, effort)
//   prompt_context.json, signals.json  the model's label, exact context
//   updates.jsonl                 the command a blocked session asks to run
// Nothing is polled. The title, request and details are only read with
// readTranscripts on (the request also needs readRequests; details only while
// a panel is open in "transcripts" mode). `detailsFor` adds Grok sessions Herdr
// runs (their details only: Herdr reports their state).
Item {
  id: root
  visible: false

  required property string grokDir           // e.g. /home/u/.grok; "" = off
  property bool readTranscripts: true
  property bool readRequests: true
  property bool detailsWanted: false
  property var detailsFor: []                // [{ sessionId, cwd }] Grok agents in Herdr
  property var skipSids: ({})                // session id -> true: Herdr reports it (Herdr's row covers it)

  property var sessions: []                  // [{ sessionId, pid, cwd, status, title, request }]
  property var details: ({})                 // session id -> { model, effort, percent }
  signal sessionsUpdated()
  signal detailsUpdated()

  readonly property int quietMs: 400         // an event log quiet this long gets read
  readonly property int busyMs: 2000         // ...or this often while it keeps changing
  readonly property int eventsTail: 8192
  readonly property int updatesTail: 65536

  // The panel opened: a Grok killed without its registry being rewritten
  // drops here (its pid is gone or reused).
  function recheck() {
    for (var i = 0; i < live.count; i++) { var d = live.objectAt(i); if (d) d.stat.reload() }
  }

  // Grok's small JSON files in a session's folder (its title; with details,
  // model, effort and context too), read through a capped `head`: each at
  // most 256 KB, used only if it fits (a FIFO only holds up the helper until
  // its timeout, never the shell). Qt can't list a folder named with "%2F",
  // which Grok's are, so FileGate can't vouch for them before a read.
  readonly property int jsonCap: 262144
  function readCommand(dir, details) {
    var names = details ? ["summary.json", "prompt_context.json", "signals.json"] : ["summary.json"]
    return ["sh", "-c", 'for f in "$@"; do timeout -k 2 5 head -c ' + (jsonCap + 1) + ' -- "$f" 2>/dev/null; printf "\\0"; done', "sh"]
      .concat(names.map(function(n) { return dir + "/" + n }))
  }
  function splitFiles(text) {
    return String(text || "").split("\0").map(function(t) { return t.length <= jsonCap ? t : "" })
  }

  function sessionDir(cwd, sid) {
    var f = Model.grokFolder(cwd)
    return f !== "" && /^[0-9A-Za-z-]{8,64}$/.test(sid) ? grokDir + "/sessions/" + f + "/" + sid : ""
  }

  property var active: []
  // Every JSON file of Grok's is read only once its folder's listing shows a
  // regular file of 1 byte to 256 KB (FileGate).
  FileGate {
    id: registryGate
    dir: root.grokDir; names: ["active_sessions.json"]
    onSettledFiles: function(changed) { if (changed.indexOf("active_sessions.json") >= 0 && registryFile.path !== "") registryFile.reload() }
  }
  readonly property bool registryOk: registryGate.ok("active_sessions.json")
  onRegistryOkChanged: if (!registryOk) active = []
  FileView {
    id: registryFile
    path: root.grokDir !== "" && root.registryOk ? root.grokDir + "/active_sessions.json" : ""    // read again on the gate's settledFiles
    printErrors: false
    onLoaded: { var t = text(); root.active = t.length <= 262144 ? Model.grokActive(t) : [] }
    onLoadFailed: function(err) { root.active = [] }
  }

  function collect() {
    var list = []
    for (var i = 0; i < live.count; i++) {
      var d = live.objectAt(i)
      if (d && d.alive) list.push({ sessionId: d.sid, pid: d.pid, cwd: d.cwd, status: d.status,
                                    title: readTranscripts ? d.title : "", request: d.status === "blocked" && readTranscripts && readRequests ? d.request : "" })
    }
    list.sort(function(a, b) { return a.pid - b.pid })
    if (JSON.stringify(list) === JSON.stringify(sessions)) return
    sessions = list
    sessionsUpdated()
  }
  Timer { id: collectSoon; interval: 50; onTriggered: root.collect() }
  onReadTranscriptsChanged: { collectSoon.restart(); if (!readTranscripts) { details = ({}); detailsUpdated() } }
  onReadRequestsChanged: collectSoon.restart()

  function setDetails(sid, d) {
    if (!readTranscripts) return
    var m = {}
    for (var k in details) m[k] = details[k]
    if (d) m[sid] = d
    else delete m[sid]
    if (JSON.stringify(m) === JSON.stringify(details)) return
    details = m
    detailsUpdated()
  }

  // One running Grok session (outside Herdr or in it: Herdr's own rows win in
  // the merge, by session id).
  Instantiator {
    id: live
    model: ScriptModel { values: root.active.filter(function(g) { return !root.skipSids[String(g.sessionId).toLowerCase()] }); objectProp: "sessionId" }
    onObjectRemoved: collectSoon.restart()
    delegate: QtObject {
      id: s
      required property var modelData
      readonly property string sid: modelData.sessionId
      readonly property int pid: modelData.pid
      readonly property string cwd: modelData.cwd
      readonly property string dir: root.sessionDir(cwd, sid)
      property bool alive: false
      property string status: ""
      property string title: ""
      property string request: ""
      onStatusChanged: { collectSoon.restart(); if (status === "blocked") s.readRequest(); else request = "" }
      onAliveChanged: collectSoon.restart()
      onTitleChanged: collectSoon.restart()
      onRequestChanged: collectSoon.restart()

      property FileView stat: FileView {
        path: Model.isPid(s.pid) ? "/proc/" + s.pid + "/stat" : ""
        printErrors: false
        onLoaded: {
          var was = s.alive
          s.alive = Model.procStartOf(text()) === s.modelData.pidStart
          if (s.alive && !was) s.readEvents()      // newly found: its state; a recheck that finds it still alive reads nothing
        }
        onLoadFailed: function(err) { s.alive = false }
      }
      // Changes only, never loaded: a turn writes many lines a second.
      property FileView events: FileView {
        path: s.dir !== "" ? s.dir + "/events.jsonl" : ""
        preload: false
        watchChanges: true
        printErrors: false
        onFileChanged: { quiet.restart(); if (!busy.running) busy.start() }
      }
      property Timer quiet: Timer { interval: root.quietMs; onTriggered: s.readEvents() }
      property Timer busy: Timer { interval: root.busyMs; onTriggered: s.readEvents() }
      function readEvents() {
        if (tail.running) { quiet.restart(); return }
        quiet.stop(); busy.stop()
        if (!alive || dir === "") return
        tail.command = ["timeout", "-k", "2", "5", "tail", "-c", String(root.eventsTail), "--", dir + "/events.jsonl"]
        tail.running = true
      }
      property Process tail: Process {
        stdout: StdioCollector { onStreamFinished: { var st = Model.grokState(text); if (st !== "") s.status = st } }
      }
      function readRequest() {
        if (!root.readTranscripts || !root.readRequests || dir === "" || upd.running) return
        upd.command = ["timeout", "-k", "2", "5", "tail", "-c", String(root.updatesTail), "--", dir + "/updates.jsonl"]
        upd.running = true
      }
      property Process upd: Process {
        stdout: StdioCollector { onStreamFinished: if (s.status === "blocked" && root.readTranscripts) s.request = Model.grokRequest(text) }
      }
      // summary.json is rewritten at each turn's end: watched (never loaded
      // here) while titles may be read, and read through readFiles.
      property FileView summaryWatch: FileView {
        path: root.readTranscripts && s.dir !== "" ? s.dir + "/summary.json" : ""
        preload: false
        watchChanges: true
        printErrors: false
        onFileChanged: s.readFiles()
        onPathChanged: s.readFiles()
      }
      readonly property bool wantDetails: root.detailsWanted && root.readTranscripts
      onWantDetailsChanged: if (wantDetails) readFiles()
      property Process files: Process {
        property bool again: false
        stdout: StdioCollector { onStreamFinished: s.takeFiles(text) }
        onExited: if (again) { again = false; Qt.callLater(s.readFiles) }
      }
      function readFiles() {
        if (!root.readTranscripts || dir === "") return
        if (files.running) { files.again = true; return }
        files.command = root.readCommand(dir, wantDetails)
        files.running = true
      }
      function takeFiles(text) {
        if (!root.readTranscripts) return
        var f = root.splitFiles(text)
        title = Model.grokTitle(f[0])
        if (wantDetails && f.length >= 3) root.setDetails(sid, Model.grokDetails(f[0], f[1], f[2]))
      }
      Component.onCompleted: collectSoon.restart()
    }
  }

  // Grok agents Herdr runs: their details only, read while a panel is open.
  Instantiator {
    model: ScriptModel {
      values: root.detailsWanted && root.readTranscripts
        ? root.detailsFor.filter(function(g) { return g && root.sessionDir(g.cwd, g.sessionId) !== "" }) : []
      objectProp: "sessionId"
    }
    delegate: QtObject {
      id: h
      required property var modelData
      readonly property string dir: root.sessionDir(modelData.cwd, modelData.sessionId)
      property Process files: Process {
        command: root.readCommand(h.dir, true)
        running: true
        stdout: StdioCollector {
          onStreamFinished: {
            var f = root.splitFiles(text)
            if (f.length >= 3 && root.readTranscripts) root.setDetails(h.modelData.sessionId, Model.grokDetails(f[0], f[1], f[2]))
          }
        }
      }
    }
  }
}
