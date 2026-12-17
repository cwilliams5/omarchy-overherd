#!/usr/bin/env node
// Mutation check: plants each entry of tests/mutations.json, one at a time,
// on a scratch copy of the repo, and expects the named suites to fail. A
// mutant the suites survive is behaviour no test really covers. Modelled on
// Transom's tests/mutate.js.
//
//   node tests/mutate.js            each mutant against the suites it names
//   node tests/mutate.js --all      each mutant against every suite (slow)
//   node tests/mutate.js --confirm  run each kill's suites again: a check
//                                   that doesn't fail twice is FLAKY
//   node tests/mutate.js <name>...  only these mutants
//
// A mutant's suites run fastest first and stop at the first that kills it
// (--confirm and --all run them all). Each suite runs under GNU timeout,
// which signals its whole process group: a hung suite takes its Quickshell
// and Herdr server with it.
//
// Suites: "model", "settings" (node), "jump", "read", "write", "herdr", "claude", "grok",
// "widget" (the sealed shell suites; the QML ones take 30-90 s each). It
// copies only files git knows about (`git add` new files first), runs the
// unmutated suites first and stops if they fail (a red baseline counts every
// mutant as killed), and names the checks that killed each mutant. The
// working copy is never touched.
"use strict"
const fs = require("fs")
const os = require("os")
const path = require("path")
const { execFileSync, spawnSync } = require("child_process")

const repo = path.resolve(__dirname, "..")
const args = process.argv.slice(2)
const all = args.includes("--all")
const confirm = args.includes("--confirm")
const only = args.filter((arg) => !arg.startsWith("--"))
const SUITES = {
  model: ["node", ["tests/model.test.js"]],
  settings: ["node", ["tests/settings.test.js"]],
  jump: ["bash", ["tests/jump.test.sh"]],
  herdr: ["bash", ["tests/herdr-session.test.sh"]],
  claude: ["bash", ["tests/claude-sessions.test.sh"]],
  grok: ["bash", ["tests/grok-sessions.test.sh"]],
  read: ["bash", ["tests/read.test.sh"]],
  write: ["bash", ["tests/write.test.sh"]],
  static: ["bash", ["tests/static.test.sh"]],
  runs: ["bash", ["tests/runs.test.sh"]],
  widget: ["bash", ["tests/widget.test.sh"]],
}
const mutants = JSON.parse(fs.readFileSync(path.join(__dirname, "mutations.json"), "utf8"))
  .filter((mutant) => only.length === 0 || only.includes(mutant.name))

function copyRepo() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "overherd-mutant-"))
  const files = execFileSync("git", ["ls-files", "-z"], { cwd: repo, encoding: "utf8" }).split("\0").filter(Boolean)
  for (const file of files) {
    const from = path.join(repo, file)
    if (!fs.existsSync(from)) continue
    fs.mkdirSync(path.join(dir, path.dirname(file)), { recursive: true })
    fs.copyFileSync(from, path.join(dir, file))
    fs.chmodSync(path.join(dir, file), fs.statSync(from).mode)
  }
  return dir
}

// Whether a file still parses: a mutant that doesn't is "BROKEN", never a
// kill (a test that fails on load proves nothing about the behaviour).
function parses(file) {
  const ext = path.extname(file)
  if (ext === ".json") {
    try { JSON.parse(fs.readFileSync(file, "utf8")); return true } catch (error) { return false }
  }
  if (ext === ".js") return spawnSync("node", ["--check", file]).status === 0
  if (ext === ".qml") {
    const run = spawnSync("/usr/lib/qt6/bin/qmllint", ["--bare", file], { encoding: "utf8" })
    return !/\[syntax\]/.test((run.stdout || "") + (run.stderr || ""))
  }
  if (/python/.test(fs.readFileSync(file, "utf8").split("\n")[0])) return spawnSync("python3", ["-I", "-m", "py_compile", file]).status === 0
  return spawnSync("bash", ["-n", file]).status === 0
}

// Runs the named suites in dir: { passed, failures: [names of failed checks] }.
const ORDER = ["static", "model", "settings", "read", "write", "jump", "grok", "claude", "herdr", "widget"]
function runSuites(dir, names, every) {
  const failures = []
  const sorted = names.slice().sort((a, b) => ORDER.indexOf(a) - ORDER.indexOf(b))
  for (const name of sorted) {
    if (failures.length && !every) break
    const [command, commandArgs] = SUITES[name]
    const run = spawnSync("timeout", ["-k", "15", "600", command].concat(commandArgs), { cwd: dir, encoding: "utf8", timeout: 640000, killSignal: "SIGKILL" })
    const out = (run.stdout || "") + (run.stderr || "")
    let named = 0
    for (const line of out.split("\n")) {
      const match = line.match(/^FAIL (.*)/)
      if (match) { failures.push(name + ": " + match[1].trim()); named++ }
    }
    if (run.status !== 0 && named === 0) failures.push(name + " exited " + run.status + (run.error ? " (" + run.error.message + ")" : "") + (/AssertionError/.test(out) ? " (an assertion)" : ""))
    // A shell suite keeps its scratch folder on failure: remove it.
    for (const line of out.split("\n")) {
      const kept = line.match(/^kept: (\/\S+)$/)
      if (kept && kept[1].startsWith(os.tmpdir() + path.sep) && /\/ovh-[a-z]+\.[A-Za-z0-9]+$/.test(kept[1])) fs.rmSync(kept[1], { recursive: true, force: true })
    }
  }
  return { passed: failures.length === 0, failures }
}

const everything = Object.keys(SUITES)
const wanted = all ? everything : [...new Set(mutants.flatMap((m) => m.suites))]
const baselineDir = copyRepo()
const baseline = runSuites(baselineDir, wanted, true)
fs.rmSync(baselineDir, { recursive: true, force: true })
if (!baseline.passed) {
  console.log("The unmutated suites fail, so no mutant can be judged:\n  " + baseline.failures.join("\n  "))
  process.exit(2)
}

let survivors = 0
for (const mutant of mutants) {
  const dir = copyRepo()
  try {
    const file = path.join(dir, mutant.file)
    const text = fs.readFileSync(file, "utf8")
    const count = text.split(mutant.find).length - 1
    if (count !== 1) {
      console.log("STALE    " + mutant.name + ": the text to change occurs " + count + " times in " + mutant.file)
      survivors++
      continue
    }
    const checkable = parses(file)
    fs.writeFileSync(file, text.replace(mutant.find, mutant.replace))
    if (checkable && !parses(file)) {
      console.log("BROKEN   " + mutant.name + ": the mutant doesn't parse, so it proves nothing (" + mutant.file + ")")
      survivors++
      continue
    }
    const names = all ? everything : mutant.suites
    const result = runSuites(dir, names, all || confirm)
    if (result.passed) {
      survivors++
      console.log("SURVIVED " + mutant.name + " (" + mutant.why + ")")
      continue
    }
    if (confirm) {
      const again = runSuites(dir, names, true)
      if (!result.failures.some((name) => again.failures.indexOf(name) >= 0)) {
        survivors++
        console.log("FLAKY    " + mutant.name + ": " + result.failures[0] + " failed once, not again")
        continue
      }
    }
    // Failures that include QML errors may only mean the file stopped
    // loading, which proves little about the behaviour: worth a look.
    const loadOnly = result.failures.some((f) => /no QML errors/.test(f)) ? "  [QML errors: check it loads]" : ""
    console.log("killed   " + mutant.name + "  <- " + result.failures[0] + (result.failures.length > 1 ? " (+" + (result.failures.length - 1) + ")" : "") + loadOnly)
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
}
console.log("\n" + (mutants.length - survivors) + " of " + mutants.length + " killed")
process.exit(survivors ? 1 : 0)
