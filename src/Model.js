// Overherd's logic, free of QML so node can test it (tests/model.test.js).
// Every input here is untrusted: Herdr's replies, Claude's session files and
// transcripts are data, never code or markup. Nothing returned is HTML; the
// QML shows it as plain text.

// ------------------------------------------------------------------ limits

// This code's version, compiled in: after `omarchy plugin update` the shell
// keeps running the old QML until it restarts, while manifest.json on disk
// is already the new one (the service compares them). A release bumps both.
var VERSION = "1.0.4"
var MAX_TEXT = 200          // longest title / request / label shown
var MAX_AGENTS = 200        // agents kept from one snapshot

// ------------------------------------------------------------- id checks

// Herdr ids look like "w1:p1", "wH:p6", "w2:p2K"; session names are folder
// names. Anything else is refused before it can reach a command line.
function isPaneId(s) { return typeof s === "string" && /^[A-Za-z0-9][A-Za-z0-9:_-]{0,63}$/.test(s) }
function isSessionName(s) { return typeof s === "string" && /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(s) }
function isUuid(s) { return typeof s === "string" && /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(s) }
function isPid(n) { return typeof n === "number" && n === Math.floor(n) && n > 1 && n < 4194304 }

// A map's own entry for a key from outside (a Herdr session name, a file
// name): never what every object inherits ("constructor", "toString").
function own(o, k) { return o && Object.prototype.hasOwnProperty.call(o, k) ? o[k] : undefined }

// The agent id an Omarchy usage record's file name gives, or "" (a name
// that starts like an option or an inherited key, like __proto__, isn't one).
function usageFileId(name) { var m = /^([a-z0-9][a-z0-9_-]{0,31})\.json$/.exec(String(name || "")); return m ? m[1] : "" }

// ------------------------------------------------------------------- text

// One line of plain text: control characters (newlines, escapes, bidi
// overrides) become spaces, runs of spaces collapse, long text is cut.
function clean(s, max) {
  if (s === null || s === undefined) return ""
  var t = String(s).replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff]+/g, " ")
  t = t.replace(/\s+/g, " ").trim()
  var limit = max || MAX_TEXT
  if (t.length > limit) t = t.slice(0, limit - 1).replace(/\s+$/, "") + "…"
  return t
}

// ------------------------------------------------------------ Herdr events

// Lines from Herdr's socket, read raw and split here so no line grows past
// `cap` (the marketplace's rule: a line splitter buffers a whole line before
// anything can limit it, #16425). `rest` is what's left of the last chunk.
// Returns { lines, rest, overflow }: past the cap, overflow (drop the
// connection; it's reconnected with backoff).
var MAX_LINE = 1048576
function splitLines(rest, chunk, cap) {
  var limit = cap || MAX_LINE
  var buf = String(rest || "") + String(chunk || "")
  var lines = [], i
  while ((i = buf.indexOf("\n")) >= 0) {
    var line = buf.slice(0, i)
    buf = buf.slice(i + 1)
    if (line.length > limit) return { lines: lines, rest: "", overflow: true }
    if (line !== "") lines.push(line)
  }
  if (buf.length > limit) return { lines: lines, rest: "", overflow: true }
  return { lines: lines, rest: buf, overflow: false }
}

// Herdr pushes lifecycle events with underscores ("tab_created",
// "pane_agent_detected") but status changes dotted
// ("pane.agent_status_changed"). One form for matching.
function eventName(raw) {
  if (typeof raw !== "string" || raw === "") return ""
  if (raw.indexOf(".") >= 0) return raw
  var i = raw.indexOf("_")
  return i > 0 ? raw.slice(0, i) + "." + raw.slice(i + 1) : raw
}

// Events after which the set of agent panes (or their places) may differ:
// take a snapshot.
// Not workspace.updated: Herdr sends it as a workspace's state rolls up from
// its agents, so it would take a snapshot on nearly every status change.
var SNAPSHOT_EVENTS = ["pane.created", "pane.closed", "pane.exited", "pane.agent_detected", "pane.moved",
                       "workspace.created", "workspace.closed", "workspace.renamed",
                       "tab.created", "tab.closed", "tab.renamed", "tab.moved"]
// (Not focus changes: tab.focused carries the tab Herdr now shows, which is
// all Overherd needs from them: focusEvent.)
function needsSnapshot(name) { return SNAPSHOT_EVENTS.indexOf(eventName(name)) >= 0 }

// The global subscriptions (one connection) and the per-pane status ones.
function lifeSubscriptions() {
  return SNAPSHOT_EVENTS.concat(["tab.focused"]).map(function(t) { return { type: t } })
}

// A pushed tab.focused: the id of the tab Herdr now shows, or null. Herdr
// sends one on every tab, workspace or pane focus change.
function focusEvent(msg) {
  if (!msg || eventName(msg.event) !== "tab.focused" || !msg.data) return null
  var id = msg.data.tab_id
  return typeof id === "string" && id !== "" && id.length <= 64 ? id : null
}
function statusSubscriptions(paneIds) {
  return paneIds.filter(isPaneId).map(function(p) { return { type: "pane.agent_status_changed", pane_id: p } })
}

var STATUSES = ["blocked", "done", "working", "idle", "unknown"]
function normStatus(s) { return STATUSES.indexOf(s) >= 0 ? s : "unknown" }

// A Herdr session snapshot -> agent records. `session` names the Herdr
// session ("" for the default one).
function herdrAgents(snapshot, session) {
  var out = []
  if (!snapshot || !Array.isArray(snapshot.agents)) return out
  var wsLabel = {}, tabLabel = {}
  ;(snapshot.workspaces || []).forEach(function(w) { if (w && w.workspace_id) wsLabel[w.workspace_id] = clean(w.label, 60) })
  ;(snapshot.tabs || []).forEach(function(t) { if (t && t.tab_id) tabLabel[t.tab_id] = clean(t.label, 60) })
  for (var i = 0; i < snapshot.agents.length && out.length < MAX_AGENTS; i++) {
    var a = snapshot.agents[i]
    if (!a || !isPaneId(a.pane_id)) continue
    var sid = a.agent_session && a.agent_session.kind === "id" && isUuid(a.agent_session.value) ? a.agent_session.value.toLowerCase() : ""
    out.push({
      key: (session || "default") + "/" + a.pane_id,
      source: "herdr",
      session: session || "",
      paneId: a.pane_id,
      workspace: wsLabel[a.workspace_id] || "",
      tab: tabLabel[a.tab_id] || "",
      agent: clean(a.agent, 30) || "agent",
      status: normStatus(a.agent_status),
      title: clean(a.terminal_title_stripped || a.terminal_title, MAX_TEXT),
      sessionId: sid,
      tokens: plainTokens(a.tokens),
      tabId: typeof a.tab_id === "string" ? a.tab_id : "",
      // In the tab Herdr is showing: Herdr counts its whole active tab as seen.
      shown: typeof snapshot.focused_tab_id === "string" ? a.tab_id === snapshot.focused_tab_id : a.focused === true,
      cwd: typeof a.cwd === "string" ? a.cwd : ""
    })
  }
  return out
}

// Display tokens other tools (Earmark) report on a pane: keep short plain
// strings only.
function plainTokens(tokens) {
  var out = {}
  if (!tokens || typeof tokens !== "object") return out
  var keys = Object.keys(tokens).slice(0, 20)
  for (var i = 0; i < keys.length; i++) {
    var k = keys[i], v = tokens[k]
    if (!/^[A-Za-z0-9_]{1,32}$/.test(k)) continue
    if (v && typeof v === "object" && "value" in v) v = v.value
    if (typeof v === "string" || typeof v === "number") out[k] = clean(v, 40)
  }
  return out
}

// A pushed pane.agent_status_changed: the pane and its new status, or null.
function statusEvent(msg) {
  if (!msg || eventName(msg.event) !== "pane.agent_status_changed" || !msg.data) return null
  if (!isPaneId(msg.data.pane_id)) return null
  return { paneId: msg.data.pane_id, status: normStatus(msg.data.agent_status) }
}

// ------------------------------------------------------- Claude sessions

// One ~/.claude/sessions/<pid>.json file, checked against /proc/<pid>/stat
// (procStart is that file's field 22). Returns null for anything stale,
// malformed or not an interactive session.
function claudeSession(fileText, statText) {
  var d
  try { d = JSON.parse(fileText) } catch (e) { return null }
  if (!d || typeof d !== "object") return null
  var pid = Number(d.pid)
  if (!isPid(pid) || !isUuid(d.sessionId)) return null
  if (procStartOf(statText) !== String(d.procStart)) return null
  var status = ["busy", "waiting", "idle"].indexOf(d.status) >= 0 ? d.status : (d.status === "shell" ? "idle" : "")
  if (status === "") return null
  // Background, daemon and daemon-worker sessions have no terminal to go to.
  if (typeof d.kind === "string" && d.kind !== "" && d.kind !== "interactive") return null
  return {
    pid: pid,
    sessionId: d.sessionId.toLowerCase(),
    cwd: typeof d.cwd === "string" ? d.cwd : "",
    name: clean(d.name, 60),
    // A name someone gave the session; Claude's own ("derived") are the
    // folder plus a few letters (work-e0), no use as a title.
    givenName: typeof d.nameSource === "string" && d.nameSource !== "derived" ? clean(d.name, 60) : "",
    status: status,
    waitingFor: status === "waiting" ? clean(d.waitingFor, 40) : "",
    kind: clean(d.kind, 20),
    statusUpdatedAt: Number(d.statusUpdatedAt) || 0
  }
}

// Field 22 (starttime) of /proc/<pid>/stat; the command name in field 2 can
// hold spaces and parentheses, so split after the last ")".
function procStartOf(statText) {
  if (typeof statText !== "string") return ""
  var i = statText.lastIndexOf(")")
  if (i < 0) return ""
  var f = statText.slice(i + 1).trim().split(/\s+/)
  return f.length > 19 ? f[19] : ""
}

// Where Claude keeps a session's transcript.
function transcriptPath(claudeDir, cwd, sessionId) {
  if (!isUuid(sessionId) || typeof cwd !== "string" || cwd === "") return ""
  return claudeDir + "/projects/" + cwd.replace(/[^A-Za-z0-9]/g, "-") + "/" + sessionId + ".jsonl"
}

// The request a waiting session is waiting on: the last tool_use in the
// transcript tail with no tool_result after it. `tail` is the end of the
// file (its first line may be cut). Returns "" when there's none.
function pendingRequest(tail) {
  if (typeof tail !== "string" || tail === "") return ""
  var lines = tail.split("\n")
  var pending = null
  var answered = {}
  for (var i = lines.length - 1; i >= 0; i--) {
    var o
    try { o = JSON.parse(lines[i]) } catch (e) { continue }
    var c = o && o.message && o.message.content
    if (!Array.isArray(c)) continue
    for (var j = c.length - 1; j >= 0; j--) {
      var it = c[j]
      if (!it || typeof it !== "object") continue
      if (it.type === "tool_result" && typeof it.tool_use_id === "string") answered[it.tool_use_id] = true
      else if (it.type === "tool_use" && o.type === "assistant") {
        if (answered[it.id]) return ""     // the newest tool use was answered: nothing pending
        pending = it
        break
      }
    }
    if (pending) break
  }
  return pending ? describeTool(pending.name, pending.input) : ""
}

// Claude's own title for a session, from the end of its transcript: a title
// the user gave it (a "custom-title" record) wins over the one Claude
// generated ("ai-title", written again every turn), the latest of each.
// "" when the tail holds neither.
function transcriptTitle(tail) {
  if (typeof tail !== "string" || tail === "") return ""
  var lines = tail.split("\n")
  var ai = ""
  for (var i = lines.length - 1; i >= 0; i--) {
    var ln = lines[i]
    if (ln.indexOf("\"custom-title\"") < 0 && ln.indexOf("\"ai-title\"") < 0) continue
    var o
    try { o = JSON.parse(ln) } catch (e) { continue }
    if (!o || typeof o !== "object") continue
    if (o.type === "custom-title" && typeof o.customTitle === "string" && clean(o.customTitle) !== "") return clean(o.customTitle)
    if (o.type === "ai-title" && ai === "" && typeof o.aiTitle === "string") ai = clean(o.aiTitle)
  }
  return ai
}

function describeTool(name, input) {
  var n = clean(name, 40)
  var inp = input && typeof input === "object" ? input : {}
  if (n === "AskUserQuestion") {
    var q = Array.isArray(inp.questions) && inp.questions[0] ? inp.questions[0].question : ""
    return q ? clean(q) : "A question"
  }
  if (n === "Bash") return inp.command ? clean("Run: " + String(inp.command)) : "Run a command"
  if (n === "Edit" || n === "Write" || n === "MultiEdit" || n === "NotebookEdit")
    return (n === "Write" ? "Write " : "Edit ") + clean(baseName(inp.file_path || inp.notebook_path || ""), 120)
  if (n === "WebFetch") return inp.url ? clean("Fetch: " + String(inp.url)) : "Fetch a page"
  if (n === "ExitPlanMode") return "Approve the plan"
  return n ? "Use " + n : ""
}

function baseName(p) {
  var s = String(p || "")
  var i = s.lastIndexOf("/")
  return i >= 0 ? s.slice(i + 1) : s
}

// ------------------------------------------------------- row details

// "claude-opus-5-5" -> "Opus 5.5" (a date suffix is dropped); anything else
// as it came, cleaned.
function prettyModel(id) {
  var m = /^claude-([a-z]+)-(\d+)-(\d+)(?:-\d{8})?(\[1m\])?$/.exec(String(id || ""))
  if (!m) return clean(String(id || "").replace(/^claude-/, ""), 30)
  return m[1].charAt(0).toUpperCase() + m[1].slice(1) + " " + m[2] + "." + m[3]
}

// What Earmark (a Herdr plugin) reports on a pane: model, effort, and the
// context in use as a percentage (earmark_ctx_<colour level>).
function earmarkDetails(tokens) {
  var t = tokens || {}
  var ctx = ""
  Object.keys(t).sort().forEach(function(k) { if (ctx === "" && /^earmark_ctx_\d+$/.test(k) && /^\d{1,3}%$/.test(String(t[k]))) ctx = String(t[k]) })
  var r = { model: clean(t.earmark_model, 30), effort: clean(t.earmark_effort, 12), context: ctx }
  return r.model || r.context ? r : null
}

// From the end of a Claude transcript: the last reply's model, effort and
// tokens in use (input + cache). Claude doesn't record its context window
// there (only its status line gets the exact percentage), so this gives the
// tokens, not a percentage.
function transcriptDetails(tail) {
  if (typeof tail !== "string" || tail === "") return null
  var lines = tail.split("\n")
  for (var i = lines.length - 1; i >= 0; i--) {
    var o
    try { o = JSON.parse(lines[i]) } catch (e) { continue }
    var m = o && o.type === "assistant" && o.message
    if (!m || !m.usage || typeof m.usage !== "object") continue
    var u = m.usage
    var used = 0
    ;["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"].forEach(function(k) {
      var v = Number(u[k]); if (isFinite(v) && v > 0) used += v
    })
    return { model: prettyModel(m.model), effort: clean(o.effort, 12), tokens: used }
  }
  return null
}

function shortTokens(n) {
  if (!(n > 0)) return ""
  if (n >= 999500) return (Math.round(n / 100000) / 10) + "M"
  if (n >= 1000) return Math.round(n / 1000) + "k"
  return String(n)
}

// The detail line on a row, per the `details` setting: "off", "earmark"
// (only what Earmark reports) or "transcripts" (Earmark's exact percentage
// when it's there, else the agent's own files: model, effort and the exact
// percentage where they record the window (Codex, Grok), else tokens in use
// (Claude's transcript has no window size)).
function detailsLine(agent, mode, fromTranscript) {
  if (mode === "off" || !agent) return ""
  var e = earmarkDetails(agent.tokens)
  if (e) return [e.model, e.effort, e.context].filter(function(x) { return x }).join(" · ")
  if (mode !== "transcripts" || !fromTranscript) return ""
  var t = fromTranscript
  return [t.model, t.effort, t.percent || shortTokens(t.tokens)].filter(function(x) { return x }).join(" · ")
}

// ------------------------------------------------------------------ Grok
//
// Grok (outside Herdr) keeps a live registry, $GROK_HOME/active_sessions.json:
// one entry per running session, removed on exit. Each session's folder,
// sessions/<cwd, URL-encoded>/<id>/, holds an event log (events.jsonl) that
// says whether it's working, waiting on a permission or done, and small JSON
// files with its title, model and context. Found live, Grok 1.0.100.

// Grok's folder name for a cwd: every byte but A-Z a-z 0-9 - . _ ~ as %XX.
function grokFolder(cwd) {
  if (typeof cwd !== "string" || cwd === "") return ""
  return encodeURIComponent(cwd).replace(/[!'()*]/g, function(c) { return "%" + c.charCodeAt(0).toString(16).toUpperCase() })
}

// active_sessions.json -> [{ sessionId, pid, pidStart, cwd }], bounded.
// Grok's registry of open sessions, or null when the text isn't one (caught
// mid-rewrite, or broken): never "none open", which would drop every Grok.
function grokActive(text) {
  var d
  try { d = JSON.parse(text) } catch (e) { return null }
  if (!Array.isArray(d)) return null
  var out = []
  for (var i = 0; i < d.length && out.length < 50; i++) {
    var e = d[i]
    if (!e || typeof e !== "object" || !isPid(Number(e.pid)) || typeof e.session_id !== "string") continue
    if (!/^[0-9A-Za-z-]{8,64}$/.test(e.session_id) || typeof e.cwd !== "string" || e.cwd.charAt(0) !== "/") continue
    out.push({ sessionId: e.session_id, pid: Number(e.pid), pidStart: String(e.pid_start), cwd: e.cwd })
  }
  return out
}

// The end of events.jsonl -> "working" | "blocked" | "idle" | "" (nothing
// telling in the tail). The newest telling record decides: a permission
// asked and not yet answered = blocked; a turn ended = idle; anything else
// a turn does = working.
function grokState(tail) {
  if (typeof tail !== "string" || tail === "") return ""
  var lines = tail.split("\n")
  for (var i = lines.length - 1; i >= 0; i--) {
    var o
    try { o = JSON.parse(lines[i]) } catch (e) { continue }
    var t = o && o.type
    if (t === "turn_ended") return "idle"
    if (t === "permission_requested") return "blocked"
    if (t === "permission_resolved" || t === "turn_started" || t === "phase_changed" || t === "tool_started"
        || t === "tool_completed" || t === "loop_started" || t === "first_token") return "working"
  }
  return ""
}

// The command a blocked Grok asks to run: the last tool_call in the end of
// updates.jsonl.
function grokRequest(tail) {
  if (typeof tail !== "string" || tail === "") return ""
  var lines = tail.split("\n")
  for (var i = lines.length - 1; i >= 0; i--) {
    if (lines[i].indexOf("\"tool_call\"") < 0) continue
    var o
    try { o = JSON.parse(lines[i]) } catch (e) { continue }
    var u = o && o.params && o.params.update
    if (!u || u.sessionUpdate !== "tool_call") continue
    var inp = u.rawInput && typeof u.rawInput === "object" ? u.rawInput : {}
    if (typeof inp.command === "string" && inp.command !== "") return clean("Run: " + inp.command)
    return u.title ? clean("Use " + u.title, 80) : ""
  }
  return ""
}

// A JSON object from a file's text, or null when it isn't one (caught
// mid-rewrite, or broken): the caller keeps what it had.
function jsonObject(text) {
  if (typeof text !== "string" || text === "" || text.length > 262144) return null
  try { var d = JSON.parse(text); return d && typeof d === "object" && !Array.isArray(d) ? d : null } catch (e) { return null }
}

function readJson(text) {
  if (typeof text !== "string" || text === "" || text.length > 262144) return {}
  try { var d = JSON.parse(text); return d && typeof d === "object" && !Array.isArray(d) ? d : {} } catch (e) { return {} }
}

// A Grok session's title (summary.json): its generated title.
function grokTitle(summaryText) {
  var s = readJson(summaryText)
  return clean(s.generated_title || s.session_summary || "")
}

// summary.json + prompt_context.json + signals.json -> { model, effort,
// percent } (exact: Grok records the window), or null.
function grokDetails(summaryText, promptText, signalsText) {
  var s = readJson(summaryText), p = readJson(promptText), g = readJson(signalsText)
  if (typeof s.current_model_id !== "string") return null
  var label = typeof p.system_prompt_label === "string" && p.system_prompt_label ? p.system_prompt_label : s.current_model_id
  return { model: clean(label, 30), effort: clean(s.reasoning_effort, 12), percent: percentOf(g.contextTokensUsed, g.contextWindowTokens) }
}

function percentOf(used, window) {
  var u = Number(used), w = Number(window)
  if (!isFinite(u) || !isFinite(w) || w <= 0 || u < 0) return ""
  return Math.min(100, Math.round(u / w * 100)) + "%"
}

// ----------------------------------------------------------------- Codex
//
// Codex keeps no registry of open sessions (its app-server daemon outlives
// the TUI and keeps every thread's lock), so a Codex outside Herdr is found
// by its terminal title, which Hyprland pushes as window title events. Found
// live, Codex 0.173:
//   working  "<braille spinner> <thread name> | <folder>"
//   blocked  "[ . ] Action Required | <thread name> | <folder>"
//   idle     "<thread name> | <folder>"   (only if the name is a known thread)

// A window title -> { status, name, folder } or null.
function codexTitle(title, knownNames) {
  if (typeof title !== "string" || title.length > 400) return null
  var m = /^\[[^\]]{0,6}\] Action Required \| (.+) \| ([^|\/]+)$/.exec(title)
  if (m) return { status: "blocked", name: clean(m[1]), folder: clean(m[2], 60) }
  m = /^[\u2800-\u28ff] (.+) \| ([^|\/]+)$/.exec(title)
  if (m) return { status: "working", name: clean(m[1]), folder: clean(m[2], 60) }
  m = /^([^|]+) \| ([^|\/]+)$/.exec(title)
  if (m && knownNames && Object.prototype.hasOwnProperty.call(knownNames, clean(m[1]))) return { status: "idle", name: clean(m[1]), folder: clean(m[2], 60) }
  return null
}

// session_index.jsonl -> { thread name: thread id } (the latest wins).
function codexIndex(text) {
  var out = {}
  if (typeof text !== "string") return out
  var lines = text.split("\n")
  for (var i = 0; i < lines.length; i++) {
    var o
    try { o = JSON.parse(lines[i]) } catch (e) { continue }
    if (o && isUuid(o.id) && typeof o.thread_name === "string" && clean(o.thread_name) !== "") out[clean(o.thread_name)] = o.id.toLowerCase()
  }
  return out
}

// A Codex thread id (UUIDv7) -> the folder of its rollout under sessions/,
// "YYYY/MM/DD" in local time (the id starts with its creation time in ms).
function codexDayFolder(id) {
  if (!isUuid(id)) return ""
  var ms = parseInt(id.replace(/-/g, "").slice(0, 12), 16)
  if (!isFinite(ms) || ms <= 0) return ""
  var d = new Date(ms)
  function two(n) { return (n < 10 ? "0" : "") + n }
  return d.getFullYear() + "/" + two(d.getMonth() + 1) + "/" + two(d.getDate())
}

// models_cache.json -> { slug: { name, effort } }.
function codexCatalog(text) {
  var d = readJsonBig(text), out = {}
  ;(Array.isArray(d.models) ? d.models : []).slice(0, 200).forEach(function(m) {
    if (m && typeof m.slug === "string") out[m.slug] = { name: clean(m.display_name || m.slug, 30), effort: clean(m.default_reasoning_level, 12) }
  })
  return out
}
function readJsonBig(text) {
  if (typeof text !== "string" || text === "" || text.length > 4194304) return {}
  try { var d = JSON.parse(text); return d && typeof d === "object" ? d : {} } catch (e) { return {} }
}

// The end of a Codex rollout -> { model, effort, percent } or null: the last
// turn's model and effort (none: the model's default), the last token count
// against its window.
function codexDetails(tail, catalog) {
  if (typeof tail !== "string" || tail === "") return null
  var lines = tail.split("\n"), model = null, effort = null, used = null, window = null, turn = false, tokens = false
  for (var i = lines.length - 1; i >= 0 && !(turn && tokens); i--) {
    if (lines[i].indexOf("\"turn_context\"") < 0 && lines[i].indexOf("\"token_count\"") < 0) continue
    var o
    try { o = JSON.parse(lines[i]) } catch (e) { continue }
    var p = o && o.payload && typeof o.payload === "object" ? o.payload : {}
    if (!turn && o.type === "turn_context") { model = p.model; effort = p.effort || p.reasoning_effort; turn = true }
    else if (!tokens && o.type === "event_msg" && p.type === "token_count") {
      var info = p.info && typeof p.info === "object" ? p.info : {}
      var last = info.last_token_usage && typeof info.last_token_usage === "object" ? info.last_token_usage : {}
      used = last.total_tokens; window = info.model_context_window; tokens = true
    }
  }
  if (typeof model !== "string") return null
  var entry = (catalog || {})[model] || {}
  return { model: clean(entry.name || model, 30), effort: clean(effort || entry.effort || "", 12), percent: percentOf(used, window) }
}

// ------------------------------------------------------- is it in view?

// Which windows count as in view (the seenWhen setting): "focused" is only
// the active window; "visible" (the default, as Herdr counts its shown tab
// seen) is also every window on a workspace shown on its monitor, unless a
// fullscreen window covers that workspace. `wins`, from Hyprland's own state:
// [{ address, active, shown (its workspace is shown on its monitor), covered
// (that workspace has a fullscreen window) }]. -> address -> true.
function visibleWindows(wins, mode) {
  var out = {}
  ;(wins || []).forEach(function(w) {
    if (!w || typeof w.address !== "string" || w.address === "") return
    if (w.active === true || (mode !== "focused" && w.shown === true && w.covered !== true)) out[w.address] = true
  })
  return out
}

// One window as visibleWindows needs it, from Hyprland's and the Wayland
// toplevel's state: shown when its workspace is shown on its monitor and it
// isn't minimized; covered when a fullscreen window shares its workspace and
// it isn't that window (Hyprland's maximize is a fullscreen mode too).
function windowRecord(w) {
  var own = w.fullscreen === true || w.maximized === true
  return { address: w.address, active: w.active === true,
           shown: w.workspaceShown === true && w.minimized !== true,
           covered: w.workspaceHasFullscreen === true && !own }
}

// Is the agent in view: true, false, or null (can't tell)? One rule for every
// source: a window the jump would focus is in view, and for a Herdr agent,
// it's in the tab Herdr shows (`shown`, kept current by Herdr's tab.focused
// events). `ctx` (the service's):
//   visible  window address -> true: in view now (visibleWindows)
//   titles   window address -> its title, now
//   mapped   the windows below were looked up at least once
//   clients  Herdr session name ("" = default) -> windows of its attached
//            clients (`overherd-jump where`, kept between lookups)
//   pids     pid -> { windows }: the windows its terminal owns (the same)
function onScreenOf(a, ctx) {
  var c = ctx || {}
  if (!a) return false
  var vis = c.visible || {}, t = c.titles || {}
  var inView = function(w) { return vis[w] === true }
  if (a.source === "codex") return inView(a.address)
  if (a.source === "herdr") {
    if (a.shown !== true) return false              // Herdr shows another tab
    if (!c.mapped) return null
    var wins = own(c.clients, a.session || "")
    if (!Array.isArray(wins)) wins = []
    // A terminal that keeps several windows in one process: Herdr's is the
    // one with Herdr's own title.
    if (wins.length > 1) {
      var named = wins.filter(function(w) { return herdrTitleShows(t[w], a.workspace) })
      if (!named.length) return wins.some(inView) ? null : false
      wins = named
    }
    return wins.some(inView)
  }
  if (!c.mapped) return null
  var info = (c.pids || {})[String(a.pid)]
  if (!info) return null                            // newer than the last lookup
  var ws = Array.isArray(info.windows) ? info.windows : []
  if (ws.length === 0) return null                  // no window of its own (tmux, zellij): can't tell
  // One terminal, several windows (a single-instance terminal): the one that
  // shows the agent's own title.
  if (ws.length > 1) {
    var mine = ws.filter(function(w) { return titleShows(t[w] || "", a.title) })
    if (!mine.length) return ws.some(inView) ? null : false
    ws = mine
  }
  return ws.some(inView)
}

// Does the answer depend on the windows `where` looks up? Not for Codex (its
// window is known) or a Herdr agent in a tab Herdr isn't showing.
function needsWindows(a) {
  return !!a && a.source !== "codex" && !(a.source === "herdr" && a.shown !== true)
}

// The first n characters (whole characters: never half of a surrogate pair).
function firstChars(s, n) { return Array.from(String(s || "")).slice(0, n).join("") }

// Does a window title show this agent? Claude and Grok put their own title
// in the terminal title (Grok shortens it with "…"); a spinner may lead.
function titleShows(windowTitle, agentTitle) {
  if (typeof windowTitle !== "string" || typeof agentTitle !== "string" || agentTitle.length < 4) return false
  return windowTitle.indexOf(firstChars(agentTitle, 24)) >= 0
}

// Herdr titles its window "<hostname>: <workspace>" by default (its
// ui.window_title). A shell window that only mentions the workspace (say,
// "~/Work" for workspace "Work") isn't Herdr's. bin/overherd-jump matches the
// same way.
function herdrTitleShows(title, label) {
  if (typeof title !== "string" || typeof label !== "string" || label === "") return false
  return title === label || title.slice(-(label.length + 2)) === ": " + label
}

// ------------------------------------------------------------------ names

function cap(s) { s = String(s || ""); return s ? s.charAt(0).toUpperCase() + s.slice(1) : "" }

// The folder a session runs in, short: its last part, "~" for home.
function folderName(cwd, home) {
  var s = String(cwd || "").replace(/\/+$/, "")
  if (s === "") return ""
  if (home && s === String(home).replace(/\/+$/, "")) return "~"
  return clean(baseName(s), 60)
}

// Where an agent runs: Herdr's workspace and tab ("Tracery · Dev 4"); for a
// Claude session outside Herdr, its folder.
function placeName(a, home) {
  if (!a) return ""
  if (a.source !== "herdr") return (folderName(a.cwd, home) || a.folder || cap(a.agent)) + " · outside Herdr"
  return [a.workspace, a.tab].filter(function(x) { return x }).join(" · ") || cap(a.agent)
}

// Is the agent named by its own title? Yes, unless it has none yet, or it
// runs in Herdr and the herdrNames setting asks for Herdr's names (a Claude
// outside Herdr has no better name than its title).
function usesTitle(a, o) {
  return !!(a && a.title) && !((o || {}).herdrNames === true && a.source === "herdr")
}

// What a row shows. opts: { herdrNames (the setting), details (the row's
// detailsLine), home }.
//   name: the agent's own title (Herdr's terminal title; Claude's own title
//         for a session outside Herdr), or where it runs (Herdr's workspace
//         and tab with herdrNames on; the place when there's no title yet).
//   line: under the name. Blocked: what it's waiting on. Else the place when
//         the name is a title, or the details when the name is the place.
//   side: the details, when the line isn't already showing them.
function rowText(a, opts) {
  var o = opts || {}
  if (!a) return { name: "", line: "", side: "" }
  var place = placeName(a, o.home)
  var titled = usesTitle(a, o)
  var det = o.details || ""
  var done = a.status === "done" ? "Finished · " : ""
  if (a.status === "blocked")
    return { name: titled ? a.title : place, line: a.request || (a.waitingFor ? cap(a.waitingFor) : "Needs you"), side: det }
  if (titled) return { name: a.title, line: done + place, side: det }
  return { name: place, line: done + (det || cap(a.agent)), side: "" }
}

// A notification's headline and text for an agent newly blocked or done.
// A notification's text. Notifications stay in Omarchy's history, so a
// "needs you" one says the kind of wait and where the agent runs, not what
// it asks (a command can hold a secret): the request itself only with
// opts.notifyRequests (the notifications' "With what the agent asks" setting,
// off by default; the marketplace's reviewer, #15528, #17307).
function notifyText(a, kind, opts) {
  var o = opts || {}
  var r = rowText(a, o)
  var other = usesTitle(a, o) ? placeName(a, o.home) : (o.details || cap(a && a.agent))
  if (kind === "blocked") {
    if (o.notifyRequests === true && a && a.request) return { head: r.name + " needs you", body: a.request }
    var wait = a && a.waitingFor ? cap(a.waitingFor) : "Waiting for you"
    return { head: r.name + " needs you", body: other ? wait + " · " + other : wait }
  }
  return { head: r.name + " finished", body: other }
}

// Send a toast for this agent's new status? `shown`: onScreenOf's answer once
// the facts are in (null, still can't tell: tell anyway, better than
// silence). Not when that kind is switched off or the agent is in view. One
// "finished" per agent until it's been seen (`told`: an agent woken by
// background jobs finishes again and again). Needs-you always tells, except
// for a Codex row: it's known only by a window title, which any program can
// set, so one until seen (a title flipping can't flood).
function toastDecision(a, status, settings, shown, told) {
  var s = settings || {}
  if (!a || shown === true) return false
  if (status === "blocked") return s.notifyBlocked === true && !(told === true && a.source === "codex")
  if (status === "done") return s.notifyDone === true && told !== true
  return false
}

// CodexWindows' rows from Hyprland's windows: a title that is Codex's
// (codexTitle). Any program can set its window's title, so a window can pose
// as Codex: it gets a row and its toast jumps to that window, nothing more.
function codexWindowsOf(tops, names) {
  var list = []
  ;(tops || []).forEach(function(t) {
    if (!t || list.length >= 50) return
    var c = codexTitle(String(t.title || ""), names)
    if (!c) return
    var addr = String(t.address || "")
    if (addr.indexOf("0x") !== 0) addr = "0x" + addr
    if (!/^0x[0-9a-fA-F]{1,16}$/.test(addr)) return
    list.push({ address: addr, status: c.status, name: c.name, folder: c.folder,
                threadId: names && Object.prototype.hasOwnProperty.call(names, c.name) ? names[c.name] : "" })
  })
  list.sort(function(a, b) { return a.address < b.address ? -1 : (a.address > b.address ? 1 : 0) })
  return list
}

// What reaches omarchy-notification-send. Omarchy renders a toast's body as
// markup: it decodes entities first (so escaping comes undone), keeps
// <a href> links and links bare URLs. So the text is defanged, not escaped:
// lookalike characters for < > &, and a word joiner inside "://", leave it
// nothing to render. A headline or body that starts like an option
// (`--app-name=...`) would be read as one: they never start with "-".
function toastText(n) {
  function defang(x) {
    return String(x || "").replace(/</g, "\u2039").replace(/>/g, "\u203a").replace(/&/g, "\uff06")
      .replace(/:\/\//g, ":\u2060//")
  }
  function lead(x) { return x.charAt(0) === "-" ? "\u2009" + x : x }
  return { head: lead(defang(n && n.head)), body: lead(defang(n && n.body)) }
}

// ------------------------------------------------------------- the merge

// Herdr's agents plus Claude's sessions -> one list. A Claude session Herdr
// already reports (same session id) adds its wait details to that agent;
// the rest are Claude sessions outside Herdr. `requests` maps session id ->
// the pending request text; `titles` session id -> Claude's own title (read
// from the transcript; Herdr's agents have their terminal title instead).
// `grok`: GrokSessions' sessions (those Herdr also reports, by session id,
// are Herdr's rows); `codex`: CodexWindows' windows (outside Herdr by
// construction: a Codex in Herdr titles Herdr's pane, not a window).
// (A Claude or Grok in Herdr is joined by the session id Herdr reports,
// which needs Herdr's own integration for that agent: the README says so.)
function mergeAgents(herdr, claude, requests, titles, grok, codex) {
  var bySid = {}
  ;(claude || []).forEach(function(s) { if (s && s.sessionId) bySid[s.sessionId] = s })
  var used = {}
  var out = (herdr || []).map(function(a) {
    var r = shallow(a)
    var s = a.sessionId ? bySid[a.sessionId] : null
    if (s) {
      used[s.sessionId] = true
      r.pid = s.pid
      r.waitingFor = s.waitingFor
      // Herdr's own state wins (it knows done-vs-idle); a Claude wait it
      // hasn't caught yet still counts.
      if (s.status === "waiting" && (r.status === "working" || r.status === "idle" || r.status === "unknown")) r.status = "blocked"
    }
    r.request = r.sessionId && requests && requests[r.sessionId] && r.status === "blocked" ? requests[r.sessionId] : ""
    return r
  })
  ;(claude || []).forEach(function(s) {
    if (!s || used[s.sessionId]) return
    out.push({
      key: "claude/" + s.sessionId,
      source: "claude",
      session: "",
      paneId: "",
      workspace: "",
      tab: "",
      agent: "claude",
      status: s.status === "waiting" ? "blocked" : (s.status === "busy" ? "working" : "idle"),
      title: (titles && titles[s.sessionId]) || s.givenName,
      sessionId: s.sessionId,
      cwd: s.cwd,
      tokens: {},
      pid: s.pid,
      waitingFor: s.waitingFor,
      request: s.status === "waiting" && requests && requests[s.sessionId] ? requests[s.sessionId] : ""
    })
  })
  var herdrSids = {}
  ;(herdr || []).forEach(function(a) { if (a.sessionId) herdrSids[a.sessionId] = true })
  ;(grok || []).forEach(function(g) {
    if (!g || herdrSids[String(g.sessionId).toLowerCase()]) return
    out.push({
      key: "grok/" + g.sessionId, source: "grok", session: "", paneId: "", workspace: "", tab: "", agent: "grok",
      status: g.status === "working" || g.status === "blocked" || g.status === "idle" ? g.status : "unknown",
      title: clean(g.title), sessionId: String(g.sessionId).toLowerCase(), cwd: g.cwd, tokens: {},
      pid: g.pid, waitingFor: g.status === "blocked" ? "permission prompt" : "", request: g.status === "blocked" ? clean(g.request) : ""
    })
  })
  ;(codex || []).forEach(function(w) {
    if (!w) return
    out.push({
      key: "codex/" + w.address, source: "codex", session: "", paneId: "", workspace: "", tab: "", agent: "codex",
      status: w.status, title: clean(w.name), folder: w.folder, address: w.address, sessionId: w.threadId || "",
      tokens: {}, waitingFor: w.status === "blocked" ? "action required" : "", request: ""
    })
  })
  return out
}

function shallow(o) { var r = {}; for (var k in o) r[k] = o[k]; return r }

// One merge's decisions, in one place: what's finished and not seen, what's
// been told, what waits for the windows, and which toasts to send. The rule:
// an agent is seen when it's in view (onScreenOf); seeing clears its
// "finished" mark and `told` together.
//   state   { raw: key -> each agent's own status at the last merge,
//             unseen: key -> true (finished while not in view),
//             told: key -> true (a toast went out; see toastDecision),
//             pending: key -> { status, raw, since } (waiting for the windows) }
//   list    the merged agents, with their own statuses
//   facts   onScreenOf's
//   looked  when the last finished window lookup started (ms). A decision
//           whose answer needs the windows waits for a lookup that started
//           at or after it (they can change: Herdr opened), up to waitMs, then
//           takes the windows last looked up.
// Working -> idle is a finish: marked finished if not in view (Herdr
// finishes its shown tab's agent as idle when no client is attached, so this
// covers Herdr too; one finishing idle outside the shown tab was seen in
// another Herdr window). Can't tell is never "not in view": no mark. A change to
// blocked, or to Herdr's own done, is a toast. Seen: in view, or Herdr's own
// done turning idle (Herdr marked it seen). A mark also ends when the agent
// works again. Returns { raw, unseen, told, pending, toasts: [{ key, status }],
// ask: [keys that started waiting] }.
// A jump to the agent: seen at once. Its mark, `told` and a decision still
// waiting for the windows all go (the user is looking at it by the time the
// lookup answers). Returns { unseen, told, pending } without the key.
function jumpSeen(state, key) {
  var st = state || {}, out = { unseen: {}, told: {}, pending: {} }
  ;["unseen", "told", "pending"].forEach(function(f) {
    var src = st[f] || {}
    for (var k in src) if (k !== key) out[f][k] = src[k]
  })
  return out
}

function step(state, list, facts, looked, now, settings, waitMs) {
  var st = state || {}, lastRaw = st.raw || {}
  var limit = waitMs || 10000
  var byKey = {}, raw = {}
  ;(list || []).forEach(function(a) { if (a && a.key) { byKey[a.key] = a; raw[a.key] = a.status } })
  var unseen = {}, told = {}, pending = {}, toasts = [], ask = []
  var k
  for (k in (st.unseen || {})) if (raw[k] === "idle") unseen[k] = true
  for (k in (st.told || {})) if (byKey[k]) told[k] = true
  var waiting = {}
  for (k in (st.pending || {})) if (raw[k] === st.pending[k].raw) waiting[k] = st.pending[k]
  for (k in raw) {
    var was = lastRaw[k], s = raw[k]
    if (was === undefined || was === s) continue       // new to us, or unchanged
    // (What was in view then is kept: the user saw it happen or didn't,
    // whatever they look at by the time the windows are known.)
    if (was === "working" && s === "idle") waiting[k] = { status: "done", raw: s, since: now, visible: (facts || {}).visible || {} }
    else if (s === "blocked" || s === "done") waiting[k] = { status: s, raw: s, since: now, visible: (facts || {}).visible || {} }
  }
  for (k in waiting) {
    var w = waiting[k], a = byKey[k]
    if (needsWindows(a) && looked < w.since && now - w.since < limit) {
      pending[k] = w
      if (w.since === now) ask.push(k)
      continue
    }
    var then = facts
    if (w.visible) { then = shallow(facts || {}); then.visible = w.visible }
    var shown = onScreenOf(a, then)
    var finish = w.raw === "idle"
    if (finish && shown !== false) continue            // in view, or can't tell
    // Herdr finishes as idle only what a client shows: one outside the tab we
    // know as shown is in another Herdr window's tab (each client has its own).
    if (finish && a.source === "herdr" && a.shown !== true) continue
    if (finish) unseen[k] = true
    if (toastDecision(a, w.status, settings, shown, told[k] === true)) {
      toasts.push({ key: k, status: w.status })
      if (w.status === "done" || a.source === "codex") told[k] = true
    }
  }
  for (k in byKey) {
    if (!unseen[k] && !told[k]) continue
    if (onScreenOf(byKey[k], facts) === true || (lastRaw[k] === "done" && raw[k] === "idle")) { delete unseen[k]; delete told[k] }
  }
  return { raw: raw, unseen: unseen, told: told, pending: pending, toasts: toasts, ask: ask }
}

// ------------------------------------------------------- order and counts

var RANK = { blocked: 0, done: 1, working: 2, idle: 3, unknown: 4 }

// Needs-you first (blocked, then finished-unseen), then working, then idle;
// within a group, whoever has waited longest first (`since` maps key ->
// when the agent entered its state, ms).
function sortAgents(list, since) {
  var s = since || {}
  return list.slice().sort(function(a, b) {
    var r = RANK[a.status] - RANK[b.status]
    if (r !== 0) return r
    var ta = s[a.key] || 0, tb = s[b.key] || 0
    if (ta !== tb) return ta - tb
    return a.key < b.key ? -1 : (a.key > b.key ? 1 : 0)
  })
}

function counts(list) {
  var c = { needs: 0, blocked: 0, done: 0, working: 0, idle: 0, unknown: 0, total: 0 }
  ;(list || []).forEach(function(a) {
    c[a.status] = (c[a.status] || 0) + 1
    c.total++
  })
  c.needs = c.blocked + c.done
  return c
}

// The most urgent agent (what "go to whoever needs me most" jumps to), or
// null when nobody needs you.
function mostUrgent(list, since) {
  var sorted = sortAgents(list || [], since)
  return sorted.length && (sorted[0].status === "blocked" || sorted[0].status === "done") ? sorted[0] : null
}

// ------------------------------------------------------------------ usage

// Is Omarchy's own Agents widget (omarchy.agents) on a bar? shell.json's bar
// layout, not a text match (the id can appear elsewhere, a disabled list).
// Is Omarchy's Agents widget on the bar? true / false, or null when
// shell.json can't tell (not JSON, no bar section: Omarchy then uses its
// default bar, which has the widget).
function builtinAgentsOnBar(text) {
  var d
  try { d = JSON.parse(text) } catch (e) { return null }
  if (!d || typeof d !== "object" || !d.bar || typeof d.bar !== "object") return null
  function has(o, depth) {
    if (!o || typeof o !== "object" || depth > 8) return false
    if (Array.isArray(o)) return o.some(function(x) { return has(x, depth + 1) })
    if (o.id === "omarchy.agents") return true
    for (var k in o) if (has(o[k], depth + 1)) return true
    return false
  }
  return has(d.bar, 0)
}

// The providers switched off in Omarchy's Agents widget (its settings, in
// its bar entry or its top-level plugin entry in shell.json), for the
// updater's --except as the widget passes them. Ids only (an option-like or
// odd name is left out, never passed on).
function builtinAgentsExcept(text) {
  var d
  try { d = JSON.parse(text) } catch (e) { return [] }
  var out = []
  function take(entry) {
    if (!entry || typeof entry !== "object" || entry.id !== "omarchy.agents") return
    var p = entry.providers
    if (!p || typeof p !== "object" || Array.isArray(p)) return
    Object.keys(p).forEach(function(id) {
      if (p[id] && p[id].enabled === false && /^[a-z0-9][a-z0-9_-]{0,31}$/.test(id) && out.indexOf(id) < 0) out.push(id)
    })
  }
  function walk(o, depth) {
    if (!o || typeof o !== "object" || depth > 8) return
    if (Array.isArray(o)) { o.forEach(function(x) { walk(x, depth + 1) }); return }
    take(o)
    for (var k in o) if (Object.prototype.hasOwnProperty.call(o, k)) walk(o[k], depth + 1)
  }
  if (d && typeof d === "object") { walk(d.bar, 0); walk(d.plugins, 0) }
  return out.sort()
}

// `herdr session list --json`'s sessions, or null when the reply isn't a
// list of them (an error object parses too: it isn't "no sessions").
// At most this many Herdr sessions are followed (each is two sockets and a
// snapshot run): the rest of a longer list is left out, never the list.
var MAX_HERDR_SESSIONS = 64
function herdrSessionList(text) {
  var d
  try { d = JSON.parse(text) } catch (e) { return null }
  return d && typeof d === "object" && Array.isArray(d.sessions) ? d.sessions.slice(0, MAX_HERDR_SESSIONS) : null
}

// One Omarchy usage record -> compact bars. `percent` in a record is a
// fraction of the allowance used (0..1), as Omarchy's own panel reads it.
// Limits sharing a reset time are
// one bar; the first is the bar, the rest (a model-scoped allowance on the
// same clock) are ticks on it, as Omarchy's own Agents panel draws them.
function usageBars(record, now) {
  if (!record || record.schemaVersion !== 1 || record.ready !== true || !Array.isArray(record.limits)) return []
  var bars = []
  var byReset = {}
  var t = typeof now === "number" ? now : Date.now()
  record.limits.slice(0, 8).forEach(function(l) {
    if (!l || typeof l.percent !== "number" || !isFinite(l.percent)) return
    var pct = Math.max(0, Math.min(1, l.percent))
    var reset = typeof l.resetsAt === "string" ? l.resetsAt : ""
    // Past its reset the limit has started over: 0 until the next update, as
    // Omarchy's own panel shows it.
    var at = reset !== "" ? Date.parse(reset) : NaN
    if (isFinite(at) && at <= t) pct = 0
    var slot = reset !== "" ? byReset[reset] : undefined
    if (slot !== undefined) {
      bars[slot].ticks.push({ label: clean(l.label, 40), percent: pct })
      return
    }
    if (reset !== "") byReset[reset] = bars.length
    bars.push({ label: clean(l.label, 40), percent: pct, resetsAt: reset, ticks: [] })
  })
  var stale = record.limitsStale === true
  bars.forEach(function(b) { b.stale = stale })
  return bars
}

// A usage percentage for reading, not drawing: whole when it is, else one
// decimal (95.5% and 99% read apart; the bar can't show it).
function percentText(p) {
  var v = Math.round(Math.max(0, Math.min(1, Number(p) || 0)) * 1000) / 10
  return (v === Math.round(v) ? String(v) : v.toFixed(1)) + "%"
}

// A usage bar's tooltip: whose limit, its exact use, when it resets (or that
// the record is stale), and the other limits drawn as ticks on it. `until`
// is the time left as the row shows it ("2d 1h"), or "".
function usageTip(name, bar, until) {
  if (!bar) return ""
  var who = clean(name, 30)
  var lines = [(who ? who + " · " : "") + clean(bar.label, 40) + ": " + percentText(bar.percent) + " used"]
  if (bar.stale) lines.push("Not updated lately (stale)")
  else if (until) lines.push("Resets in " + until)
  ;(bar.ticks || []).forEach(function(t) { if (t) lines.push(clean(t.label, 40) + ": " + percentText(t.percent) + " used") })
  return lines.join("\n")
}

// Should the usage updater run every 3 minutes instead of 15? Omarchy's own
// Agents widget does only while a provider with several accounts has its
// active one near the switch threshold (within 15 points, 80% at the default
// 95%): a single account gains nothing from it, and Anthropic refuses limit
// probes much more often than that. The same rule, from one usage record.
function nearAccountSwitch(record) {
  if (!record || !Array.isArray(record.accounts) || record.accounts.length < 2) return false
  var limits = Array.isArray(record.limits) ? record.limits : []
  var threshold = Number(record.accountSwitch && record.accountSwitch.threshold || 95)
  var from = Math.min(0.8, (threshold - 15) / 100)
  return limits.some(function(l) { return Number(l && l.percent) >= from })
}
