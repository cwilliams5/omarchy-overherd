// Test harness: the real ClaudeSessions.qml on a scratch Claude folder
// (tests/claude-sessions.test.sh). Logs "STATE <json>" on every update.
import QtQuick
import Quickshell

ShellRoot {
  ClaudeSessions {
    id: c
    claudeDir: Quickshell.env("OVERHERD_TEST_CLAUDE") || ""
    onSessionsUpdated: console.log("STATE " + JSON.stringify({
      sessions: sessions.map(function(s) { return s.pid + "=" + s.status + (s.waitingFor ? "/" + s.waitingFor : "") }),
      requests: Object.keys(requests).map(function(k) { return requests[k] })
    }))
  }
}
