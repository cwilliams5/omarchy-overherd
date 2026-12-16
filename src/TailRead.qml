import QtQuick
import Quickshell
import Quickshell.Io

// The end of one file (a transcript, an event log, Codex's thread index)
// through bin/overherd-read --tail: a regular file only, at most `bytes` of
// it, under a deadline, the file named in the helper's environment (never
// its arguments: a transcript's path names the agent's working folder).
// `done(text)` only when the helper finished (exit 0): a missing file, a
// FIFO or a run that timed out changes nothing for the caller, never
// "empty". `ended()` after every run, either way.
Item {
  id: tr
  visible: false
  property int deadline: 5           // seconds
  // bin/overherd-read's path, set by the owner (Qt.resolvedUrl gives a
  // placeholder inside a component another file creates).
  property string helper: ""
  readonly property bool running: proc.running
  signal done(string text)
  signal ended()

  function read(path, bytes) {
    if (proc.running || helper === "" || typeof path !== "string" || path.charAt(0) !== "/" || path.indexOf("\n") >= 0) return false
    proc.text = ""
    proc.environment = { OVERHERD_FILE: path }
    proc.command = ["timeout", "-k", "1", String(deadline), helper, "--tail", String(Math.max(0, Math.floor(bytes)))]
    proc.running = true
    return true
  }

  Process {
    id: proc
    property string text: ""
    stdout: StdioCollector { onStreamFinished: proc.text = text }
    // The exit can be reported before the output has been read: a tick later.
    onExited: function(code, status) {
      Qt.callLater(function() {
        if (code === 0) tr.done(proc.text)
        tr.ended()
      })
    }
  }
}
