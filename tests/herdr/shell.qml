// Test harness: the real HerdrSession.qml against a throwaway Herdr server
// (tests/herdr-session.test.sh). Logs "STATE <json>" on every update.
import QtQuick
import Quickshell
import Quickshell.Io

ShellRoot {
  HerdrSession {
    id: s
    socketPath: Quickshell.env("OVERHERD_TEST_SOCK") || ""
    sessionName: ""
    onAgentsUpdated: console.log("STATE " + JSON.stringify({
      live: live, snapshots: snapshots,
      shown: agents.filter(function(a) { return a.shown }).map(function(a) { return a.paneId }),
      agents: agents.map(function(a) { return a.paneId + "=" + a.status + "@" + a.workspace + (a.title ? "" : "") })
    }))
    onLiveChanged: console.log("LIVE " + live)
  }
  IpcHandler {
    target: "test"
    function setSubscribeDelay(ms: int): string { s.subscribeDelay = ms; return "ok" }
  }
}
