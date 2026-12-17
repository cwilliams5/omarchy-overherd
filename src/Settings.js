// Overherd's settings file (~/.config/omarchy/overherd.json): pure functions,
// tested in node (tests/settings.test.js). The rules (omarchy-plugin skill,
// settings.md): keys we don't know are kept so a save never drops them; a bad
// value falls back to that key's default and is reported; any problem pauses
// saving; broken at start-up, run on safe defaults that switch nothing on.

var DEFAULTS = {
  notifyBlocked: true,       // a toast when an agent starts waiting on you
  notifyDone: true,          // a toast when an agent finishes while you're elsewhere
  notifyRequests: false,     // a "needs you" toast shows the command or question itself (they stay in Omarchy's history)
  seenWhen: "visible",       // an agent counts as seen when its window is: visible (on a shown workspace) / focused
  readTranscripts: true,     // read the end of agents' transcripts / session files at all (the waiting request, outside-Herdr titles, details); off: never
  showRequests: true,        // read the waiting request from the session's transcript
  showUsage: true,           // compact usage bars in the panel
  usageAgents: [],           // which agents' usage to show; [] = every one with limits
  refreshUsage: "never",     // run Omarchy's usage updater (it asks each provider with its stored sign-in): never (default: opt-in, #18161) / auto (only if its widget isn't on the bar) / always
  showWorking: true,         // with nobody waiting, the bar shows how many agents are working
  herdrNames: false,         // Herdr agents named by workspace and tab, not their own title (others keep their title)
  details: "transcripts"     // model and context on rows: off / earmark (only what Earmark reports) / transcripts (read them while the panel is open)
}

// Broken at start-up: nothing good read yet. Run without anything that acts
// on the user's behalf or reads more than the bare state.
var SAFE = {
  notifyBlocked: false,
  notifyDone: false,
  notifyRequests: false,
  seenWhen: "visible",
  readTranscripts: false,
  showRequests: false,
  showUsage: true,
  usageAgents: [],
  refreshUsage: "never",
  showWorking: true,
  herdrNames: false,
  details: "earmark"
}

var DETAILS = ["off", "earmark", "transcripts"]
var REFRESH = ["auto", "always", "never"]
var SEEN = ["visible", "focused"]

// A key Overherd knows (its own: not "constructor" or "toString", which every
// object answers to).
function known(k) { return Object.prototype.hasOwnProperty.call(DEFAULTS, k) }

// Set a key as the object's own, whatever it's called: plain assignment to
// "__proto__" would change the object's prototype instead of keeping the key.
function put(o, k, v) { Object.defineProperty(o, k, { value: v, enumerable: true, writable: true, configurable: true }) }

function copy(o) { return JSON.parse(JSON.stringify(o)) }

function defaults() { return copy(DEFAULTS) }
function safe() { return copy(SAFE) }

// text -> { settings, extra (unknown keys, kept), present (the known keys
// the file sets), problems }. An absent file (text === null) is the
// defaults with no problem.
function parse(text) {
  var out = { settings: defaults(), extra: {}, present: [], problems: [] }
  if (text === null || text === undefined) return out
  if (String(text).trim() === "") { out.problems.push("the file is empty"); return out }
  var data
  try { data = JSON.parse(text) } catch (e) { out.problems.push("not valid JSON"); return out }
  if (!data || typeof data !== "object" || Array.isArray(data)) { out.problems.push("not a JSON object"); return out }
  for (var k in data) {
    if (!known(k)) { put(out.extra, k, data[k]); continue }
    var v = data[k], ok = false
    if (typeof DEFAULTS[k] === "boolean") ok = typeof v === "boolean"
    else if (k === "refreshUsage") ok = REFRESH.indexOf(v) >= 0
    else if (k === "details") ok = DETAILS.indexOf(v) >= 0
    else if (k === "seenWhen") ok = SEEN.indexOf(v) >= 0
    // Agent ids go to Omarchy's updater as arguments: never one that starts
    // like an option.
    else if (k === "usageAgents") ok = Array.isArray(v) && v.length <= 50 && v.every(function(s) { return typeof s === "string" && /^[a-z0-9][a-z0-9_-]{0,31}$/.test(s) })
    if (ok) { out.settings[k] = copy(v); out.present.push(k) }
    else out.problems.push(k + ": not a valid value (using " + JSON.stringify(DEFAULTS[k]) + ")")
  }
  return out
}

// The file's text read (null = no file) -> what the service runs on. A
// broken file keeps what was last read well; at start-up (nothing read
// well yet) it runs on the safe defaults, never on full ones.
// Returns { settings, extra, present, error, read }.
function apply(text, current, currentExtra, readBefore) {
  var r = parse(text)
  if (r.problems.length)
    return { settings: readBefore ? current : safe(), extra: currentExtra || {}, present: [], error: r.problems.join("; "), read: !!readBefore }
  return { settings: r.settings, extra: r.extra, present: r.present, error: "", read: true }
}

// A file that can't be read at all (over the size cap): the same as a
// broken one, without reading it.
function problem(msg, current, currentExtra, readBefore) {
  return { settings: readBefore ? current : safe(), extra: currentExtra || {}, error: String(msg), read: !!readBefore }
}

// What a save writes: the settings that differ from the defaults, and those
// the file already set (a value written out at its default stays written:
// it's the user's choice, whatever a later default), plus the unknown keys
// as they were, in a stable order. Well-formed UTF-16 throughout (QV4's
// JSON.stringify leaves a lone surrogate raw, and Qt's UTF-8 drops it, so the
// bytes written wouldn't be the bytes counted): a lone one written as \uXXXX.
// The UTF-8 bytes a text takes on disk (the settings read is capped in
// bytes; JavaScript counts UTF-16 units). A lone surrogate is written as
// U+FFFD, three bytes.
function byteLength(s) {
  var n = 0
  s = String(s)
  for (var i = 0; i < s.length; i++) {
    var c = s.charCodeAt(i)
    if (c < 0x80) n += 1
    else if (c < 0x800) n += 2
    else if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length && (s.charCodeAt(i + 1) & 0xfc00) === 0xdc00) { n += 4; i++ }
    else n += 3
  }
  return n
}

function serialize(settings, extra, present) {
  var o = {}
  Object.keys(DEFAULTS).forEach(function(k) {
    if (JSON.stringify(settings[k]) !== JSON.stringify(DEFAULTS[k]) || (present || []).indexOf(k) >= 0) o[k] = settings[k]
  })
  Object.keys(extra || {}).sort().forEach(function(k) { if (!Object.prototype.hasOwnProperty.call(o, k)) put(o, k, extra[k]) })
  return wellFormed(JSON.stringify(o, null, 2)) + "\n"
}

// A lone surrogate (only inside a JSON string, where \uXXXX means the same)
// as its escape; pairs as they are.
function wellFormed(s) {
  var out = "", i, c, d
  for (i = 0; i < s.length; i++) {
    c = s.charCodeAt(i)
    if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length && ((d = s.charCodeAt(i + 1)) & 0xfc00) === 0xdc00) { out += s.charAt(i) + s.charAt(i + 1); i++ }
    else if (c >= 0xd800 && c <= 0xdfff) out += "\\u" + ("000" + c.toString(16)).slice(-4)
    else out += s.charAt(i)
  }
  return out
}

// Which file a settings read came from: "<device>:<inode>" (from the
// reader's digest, "<sha256>@<device>:<inode>"); for no file,
// "-@<device>:<inode>", the folder it was missing from (the reader's), or
// "-" with no folder; "" not known. A save goes only into the file the
// settings shown came from (or, shown none, only into that folder).
function fileOf(code, digest) {
  if (code === 3) return /^-@[0-9]+:[0-9]+$/.test(String(digest)) ? String(digest) : "-"
  var m = code === 0 ? /^[0-9a-f]{64}@([0-9]+:[0-9]+)$/.exec(String(digest)) : null
  return m ? m[1] : ""
}

// Apply one change; refuse keys and values parse() wouldn't accept.
function withChange(settings, key, value) {
  if (!known(key)) return null
  var trial = {}
  trial[key] = value
  var r = parse(JSON.stringify(trial))
  if (r.problems.length) return null
  var s = copy(settings)
  s[key] = r.settings[key]
  return s
}
