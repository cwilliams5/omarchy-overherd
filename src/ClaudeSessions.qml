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
// the end of its transcript (bounded, only then). Every transcript tail read
// also gives the session's own title (Claude's "ai-title" record).
Item {
  id: root
  visible: false

  required property string claudeDir      // e.g. /home/u/.claude
  // Every transcript read passes this gate (the readTranscripts setting);
  // switched off, what was read is dropped too.
  property bool readTranscripts: true
  property bool readRequests: true         // read the waiting request from transcripts
  property bool detailsWanted: false       // a panel is open: re-read a session's details when its state changes
  property var detailsSkip: ({})            // session id -> true: its Herdr row shows Earmark's numbers (they win)

  property var sessions: []                // Model.claudeSession records
  property var requests: ({})              // session id -> request text
  property var details: ({})               // session id -> { model, effort, tokens }, only when asked
  property var titles: ({})                // session id -> Claude's own title, from any tail read
  signal sessionsUpdated()
  signal detailsUpdated()

  onReadTranscriptsChanged: {
    if (readTranscripts) { recheck(); return }   // a session already waiting gets its request read now
    detailQueue = []
    requests = ({})
    details = ({})
    titles = ({})
    detailsUpdated()
    sessionsUpdated()
  }
  onReadRequestsChanged: if (readRequests) recheck()

  // Session id -> the wait whose request was read ("<id>@<statusUpdatedAt>"),
  // kept here rather than per file so a rebuilt delegate doesn't read again.
  property var requestRead: ({})
  // Session id -> the state its details were last asked for: a session
  // starting or ending rebuilds every file's delegate (FolderListModel), and
  // that alone mustn't read every transcript again.
  property var stateSeen: ({})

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
    var keep = {}, keepDetails = {}, keepTitles = {}, keepSeen = {}
    list.forEach(function(s) {
      if (stateSeen[s.sessionId]) keepSeen[s.sessionId] = stateSeen[s.sessionId]
      if (s.status === "waiting" && requests[s.sessionId]) keep[s.sessionId] = requests[s.sessionId]
      if (details[s.sessionId]) keepDetails[s.sessionId] = details[s.sessionId]
      if (titles[s.sessionId]) keepTitles[s.sessionId] = titles[s.sessionId]
    })
    requests = keep
    details = keepDetails
    titles = keepTitles
    stateSeen = keepSeen
    sessionsUpdated()
  }
  Timer { id: collectSoon; interval: 50; onTriggered: root.collect() }

  function setRequest(sid, text) {
    if (!readTranscripts) return            // a read that finished after the switch went off
    var r = {}
    for (var k in requests) r[k] = requests[k]
    if (text) r[sid] = text
    else delete r[sid]
    requests = r
    sessionsUpdated()
  }

  // A title kept only while it says something; a tail without one keeps
  // the last (the record is written again each turn, so it's usually there).
  function setTitle(sid, title) {
    if (!readTranscripts || !sid || !title || titles[sid] === title) return
    var t = {}
    for (var k in titles) t[k] = titles[k]
    t[sid] = title
    titles = t
    sessionsUpdated()
  }

  // Model, effort and tokens in use (and the title), from the end of each
  // transcript: only when asked (the panel open: every session in
  // "transcripts" mode, else only the titles of sessions outside Herdr),
  // one bounded read at a time.
  property var detailQueue: []
  function readDetails() { readTails(sessions.filter(function(s) { return !root.detailsSkip[s.sessionId] })) }
  function readTitlesFor(sids) {
    readTails(sessions.filter(function(s) { return (sids || []).indexOf(s.sessionId) >= 0 }))
  }
  function readTails(list) {
    if (!readTranscripts) return
    var add = (list || []).map(function(s) { return { sid: s.sessionId, path: Model.transcriptPath(root.claudeDir, s.cwd, s.sessionId) } })
      .filter(function(q) {
        return q.path !== "" && !detailQueue.some(function(o) { return o.sid === q.sid })
          && !(detailProc.running && detailProc.sid === q.sid)
      })
    if (add.length === 0) return
    detailQueue = detailQueue.concat(add)
    nextDetail()
  }
  function readDetailsFor(s) {               // one session whose state just changed
    if (detailsWanted && s && !detailsSkip[s.sessionId]) readTails([s])
  }
  function nextDetail() {
    if (detailProc.running || detailQueue.length === 0) return
    var q = detailQueue[0]
    detailQueue = detailQueue.slice(1)
    detailProc.sid = q.sid
    detailProc.command = ["timeout", "-k", "2", "5", "tail", "-c", "131072", "--", q.path]
    detailProc.running = true
  }
  Process {
    id: detailProc
    property string sid: ""
    stdout: StdioCollector {
      onStreamFinished: {
        if (!root.readTranscripts) return
        root.setTitle(detailProc.sid, Model.transcriptTitle(text))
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

  // Session files are read only once this says so (a regular file, 1 byte to
  // the cap), and again on its settledFiles: it watches them and knows each
  // one's size first (FileGate).
  FileGate { id: gate; dir: root.claudeDir !== "" ? root.claudeDir + "/sessions" : ""; names: ["*.json"]; cap: root.maxFileBytes }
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
      readonly property bool readable: gate.ok(fileName)
      readonly property int pid: /^[0-9]+\.json$/.test(fileName) ? Number(fileName.slice(0, -5)) : 0
      property var record: null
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
        record = r
        if (r) {
          var state = r.status + "@" + r.statusUpdatedAt
          if (root.stateSeen[r.sessionId] !== state) { root.stateSeen[r.sessionId] = state; root.readDetailsFor(r) }
        }
        collectSoon.restart()
        if (r && r.status === "waiting" && root.readRequests && root.readTranscripts) {
          var key = r.sessionId + "@" + r.statusUpdatedAt
          if (root.requestRead[r.sessionId] !== key) {
            root.requestRead[r.sessionId] = key
            var p = Model.transcriptPath(root.claudeDir, r.cwd, r.sessionId)
            if (p !== "") { tail.sid = r.sessionId; tail.command = ["timeout", "-k", "2", "5", "tail", "-c", String(root.tailBytes), "--", p]; tail.running = true }
          }
        } else if (r) {
          delete root.requestRead[r.sessionId]   // not waiting (or reading off): its next wait is read
        }
      }

      property FileView file: FileView {
        path: Model.isPid(entry.pid) && entry.readable ? entry.filePath : ""    // read again on the gate's settledFiles
        printErrors: false
        onPathChanged: if (path === "") { entry.fileReady = false; entry.record = null; collectSoon.restart() }
        onLoaded: { entry.fileReady = true; entry.checkProc() }
        onLoadFailed: function(err) { entry.fileReady = false; entry.record = null; collectSoon.restart() }
      }
      property Connections reread: Connections {
        target: gate
        function onSettledFiles(changed) { if (changed.indexOf(entry.fileName) >= 0 && entry.file.path !== "") { entry.fileReady = false; entry.file.reload() } }
      }
      property FileView stat: FileView {
        path: ""
        printErrors: false
        onLoaded: { entry.statReady = true; entry.evaluate() }
        onLoadFailed: function(err) { entry.statReady = false; entry.record = null; collectSoon.restart() }   // the process is gone
      }
      property Process tail: Process {
        property string sid: ""
        stdout: StdioCollector {
          onStreamFinished: {
            var req = Model.pendingRequest(text)
            if (tail.sid !== "") root.setTitle(tail.sid, Model.transcriptTitle(text))
            if (tail.sid !== "") root.setRequest(tail.sid, req)
          }
        }
      }
    }
    onObjectRemoved: collectSoon.restart()
  }
}
