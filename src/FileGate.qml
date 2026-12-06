import QtQuick
import Quickshell.Io
import Qt.labs.folderlistmodel
import "Model.js" as Model

// Whether a file may be read into the shell: checked before the read, never
// after it (the marketplace's rule; a big file or a FIFO read here stalls
// every bar). A file passes while its folder's listing shows it as a regular
// file of 1 byte to `cap`: a FIFO, socket or device isn't listed at all, and
// a link to one shows size 0. No process: Qt lists the folder itself.
//
// Qt lists again when a file in the folder is created, replaced or removed,
// but not when one is written in place: each listed file is watched, and a
// write lists the folder again. Readers don't watch their files themselves:
// they read when the gate says `ok` and again on `settledFiles` (the names
// written since), so nothing is read before its size is known.
//
// Not for a folder with "%2F" in its name (Grok's session folders): Qt
// decodes it to "/" whatever the URL's encoding (GrokSessions reads those
// through a capped `head`).
Item {
  id: gate
  visible: false

  property string dir: ""            // the folder ("" = nothing to read)
  property var names: []             // the files in it that may be read (names or patterns, "*.json")
  property int cap: 262144           // the largest one read, in bytes

  property var sizes: ({})           // name -> size, as listed now (raw)
  // What the answers use: `sizes` once it has held still for a moment. Qt
  // rebuilds every row of the listing when anything in the folder changes
  // (another program's file saved there), so a listed file is briefly gone.
  property var settled: ({})
  property bool listed: false
  property var dirty: ({})           // names written in place since the last settle
  // Names listed again after their watch was set up. A file is listed the
  // moment it's created, often before it's fully written, and writes before
  // its watch exists go unseen: a new name's size counts only from the next
  // listing.
  property var verified: ({})
  // After each settle: the names written in place since the last one (to be
  // read again; their size is known now).
  signal settledFiles(var changed)

  readonly property bool ready: dir !== "" && listed
  // "" (not listed yet), "missing", "empty" (0 bytes, or a link to a device),
  // "large" (over the cap) or "ok".
  function state(name) {
    if (!ready) return ""
    var s = Model.own(settled, name)
    if (typeof s !== "number") return "missing"
    if (s <= 0) return "empty"
    return s > cap ? "large" : "ok"
  }
  function ok(name) { return state(name) === "ok" }
  // Overherd just wrote this file itself (atomically): it's there, a regular
  // file of this size, before the listing catches up (a second click right
  // after a save isn't refused as "the file went").
  function expect(name, size) {
    var m = {}, v = {}, k
    for (k in settled) m[k] = settled[k]
    m[name] = size
    for (k in verified) v[k] = true
    v[name] = true                     // written whole (atomically) by us: its size is known
    verified = v
    settled = m
  }

  Timer {
    id: settle
    interval: 250
    onTriggered: {
      if (list.status !== FolderListModel.Ready && gate.dir !== "") { restart(); return }   // a listing under way
      // A name seen for the first time: list once more (its watch is set
      // up now) before its size counts; until then the last answer stands.
      var v = {}, fresh = false
      for (var k in gate.sizes) { if (!Model.own(gate.verified, k)) fresh = true; v[k] = true }
      gate.verified = v                  // names gone from the listing are forgotten
      if (fresh) { relist.restart(); return }
      gate.settled = gate.sizes
      gate.listed = gate.dir !== ""
      var changed = Object.keys(gate.dirty)
      gate.dirty = ({})
      if (changed.length) gate.settledFiles(changed)
    }
  }
  onSizesChanged: settle.restart()
  onDirChanged: { listed = false; settled = ({}); settle.restart() }
  Connections { target: list; function onStatusChanged() { settle.restart() } }

  // A listed file written in place: list again (Qt doesn't by itself).
  readonly property string url: dir !== "" ? "file://" + dir.split("/").map(encodeURIComponent).join("/") : ""
  function written(name) {
    var d = {}
    for (var k in dirty) d[k] = true
    d[name] = true
    dirty = d
    relist.restart()
  }
  Timer {
    id: relist
    interval: 50
    onTriggered: { list.folder = ""; list.folder = Qt.binding(function() { return gate.url }) }
  }

  FolderListModel {
    id: list
    folder: gate.url
    nameFilters: gate.names
    showDirs: false
    showDotAndDotDot: false
    showHidden: true
  }
  Instantiator {
    model: list
    delegate: QtObject {
      required property string fileName
      required property var fileSize
      function put(v) {
        var m = {}
        for (var k in gate.sizes) if (k !== fileName) m[k] = gate.sizes[k]
        if (v !== undefined && fileName !== "__proto__") m[fileName] = v
        gate.sizes = m
      }
      onFileSizeChanged: put(Number(fileSize))
      Component.onCompleted: put(Number(fileSize))
      Component.onDestruction: put(undefined)
      // Watched, never read here.
      property FileView watch: FileView {
        path: gate.dir + "/" + fileName
        preload: false
        watchChanges: true
        printErrors: false
        onFileChanged: gate.written(fileName)
      }
    }
  }
}
