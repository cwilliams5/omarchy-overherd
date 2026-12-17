import QtQuick
import Quickshell.Io

// A Process that also says when its program never started (`timeout`
// missing from PATH, say). Quickshell then sends neither `started` nor
// `exited`, only `running` back to false (measured, Quickshell 0.3.2; a run
// that starts sends running, started, exited, then running false), so a
// caller waiting for the exit would wait for ever: `neverStarted` lets it
// end that run as failed.
Process {
  id: run
  signal neverStarted()
  property bool began: false
  readonly property Connections watch: Connections {
    target: run
    function onStarted() { run.began = true }
    function onRunningChanged() {
      if (run.running) return
      var b = run.began
      run.began = false
      if (!b) run.neverStarted()
    }
  }
}
