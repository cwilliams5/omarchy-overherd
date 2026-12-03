import QtQuick
import Quickshell
import Quickshell.Io
import Qt.labs.folderlistmodel
import "Model.js" as Model

// Claude Code's own per-session state files, <claudeDir>/sessions/<pid>.json
// (spike A2): busy / waiting (with a category) / idle, rewritten only when the
// state changes. Watched, never polled: the folder for files coming and
// going, each file for changes. A file counts only while /proc/<pid>/stat
// shows the same process start time it recorded (crashed sessions leave
// stale files). For a waiting session, the request it waits on is read from
// the end of its transcript (bounded, only then).
Item {
  id: root
  visible: false

  required property string claudeDir      // e.g. /home/u/.claude
  property bool readRequests: true         // read the waiting request from transcripts
  property bool detailsWanted: false       // a panel is open: re-read a session's details when its state changes

  property var sessions: []                // Model.claudeSession records
  property var requests: ({})              // session id -> request text
  property var details: ({})               // session id -> { model, effort, tokens }, only when asked
  signal sessionsUpdated()
  signal detailsUpdated()

  readonly property int maxFileBytes: 65536
  readonly property int tailBytes: 262144     // the waiting request: the end of the transcript only

  function recheck() {                     // e.g. when the panel opens: catch crashed sessions
    for (var i = 0; i < files.count; i++) {
      var d = files.objectAt(i)
      if (d) d.checkProc()
    }
  }

  function collect() {
    var list = []
    for (var i = 0; i < files.count; i++) {
      var d = files.objectAt(i)
      if (d && d.record) list.push(d.record)
    }
    list.sort(function(a, b) { return a.pid - b.pid })
    if (JSON.stringify(list) === JSON.stringify(sessions)) return
    sessions = list
    var keep = {}, keepDetails = {}
    list.forEach(function(s) {
      if (s.status === "waiting" && requests[s.sessionId]) keep[s.sessionId] = requests[s.sessionId]
      if (details[s.sessionId]) keepDetails[s.sessionId] = details[s.sessionId]
    })
    requests = keep
    details = keepDetails
    sessionsUpdated()
  }
  Timer { id: collectSoon; interval: 50; onTriggered: root.collect() }

  function setRequest(sid, text) {
    var r = {}
    for (var k in requests) r[k] = requests[k]
    if (text) r[sid] = text
    else delete r[sid]
    requests = r
    sessionsUpdated()
  }

  // Model, effort and tokens in use for every session, from the end of each
  // transcript: only when asked (the panel open, in "transcripts" mode), one
  // bounded read at a time.
  property var detailQueue: []
  function readDetails() {
    if (detailQueue.length || detailProc.running) return
    detailQueue = sessions.map(function(s) { return { sid: s.sessionId, path: Model.transcriptPath(root.claudeDir, s.cwd, s.sessionId) } })
      .filter(function(q) { return q.path !== "" })
    nextDetail()
  }
  function readDetailsFor(s) {               // one session whose state just changed
    if (!detailsWanted || !s) return
    var p = Model.transcriptPath(root.claudeDir, s.cwd, s.sessionId)
    if (p === "" || detailQueue.some(function(q) { return q.sid === s.sessionId })) return
    detailQueue = detailQueue.concat([{ sid: s.sessionId, path: p }])
    nextDetail()
  }
  function nextDetail() {
    if (detailProc.running || detailQueue.length === 0) return
    var q = detailQueue[0]
    detailQueue = detailQueue.slice(1)
    detailProc.sid = q.sid
    detailProc.command = ["tail", "-c", "131072", "--", q.path]
    detailProc.running = true
  }
  Process {
    id: detailProc
    property string sid: ""
    stdout: StdioCollector {
      onStreamFinished: {
        var d = Model.transcriptDetails(text)
        var m = {}
        for (var k in root.details) m[k] = root.details[k]
        if (d) m[detailProc.sid] = d
        else delete m[detailProc.sid]
        root.details = m
        root.detailsUpdated()
      }
    }
    onExited: Qt.callLater(root.nextDetail)
  }

  FolderListModel {
    id: folder
    folder: root.claudeDir !== "" ? "file://" + root.claudeDir + "/sessions" : ""
    nameFilters: ["*.json"]
    showDirs: false
    showHidden: false
    showDotAndDotDot: false
    sortField: FolderListModel.Name
  }

  Instantiator {
    id: files
    model: folder
    delegate: QtObject {
      id: entry
      required property string fileName
      required property string filePath
      readonly property int pid: /^[0-9]+\.json$/.test(fileName) ? Number(fileName.slice(0, -5)) : 0
      property var record: null
      property string lastRequestKey: ""
      property bool fileReady: false        // FileView's text() is current
      property bool statReady: false

      function checkProc() {
        if (!Model.isPid(pid)) { record = null; return }
        statReady = false
        stat.path = ""
        stat.path = "/proc/" + pid + "/stat"
      }
      function evaluate() {
        var text = fileReady ? file.text() : ""
        var r = text !== "" && text.length <= root.maxFileBytes && statReady ? Model.claudeSession(text, stat.text()) : null
        if (r && r.pid !== pid) r = null
        var changed = !record || !r || record.status !== r.status || record.statusUpdatedAt !== r.statusUpdatedAt
        record = r
        if (r && changed) root.readDetailsFor(r)
        collectSoon.restart()
        if (r && r.status === "waiting" && root.readRequests) {
          var key = r.sessionId + "@" + r.statusUpdatedAt
          if (key !== lastRequestKey) {
            lastRequestKey = key
            var p = Model.transcriptPath(root.claudeDir, r.cwd, r.sessionId)
            if (p !== "") { tail.sid = r.sessionId; tail.command = ["tail", "-c", String(root.tailBytes), "--", p]; tail.running = true }
          }
        } else {
          lastRequestKey = ""
        }
      }

      property FileView file: FileView {
        path: Model.isPid(entry.pid) ? entry.filePath : ""
        watchChanges: true
        onFileChanged: { entry.fileReady = false; reload() }
        onLoaded: { entry.fileReady = true; entry.checkProc() }
        onLoadFailed: function(err) { entry.fileReady = false; entry.record = null; collectSoon.restart() }
      }
      property FileView stat: FileView {
        path: ""
        onLoaded: { entry.statReady = true; entry.evaluate() }
        onLoadFailed: function(err) { entry.statReady = false; entry.record = null; collectSoon.restart() }   // the process is gone
      }
      property Process tail: Process {
        property string sid: ""
        stdout: StdioCollector {
          onStreamFinished: {
            var req = Model.pendingRequest(text)
            if (tail.sid !== "") root.setRequest(tail.sid, req)
          }
        }
      }
    }
    onObjectRemoved: collectSoon.restart()
  }
}
