// Test harness: the real FileGate.qml on a scratch folder
// (tests/filegate.test.sh). Logs "GATE <json>" whenever its answer or what a
// gated FileView read changes.
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  id: root
  property string readText: "(none)"
  property int reads: 0
  FileGate {
    id: gate
    dir: Quickshell.env("OVERHERD_TEST_DIR") || ""; names: ["a.json"]; cap: 1000
    onSettledFiles: function(changed) { if (changed.indexOf("a.json") >= 0 && f.path !== "") f.reload() }
  }
  readonly property string st: gate.state("a.json")
  // What a reader does: its path only while the gate says ok.
  FileView {
    id: f
    path: root.st === "ok" ? gate.dir + "/a.json" : ""
    printErrors: false
    onLoaded: { root.reads++; root.readText = text().slice(0, 40) }
  }
  function log() { console.log("GATE " + JSON.stringify({ state: st, reads: reads, text: readText })) }
  onStChanged: log()
  onReadsChanged: log()
  IpcHandler {
    target: "test"
    function state(): string { return root.st }
    function reads(): string { return String(root.reads) }
    function expect(n: int): string { gate.expect("a.json", n); return root.st }
    function alive(): string { return "yes" }
  }
}
