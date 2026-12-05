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
                     "Overherd: settings not saved", "Fix " + root.settingsPath + ": " + root.settingsError
                     + (root.settingsRead ? "" : ". Until then notifications are off and no transcripts are read.")])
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
    // Quickshell skips a save of the text it last wrote, even if the file
    // changed since (an outside edit, a failed write): point it afresh.
    saver.path = ""
    saver.path = root.settingsPath
    saveError = ""
    saver.setText(text)
    return true
  }
  property string saveError: ""             // the last write failed; the next click tries again
  FileView {
    id: saver
    path: root.settingsPath
    atomicWrites: true
    blockWrites: true                       // written before the next save re-reads the file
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
    command: ["timeout", "5", "herdr", "session", "list", "--json"]
    stdout: StdioCollector { onStreamFinished: root.readSessions(text) }
  }
  Component.onCompleted: listSessions.running = true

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
  // would focus is (the seenWhen setting: any visible window, or only the
  // focused one) and, in Herdr, it's in the tab Herdr shows (HerdrSession
  // keeps that from Herdr's events). Which windows are an agent's comes from
  // `overherd-jump where` (the jump's own process walk), run only when a
  // decision needs it (an agent finished, or a toast is due), never on window
  // events or a timer. Its answer is kept: marking a finish waits for a fresh
  // one, seeing an agent later uses the kept one (a terminal's window keeps
  // its address while it's open; a closed window leaves it: forgetWindow).
  property var whereInfo: ({ clients: {}, pids: {} })
  property bool whereOk: false              // a lookup has answered at least once
  property double whereStarted: 0
  property double whereLooked: 0            // when the last finished lookup started, answered or not
  property bool whereAgain: false
  property bool whereAnswered: false        // the running lookup answered
  property bool whereRetried: false         // a failed lookup was looked up again (once)
  function askWhere() { if (owner) whereSoon.restart() }
  Timer { id: whereSoon; interval: 50; onTriggered: root.runWhere() }
  function runWhere() {
    if (whereProc.running) { whereAgain = true; return }
    var pids = {}
    claude.sessions.forEach(function(c) { if (Model.isPid(c.pid)) pids[c.pid] = true })
    grok.sessions.forEach(function(g) { if (Model.isPid(g.pid)) pids[g.pid] = true })
    whereProc.command = ["timeout", "5", jumpPath, "where"].concat(Object.keys(pids).slice(0, 200))
    whereStarted = Date.now()
    whereAnswered = false
    whereProc.running = true
  }
  Process {
    id: whereProc
    stdout: StdioCollector {
      onStreamFinished: {
        var d = null
        try { d = JSON.parse(text) } catch (e) { d = null }
        if (!d || d.ok !== true) return             // failed: the kept answer stands
        root.whereInfo = { clients: d.clients && typeof d.clients === "object" ? d.clients : {},
                           pids: d.pids && typeof d.pids === "object" ? d.pids : {} }
        root.whereOk = true
        root.whereAnswered = true
      }
    }
    // The exit can be reported before the output has been read: a tick later.
    // A failed lookup decides nothing: it's tried once more, and a decision
    // still unanswered at its time limit takes the kept answer.
    onExited: {
      var started = root.whereStarted
      Qt.callLater(function() {
        if (root.whereAnswered) { root.whereLooked = started; root.whereRetried = false }
        else if (!root.whereRetried) { root.whereRetried = true; root.whereAgain = true }
        mergeSoon.restart()
        if (root.whereAgain) { root.whereAgain = false; whereSoon.restart() }
      })
    }
  }

  // Tests set this (offscreen there's no Hyprland): { windows: [{ address,
  // active, shown, covered }], titles: { address: title } }.
  property var screenOverride: null
  function addressOf(t) { var a = t ? String(t.address || "") : ""; return a === "" ? "" : (a.indexOf("0x") === 0 ? a : "0x" + a) }
  // The facts Model.onScreenOf decides from, as they are now.
  function screenFacts() {
    var wins = [], titles = {}
    if (screenOverride) {
      wins = screenOverride.windows || []
      titles = screenOverride.titles || {}
    } else {
      var active = addressOf(Hyprland.activeToplevel)
      Hyprland.toplevels.values.forEach(function(t) {
        var addr = root.addressOf(t), ws = t.workspace, wl = t.wayland
        titles[addr] = String(t.title || "")
        wins.push(Model.windowRecord({ address: addr, active: addr !== "" && addr === active,
                                       workspaceShown: !!(ws && ws.active), workspaceHasFullscreen: !!(ws && ws.hasFullscreen),
                                       fullscreen: !!(wl && wl.fullscreen), maximized: !!(wl && wl.maximized), minimized: !!(wl && wl.minimized) }))
      })
    }
    return { visible: Model.visibleWindows(wins, settings.seenWhen), titles: titles, mapped: whereOk,
             clients: whereInfo.clients, pids: whereInfo.pids }
  }
  // What's in view changed: a marked agent may now be seen. Decided in
  // memory (no process), and only while something is marked.
  function viewChanged() { if (owner && (Object.keys(unseen).length || Object.keys(told).length)) mergeSoon.restart() }
  readonly property var viewEvents: ["workspacev2", "focusedmonv2", "movewindowv2", "moveworkspacev2", "fullscreen",
                                     "openwindow", "closewindow", "activespecial"]
  Connections {
    target: Hyprland
    function onActiveToplevelChanged() { root.viewChanged() }
    function onRawEvent(ev) { if (ev) root.windowEvent(ev.name, ev.data) }
  }
  // Hyprland's window events (the tests call this directly: offscreen there
  // are none). Data: the window's address first.
  function windowEvent(name, data) {
    var addr = String(data || "").split(",")[0]
    if (name === "closewindow" && addr !== "") forgetWindow(addressOf({ address: addr }))
    if (name === "openwindow") windowOpened()
    if (viewEvents.indexOf(name) >= 0) viewChanged()
  }
  // A closed window leaves the kept answer: Hyprland gives its address to
  // the next window, which mustn't count as the agent's.
  function forgetWindow(addr) {
    var c = {}, p = {}, gone = false, k
    var drop = function(list) { var l = (list || []).filter(function(w) { return w !== addr }); gone = gone || l.length !== (list || []).length; return l }
    for (k in whereInfo.clients) c[k] = drop(whereInfo.clients[k])
    for (k in whereInfo.pids) p[k] = { windows: drop(whereInfo.pids[k] && whereInfo.pids[k].windows) }
    if (gone) whereInfo = { clients: c, pids: p }
  }
  // A window opening while a Herdr agent is marked finished and its session
  // had no Herdr window at the last lookup: Herdr may have just been opened
  // (by its own key), so look again once its client has attached (Cody,
  // 2026-12-04). Nothing else looks up on a window event.
  Timer { id: whereOnOpen; interval: 1500; onTriggered: root.askWhere() }
  function windowOpened() {
    if (!owner) return
    for (var i = 0; i < agents.length; i++) {
      var a = agents[i]
      if (a.source === "herdr" && unseen[a.key] && ((whereInfo.clients || {})[a.session || ""] || []).length === 0) { whereOnOpen.restart(); return }
    }
  }
  property string seenWhen: settings.seenWhen
  onSeenWhenChanged: viewChanged()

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
    var r = Model.step({ raw: rawStatus, unseen: unseen, told: told, pending: pending }, merged, screenFacts(), whereLooked, now, settings, waitMs)
    rawStatus = r.raw
    unseen = r.unseen
    told = r.told
    pending = r.pending
    if (r.ask.length) {
      askWhere()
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

  // Send one (Model.step said so). Its click asks this service to jump, so
  // a click counts as seeing the agent, like a click in the panel.
  function notify(a, status) {
    if (!owner || !a || !jumpArgs(a)) return
    var n = Model.toastText(Model.notifyText(a, status, nameOptions(a)))
    Util.execArgv(["omarchy-notification-send", "--app-name", "Overherd", "--image", imagePath, "-u", "normal", n.head, n.body,
                   "--exec", "omarchy-shell", "-q", "io.github.cwilliams5.overherd.control", "jump", a.key])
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
      return base.concat(["pid", String(a.pid)]).concat(a.title ? [Model.firstChars(a.title, 24)] : [])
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
    seen(key)
    return true
  }
  // Jumped to: seen. Its mark and `told` go now (Model.step clears them the
  // same way when it comes into view).
  function seen(key) {
    if (!unseen[key] && !told[key]) return
    var u = {}, t = {}, k
    for (k in unseen) if (k !== key) u[k] = true
    for (k in told) if (k !== key) t[k] = true
    unseen = u
    told = t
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
      readonly property string agentId: fileName.replace(/\.json$/, "")
      Component.onDestruction: root.setUsage(agentId, null)    // the record was deleted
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
    updater.command = ["timeout", "300", "omarchy-agent-usage-update", "--limits-only"].concat(only)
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
      Util.execArgv(["omarchy-notification-send", "--app-name", "Overherd", "--image", root.imagePath, "-u", "normal",
                     "Overherd updated", "Version " + Model.clean(root.diskVersion, 20) + " is installed: run omarchy restart shell to finish."])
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
