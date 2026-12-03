import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model
import "Registry.js" as Registry

// Overherd's bar icon and panel. The icon counts the agents that need you
// (blocked, or finished and not yet seen); with nobody waiting it shows how
// many are working. The panel lists agents by urgency; a click (or Enter)
// lands you on the agent. All data comes from the service; nothing here
// polls (the clock that ages "waiting 4m" runs only while the panel is open).
Panel {
  id: root
  moduleName: "io.github.cwilliams5.overherd"
  ipcTarget: "io.github.cwilliams5.overherd"
  manageIpc: true

  // The shell's service; on another plugin's bar (where that can't be
  // reached) the working copy in Registry.js, or a local one made here.
  readonly property var shellService: bar && bar.shell && typeof bar.shell.serviceFor === "function" ? bar.shell.serviceFor(moduleName) : null
  readonly property var service: shellService || Registry.current() || (localService.item || null)
  Loader {
    id: localService
    active: !root.shellService && !Registry.current()
    source: "Service.qml"
  }

  readonly property var agents: service ? service.agents : []
  readonly property var counts: service ? service.counts : Model.counts([])
  readonly property var usage: service && service.setting("showUsage") === true ? service.usage : []
  readonly property var since: service ? service.since : ({})
  readonly property var details: service ? service.details : ({})
  readonly property string detailsMode: service ? String(service.setting("details")) : "off"

  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color accent: Commons.Color.accent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color track: Style.selectedFillFor(foreground, Commons.Color.accent)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property var needing: agents.filter(function(a) { return a.status === "blocked" || a.status === "done" })
  readonly property var working: agents.filter(function(a) { return a.status === "working" })
  readonly property var idle: agents.filter(function(a) { return a.status === "idle" || a.status === "unknown" })
  property bool idleOpen: false
  readonly property var rows: needing.concat(working).concat(idleOpen ? idle : [])
  property int cursor: -1
  property double nowMs: Date.now()

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: {
    if (service) service.panelOpen(opened)
    if (!opened) return
    nowMs = Date.now()
    cursor = rows.length ? 0 : -1
    if (service) service.recheck()
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }
  Component.onDestruction: if (opened && service) service.panelOpen(false)
  onRowsChanged: if (cursor >= rows.length) cursor = rows.length - 1

  // Ages "waiting 4m" while the panel is open; reads nothing.
  Timer { interval: 30000; repeat: true; running: root.opened; onTriggered: root.nowMs = Date.now() }

  function jumpTo(key) {
    if (!service || !service.jump(key)) return
    close()
  }

  function ago(ms) {
    var s = Math.max(0, Math.round(ms / 1000))
    if (s < 60) return "now"
    var m = Math.floor(s / 60)
    if (m < 60) return m + "m"
    var h = Math.floor(m / 60)
    if (h < 24) return h + "h " + (m % 60) + "m"
    return Math.floor(h / 24) + "d " + (h % 24) + "h"
  }
  function untilText(iso) {
    var t = Date.parse(iso)
    if (!isFinite(t)) return ""
    var left = t - nowMs
    return left > 0 ? ago(left) : ""
  }
  function statusColor(s) {
    if (s === "blocked") return urgent
    if (s === "done") return accent
    if (s === "working") return foreground
    return dim
  }
  function subtitle(a) {
    if (a.status === "blocked") return a.request || (a.waitingFor ? cap(a.waitingFor) : "Needs you")
    if (a.status === "done") return "Finished · " + place(a)
    return place(a)
  }
  function place(a) {
    if (a.source === "claude") return "Claude · outside Herdr"
    return [a.workspace, a.tab].filter(function(x) { return x }).join(" · ") || a.agent
  }
  function cap(s) { return s ? s.charAt(0).toUpperCase() + s.slice(1) : "" }
  function trailing(a) {
    return Model.detailsLine(a, detailsMode, a.sessionId ? details[a.sessionId] : null)
  }

  // The count beside the icon: who needs you; with nobody, who's working.
  readonly property string barLabel: counts.needs > 0 ? String(counts.needs)
    : (service && service.setting("showWorking") === true && counts.working > 0 ? String(counts.working) : "")

  readonly property string summary: {
    if (!service) return ""
    if (counts.total === 0) return service.herdrLive ? "No agents running" : "No agents running · Herdr isn't connected"
    var p = []
    if (counts.needs) p.push(counts.needs + (counts.needs === 1 ? " needs you" : " need you"))
    if (counts.working) p.push(counts.working + " working")
    if (counts.idle + counts.unknown) p.push((counts.idle + counts.unknown) + " idle")
    return counts.needs ? p.join(" · ") : "Nobody needs you · " + p.join(" · ")
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F0437}"            // md-radar
    labelText: root.barLabel
    active: root.counts.needs > 0
    tooltipText: root.summary
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) { if (root.service) root.service.jumpUrgent() }
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(760))

    content: PanelKeyCatcher {
      id: keys
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (dy === 0 || root.rows.length === 0) return
        root.cursor = Math.max(0, Math.min(root.rows.length - 1, root.cursor + dy))
      }
      onActivateRequested: if (root.cursor >= 0 && root.cursor < root.rows.length) root.jumpTo(root.rows[root.cursor].key)
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) { if (t === "i" || t === "I") root.idleOpen = !root.idleOpen }

      Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: flick.width
          spacing: Style.space(14)

          PanelHero {
            width: parent.width
            title: "Overherd"
            meta: root.summary
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Section { width: column.width; title: "NEEDS YOU"; list: root.needing; offset: 0 }
          Section { width: column.width; title: "WORKING"; list: root.working; offset: root.needing.length }

          Item {
            visible: root.idle.length > 0
            width: parent.width
            implicitHeight: idleHeader.implicitHeight
            PanelSectionHeader {
              id: idleHeader
              text: (root.idleOpen ? "▾ IDLE " : "▸ IDLE ") + root.idle.length
              foreground: root.foreground
              fontFamily: root.fontFamily
            }
            MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: root.idleOpen = !root.idleOpen }
          }
          Section { width: column.width; shown: root.idleOpen; title: ""; list: root.idle; offset: root.needing.length + root.working.length }

          Column {
            visible: root.usage.length > 0
            width: parent.width
            spacing: Style.space(6)
            PanelSectionHeader { text: "USAGE"; foreground: root.foreground; fontFamily: root.fontFamily }
            Repeater {
              model: root.usage
              delegate: Column {
                id: usageGroup
                required property var modelData
                width: column.width
                spacing: Style.space(4)
                Repeater {
                  model: usageGroup.modelData.bars
                  delegate: UsageRow { required property var modelData; required property int index; width: usageGroup.width; who: index === 0 ? usageGroup.modelData.name : ""; bar: modelData }
                }
              }
            }
          }

          Column {
            width: parent.width
            spacing: Style.space(4)
            PanelSectionHeader { text: "SETTINGS"; foreground: root.foreground; fontFamily: root.fontFamily }
            Text {
              visible: root.service && root.service.settingsError !== ""
              width: parent.width
              wrapMode: Text.Wrap
              textFormat: Text.PlainText
              color: root.urgent
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              text: root.service ? "Settings file has a problem (" + root.service.settingsError + "); changes aren't saved until it's fixed." : ""
            }
            SettingToggle { key: "notifyBlocked"; label: "Notify when an agent needs you" }
            SettingToggle { key: "notifyDone"; label: "Notify when an agent finishes" }
            SettingToggle { key: "showRequests"; label: "Show what a waiting Claude asks"; description: "Reads the end of that session's transcript, only while it waits" }
            SettingToggle { key: "showUsage"; label: "Usage bars" }
            Text {
              width: parent.width
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              text: "Model and context on rows: from Earmark only, or read from each Claude session's transcript while this panel is open"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
            ButtonGroup {
              options: [{ value: "off", label: "Off" }, { value: "earmark", label: "Earmark" }, { value: "transcripts", label: "Transcripts" }]
              value: root.detailsMode
              foreground: root.foreground
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              onChanged: function(v) {
                if (root.service) root.service.saveSetting("details", v)
                value = Qt.binding(function() { return root.detailsMode })
              }
            }
          }
        }
      }
    }
  }

  // ------------------------------------------------------------ components
  component Section: Column {
    id: section
    property string title: ""
    property var list: []
    property int offset: 0
    property bool shown: true
    visible: shown && list.length > 0
    spacing: Style.space(2)
    PanelSectionHeader { visible: section.title !== ""; text: section.title; foreground: root.foreground; fontFamily: root.fontFamily }
    Repeater {
      model: ScriptModel { values: section.list; objectProp: "key" }
      delegate: AgentRow { required property var modelData; required property int index; width: section.width; agent: modelData; row: section.offset + index }
    }
  }

  component AgentRow: Rectangle {
    id: rowItem
    property var agent: null
    property int row: -1
    readonly property bool lit: root.cursor === row || hover.hovered
    implicitHeight: textCol.implicitHeight + Style.space(10)
    radius: Style.cornerRadius
    color: lit ? Style.selectedFillFor(root.foreground, root.accent) : "transparent"

    HoverHandler { id: hover; onHoveredChanged: if (hovered) root.cursor = rowItem.row }
    TapHandler { onTapped: if (rowItem.agent) root.jumpTo(rowItem.agent.key) }

    Rectangle {
      id: dot
      width: Style.space(8); height: width; radius: width / 2
      anchors.left: parent.left; anchors.leftMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      color: rowItem.agent ? root.statusColor(rowItem.agent.status) : root.dim
    }
    Column {
      id: textCol
      anchors.left: dot.right; anchors.leftMargin: Style.space(10)
      anchors.right: side.left; anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      Text {
        width: parent.width
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: rowItem.agent ? (rowItem.agent.title || rowItem.agent.workspace || rowItem.agent.agent) : ""
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
      Text {
        width: parent.width
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: rowItem.agent ? root.subtitle(rowItem.agent) : ""
        color: rowItem.agent && rowItem.agent.status === "blocked" ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }
    }
    Column {
      id: side
      anchors.right: parent.right; anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      Text {
        anchors.right: parent.right
        textFormat: Text.PlainText
        text: rowItem.agent && (rowItem.agent.status === "blocked" || rowItem.agent.status === "done")
          ? root.ago(root.nowMs - (root.since[rowItem.agent.key] || root.nowMs)) : ""
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }
      Text {
        anchors.right: parent.right
        textFormat: Text.PlainText
        text: rowItem.agent ? root.trailing(rowItem.agent) : ""
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }
    }
  }

  component UsageRow: Item {
    id: urow
    property string who: ""
    property var bar: null
    implicitHeight: Math.max(nameText.implicitHeight, Style.space(18))
    Text {
      id: nameText
      width: parent.width * 0.32
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      elide: Text.ElideRight
      text: (urow.who ? urow.who + " · " : "") + (urow.bar ? urow.bar.label : "")
      color: urow.bar && urow.bar.stale ? root.dim : root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
    Item {
      id: meter
      anchors.left: nameText.right; anchors.leftMargin: Style.space(8)
      anchors.right: resetText.left; anchors.rightMargin: Style.space(12)
      anchors.verticalCenter: parent.verticalCenter
      height: Math.max(Style.space(4), Math.round(Style.spacing.controlHeight * 0.14))
      Rectangle { id: trackRect; anchors.fill: parent; radius: height / 2; color: root.track }
      Rectangle {
        height: parent.height; radius: height / 2
        width: parent.width * (urow.bar ? urow.bar.percent : 0)
        color: urow.bar && urow.bar.percent >= 0.9 ? root.urgent : root.foreground
      }
      Repeater {
        model: urow.bar ? urow.bar.ticks : []
        delegate: Rectangle {
          required property var modelData
          width: Math.max(2, Math.round(meter.height * 0.5)); height: meter.height * 2.5; radius: width / 2
          anchors.verticalCenter: parent.verticalCenter
          x: Math.max(0, Math.min(meter.width - width, meter.width * modelData.percent - width / 2))
          color: urow.bar && urow.bar.percent >= 0.9 ? root.urgent : root.foreground
        }
      }
    }
    Text {
      id: resetText
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(56)
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText
      text: urow.bar ? (urow.bar.stale ? "stale" : root.untilText(urow.bar.resetsAt)) : ""
      color: root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.bodySmall
    }
  }

  component SettingToggle: Toggle {
    property string key: ""
    width: parent ? parent.width : 0
    checked: root.service ? root.service.setting(key) === true : false
    foreground: root.foreground
    fontFamily: root.fontFamily
    onClicked: if (root.service) root.service.saveSetting(key, !checked)
  }
}
