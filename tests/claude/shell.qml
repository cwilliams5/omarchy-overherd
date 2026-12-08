// Test harness: the real ClaudeSessions.qml on a scratch Claude folder
// (tests/claude-sessions.test.sh). Logs "STATE <json>" on every update.
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  ClaudeSessions {
    readHelper: Quickshell.env("OVERHERD_TEST_READ") || ""   // (a relative URL out of the config folder resolves to nothing)
    id: c
    claudeDir: Quickshell.env("OVERHERD_TEST_CLAUDE") || ""
    onSessionsUpdated: console.log("STATE " + JSON.stringify({
      sessions: sessions.map(function(s) { return s.pid + "=" + s.status + (s.waitingFor ? "/" + s.waitingFor : "") }),
      requests: Object.keys(requests).map(function(k) { return requests[k] })
    }))
  }
  IpcHandler {
    target: "test"
    function recheck(): string { c.recheck(); return "ok" }   // what a panel opening does
  }
}
