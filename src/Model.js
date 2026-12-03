// Overherd's logic, free of QML so node can test it (tests/model.test.js).
// Every input here is untrusted: Herdr's replies, Claude's session files and
// transcripts are data, never code or markup. Nothing returned is HTML; the
// QML shows it as plain text.

// ------------------------------------------------------------------ limits

var MAX_TEXT = 200          // longest title / request / label shown
var MAX_AGENTS = 200        // agents kept from one snapshot

// ------------------------------------------------------------- id checks

// Herdr ids look like "w1:p1", "wH:p6", "w2:p2K"; session names are folder
// names. Anything else is refused before it can reach a command line.
function isPaneId(s) { return typeof s === "string" && /^[A-Za-z0-9][A-Za-z0-9:_-]{0,63}$/.test(s) }
function isSessionName(s) { return typeof s === "string" && /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/.test(s) }
function isUuid(s) { return typeof s === "string" && /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/.test(s) }
function isPid(n) { return typeof n === "number" && n === Math.floor(n) && n > 1 && n < 4194304 }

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
function needsSnapshot(name) { return SNAPSHOT_EVENTS.indexOf(eventName(name)) >= 0 }

// The global subscriptions (one connection) and the per-pane status ones.
function lifeSubscriptions() {
  return SNAPSHOT_EVENTS.map(function(t) { return { type: t } })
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
      focused: a.focused === true,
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
// when it's there, else the transcript's model, effort and tokens).
function detailsLine(agent, mode, fromTranscript) {
  if (mode === "off" || !agent) return ""
  var e = earmarkDetails(agent.tokens)
  if (e) return [e.model, e.effort, e.context].filter(function(x) { return x }).join(" · ")
  if (mode !== "transcripts" || !fromTranscript) return ""
  var t = fromTranscript
  return [t.model, t.effort, shortTokens(t.tokens)].filter(function(x) { return x }).join(" · ")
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
  if (a.source === "claude") return (folderName(a.cwd, home) || "Claude") + " · outside Herdr"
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
function notifyText(a, kind, opts) {
  var o = opts || {}
  var r = rowText(a, o)
  var other = usesTitle(a, o) ? placeName(a, o.home) : (o.details || cap(a && a.agent))
  if (kind === "blocked")
    return { head: r.name + " needs you", body: (a && a.request) || (a && a.waitingFor ? cap(a.waitingFor) : "") || other }
  return { head: r.name + " finished", body: other }
}

// ------------------------------------------------------------- the merge

// Herdr's agents plus Claude's sessions -> one list. A Claude session Herdr
// already reports (same session id) adds its wait details to that agent;
// the rest are Claude sessions outside Herdr. `requests` maps session id ->
// the pending request text; `titles` session id -> Claude's own title (read
// from the transcript; Herdr's agents have their terminal title instead).
function mergeAgents(herdr, claude, requests, titles) {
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
      focused: false,
      pid: s.pid,
      waitingFor: s.waitingFor,
      request: s.status === "waiting" && requests && requests[s.sessionId] ? requests[s.sessionId] : ""
    })
  })
  return out
}

function shallow(o) { var r = {}; for (var k in o) r[k] = o[k]; return r }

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

// Status changes that deserve a notification: an agent newly blocked, or
// newly done. `before` / `after` map key -> status.
function transitions(before, after) {
  var out = []
  for (var k in after) {
    var was = before[k], now = after[k]
    if (was === undefined) continue          // new to us: no toast for what was already so
    if (now !== was && (now === "blocked" || now === "done")) out.push({ key: k, status: now })
  }
  return out
}

// ------------------------------------------------------------------ usage

// One Omarchy usage record -> compact bars. `percent` in a record is a
// fraction of the allowance used (0..1), as Omarchy's own panel reads it.
// Limits sharing a reset time are
// one bar; the first is the bar, the rest (a model-scoped allowance on the
// same clock) are ticks on it, as Omarchy's own Agents panel draws them.
function usageBars(record) {
  if (!record || record.schemaVersion !== 1 || record.ready !== true || !Array.isArray(record.limits)) return []
  var bars = []
  var byReset = {}
  record.limits.slice(0, 8).forEach(function(l) {
    if (!l || typeof l.percent !== "number" || !isFinite(l.percent)) return
    var pct = Math.max(0, Math.min(1, l.percent))
    var reset = typeof l.resetsAt === "string" ? l.resetsAt : ""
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
