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
  signal updated()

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

  FileView {
    id: settingsFile
    path: root.settingsPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.applySettingsText(text(), false)
    onLoadFailed: function(err) {
      if (err === FileViewError.FileNotFound) { root.applySettingsText(null, false); root.settingsRead = true }
      else root.applySettingsText("", false)
    }
  }
  FileView { id: settingsCheck; path: root.settingsPath; blockAllReads: true; printErrors: false }

  // A problem that lasts half a second gets one notification (an editor
  // saving in place empties the file for a moment).
  Timer {
    id: settingsProblem
    interval: 500
    onTriggered: if (root.settingsError !== "" && root.owner)
      Util.execArgv(["omarchy-notification-send", "--app-name", "Overherd", "--image", root.imagePath, "-u", "normal",
                     "Overherd: settings not saved", "Fix " + root.settingsPath + ": " + root.settingsError])
  }

  // Save one setting (a user's click only). Returns false when refused.
  function saveSetting(key, value) {
    if (settingsError !== "") return false
    settingsCheck.reload()
    var now = settingsCheck.text()
    // Read back empty while we know it has text: an editor saving in place,
    // or the file just removed. Save nothing now (the watcher catches up).
    if (now === "" && diskText !== "") return false
    if (now !== diskText) {                    // changed behind our back (or a replaced symlink)
      applySettingsText(now === "" ? null : now, false)
      settingsFile.path = ""
      settingsFile.path = root.settingsPath
      if (settingsError !== "") return false
    }
    var next = Settings.withChange(settings, key, value)
    if (!next) return false
    var text = Settings.serialize(next, settingsExtra)
    settings = next
    diskText = text
    saveError = ""
    saver.setText(text)
    return true
  }
  property string saveError: ""             // the last write failed; the next click tries again
  FileView {
    id: saver
    path: root.settingsPath
    atomicWrites: true
    printErrors: false
    onSaveFailed: function(err) {
      settingsCheck.reload()
      root.applySettingsText(settingsCheck.text() || null, false)   // roll back to what's on disk
      root.saveError = "could not write " + root.settingsPath
    }
  }

  // ======================================================= Herdr sessions
  property var herdrSessions: []            // [{ name, socket }], running sessions only
  property var herdrSockets: []             // [{ name, socket }], every listed session, running or not
  property string herdrSessionsDir: ""

  Process {
    id: listSessions
    command: ["herdr", "session", "list", "--json"]
    stdout: StdioCollector { onStreamFinished: root.readSessions(text) }
  }
  Component.onCompleted: { listSessions.running = true; askWhere() }

  function readSessions(text) {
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
    skipPids: root.insidePids
    onSessionsUpdated: mergeSoon.restart()
    onDetailsUpdated: root.mergeDetails()
    onActiveChanged: root.askWhere()
  }
  CodexWindows {
    id: codex
    codexDir: root.owner ? root.codexDir : ""
    readTranscripts: root.settings.readTranscripts === true
    detailsWanted: root.detailsWanted
    owned: root.whereInfo.codex || []
    onWindowsUpdated: mergeSoon.restart()
    onDetailsUpdated: root.mergeDetails()
    onUnverified: root.askWhere()
  }

  // ======================================== on screen, and inside Herdr
  // One rule (Model.onScreenOf): an agent is on screen when the window the
  // jump would focus is the active one (in Herdr: and it's the pane Herdr
  // shows). `overherd-jump where` walks the process tree the jump acts on:
  // attached Herdr clients' windows, each agent's windows, whether it runs
  // under a Herdr server, Codex's windows. Asked for when a window opens or
  // closes, a new agent appears, a Codex-titled window isn't known, or a
  // decision waits on it; never on a timer.
  property var whereInfo: ({ clients: {}, pids: {}, codex: [] })
  property double whereAt: 0
  property bool whereAgain: false
  readonly property var insidePids: {
    var m = {}, p = whereInfo.pids || {}
    for (var k in p) if (p[k] && p[k].herdr === true) m[k] = true
    return m
  }
  function askWhere() { if (owner) whereSoon.restart() }
  Timer { id: whereSoon; interval: 250; onTriggered: root.runWhere() }
  function runWhere() {
    if (whereProc.running) { whereAgain = true; return }
    var pids = {}
    claude.sessions.forEach(function(c) { if (Model.isPid(c.pid)) pids[c.pid] = true })
    grok.active.forEach(function(g) { if (Model.isPid(g.pid)) pids[g.pid] = true })
    whereProc.command = [jumpPath, "where"].concat(Object.keys(pids).slice(0, 200))
    whereProc.running = true
  }
  Process {
    id: whereProc
    stdout: StdioCollector {
      onStreamFinished: {
        var d = null
        try { d = JSON.parse(text) } catch (e) { d = null }
        if (!d || d.ok !== true) return
        root.whereInfo = { clients: d.clients && typeof d.clients === "object" ? d.clients : {},
                           pids: d.pids && typeof d.pids === "object" ? d.pids : {},
                           codex: Array.isArray(d.codex) ? d.codex : [] }
        root.whereAt = Date.now()
        mergeSoon.restart()
      }
    }
    onExited: if (root.whereAgain) { root.whereAgain = false; whereSoon.restart() }
  }
  readonly property int windowCount: Hyprland.toplevels.values.length
  onWindowCountChanged: askWhere()                  // a window opened or closed
  // Focus moving can show an agent that finished unseen.
  Connections {
    target: Hyprland
    function onActiveToplevelChanged() { if (root.owner) mergeSoon.restart() }
  }

  function addressOf(t) { var a = t ? String(t.address || "") : ""; return a === "" ? "" : (a.indexOf("0x") === 0 ? a : "0x" + a) }
  // The facts Model.onScreenOf decides from, as they are now.
  function screenFacts() {
    var titles = {}
    Hyprland.toplevels.values.forEach(function(t) { titles[root.addressOf(t)] = String(t.title || "") })
    return { activeAddress: addressOf(Hyprland.activeToplevel), titles: titles, clients: whereInfo.clients,
             clientsFresh: Date.now() - whereAt < 3000, pids: whereInfo.pids }
  }
  function onScreen(a) { return Model.onScreenOf(a, screenFacts()) }

  // ================================================================ merge
  property var since: ({})                  // key -> when it entered its status (ms)
  property var rawStatus: ({})              // key -> the agent's own status at the last merge
  property var unseen: ({})                 // key -> true: finished while not on screen (derived)
  property var jumped: ({})                 // key -> true: jumped to since the last merge
  property var pendingDone: ({})            // key -> ms: finished, waiting to tell whether it was on screen
  Timer { id: pendingCheck; interval: 10500; onTriggered: mergeSoon.restart() }   // drop candidates that never could be told
  property var lastStatus: ({})             // key -> status, for notifications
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
    var merged = Model.mergeAgents(herdrAgents, claude.sessions, claude.requests, claude.titles, grok.sessions, codex.windows, insidePids)
    // A pid not looked up yet (a new session): find out where it runs.
    var pids = whereInfo.pids || {}
    if (claude.sessions.some(function(c) { return !pids[String(c.pid)] }) || grok.active.some(function(g) { return !pids[String(g.pid)] })) askWhere()
    // Details of Grok and Codex agents Herdr runs come from their own files.
    var gFor = herdrAgents.filter(function(a) { return a.agent === "grok" && a.sessionId }).map(function(a) { return { sessionId: a.sessionId, cwd: a.cwd } })
    var cFor = herdrAgents.filter(function(a) { return a.agent === "codex" && a.sessionId }).map(function(a) { return a.sessionId })
    if (JSON.stringify(gFor) !== JSON.stringify(grok.detailsFor)) grok.detailsFor = gFor
    if (JSON.stringify(cFor) !== JSON.stringify(codex.detailsFor)) codex.detailsFor = cFor
    // "Finished, not seen", derived (Model.deriveDone).
    var raw = {}
    merged.forEach(function(a) { raw[a.key] = a.status })
    var facts = screenFacts()
    var dd = Model.deriveDone(merged, rawStatus, unseen, pendingDone, jumped, function(a) { return Model.onScreenOf(a, facts) }, Date.now(), 10000)
    rawStatus = raw
    unseen = dd.unseen
    jumped = ({})
    // Can't tell yet: look the windows up again (and for a Claude, read its
    // title, which picks among one terminal's windows); give up after 10 s.
    var waiting = Object.keys(dd.pending)
    var asked = waiting.filter(function(k) { return !pendingDone[k] && k.indexOf("claude/") === 0 })
    pendingDone = dd.pending
    if (waiting.length) { askWhere(); pendingCheck.restart() }
    if (asked.length) claude.readTitlesFor(asked.map(function(k) { return k.slice(7) }))
    merged.forEach(function(a) { if (dd.unseen[a.key]) a.status = "done" })
    var now = Date.now(), status = {}, nextSince = {}
    merged.forEach(function(a) {
      status[a.key] = a.status
      nextSince[a.key] = lastStatus[a.key] === a.status && since[a.key] ? since[a.key] : now
    })
    var news = Model.transitions(lastStatus, status)
    since = nextSince
    lastStatus = status
    var sorted = Model.sortAgents(merged, nextSince)
    var text = JSON.stringify(sorted)
    if (text !== lastAgentsText) {             // a focus change that changed nothing republishes nothing
      lastAgentsText = text
      agents = sorted
      counts = Model.counts(merged)
    }
    herdrLive = live
    news.forEach(function(t) { root.notify(t) })
    updated()
  }

  function find(key) {
    for (var i = 0; i < agents.length; i++) if (agents[i].key === key) return agents[i]
    return null
  }

  // ========================================================= notifications
  // How rows and notifications name an agent (the herdrNames and details
  // settings; the details every source's readers found).
  function nameOptions(a) {
    return { herdrNames: settings.herdrNames === true, home: home,
             details: Model.detailsLine(a, settings.details, a && a.sessionId ? details[a.sessionId] : null) }
  }

  // Not for an agent already in front of the user; with quietInHerdr, not
  // for agents of a Herdr session whose window is in front (Herdr shows its
  // own pop-ups there).
  function notify(t) {
    if (!owner) return
    var a = find(t.key)
    if (!Model.shouldToast(a, t.status, settings, screenFacts())) return
    var n = Model.toastText(Model.notifyText(a, t.status, nameOptions(a)))
    var args = jumpArgs(a)
    if (!args) return
    Util.execArgv(["omarchy-notification-send", "--app-name", "Overherd", "--image", imagePath, "-u", "normal", n.head, n.body, "--exec"].concat(args))
  }

  // ================================================================= jump
  function jumpArgs(a) {
    var base = launchEnv().concat([jumpPath])
    if (a.source === "herdr") {
      var sock = socketOf(a.session)
      if (sock === "" || !Model.isPaneId(a.paneId)) return null
      return base.concat(["herdr", sock, a.paneId, a.workspace || ""])
    }
    if ((a.source === "claude" || a.source === "grok") && Model.isPid(a.pid))
      return base.concat(["pid", String(a.pid)]).concat(a.title ? [String(a.title).slice(0, 24)] : [])
    if (a.source === "codex" && /^0x[0-9a-fA-F]{1,16}$/.test(String(a.address))) return base.concat(["window", a.address])
    return null
  }
  function launchEnv() {
    var c = settings.launchCommand
    return Array.isArray(c) && c.length ? ["env", "OVERHERD_LAUNCH=" + JSON.stringify(c)] : []
  }

  function jump(key) {
    var a = find(key)
    var args = a ? jumpArgs(a) : null
    if (!args) return false
    Util.execArgv(args)
    if (unseen[key]) { var j = {}; for (var k in jumped) j[k] = jumped[k]; j[key] = true; jumped = j; mergeSoon.restart() }
    return true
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
  FolderListModel {
    id: usageFiles
    folder: root.owner && root.settings.showUsage === true ? "file://" + root.usageDir : ""
    nameFilters: ["*.json"]
    showDirs: false
  }
  Instantiator {
    model: usageFiles
    delegate: QtObject {
      required property string fileName
      required property string filePath
      readonly property string agentId: fileName.replace(/\.json$/, "")
      property FileView file: FileView {
        path: /^[a-z0-9_-]{1,32}\.json$/.test(fileName) ? filePath : ""
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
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
      var list = []
      Object.keys(root.usageRecords).sort().forEach(function(id) {
        if (Array.isArray(wanted) && wanted.length && wanted.indexOf(id) < 0) return
        var rec = root.usageRecords[id]
        var bars = Model.usageBars(rec)
        if (bars.length) list.push({ agent: id, name: Model.clean(rec.name || id, 30), bars: bars })
      })
      root.usage = list
    }
  }

  // Is Omarchy's Agents widget on the bar (so its updater runs)?
  property bool builtinAgentsOnBar: false
  FileView {
    path: root.home + "/.config/omarchy/shell.json"    // Omarchy reads it from HOME, whatever XDG says
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      var t = text()
      root.builtinAgentsOnBar = t.length < 2097152 && Model.builtinAgentsOnBar(t)
    }
  }
  readonly property bool runUpdater: owner && settings.showUsage === true
    && (settings.refreshUsage === "always" || (settings.refreshUsage === "auto" && !builtinAgentsOnBar))
  readonly property bool nearLimit: usage.some(function(u) { return u.bars.some(function(b) { return b.percent >= 0.8 }) })
  Timer {
    interval: root.nearLimit ? 180000 : 900000
    repeat: true
    running: root.runUpdater
    triggeredOnStart: true
    onTriggered: if (!updater.running) {
      // Only the agents whose usage is shown, when that's narrowed.
      var only = Array.isArray(root.settings.usageAgents) ? root.settings.usageAgents : []
      updater.command = (root.nearLimit ? ["omarchy-agent-usage-update", "--limits-only"] : ["omarchy-agent-usage-update"]).concat(only)
      updater.running = true
    }
  }
  Process { id: updater }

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
