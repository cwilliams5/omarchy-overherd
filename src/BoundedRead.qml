import QtQuick
import Quickshell
import Quickshell.Io

// Reads files the only way Overherd reads a file into the shell: through
// bin/overherd-read (each a regular file of at most `cap` bytes, `total` in
// all, opened non-blocking), under a deadline. One run at a time: files
// asked for while a run is out are read in one more run after it. The
// output is used only when the helper finished (exit 0); a failed or late
// run reports `failed` and changes nothing, so callers keep what they last
// read (a failed read is never "no file").
//
//   read(paths)                  ask for these files
//   done(paths, results)         results[i] = { code, text, digest } for
//                                paths[i] (code 0 read, 3 missing, 4 not a
//                                regular file, 5 over the cap, 6 unreadable,
//                                7 past the total; text only with 0; with
//                                `digests`, the text's SHA-256 and the file's
//                                identity with 0, the folder's with 3)
//   failed(paths)                the run timed out or broke
// The names go to the helper in its environment, never its arguments (a
// transcript's path names the agent's working folder, #18045).
Item {
  id: br
  visible: false

  property int cap: 262144
  property int total: 4194304
  property int deadline: 3           // seconds
  property bool digests: false       // a SHA-256 with each read (the settings save's)
  // bin/overherd-read's path, set by the owner (Qt.resolvedUrl gives a
  // placeholder inside a component another file creates).
  property string helper: ""
  // A run is out from its start until its answer is handled (a tick after
  // its exit), and no other starts meanwhile, or it would take that answer's
  // place. Set here, not bound to the Process's `running`, whose change
  // arrives late (a binding on it reads false just after a run starts).
  property bool busy: false

  signal done(var paths, var results)
  signal failed(var paths)

  property var queued: []            // asked for while a run was out
  property var out: []               // the run that's out

  function read(paths) {
    var list = (paths || []).filter(function(p) { return typeof p === "string" && p.charAt(0) === "/" && p.indexOf("\n") < 0 })
    if (!list.length) return
    var q = queued.slice()
    list.forEach(function(p) { if (q.indexOf(p) < 0) q.push(p) })
    queued = q
    if (!busy && helper !== "") next()
  }
  function next() {
    if (busy || !queued.length || helper === "") return
    out = queued.slice(0, 256)
    queued = queued.slice(256)
    proc.text = ""
    proc.environment = { OVERHERD_FILES: out.join("\n"), OVERHERD_DIGEST: digests ? "1" : "" }
    proc.command = ["timeout", "-k", "1", String(deadline), helper, String(cap), String(total)]
    busy = true
    proc.running = true
  }

  Run {
    id: proc
    property string text: ""
    stdout: StdioCollector { onStreamFinished: proc.text = text }
    // A run that never started sends no exit: failed, and the next goes.
    onNeverStarted: Qt.callLater(function() { var paths = br.out; br.busy = false; br.failed(paths); br.next() })
    // The exit can be reported before the output has been read: judge it a
    // tick later.
    onExited: function(code, status) {
      Qt.callLater(function() {
        var paths = br.out
        var parts = proc.text.split("\0")
        br.busy = false
        if (code !== 0 || parts.length < paths.length * 3) br.failed(paths)
        else {
          var results = []
          for (var i = 0; i < paths.length; i++) {
            var c = Number(parts[3 * i])
            results.push({ code: c, digest: c === 0 || c === 3 ? parts[3 * i + 1] : "", text: c === 0 ? parts[3 * i + 2] : "" })
          }
          br.done(paths, results)
        }
        br.next()
      })
    }
  }
}
