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
  property string readHelper: ""            // bin/overherd-read (the service sets it)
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
    requestRead = ({})                        // switched on again, every wait's request is read again
    details = ({})
    titles = ({})
    detailsUpdated()
    sessionsUpdated()
  }
  onReadRequestsChanged: {
    if (readRequests) { recheck(); return }
    requests = ({})                           // switched off: what was read goes too (rows, toasts)
    requestRead = ({})                        // ...and switched on again, it's read again
    sessionsUpdated()
  }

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

  // Qt rebuilds every row of the folder's listing when anything in it
  // changes (another session's file made or removed): a row made again
  // starts from the record its predecessor had, so the session never drops
  // out between the two (it would lose its title, details and marks, and
  // be read and toasted again). Cleared once the rows are collected.
  property var carried: ({})
  function collect() {
    carried = ({})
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
    if (!readTranscripts || !readRequests) return   // a read that finished after a switch went off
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
    if (!detailProc.read(q.path, 131072)) Qt.callLater(root.nextDetail)
  }
  TailRead {
    helper: root.readHelper
    id: detailProc
    property string sid: ""
    onDone: function(text) {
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
    onEnded: Qt.callLater(root.nextDetail)
  }

  // Session files are listed (Qt's folder model, one small fixed folder),
  // watched without being read, and read only through a bounded read: the
  // first 200, at most 64 KB each and 4 MB in all, one run at a time. A
  // failed read keeps the record last read; only "missing" clears it.
  readonly property int maxSessions: 200
  BoundedRead {
    helper: root.readHelper
    id: reader
    cap: root.maxFileBytes
    total: 4194304
    onDone: function(paths, results) {
      var byPath = {}
      for (var i = 0; i < files.count; i++) { var e = files.objectAt(i); if (e) byPath[e.filePath] = e }
      for (var j = 0; j < paths.length; j++) {
        var entry = Model.own(byPath, paths[j])
        if (!entry) continue
        if (results[j].code === 0) entry.took(results[j].text)
        else if (results[j].code === 3) entry.gone()
      }
    }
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
      required property int index
      readonly property int pid: /^[0-9]+\.json$/.test(fileName) ? Number(fileName.slice(0, -5)) : 0
      readonly property bool wanted: Model.isPid(pid) && index < root.maxSessions
      property var record: null
      property string text: ""              // the file as last read (bounded)
      property bool fileReady: false
      property bool statReady: false
      Component.onCompleted: {
        var was = Model.own(root.carried, filePath)
        if (was) record = was
        if (wanted) reader.read([filePath])
      }
      Component.onDestruction: if (record) root.carried[filePath] = record
      // Not a JSON object: caught while Claude rewrites it (it truncates,
      // then writes), or broken. What was known stays (a read is never "no
      // session": the agent would vanish and lose its marks); the write's
      // own change brings the next read.
      function took(t) {
        var d = null
        try { d = JSON.parse(t) } catch (e) { d = null }
        if (!d || typeof d !== "object" || Array.isArray(d)) return
        text = t; fileReady = true; checkProc()
      }
      function gone() { text = ""; fileReady = false; record = null; collectSoon.restart() }

      function checkProc() {
        if (!Model.isPid(pid)) { record = null; return }
        statReady = false
        stat.path = ""
        stat.path = "/proc/" + pid + "/stat"
      }
      function evaluate() {
        var text = fileReady ? entry.text : ""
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
            if (p !== "" && !tail.running) { tail.sid = r.sessionId; tail.read(p, root.tailBytes) }
          }
        } else if (r) {
          delete root.requestRead[r.sessionId]   // not waiting (or reading off): its next wait is read
        }
      }

      property FileView watch: FileView {
        path: entry.wanted ? entry.filePath : ""
        preload: false                      // never read here: through the bounded read
        watchChanges: true
        printErrors: false
        onFileChanged: reader.read([entry.filePath])
      }
      property FileView stat: FileView {
        path: ""                            // only ever /proc/<pid>/stat (checkProc)
        printErrors: false
        onLoaded: { entry.statReady = true; entry.evaluate() }
        onLoadFailed: function(err) { entry.statReady = false; entry.record = null; collectSoon.restart() }   // the process is gone
      }
      property TailRead tail: TailRead {
        helper: root.readHelper
        property string sid: ""
        onDone: function(text) {
          var req = Model.pendingRequest(text)
          if (tail.sid !== "") root.setTitle(tail.sid, Model.transcriptTitle(text))
          if (tail.sid !== "") root.setRequest(tail.sid, req)
        }
      }
    }
    onObjectRemoved: collectSoon.restart()
  }
}
