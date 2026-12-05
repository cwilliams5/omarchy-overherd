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

  function sessionDir(cwd, sid) {
    var f = Model.grokFolder(cwd)
    return f !== "" && /^[0-9A-Za-z-]{8,64}$/.test(sid) ? grokDir + "/sessions/" + f + "/" + sid : ""
  }

  property var active: []
  FileView {
    path: root.grokDir !== "" ? root.grokDir + "/active_sessions.json" : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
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
        tail.command = ["timeout", "5", "tail", "-c", String(root.eventsTail), "--", dir + "/events.jsonl"]
        tail.running = true
      }
      property Process tail: Process {
        stdout: StdioCollector { onStreamFinished: { var st = Model.grokState(text); if (st !== "") s.status = st } }
      }
      function readRequest() {
        if (!root.readTranscripts || !root.readRequests || dir === "" || upd.running) return
        upd.command = ["timeout", "5", "tail", "-c", String(root.updatesTail), "--", dir + "/updates.jsonl"]
        upd.running = true
      }
      property Process upd: Process {
        stdout: StdioCollector { onStreamFinished: if (s.status === "blocked" && root.readTranscripts) s.request = Model.grokRequest(text) }
      }
      // Small, rewritten at each turn's end: watched while titles may be read.
      property FileView summary: FileView {
        path: root.readTranscripts && s.dir !== "" ? s.dir + "/summary.json" : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: { s.title = Model.grokTitle(text()); s.loadDetails() }
      }
      property FileView prompt: FileView {
        path: root.detailsWanted && root.readTranscripts && s.dir !== "" ? s.dir + "/prompt_context.json" : ""
        printErrors: false
        onLoaded: s.loadDetails()
      }
      property FileView signals: FileView {
        path: root.detailsWanted && root.readTranscripts && s.dir !== "" ? s.dir + "/signals.json" : ""
        printErrors: false
        onLoaded: s.loadDetails()
      }
      function loadDetails() {
        if (!root.detailsWanted || !root.readTranscripts || !summary.loaded) return
        root.setDetails(sid, Model.grokDetails(summary.text(), prompt.loaded ? prompt.text() : "", signals.loaded ? signals.text() : ""))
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
      property FileView summary: FileView { path: h.dir + "/summary.json"; printErrors: false; onLoaded: h.load() }
      property FileView prompt: FileView { path: h.dir + "/prompt_context.json"; printErrors: false; onLoaded: h.load() }
      property FileView signals: FileView { path: h.dir + "/signals.json"; printErrors: false; onLoaded: h.load() }
      function load() {
        if (!summary.loaded) return
        root.setDetails(modelData.sessionId, Model.grokDetails(summary.text(), prompt.loaded ? prompt.text() : "", signals.loaded ? signals.text() : ""))
      }
    }
  }
}
