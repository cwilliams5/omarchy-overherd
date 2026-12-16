import QtQuick
import Quickshell.Io
import "Settings.js" as Settings

// Writes Overherd's settings file without the shell writing it: through
// bin/overherd-write (Transom's write-swap), which swaps the new text in for
// the file in one step, and only if the file still holds what the save read
// (its digest, from bin/overherd-read; "-" for a file that was missing),
// under a deadline. The text goes on the helper's stdin, never its command
// line. Transom's CappedWrite.qml (Cody's, MIT).
//
// write(digest, text) starts it (one at a time: the save waits for it).
// done(state) says how it went: "saved"; "changed" (another program saved
// since the read: nothing was written over it); "kept" (the same, and a
// version caught between two other saves was kept beside the file);
// "noswap" (this disk can't swap files: nothing written); "failed" (a
// read-only folder, a full disk: nothing written); "slow" (past the
// deadline, or it never started: not known).
Item {
  id: writer
  visible: false

  property string path: ""
  property int cap: 262144
  property string script: ""
  signal done(string state)

  property bool waiting: false
  property string text: ""
  // Exits still owed by runs the backstop gave up on.
  property int staleExits: 0

  function write(digest, text) {
    if (writer.waiting || writer.path === "" || writer.script === "") return false
    writer.waiting = true
    writer.text = text
    proc.stdinEnabled = true
    proc.command = ["timeout", "-k", "1", "5", writer.script, writer.path, String(digest), String(Settings.byteLength(text)), String(writer.cap)]
    proc.running = true
    backstop.restart()
    return true
  }

  // A Process that can't start sends no exit: give up on it after its
  // deadline and the kill.
  Timer {
    id: backstop
    interval: 9000
    onTriggered: {
      if (proc.running) writer.staleExits++
      proc.running = false
      writer.finish(-1, true)
    }
  }

  Process {
    id: proc
    // The whole text, then end of input.
    onStarted: {
      proc.write(writer.text)
      proc.stdinEnabled = false
    }
    onExited: function(code, status) {
      if (writer.staleExits > 0) {
        writer.staleExits--
        return
      }
      backstop.stop()
      Qt.callLater(writer.finish, code, status !== 0)
    }
  }

  // write-swap's exit codes; 124 and a kill are timeout's (past the
  // deadline).
  function stateOf(code, killed) {
    if (killed || code === 124 || code === 137 || code < 0) return "slow"
    if (code === 0) return "saved"
    if (code === 7) return "changed"
    if (code === 9) return "kept"
    if (code === 8) return "noswap"
    return "failed"
  }

  function finish(code, killed) {
    if (!writer.waiting) return
    writer.waiting = false
    writer.text = ""
    writer.done(writer.stateOf(code, killed))
  }
}
