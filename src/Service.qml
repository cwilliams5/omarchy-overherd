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
    var r = Settings.parse(text)
    if (r.problems.length) {
      settingsError = r.problems.join("; ")
      if (!settingsRead) settings = Settings.safe()   // nothing good read yet: switch nothing on
      settingsProblem.restart()
    } else {
      settingsError = ""
      settingsProblem.stop()
      settings = r.settings
      settingsExtra = r.extra
    }
    diskText = text === null ? "" : text
    settingsRead = settingsRead || r.problems.length === 0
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
    saver.setText(text)
    return true
  }
  FileView {
    id: saver
    path: root.settingsPath
    atomicWrites: true
    printErrors: false
    onSaveFailed: function(err) {
      settingsCheck.reload()
      root.applySettingsText(settingsCheck.text() || null, false)   // roll back to what's on disk
      root.settingsError = "could not write " + root.settingsPath
    }
  }

  // ======================================================= Herdr sessions
  property var herdrSessions: []            // [{ name, socket }], running sessions only
  property string herdrSessionsDir: ""

  Process {
    id: listSessions
    command: ["herdr", "session", "list", "--json"]
    stdout: StdioCollector { onStreamFinished: root.readSessions(text) }
  }
  Component.onCompleted: listSessions.running = true

  function readSessions(text) {
    var d = null
    try { d = JSON.parse(text) } catch (e) { return }
    var list = []
    ;((d && d.sessions) || []).forEach(function(s) {
      if (!s || s.running !== true || typeof s.socket_path !== "string" || s.socket_path.charAt(0) !== "/") return
      var name = s.default === true ? "" : String(s.name || "")
      if (name !== "" && !Model.isSessionName(name)) return
      list.push({ name: name, socket: s.socket_path })
      if (s.default === true && typeof s.session_dir === "string") herdrSessionsDir = s.session_dir + "/sessions"
    })
    list.sort(function(a, b) { return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0) })
    if (JSON.stringify(list) !== JSON.stringify(herdrSessions)) herdrSessions = list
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
  Timer { id: relistSoon; interval: 1000; onTriggered: root.relistSessions() }

  function socketOf(session) {
    for (var i = 0; i < herdrSessions.length; i++) if (herdrSessions[i].name === session) return herdrSessions[i].socket
    return ""
  }

  Instantiator {
    id: herdr
    model: root.owner ? root.herdrSessions : []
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
    detailsWanted: root.owner && root.panelsOpen > 0 && root.settings.details === "transcripts"
    onSessionsUpdated: mergeSoon.restart()
    onDetailsUpdated: root.mergeDetails()
  }

  // ========================================== Grok and Codex outside Herdr
  readonly property bool detailsWanted: owner && panelsOpen > 0 && settings.details === "transcripts" && settings.readTranscripts === true
  GrokSessions {
    id: grok
    grokDir: root.owner ? root.grokDir : ""
    readTranscripts: root.settings.readTranscripts === true
    readRequests: root.settings.showRequests === true
    detailsWanted: root.detailsWanted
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
  // Focus moving can show an agent that finished unseen.
  Connections {
    target: Hyprland
    function onActiveToplevelChanged() { if (root.owner) mergeSoon.restart() }
  }

  // ================================================================ merge
  property var since: ({})                  // key -> when it entered its status (ms)
  property var rawStatus: ({})              // key -> the agent's own status at the last merge
  property var unseen: ({})                 // key -> true: outside Herdr, finished while not on screen
  property var jumped: ({})                 // key -> true: jumped to since the last merge
  property var pendingDone: ({})            // key -> ms: finished, waiting for a title to tell if it was on screen
  Timer { id: pendingCheck; interval: 10500; onTriggered: mergeSoon.restart() }   // drop candidates whose title never came
  property var lastStatus: ({})             // key -> status, for notifications

  Timer { id: mergeSoon; interval: 60; onTriggered: root.merge() }

  function merge() {
    var herdrAgents = [], live = false
    for (var i = 0; i < herdr.count; i++) {
      var s = herdr.objectAt(i)
      if (!s) continue
      herdrAgents = herdrAgents.concat(s.agents)
      live = live || s.live
    }
    var merged = Model.mergeAgents(herdrAgents, claude.sessions, claude.requests, claude.titles, grok.sessions, codex.windows)
    // Details of Grok and Codex agents Herdr runs come from their own files.
    var gFor = herdrAgents.filter(function(a) { return a.agent === "grok" && a.sessionId }).map(function(a) { return { sessionId: a.sessionId, cwd: a.cwd } })
    var cFor = herdrAgents.filter(function(a) { return a.agent === "codex" && a.sessionId }).map(function(a) { return a.sessionId })
    if (JSON.stringify(gFor) !== JSON.stringify(grok.detailsFor)) grok.detailsFor = gFor
    if (JSON.stringify(cFor) !== JSON.stringify(codex.detailsFor)) codex.detailsFor = cFor
    // "Finished, not seen" for agents outside Herdr (Herdr has its own).
    var raw = {}
    merged.forEach(function(a) { raw[a.key] = a.status })
    var dd = Model.deriveDone(merged, rawStatus, unseen, pendingDone, jumped, onScreen, Date.now(), 10000)
    var nextUnseen = dd.unseen
    rawStatus = raw
    unseen = nextUnseen
    jumped = ({})
    // Finished with no title to recognise its window by: read the title now
    // (one tail, transcripts on), and decide when it comes; give up after 10 s.
    var asked = Object.keys(dd.pending).filter(function(k) { return !pendingDone[k] && k.indexOf("claude/") === 0 })
    pendingDone = dd.pending
    if (asked.length && settings.readTranscripts === true) claude.readTitlesFor(asked.map(function(k) { return k.slice(7) }))
    if (Object.keys(dd.pending).length) pendingCheck.restart()
    merged.forEach(function(a) { if (nextUnseen[a.key]) a.status = "done" })
    var now = Date.now(), status = {}, nextSince = {}
    merged.forEach(function(a) {
      status[a.key] = a.status
      nextSince[a.key] = lastStatus[a.key] === a.status && since[a.key] ? since[a.key] : now
    })
    var news = Model.transitions(lastStatus, status)
    since = nextSince
    lastStatus = status
    agents = Model.sortAgents(merged, nextSince)
    counts = Model.counts(merged)
    herdrLive = live
    news.forEach(function(t) { root.notify(t) })
    updated()
  }

  function find(key) {
    for (var i = 0; i < agents.length; i++) if (agents[i].key === key) return agents[i]
    return null
  }

  // ========================================================= notifications
  // Not when the agent is already in front of the user: Herdr has it focused
  // and the active window's title names its workspace (Herdr's window title
  // follows the focused workspace).
  // Outside Herdr: a Codex's own window is focused, or the focused window's
  // title shows a Claude's or Grok's own title (both put it in the terminal
  // title).
  function onScreen(a) {
    if (!a) return false
    var top = Hyprland.activeToplevel
    var t = top ? String(top.title || "") : ""
    if (a.source === "herdr") return a.focused && a.workspace !== "" && t.indexOf(a.workspace) >= 0
    if (a.source === "codex") {
      var addr = top ? String(top.address || "") : ""
      return addr !== "" && (addr.indexOf("0x") === 0 ? addr : "0x" + addr) === a.address
    }
    if (!a.title || a.title.length < 4) return null   // can't tell: its window is known by its title
    return Model.titleShows(t, a.title)
  }

  // How rows and notifications name an agent (the herdrNames and details
  // settings).
  function nameOptions(a) {
    return { herdrNames: settings.herdrNames === true, home: home,
             details: Model.detailsLine(a, settings.details, a && a.sessionId ? claude.details[a.sessionId] : null) }
  }

  function notify(t) {
    if (!owner) return
    var a = find(t.key)
    if (!a || onScreen(a)) return
    if (t.status === "blocked" && settings.notifyBlocked !== true) return
    if (t.status === "done" && settings.notifyDone !== true) return
    var n = Model.notifyText(a, t.status, nameOptions(a))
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
    relistSessions()
    for (var i = 0; i < herdr.count; i++) { var h = herdr.objectAt(i); if (h) h.requestSnapshot() }
    refreshDetails()
  }
  function refreshDetails() {               // the panel is open: model / effort / tokens per Claude session
    if (!owner || settings.readTranscripts !== true) return        // switched off: no transcript is read at all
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
      root.builtinAgentsOnBar = t.length < 2097152 && /"omarchy\.agents"/.test(t)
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
      updater.command = root.nearLimit ? ["omarchy-agent-usage-update", "--limits-only"] : ["omarchy-agent-usage-update"]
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
