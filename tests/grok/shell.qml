// Test harness: the real GrokSessions.qml on a scratch Grok folder
// (tests/grok-sessions.test.sh). Logs "STATE <json>" on every update.
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  GrokSessions {
    readHelper: Quickshell.env("OVERHERD_TEST_READ") || ""   // (a relative URL out of the config folder resolves to nothing)
    id: g
    grokDir: Quickshell.env("OVERHERD_TEST_GROK") || ""
    detailsWanted: false
    onSessionsUpdated: console.log("STATE " + JSON.stringify({
      sessions: sessions.map(function(s) { return s.pid + "=" + s.status }),
      titles: sessions.map(function(s) { return s.title }).filter(function(t) { return t }),
      requests: sessions.map(function(s) { return s.request }).filter(function(r) { return r })
    }))
    onDetailsUpdated: console.log("DETAILS " + JSON.stringify(details))
  }
  IpcHandler {
    target: "test"
    function setRead(on: bool): string { g.readTranscripts = on; return "ok" }
    function setDetails(on: bool): string { g.detailsWanted = on; return "ok" }
    function skip(sid: string): string { var m = {}; if (sid !== "") m[sid] = true; g.skipSids = m; return "ok" }
    function recheck(): string { g.recheck(); return "ok" }
  }
}
