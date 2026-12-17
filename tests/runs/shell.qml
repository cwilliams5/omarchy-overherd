// Test harness (tests/runs.test.sh): BoundedRead, TailRead and Run when
// their program can't start (no `timeout` on PATH), and when another read is
// asked for the moment one ends. Logs what each says.
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  property string afterRead: ""                 // a file to read the moment a read ends (busy goes false)
  property string afterTail: ""
  BoundedRead {
    id: br
    helper: Quickshell.env("OVERHERD_TEST_READ") || ""
    onDone: function(paths, results) { console.log("BR done " + paths.map(function(p, i) { return p + "=" + results[i].code + ":" + results[i].text.trim() }).join(",")) }
    onFailed: function(paths) { console.log("BR failed " + paths.join(",")) }
    onBusyChanged: if (!busy && afterRead !== "") { var n = afterRead; afterRead = ""; read([n]) }
  }
  TailRead {
    id: tr
    helper: Quickshell.env("OVERHERD_TEST_READ") || ""
    onDone: function(text) { console.log("TR done " + text.trim()) }
    onEnded: console.log("TR ended")
    onRunningChanged: if (!running && afterTail !== "") { var n = afterTail; afterTail = ""; read(n, 16) }
  }
  Run { id: missing; command: ["/nonexistent/overherd-test"]; onNeverStarted: console.log("RUN missing never started"); onExited: console.log("RUN missing exited") }
  Run { id: works; command: ["/usr/bin/true"]; onNeverStarted: console.log("RUN works never started"); onExited: function(code, status) { console.log("RUN works exited " + code) } }
  IpcHandler {
    target: "test"
    function read(path: string): string { br.read([path]); return String(br.busy) }
    function readTwo(a: string, b: string): string { br.read([a]); br.read([b]); return "ok" }
    function readThen(a: string, b: string): string { afterRead = b; br.read([a]); return "ok" }
    function tail(path: string): string { return String(tr.read(path, 16)) }
    function tailThen(a: string, b: string): string { afterTail = b; return String(tr.read(a, 16)) }
    function runMissing(): string { missing.running = true; return "ok" }
    function runWorks(): string { works.running = true; return "ok" }
  }
}
