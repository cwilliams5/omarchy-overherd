import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Qt.labs.folderlistmodel
import qs.Commons
import "Model.js" as Model
import "Settings.js" as Settings
import "Registry.js" as Registry

// Overherd's one working copy per shell: Herdr's sessions and Claude's own
// session files, merged into one list; notifications; usage bars; the jump;
// IPC. Everything here is event-driven: sockets push, files are watched.
// The only timer that runs on its own is Omarchy's usage updater, and only
// when Omarchy's own Agents widget isn't on the bar to run it.
Item {
  id: root
  visible: false

  readonly property int apiVersion: 1
  readonly property string pluginId: "io.github.cwilliams5.overherd"
  readonly property bool owner: Registry.claim(root)
  Component.onDestruction: Registry.release(root)

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config")
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state")
  readonly property string claudeDir: Quickshell.env("CLAUDE_CONFIG_DIR") || (home + "/.claude")
  readonly property string grokDir: Quickshell.env("GROK_HOME") || (home + "/.grok")
  readonly property string codexDir: Quickshell.env("CODEX_HOME") || (home + "/.codex")
  readonly property string settingsPath: configHome + "/omarchy/overherd.json"
  readonly property string usageDir: stateHome + "/omarchy/agents/usage"
  readonly property string jumpPath: decodeURIComponent(Qt.resolvedUrl("../bin/overherd-jump").toString().replace(/^file:\/\//, ""))
  readonly property string readPath: decodeURIComponent(Qt.resolvedUrl("../bin/overherd-read").toString().replace(/^file:\/\//, ""))
  readonly property string writePath: decodeURIComponent(Qt.resolvedUrl("../bin/overherd-write").toString().replace(/^file:\/\//, ""))
  // Overherd's tile (the repo icon): the picture on its notifications.
  readonly property string imagePath: decodeURIComponent(Qt.resolvedUrl("../icon.svg").toString().replace(/^file:\/\//, ""))

  // What the widget and panel show.
  property var agents: []                   // merged, sorted (Model records)
  property var counts: Model.counts([])
  property var usage: []                    // [{ agent, name, bars }]
  property var details: ({})                // session id -> model / effort / context (when asked), every agent
  function mergeDetails() {
    var m = {}
    ;[claude.details, grok.details, codex.details].forEach(function(src) { for (var k in src) m[k] = src[k] })
    details = m
  }
  property bool herdrLive: false            // at least one Herdr session connected

  // ============================================================ settings
  // Until the file has been read, the safe defaults (no notifications, no
  // transcript reads): a file that says `readTranscripts: false` is never
  // overruled by a read that hasn't landed, or failed.
  property var settings: Settings.safe()
  property var settingsExtra: ({})
  property string settingsError: ""         // non-empty: saving paused, menus say why
  property string diskText: ""              // what was last read or saved
  // The file the settings shown came from ("<device>:<inode>"; no file:
  // "-@<device>:<inode>" of the folder it was missing from, or "-"; "" not
  // known): a click is saved only into that file (#18670).
  property string diskFile: ""
  property bool settingsRead: false

  function setting(key) { return settings[key] }

  function applySettingsText(text, fromStartup) {
    var r = Settings.apply(text, settings, settingsExtra, settingsRead)
    settings = r.settings
    settingsExtra = r.extra
    settingsError = r.error
    if (r.error !== "") settingsProblem.restart()
    else settingsProblem.stop()
    diskText = text === null ? "" : text
    settingsRead = r.read
  }

  // The settings file reaches the shell only through a bounded read
  // (BoundedRead: a regular file of at most 64 KB, under a deadline): on
  // start, whenever it changes (a FileView that only watches) and before a
  // save. A failed read changes nothing; one that finds it too big, or not a
  // regular file, is a problem like a broken file (saving paused, said why).
  readonly property int settingsCap: 65536
  property bool watchSettings: true         // (tests: a save confirmed by its own read-back alone)
  FileView {
    path: root.owner && root.watchSettings ? root.settingsPath : ""
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: root.readSettings()
  }
  BoundedRead {
    helper: root.readPath
    id: settingsReader
    digests: true                           // the save swaps a file in only if it still holds this
    cap: root.settingsCap
    total: root.settingsCap
    onDone: function(paths, results) { root.settingsReadDone(results[0]) }
    onFailed: function(paths) { root.settingsReadFailed() }
  }
  function readSettings() { settingsReader.read([settingsPath]) }
  function applySettingsProblem(msg) {
    var r = Settings.problem(msg, settings, settingsExtra, settingsRead)
    settings = r.settings
    settingsExtra = r.extra
    settingsError = r.error
    settingsRead = r.read
    settingsProblem.restart()
  }
  function settingsReadDone(r) {
    if (saveStage === "write") return               // the writer's answer decides, then a read back
    // A read that was out while the writer ran may have caught the moment
    // the exchange had this save's own text in place: not used; the read
    // asked for after the writer's answer comes next (queued behind it).
    if (staleRead) { staleRead = false; return }
    var text = r.code === 0 ? r.text : (r.code === 3 ? null : undefined)
    if (text === undefined) {
      applySettingsProblem(r.code === 5 ? "the file is over " + (settingsCap / 1024) + " KB"
                         : r.code === 4 ? "it isn't a regular file" : "it can't be read")
      diskFile = ""
      dropSave("")
      return
    }
    var file = Settings.fileOf(r.code, r.digest)
    if (saveStage === "read") {
      // The clicks were made on the settings shown: they're saved only into
      // the file those came from (shown none: only while there's still
      // none). Another file now (a link re-pointed, the file replaced, made
      // or removed): it's shown as it is, and the clicks go (#18670).
      if (file === "" || file !== diskFile) {
        showRead(text, file)
        return dropSave(movedError)
      }
      return writeQueued(text, r.code === 0 ? r.digest : file)
    }
    if (saveStage === "verify") {
      if (text === writing && file === writtenFile) {   // on disk as written, in the file it made: saved
        diskText = writing
        diskFile = file                             // the swap put a new file there: this save's
        saveStage = ""
        if (saveQueue.length) { saveStage = "read"; readSettings() }
        return
      }
      if (text === writing) {
        // The same bytes, but not the file the save made (a link re-pointed,
        // or the file replaced, by a copy since): saved, but the clicks
        // queued meanwhile were made on the file it no longer leads to.
        saveStage = ""
        saveQueue = []
        showRead(text, file)
        saveError = movedError
        return
      }
      // What's on disk wins, and clicks made meanwhile go with it (written
      // later, they'd change a file the panel no longer shows them on).
      saveStage = ""
      saveQueue = []
      saveError = "the save couldn't be confirmed"
    }
    showRead(text, file)
  }
  function showRead(text, file) {
    applySettingsText(text, false)
    diskFile = file
    if (text === null) settingsRead = true
  }
  readonly property string movedError: "the settings file isn't the one shown any more: re-pointed, replaced, made or removed; what's there now is shown"

  function settingsReadFailed() {                   // too slow or broken: keep what was read
    if (staleRead) { staleRead = false; return }    // not the read the save waits for
    // Never read yet: a problem, like a broken file (the safe defaults,
    // saving paused, said once); the next change to the file reads it again.
    if (!settingsRead) {
      diskFile = ""
      applySettingsProblem("it couldn't be read")
      dropSave("")
      // Said only once the retries are used up (a slow first read is no problem of the file's).
      if (startupRetries < 3) { startupRetries++; settingsProblem.stop(); settingsRetry.restart() }
      return
    }
    if (saveStage !== "") dropSave("the settings file couldn't be read")
  }
  // A read that failed before any good one (a loaded machine at login) is
  // tried again, 5 s apart, at most three times; after that only a change
  // to the file reads it. Never a timer otherwise.
  property int startupRetries: 0
  Timer { id: settingsRetry; interval: 5000; onTriggered: root.readSettings() }

  // A problem that lasts half a second gets one notification (an editor
  // saving in place empties the file for a moment).
  Timer {
    id: settingsProblem
    interval: 500
    onTriggered: if (root.settingsError !== "" && root.owner)
      root.toast("Overherd: settings not saved", "Fix " + root.settingsPath + ": " + root.settingsError
                 + (root.settingsRead ? "" : ". Until then notifications are off and no transcripts are read."), "", "")
  }

  // Save one setting (a user's click only): shown at once, then the file is
  // read fresh, every change clicked meanwhile is applied to what was read
  // (so an outside edit isn't lost), it's swapped in only if the file still
  // holds what was read (bin/overherd-write; edited in place meanwhile: read
  // again and applied on top, once), and read back. Only ever into the file
  // the settings shown came from (`diskFile`): a fresh read of another file,
  // or the writer finding the name leads elsewhere ("moved"), drops every
  // click and shows that file; the next click is the user's choice (#18670).
  // A click while that's under way waits for the next round. Returns false
  // when refused (a broken file, a value Overherd doesn't take).
  property var saveQueue: []                // [key, value] clicked, not yet written
  property var saveTaking: []               // the clicks the write out now carries
  property bool changeRetried: false        // the file changed under one save: tried once more
  property bool staleRead: false            // the settings read out when the writer answered (not used)
  property string saveStage: ""             // "" | "read" | "write" | "verify"
  property string writing: ""               // the text last written, to compare with the read-back
  property string writtenFile: ""           // the file the writer made with it ("<device>:<inode>")
  property string saveError: ""             // the last save failed; the next click tries again
  readonly property bool savePending: saveStage !== "" || saveQueue.length > 0
  function saveSetting(key, value) {
    if (settingsError !== "" || !settingsRead) return false   // (not read yet: nothing shown to change)
    var next = Settings.withChange(settings, key, value)
    if (!next) return false
    settings = next
    saveQueue = saveQueue.concat([[key, value]])
    saveError = ""
    if (saveStage === "") { saveStage = "read"; readSettings() }
    return true
  }
  function writeQueued(text, digest) {
    var r = Settings.apply(text, settings, settingsExtra, settingsRead)
    // Broken, or read empty while it had text (an editor saving in place, or
    // the file just removed): write nothing; the watcher reads it again.
    if (r.error !== "" || (text === "" && diskText !== "")) {
      applySettingsText(text, false)
      return dropSave(r.error !== "" ? "" : "the file changed while saving: not saved")
    }
    var next = r.settings
    saveQueue.forEach(function(c) { var n = Settings.withChange(next, c[0], c[1]); if (n) next = n })
    // Written pretty, a compact file can grow past the read cap: then it
    // couldn't be read back, and the file that worked would be gone. Keep it
    // (#17761).
    var text2 = Settings.serialize(next, r.extra, r.present)
    if (Settings.byteLength(text2) > settingsCap) {
      applySettingsText(text, false)
      return dropSave("it would be over " + (settingsCap / 1024) + " KB written out: not saved")
    }
    saveTaking = saveQueue
    saveQueue = []
    settings = next
    settingsExtra = r.extra
    settingsError = ""
    settingsRead = true
    writing = text2
    // Swapped in for the file only if it still holds what was just read
    // (bin/overherd-write): another program's save in between is never
    // written over (#18192, #18251).
    saveStage = "write"
    if (!writer.write(digest, writing)) dropSave("could not write " + settingsPath)
  }
  CappedWrite {
    id: writer
    path: root.settingsPath
    cap: root.settingsCap
    script: root.writePath
    onDone: function(state, made) { if (root.saveStage === "write") root.afterWrite(state, made) }
  }
  function afterWrite(state, made) {
    staleRead = settingsReader.busy
    if (state === "late")
      toast("Overherd kept a late save to its settings file", "A program saved " + settingsPath + " after Overherd had replaced that version. What it saved is kept as a .late- file beside the settings file (beside its link's target, for a link).", "", "")
    if (state === "saved" || state === "late") {
      changeRetried = false
      saveTaking = []
      writtenFile = made || ""
      saveStage = "verify"
      readSettings()                                // read it back
      return
    }
    if (state === "changed" && !changeRetried) {
      // Another program saved the same file in place since the read: its
      // version stays, and these clicks go on top of it, once, if the read
      // again finds that same file. The only retry: "moved" (another file)
      // and "kept" never are.
      changeRetried = true
      saveQueue = saveTaking.concat(saveQueue)
      saveTaking = []
      saveStage = "read"
      readSettings()
      return
    }
    changeRetried = false
    saveTaking = []
    // Two other saves met this one: the version that would have been lost
    // is kept beside the file. Said once; nothing saved.
    if (state === "kept")
      toast("Overherd kept a copy of its settings file", "Other programs saved " + settingsPath + " at the same moment. A version that would have been lost is kept as a .conflict- file beside the settings file (beside its link's target, for a link).", "", "")
    dropSave(state === "moved" ? movedError
           : state === "kept" ? "other programs saved it at the same moment: not saved"
           : state === "changed" ? "the file kept changing while it was being saved: not saved"
           : state === "noswap" ? "this disk can't swap files safely: not saved"
           : state === "slow" ? "the save didn't finish in time"
           : "could not write " + settingsPath)
  }
  function dropSave(msg) {
    var had = saveStage !== "" || saveQueue.length > 0
    saveQueue = []
    saveTaking = []
    changeRetried = false                          // the next save gets its own one retry
    saveStage = ""
    if (had && msg !== "") saveError = msg
    if (had) readSettings()                        // show what's on disk
  }


  // ======================================================= Herdr sessions
  property var herdrSessions: []            // [{ name, socket }], running sessions only
  property var herdrSockets: []             // [{ name, socket }], every listed session, running or not
  property string herdrSessionsDir: ""

  Process {
    id: listSessions
    // Capped (a list of sessions is a few hundred bytes a session): past it
    // the run fails rather than half a list being read.
    // The deadline covers the whole pipeline, its reader too (#16241); the
    // list counts only when the run finished.
    command: ["timeout", "-k", "2", "5", "bash", "-c", "set -o pipefail; herdr session list --json | head -c 4194305"]
    property string text: ""
    stdout: StdioCollector { onStreamFinished: listSessions.text = text }
    onRunningChanged: if (running) text = ""
    onExited: function(code, status) { Qt.callLater(function() { if (code === 0) root.readSessions(listSessions.text) }) }
  }
  Component.onCompleted: { listSessions.running = true; if (owner) { readSettings(); saltProc.running = true } }

  function readSessions(text) {
    if (text.length > 4194304) return               // over the cap: not a list to trust
    var sessions = Model.herdrSessionList(text)
    if (!sessions) return                            // not a list: what's known stays
    var list = [], all = []
    sessions.forEach(function(s) {
      if (!s || typeof s.socket_path !== "string" || s.socket_path.charAt(0) !== "/") return
      var name = s.default === true ? "" : String(s.name || "")
      if (name !== "" && !Model.isSessionName(name)) return
      all.push({ name: name, socket: s.socket_path })
      if (s.running === true) list.push({ name: name, socket: s.socket_path })
      if (s.default === true && typeof s.session_dir === "string") herdrSessionsDir = s.session_dir + "/sessions"
    })
    function byName(a, b) { return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0) }
    list.sort(byName)
    all.sort(byName)
    if (JSON.stringify(list) !== JSON.stringify(herdrSessions)) herdrSessions = list
    if (JSON.stringify(all) !== JSON.stringify(herdrSockets)) herdrSockets = all
  }
  function relistSessions() { if (!listSessions.running) listSessions.running = true }

  // Named sessions come and go as folders: list again when that folder changes.
  FolderListModel {
    id: namedSessions
    folder: root.herdrSessionsDir !== "" ? "file://" + root.herdrSessionsDir : ""
    showFiles: false
    showDirs: true
    showDotAndDotDot: false
    onCountChanged: relistSoon.restart()
  }
  Timer { id: relistSoon; interval: 300; onTriggered: root.relistSessions() }
  // A session's server starting (its socket appearing) or stopping (going)
  // lists again: the shell often starts before `herdr server` at login.
  Instantiator {
    model: ScriptModel { values: root.owner ? root.herdrSockets : []; objectProp: "socket" }
    delegate: FileView {
      required property var modelData
      path: modelData.socket
      preload: false
      watchChanges: true
      printErrors: false
      onFileChanged: { relistSoon.restart(); root.reconnect(modelData.socket) }
    }
  }
  // Its socket is back: connect now, not at the end of a long backoff.
  function reconnect(socket) {
    for (var i = 0; i < herdr.count; i++) { var h = herdr.objectAt(i); if (h && h.socketPath === socket) h.retryNow() }
  }

  function socketOf(session) {
    for (var i = 0; i < herdrSessions.length; i++) if (herdrSessions[i].name === session) return herdrSessions[i].socket
    return ""
  }

  Instantiator {
    id: herdr
    model: ScriptModel { values: root.owner ? root.herdrSessions : []; objectProp: "socket" }
    delegate: HerdrSession {
      required property var modelData
      socketPath: modelData.socket
      sessionName: modelData.name
      onAgentsUpdated: mergeSoon.restart()
      onLiveChanged: mergeSoon.restart()
    }
    onObjectRemoved: mergeSoon.restart()
  }

  // ======================================================= Claude sessions
  ClaudeSessions {
    id: claude
    readHelper: root.readPath
    claudeDir: root.owner ? root.claudeDir : ""
    readTranscripts: root.settings.readTranscripts === true
    readRequests: root.settings.showRequests === true
    detailsWanted: root.detailsWanted
    onSessionsUpdated: mergeSoon.restart()
    onDetailsUpdated: root.mergeDetails()
  }

  // Model / effort / context read from agents' files: only while a panel is
  // open in "transcripts" mode. (Each source gates every transcript read on
  // its own readTranscripts: the one place that decides.)
  readonly property bool detailsWanted: owner && panelsOpen > 0 && settings.details === "transcripts"

  // ========================================== Grok and Codex outside Herdr
  GrokSessions {
    id: grok
    readHelper: root.readPath
    grokDir: root.owner ? root.grokDir : ""
    readTranscripts: root.settings.readTranscripts === true
    readRequests: root.settings.showRequests === true
    detailsWanted: root.detailsWanted
    skipSids: root.herdrSids
    onSessionsUpdated: mergeSoon.restart()
    onDetailsUpdated: root.mergeDetails()
  }
  CodexWindows {
    id: codex
    readHelper: root.readPath
    codexDir: root.owner ? root.codexDir : ""
    readTranscripts: root.settings.readTranscripts === true
    detailsWanted: root.detailsWanted
    onWindowsUpdated: mergeSoon.restart()
    onDetailsUpdated: root.mergeDetails()
  }
  property var herdrSids: ({})              // session ids Herdr reports: those Groks are Herdr's rows

  // ============================================================ in view
  // One rule (Model.onScreenOf): an agent is in view when a window the jump
  // would focus is (the seenWhen setting) and, in Herdr, it's in the tab
  // Herdr shows (HerdrSession keeps that from Herdr's events). What's in view
  // and which windows are each agent's: Windows.qml.
  Windows {
    id: win
    active: root.owner
    jumpPath: root.jumpPath
    seenWhen: root.settings.seenWhen
    pids: claude.sessions.concat(grok.sessions).map(function(s) { return s.pid })
    onLookupEnded: mergeSoon.restart()
    onViewChanged: root.viewChanged()
    onOpened: root.windowOpened()
  }
  property alias screenOverride: win.override                   // (tests)
  function windowEvent(name, data) { win.event(name, data) }    // (tests: offscreen there are no Hyprland events)
  // What's in view changed: a marked agent may now be seen. Decided in
  // memory (no process), and only while something is marked.
  function viewChanged() { if (owner && (Object.keys(unseen).length || Object.keys(told).length)) mergeSoon.restart() }
  // A window opening while a Herdr agent is marked finished and its session
  // had no Herdr window at the last lookup: Herdr may have just been opened
  // (by its own key), so look again once its client has attached (Cody,
  // 2026-12-04). Nothing else looks up on a window event.
  function windowOpened() {
    if (!owner) return
    for (var i = 0; i < agents.length; i++) {
      var a = agents[i]
      var wins = Model.own(win.info.clients, a.session || "")
      if (a.source === "herdr" && unseen[a.key] && !(Array.isArray(wins) && wins.length)) { win.askLater(); return }
    }
  }

  // ================================================================ merge
  property var since: ({})                  // key -> when it entered its status (ms)
  property var rawStatus: ({})              // key -> the agent's own status at the last merge
  property var unseen: ({})                 // key -> true: finished while not in view
  property var told: ({})                   // key -> true: a toast went out, not seen since (Model.toastDecision)
  property var pending: ({})                // key -> a decision waiting for the windows (Model.step)
  readonly property int waitMs: 10000       // the longest a decision waits for a fresh lookup
  Timer { id: pendingCheck; interval: root.waitMs + 100; onTriggered: mergeSoon.restart() }
  property var lastStatus: ({})             // key -> status as shown, for `since`
  property string lastAgentsText: ""

  Timer { id: mergeSoon; interval: 60; onTriggered: root.merge() }

  function merge() {
    var herdrAgents = [], live = false
    for (var i = 0; i < herdr.count; i++) {
      var s = herdr.objectAt(i)
      if (!s) continue
      herdrAgents = herdrAgents.concat(s.agents)
      live = live || s.live
    }
    var sids = {}, earmarked = {}
    herdrAgents.forEach(function(a) {
      if (!a.sessionId) return
      sids[a.sessionId] = true
      if (Model.earmarkDetails(a.tokens)) earmarked[a.sessionId] = true    // its row shows Earmark's numbers
    })
    if (JSON.stringify(sids) !== JSON.stringify(herdrSids)) herdrSids = sids
    if (JSON.stringify(earmarked) !== JSON.stringify(claude.detailsSkip)) claude.detailsSkip = earmarked
    if (live) askAboutSessions(sids)
    var merged = Model.mergeAgents(herdrAgents, claude.sessions, claude.requests, claude.titles, grok.sessions, codex.windows)
    // Details of Grok and Codex agents Herdr runs come from their own files.
    var gFor = herdrAgents.filter(function(a) { return a.agent === "grok" && a.sessionId }).map(function(a) { return { sessionId: a.sessionId, cwd: a.cwd } })
    var cFor = herdrAgents.filter(function(a) { return a.agent === "codex" && a.sessionId }).map(function(a) { return a.sessionId })
    if (JSON.stringify(gFor) !== JSON.stringify(grok.detailsFor)) grok.detailsFor = gFor
    if (JSON.stringify(cFor) !== JSON.stringify(codex.detailsFor)) codex.detailsFor = cFor
    // Finished and not seen, toasts, seen (Model.step). A decision that needs
    // the windows asks for a lookup once and waits for it.
    var now = Date.now()
    var r = Model.step({ raw: rawStatus, unseen: unseen, told: told, pending: pending }, merged, win.facts(), win.looked, now, settings, waitMs)
    rawStatus = r.raw
    unseen = r.unseen
    told = r.told
    pending = r.pending
    if (r.ask.length) {
      win.ask()
      // A Claude outside Herdr whose title isn't known yet: read it (its
      // window is the one showing it, in a terminal with several windows).
      var untitled = merged.filter(function(a) { return a.source === "claude" && !a.title && r.ask.indexOf(a.key) >= 0 })
      if (untitled.length) claude.readTitlesFor(untitled.map(function(a) { return a.sessionId }))
    }
    if (Object.keys(pending).length) pendingCheck.restart()
    merged.forEach(function(a) { if (unseen[a.key]) a.status = "done" })
    var status = {}, nextSince = {}
    merged.forEach(function(a) {
      status[a.key] = a.status
      nextSince[a.key] = lastStatus[a.key] === a.status && since[a.key] ? since[a.key] : now
    })
    since = nextSince
    lastStatus = status
    var sorted = Model.sortAgents(merged, nextSince)
    var text = JSON.stringify(sorted)
    if (text !== lastAgentsText) {             // a view change that changed nothing republishes nothing
      lastAgentsText = text
      agents = sorted
      counts = Model.counts(merged)
    }
    herdrLive = live
    r.toasts.forEach(function(t) { root.notify(root.find(t.key), t.status) })
  }

  function find(key) {
    for (var i = 0; i < agents.length; i++) if (agents[i].key === key) return agents[i]
    return null
  }

  // A Claude or Grok session id no Herdr row has. A Claude in Herdr that ran
  // /clear or /resume rewrites its file with the new id at once, while
  // Herdr's report of that id sends no event: ask the live Herdr sessions for
  // a snapshot, and once more a moment later (the report can land after the
  // file). Once per id; a session really outside Herdr costs those two.
  property var sidAsked: ({})
  Timer { id: sidAgain; interval: 2000; onTriggered: root.snapshotLive() }
  function askAboutSessions(herdrIds) {
    var now = {}, fresh = false
    claude.sessions.concat(grok.sessions).forEach(function(c) {
      var id = String(c && c.sessionId || "").toLowerCase()
      if (id === "" || herdrIds[id]) return
      now[id] = true
      if (!sidAsked[id]) fresh = true
    })
    sidAsked = now
    if (fresh) { snapshotLive(); sidAgain.restart() }
  }
  function snapshotLive() {
    for (var i = 0; i < herdr.count; i++) { var h = herdr.objectAt(i); if (h && h.live) h.requestSnapshot() }
  }

  // ========================================================= notifications
  // How rows and notifications name an agent (the herdrNames and details
  // settings; the details every source's readers found).
  function nameOptions(a) {
    return { herdrNames: settings.herdrNames === true, home: home, notifyRequests: settings.notifyRequests === true,
             details: Model.detailsLine(a, settings.details, a && a.sessionId ? details[a.sessionId] : null) }
  }

  // Overherd's helper, detached, through a login shell (Omarchy's
  // Util.execArgv pattern). Agent text (titles, requests, workspace names)
  // goes in its environment, never its arguments: arguments are readable by
  // every account on the machine, the environment only by the user's own.
  // Each run is a Process under `timeout -k` (never detached): one toast at
  // a time from a queue of at most 20, one jump at a time where the latest
  // asked for wins (#17219: stalled helpers must not pile up).
  function helperCommand(args, seconds) {
    return ["timeout", "-k", "2", String(seconds), "bash", "-lc", 'exec "$@"', "bash", jumpPath].concat(args)
  }
  // A notification: the helper sends it over D-Bus as omarchy-notification-send
  // would (Overherd's picture; a click asks this service to jump to `click`).
  // The click carries an opaque handle, a salted hash of the agent's key, not
  // the key (#17591: a click's arguments are visible to every account, and a
  // key holds a Herdr session's name or a Claude session's id). The salt (the
  // helper's, private, cleared at reboot) outlives reloads and shell
  // restarts, so a toast in Omarchy's history still jumps (Cody, 2026-12-08
  // and 12-10). No salt yet: the toast goes without a click.
  property string clickSalt: ""
  Process {
    id: saltProc
    command: root.helperCommand(["salt"], 3)
    property string text: ""
    stdout: StdioCollector { onStreamFinished: saltProc.text = text }
    onRunningChanged: if (running) text = ""
    onExited: function(code, status) {
      var t = text
      Qt.callLater(function() {
        var r = code === 0 ? Model.readJson(t) : null
        if (r && r.ok === true && /^[0-9a-f]{32}$/.test(String(r.salt))) root.clickSalt = r.salt
      })
    }
  }
  function clickHandle(key) {
    if (clickSalt === "") { if (!saltProc.running) saltProc.running = true; return "" }
    return Qt.md5(clickSalt + "\n" + key).slice(0, 24)
  }
  // A click's handle back to the agent's key; anything else is a key as an
  // older notification carried it (its agent may still be there).
  function keyOfClick(id) {
    if (!/^[0-9a-f]{24}$/.test(id)) return id
    if (clickSalt === "") return ""
    for (var i = 0; i < agents.length; i++) if (clickHandle(agents[i].key) === id) return agents[i].key
    return ""
  }
  // `codexWindow`: a Codex row's window, sent only if a codex runs in it.
  property var toastQueue: []
  function toast(head, body, click, codexWindow) {
    if (toastQueue.length >= 20) return
    toastQueue = toastQueue.concat([{ OVERHERD_HEAD: head, OVERHERD_BODY: body, OVERHERD_IMAGE: imagePath,
                                      OVERHERD_CLICK: click || "", OVERHERD_CODEX_WINDOW: codexWindow || "" }])
    nextToast()
  }
  function nextToast() {
    if (toastProc.running || !toastQueue.length) return
    toastProc.environment = toastQueue[0]
    toastQueue = toastQueue.slice(1)
    toastProc.command = helperCommand(["notify"], 8)
    toastProc.running = true
  }
  Run { id: toastProc; onExited: Qt.callLater(root.nextToast); onNeverStarted: Qt.callLater(root.nextToast) }

  // Send one (Model.step said so). Its click asks this service to jump, so
  // a click counts as seeing the agent, like a click in the panel.
  function notify(a, status) {
    if (!owner || !a || !jumpArgs(a)) return
    var n = Model.toastText(Model.notifyText(a, status, nameOptions(a)))
    toast(n.head, n.body, clickHandle(a.key), a.source === "codex" ? a.address : "")
  }

  // ================================================================= jump
  // { args, env } for the helper, or null.
  function jumpArgs(a) {
    if (a.source === "herdr") {
      var sock = socketOf(a.session)
      if (sock === "" || !Model.isPaneId(a.paneId)) return null
      return { args: ["herdr", a.paneId], env: { OVERHERD_SOCKET: sock, OVERHERD_LABEL: a.workspace || "" } }
    }
    if ((a.source === "claude" || a.source === "grok") && Model.isPid(a.pid))
      return { args: ["pid", String(a.pid)], env: { OVERHERD_TITLE: a.title ? Model.firstChars(a.title, 24) : "" } }
    if (a.source === "codex" && /^0x[0-9a-fA-F]{1,16}$/.test(String(a.address))) return { args: ["window", a.address], env: {} }
    return null
  }

  // A jump (a click, a toast's click, the key): seen once the helper says it
  // landed (#17056: the record changes after the command succeeds).
  property var jumpWaiting: null            // { key, args, env, session }: the latest asked for
  function jump(key) {
    var k = key
    var a = find(k)
    var j = a ? jumpArgs(a) : null
    if (!j) return false
    jumpWaiting = { key: k, args: j.args, env: j.env, session: a.source === "herdr" ? String(a.session || "") : null }
    nextJump()
    return true
  }
  // A Herdr session with no window open gets one launched; another jump to
  // it within 3 s of the jump that could launch (a double click, before the
  // new window has attached) focuses the agent but launches nothing: that
  // window is on its way.
  property var herdrJumpedAt: ({})          // Herdr session -> when a jump that could launch started
  function nextJump() {
    if (jumpProc.running || !jumpWaiting) return
    var w = jumpWaiting
    jumpWaiting = null
    var env = w.env
    if (w.session !== null) {
      var now = Date.now(), last = Model.own(herdrJumpedAt, w.session)
      if (last !== undefined && now - last >= 0 && now - last < 3000) {
        env = {}
        for (var e in w.env) env[e] = w.env[e]
        env.OVERHERD_NO_LAUNCH = "1"
      } else {
        // (Session names are outside strings: own keys only, never a
        // prototype's, rule 10.)
        var at = {}, put = function(k, v) { Object.defineProperty(at, k, { value: v, enumerable: true, writable: true, configurable: true }) }
        Object.keys(herdrJumpedAt).forEach(function(k) { if (now - herdrJumpedAt[k] < 3000) put(k, herdrJumpedAt[k]) })
        put(w.session, now)
        herdrJumpedAt = at
      }
    }
    jumpProc.key = w.key
    jumpProc.environment = env
    jumpProc.command = helperCommand(w.args, 10)
    jumpProc.running = true
  }
  Run {
    id: jumpProc
    property string key: ""
    onExited: function(code, status) {
      var k = key
      Qt.callLater(function() { if (code === 0) root.seen(k); root.nextJump() })
    }
    onNeverStarted: Qt.callLater(root.nextJump)   // not seen; the next jump asked for goes
  }
  // Jumped to: seen. Its mark, `told` and a decision still waiting for the
  // windows go now (Model.jumpSeen; Model.step clears the first two the same
  // way when it comes into view).
  function seen(key) {
    if (!unseen[key] && !told[key] && !pending[key]) return
    var r = Model.jumpSeen({ unseen: unseen, told: told, pending: pending }, key)
    unseen = r.unseen
    told = r.told
    pending = r.pending
    mergeSoon.restart()
  }
  function jumpUrgent() {
    var a = Model.mostUrgent(agents, since)
    return a ? jump(a.key) : false
  }

  // The panel opened: catch anything a crash left behind, and refresh what
  // only snapshots carry (titles, Earmark's tokens).
  function recheck() {
    claude.recheck()
    grok.recheck()
    relistSessions()
    for (var i = 0; i < herdr.count; i++) { var h = herdr.objectAt(i); if (h) h.requestSnapshot() }
    refreshDetails()
  }
  function refreshDetails() {               // the panel is open: model / effort / tokens per Claude session
    if (!owner) return                                             // (readTranscripts is gated in each source)
    if (settings.details === "transcripts") claude.readDetails()   // titles come with them
    else claude.readTitlesFor(agents.filter(function(a) { return a.source === "claude" }).map(function(a) { return a.sessionId }))   // only the titles of sessions outside Herdr
  }
  // Switched on with a panel open: read what it needs now, not at the next open.
  property string readMode: settings.details + "/" + (settings.readTranscripts === true)
  onReadModeChanged: if (panelsOpen > 0) refreshDetails()
  // Panels open on any screen. Transcripts are read for details only while
  // one is: once on opening, then per session as its state changes.
  property int panelsOpen: 0
  function panelOpen(isOpen) { panelsOpen = Math.max(0, panelsOpen + (isOpen ? 1 : -1)) }

  // ================================================================ usage
  // Omarchy's own usage records (the ones its Agents widget draws), read as
  // they change. Omarchy's updater runs from that widget; with it off the bar,
  // Overherd runs it on the same cadence (refreshUsage "auto").
  property var usageRecords: ({})           // agent id -> record
  property bool usageFolderOn: true         // off for a moment: look at the folder again
  // Listed (Qt's folder model, one small fixed folder), each record watched
  // without being read, and read only through a bounded read: the first 64
  // records, at most 256 KB each and 4 MB in all, one run at a time. A
  // failed read keeps the record last read; a record goes only when the
  // listing no longer shows it (pruneUsage).
  readonly property int usageMax: 64
  BoundedRead {
    helper: root.readPath
    id: usageReader
    cap: 262144
    total: 4194304
    onDone: function(paths, results) {
      for (var i = 0; i < paths.length; i++) {
        var id = Model.usageFileId(paths[i].replace(/^.*\//, ""))
        if (id === "") continue
        var rec = results[i].code === 0 ? Model.jsonObject(results[i].text) : null
        if (rec) root.setUsage(id, rec)                           // not a record (caught mid-write): the last kept
      }
    }
  }
  FolderListModel {
    id: usageFiles
    folder: root.owner && root.settings.showUsage === true && root.usageFolderOn ? "file://" + root.usageDir : ""
    nameFilters: ["*.json"]
    showDirs: false
  }
  Instantiator {
    model: usageFiles
    delegate: QtObject {
      required property string fileName
      required property string filePath
      required property int index
      readonly property string agentId: Model.usageFileId(fileName)
      readonly property bool wanted: agentId !== "" && index < root.usageMax
      Component.onCompleted: if (wanted) usageReader.read([filePath])
      Component.onDestruction: Qt.callLater(root.pruneUsage)  // deleted, or only the rows rebuilt
      property FileView watch: FileView {
        path: wanted ? filePath : ""
        preload: false                      // never read here
        watchChanges: true
        printErrors: false
        onFileChanged: usageReader.read([filePath])
      }
    }
  }
  // Qt rebuilds every row when anything in the folder changes: drop only the
  // records the new listing doesn't show (deleted, or no longer a regular
  // file); the rest keep what was last read, even if their re-read fails.
  function pruneUsage() {
    var listed = {}
    for (var i = 0; i < usageFiles.count && i < usageMax; i++) {
      var id = Model.usageFileId(usageFiles.get(i, "fileName"))
      if (id !== "") listed[id] = true
    }
    var r = {}, gone = false
    for (var k in usageRecords) { if (Model.own(listed, k)) r[k] = usageRecords[k]; else gone = true }
    if (!gone) return
    usageRecords = r
    usageSoon.restart()
  }
  function setUsage(id, rec) {
    var r = {}
    for (var k in usageRecords) r[k] = usageRecords[k]
    if (rec) r[id] = rec
    else delete r[id]
    usageRecords = r
    usageSoon.restart()
  }
  Timer {
    id: usageSoon
    interval: 200
    onTriggered: {
      var wanted = root.settings.usageAgents
      var list = [], now = Date.now(), next = 0
      Object.keys(root.usageRecords).sort().forEach(function(id) {
        if (Array.isArray(wanted) && wanted.length && wanted.indexOf(id) < 0) return
        var rec = root.usageRecords[id]
        var bars = Model.usageBars(rec, now)
        if (bars.length) list.push({ agent: id, name: Model.clean(rec.name || id, 30), bars: bars })
        ;((rec && rec.limits) || []).forEach(function(l) { var at = Date.parse(l && l.resetsAt); if (isFinite(at) && at > now && (!next || at < next)) next = at })
      })
      root.usage = list
      // Draw again when the next limit resets (one timer, to a known time).
      if (next) { usageReset.interval = Math.min(next - now + 1000, 86400000); usageReset.restart() }
      else usageReset.stop()
    }
  }

  // Is Omarchy's Agents widget on the bar (so its updater runs)? Unless
  // shell.json shows a bar without it, yes: Omarchy's default bar has it, so
  // Overherd never starts a second updater on a guess.
  property bool builtinAgentsOnBar: true
  // The providers switched off in that widget: the updater skips them, as
  // the widget does (--except), #18161.
  property var builtinExcept: []
  // Omarchy reads shell.json from HOME, whatever XDG says. Watched, read
  // only through a bounded read (2 MB); a failed read keeps the last answer.
  readonly property string shellJsonPath: home + "/.config/omarchy/shell.json"
  FileView {
    path: root.owner ? root.shellJsonPath : ""
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: shellReader.read([root.shellJsonPath])
    Component.onCompleted: if (root.owner) shellReader.read([root.shellJsonPath])
  }
  BoundedRead {
    helper: root.readPath
    id: shellReader
    cap: 2097152
    total: 2097152
    onDone: function(paths, results) {
      var r = results[0]
      if (r.code === 0) { root.builtinAgentsOnBar = Model.builtinAgentsOnBar(r.text) !== false; root.builtinExcept = Model.builtinAgentsExcept(r.text) }
      else if (r.code === 3 || r.code === 4 || r.code === 5) root.builtinAgentsOnBar = true
    }
  }
  readonly property bool runUpdater: owner && settings.showUsage === true
    && (settings.refreshUsage === "always" || (settings.refreshUsage === "auto" && !builtinAgentsOnBar))
  // Every 15 minutes, 3 near an account switch (Omarchy's widget's own rule).
  readonly property bool nearLimit: Object.keys(usageRecords).some(function(id) { return Model.nearAccountSwitch(usageRecords[id]) })
  readonly property int usageEvery: nearLimit ? 180000 : 900000
  Timer {
    interval: root.usageEvery
    repeat: true
    running: root.runUpdater
    onTriggered: root.updateUsage()
  }
  // The first run waits a little: installing or updating plugins reloads
  // every service several times in a row, and each would start one.
  Timer { interval: 20000; running: root.runUpdater; onTriggered: root.updateUsage() }
  function updateUsage() {
    if (updater.running) return
    // Only the agents whose usage is shown, when that's narrowed.
    var only = Array.isArray(settings.usageAgents) ? settings.usageAgents : []
    // Not the providers switched off in Omarchy's Agents widget (#18161).
    var except = []
    builtinExcept.forEach(function(id) { except.push("--except", id) })
    // Limits only: they're all the bars show (the full run also walks
    // every transcript for Omarchy's own history view).
    updater.command = ["timeout", "-k", "5", "300", "omarchy-agent-usage-update", "--limits-only"].concat(except).concat(only)
    updater.running = true
  }
  Timer { id: usageReset; onTriggered: usageSoon.restart() }
  // Omarchy's updater creates the usage folder; a folder watch can't see a
  // folder appear, so after a run that found none, look again.
  Process { id: updater; onExited: if (usageFiles.count === 0) { root.usageFolderOn = false; Qt.callLater(function() { root.usageFolderOn = true }) } }

  // ============================================================== updates
  // An update replaces the files, but the shell keeps this (compiled) code
  // until it restarts: say so once per shell run (Registry.js outlives plugin
  // reloads), 10 s after a copy of this service starts.
  property string diskVersion: ""
  readonly property string manifestPath: decodeURIComponent(Qt.resolvedUrl("../manifest.json").toString().replace(/^file:\/\//, ""))
  FileView {
    path: root.owner ? root.manifestPath : ""
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: manifestReader.read([root.manifestPath])
    Component.onCompleted: if (root.owner) manifestReader.read([root.manifestPath])
  }
  BoundedRead {
    helper: root.readPath
    id: manifestReader
    cap: 65536
    total: 65536
    onDone: function(paths, results) {
      if (results[0].code !== 0) return
      var m = Model.readJson(results[0].text)
      root.diskVersion = m && typeof m.version === "string" ? m.version : ""
    }
  }
  readonly property bool updatePending: diskVersion !== "" && diskVersion !== Model.VERSION
  Timer {
    interval: 10000
    running: root.owner && root.updatePending
    onTriggered: if (Registry.firstUpdateNotice())
      root.toast("Overherd updated", "Version " + Model.clean(root.diskVersion, 20) + " is installed: run omarchy restart shell to finish.", "", "")
  }

  // ================================================================== IPC
  Loader {
    active: root.owner
    sourceComponent: Component {
      ShellIpc {
        target: "io.github.cwilliams5.overherd.control"
        function focusUrgent(): string { return root.jumpUrgent() ? "ok" : "nobody needs you" }
        function jump(click: string): string { return root.jump(root.keyOfClick(click)) ? "ok" : "no such agent" }
        function refresh(): string { root.recheck(); return "ok" }
        function state(): string {
          return JSON.stringify({ counts: root.counts, herdrLive: root.herdrLive, settingsError: root.settingsError,
                                  agents: root.agents.map(function(a) { return { key: a.key, status: a.status, name: Model.rowText(a, root.nameOptions(a)).name, title: a.title, workspace: a.workspace, request: a.request || "" } }) })
        }
      }
    }
  }
}
