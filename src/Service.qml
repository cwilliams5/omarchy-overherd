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
  property var settings: Settings.defaults()
  property var settingsExtra: ({})
  property string settingsError: ""         // non-empty: saving paused, menus say why
  property string diskText: ""              // what was last read or saved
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

  // Read only after the folder's listing shows a regular file of 1 byte to
  // 64 KB (FileGate): never a FIFO, a link to a device or a huge file.
  readonly property int settingsCap: 65536
  FileGate {
    id: settingsGate
    dir: root.configHome + "/omarchy"; names: ["overherd.json"]; cap: root.settingsCap
    onSettledFiles: function(changed) { if (changed.indexOf("overherd.json") >= 0 && settingsFile.path !== "") settingsFile.reload() }
  }
  readonly property string settingsState: settingsGate.state("overherd.json")
  onSettingsStateChanged: {
    if (settingsState === "missing") { applySettingsText(null, false); settingsRead = true }
    else if (settingsState === "empty") applySettingsText("", false)
    else if (settingsState === "large") applySettingsProblem("the file is over " + (settingsCap / 1024) + " KB")
  }
  function applySettingsProblem(msg) {
    var r = Settings.problem(msg, settings, settingsExtra, settingsRead)
    settings = r.settings
    settingsExtra = r.extra
    settingsError = r.error
    settingsRead = r.read
    settingsProblem.restart()
  }
  FileView {
    id: settingsFile
    path: root.settingsState === "ok" ? root.settingsPath : ""    // read again on the gate's settledFiles
    printErrors: false
    onLoaded: root.applySettingsText(text(), false)
    onLoadFailed: function(err) {
      if (err === FileViewError.FileNotFound) { root.applySettingsText(null, false); root.settingsRead = true }
      else root.applySettingsText("", false)
    }
  }
  FileView { id: settingsCheck; path: root.settingsState === "ok" ? root.settingsPath : ""; blockAllReads: true; printErrors: false }

  // A problem that lasts half a second gets one notification (an editor
  // saving in place empties the file for a moment).
  Timer {
    id: settingsProblem
    interval: 500
    onTriggered: if (root.settingsError !== "" && root.owner)
      root.toast("Overherd: settings not saved", "Fix " + root.settingsPath + ": " + root.settingsError
                 + (root.settingsRead ? "" : ". Until then notifications are off and no transcripts are read."), "", "")
  }

  // Save one setting (a user's click only). Returns false when refused.
  function saveSetting(key, value) {
    if (settingsError !== "") return false
    if (settingsState !== "ok" && settingsState !== "missing") return false
    var now = ""
    if (settingsState === "ok") { settingsCheck.reload(); now = settingsCheck.text() }
    // Read back empty while we know it has text: an editor saving in place,
    // or the file just removed. Save nothing now (the watcher catches up).
    if (now === "" && diskText !== "") return false
    if (now !== diskText) {                    // changed behind our back (or a replaced symlink)
      applySettingsText(now === "" ? null : now, false)
      settingsFile.path = ""
      settingsFile.path = Qt.binding(function() { return root.settingsState === "ok" ? root.settingsPath : "" })
      if (settingsError !== "") return false
    }
    var next = Settings.withChange(settings, key, value)
    if (!next) return false
    var text = Settings.serialize(next, settingsExtra)
    settings = next
    diskText = text
    // Quickshell skips a save of the text it last wrote, even if the file
    // changed since (an outside edit, a failed write): point it afresh.
    saver.path = ""
    saver.path = root.settingsPath
    saveError = ""
    saver.setText(text)
    settingsGate.expect("overherd.json", text.length)
    return true
  }
  property string saveError: ""             // the last write failed; the next click tries again
  FileView {
    id: saver
    path: root.settingsPath
    atomicWrites: true
    blockWrites: true                       // written before the next save re-reads the file
    preload: false                          // it only writes: the reads go through the gate
    printErrors: false
    onSaveFailed: function(err) {
      var back = null
      if (root.settingsState === "ok") { settingsCheck.reload(); back = settingsCheck.text() || null }
      root.applySettingsText(back, false)   // roll back to what's on disk
      root.saveError = "could not write " + root.settingsPath
    }
  }

  // ======================================================= Herdr sessions
  property var herdrSessions: []            // [{ name, socket }], running sessions only
  property var herdrSockets: []             // [{ name, socket }], every listed session, running or not
  property string herdrSessionsDir: ""

  Process {
    id: listSessions
    // Capped (a list of sessions is a few hundred bytes a session): past it
    // the run fails rather than half a list being read.
    command: ["bash", "-c", "set -o pipefail; timeout -k 2 5 herdr session list --json | head -c 4194305"]
    stdout: StdioCollector { onStreamFinished: root.readSessions(text) }
  }
  Component.onCompleted: listSessions.running = true

  function readSessions(text) {
    if (text.length > 4194304) return               // over the cap: not a list to trust
    var d = null
    try { d = JSON.parse(text) } catch (e) { return }
    var list = [], all = []
    ;((d && d.sessions) || []).forEach(function(s) {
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
    return { herdrNames: settings.herdrNames === true, home: home,
             details: Model.detailsLine(a, settings.details, a && a.sessionId ? details[a.sessionId] : null) }
  }

  // Overherd's helper, detached, through a login shell (Omarchy's
  // Util.execArgv pattern). Agent text (titles, requests, workspace names)
  // goes in its environment, never its arguments: arguments are readable by
  // every account on the machine, the environment only by the user's own.
  function runHelper(args, env) {
    Quickshell.execDetached({ command: ["bash", "-lc", 'exec "$@"', "bash", jumpPath].concat(args), environment: env || {} })
  }
  // A notification: the helper sends it over D-Bus as omarchy-notification-send
  // would (Overherd's picture; a click asks this service to jump to `key`).
  // `codexWindow`: a Codex row's window, sent only if a codex runs in it.
  function toast(head, body, key, codexWindow) {
    runHelper(["notify"], { OVERHERD_HEAD: head, OVERHERD_BODY: body, OVERHERD_IMAGE: imagePath,
                            OVERHERD_CLICK: key || "", OVERHERD_CODEX_WINDOW: codexWindow || "" })
  }

  // Send one (Model.step said so). Its click asks this service to jump, so
  // a click counts as seeing the agent, like a click in the panel.
  function notify(a, status) {
    if (!owner || !a || !jumpArgs(a)) return
    var n = Model.toastText(Model.notifyText(a, status, nameOptions(a)))
    toast(n.head, n.body, a.key, a.source === "codex" ? a.address : "")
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

  function jump(key) {
    var a = find(key)
    var j = a ? jumpArgs(a) : null
    if (!j) return false
    runHelper(j.args, j.env)
    seen(key)
    return true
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
  FileGate {
    id: usageGate
    dir: root.owner && root.settings.showUsage === true ? root.usageDir : ""; names: ["*.json"]; cap: 262144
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
      readonly property string agentId: Model.usageFileId(fileName)
      Component.onDestruction: root.setUsage(agentId, null)    // the record was deleted
      property Connections reread: Connections {
        target: usageGate
        function onSettledFiles(changed) { if (changed.indexOf(fileName) >= 0 && file.path !== "") file.reload() }
      }
      property FileView file: FileView {
        path: agentId !== "" && usageGate.ok(fileName) ? filePath : ""    // read again on the gate's settledFiles
        printErrors: false
        onPathChanged: if (path === "") root.setUsage(agentId, null)       // gone, or no longer readable
        onLoaded: {
          var rec = null
          var t = text()
          if (t.length <= 262144) { try { rec = JSON.parse(t) } catch (e) { rec = null } }
          root.setUsage(agentId, rec)
        }
      }
    }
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

  // Is Omarchy's Agents widget on the bar (so its updater runs)?
  property bool builtinAgentsOnBar: false
  FileGate {
    id: shellGate
    dir: root.owner ? root.home + "/.config/omarchy" : ""; names: ["shell.json"]; cap: 2097152
    onSettledFiles: function(changed) { if (changed.indexOf("shell.json") >= 0 && shellFile.path !== "") shellFile.reload() }
  }
  readonly property bool shellJsonOk: shellGate.ok("shell.json")
  onShellJsonOkChanged: if (!shellJsonOk) builtinAgentsOnBar = false
  FileView {
    id: shellFile
    path: root.shellJsonOk ? root.home + "/.config/omarchy/shell.json" : ""    // Omarchy reads it from HOME, whatever XDG says
    printErrors: false
    onLoaded: {
      var t = text()
      root.builtinAgentsOnBar = t.length < 2097152 && Model.builtinAgentsOnBar(t)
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
    // Limits only: they're all the bars show (the full run also walks
    // every transcript for Omarchy's own history view).
    updater.command = ["timeout", "-k", "5", "300", "omarchy-agent-usage-update", "--limits-only"].concat(only)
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
  FileView {
    path: root.owner ? decodeURIComponent(Qt.resolvedUrl("../manifest.json").toString().replace(/^file:\/\//, "")) : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var m = Model.readJson(text())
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
        function jump(key: string): string { return root.jump(key) ? "ok" : "no such agent" }
        function refresh(): string { root.recheck(); return "ok" }
        function state(): string {
          return JSON.stringify({ counts: root.counts, herdrLive: root.herdrLive, settingsError: root.settingsError,
                                  agents: root.agents.map(function(a) { return { key: a.key, status: a.status, name: Model.rowText(a, root.nameOptions(a)).name, title: a.title, workspace: a.workspace, request: a.request || "" } }) })
        }
      }
    }
  }
}
