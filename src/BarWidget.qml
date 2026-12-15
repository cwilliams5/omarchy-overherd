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
// lands you on the agent. The gear (or g) turns the panel to its settings.
// All data comes from the service; nothing here polls (the clock that ages
// "waiting 4m" runs only while the panel is open).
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
  readonly property bool herdrNames: service ? service.setting("herdrNames") === true : false
  readonly property bool readTranscripts: service ? service.setting("readTranscripts") === true : false
  readonly property string home: service ? service.home : ""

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
  // The keyboard cursor follows an agent, not a row position: rows reorder
  // as states change, and Enter must land on the agent that was picked.
  property string cursorKey: ""
  readonly property int cursor: { for (var i = 0; i < rows.length; i++) if (rows[i].key === cursorKey) return i; return -1 }
  property double nowMs: Date.now()

  readonly property var panelKeys: panel.loadedContent   // the panel's key catcher, once built (tests)
  // "agents" (the list) or "settings" (behind the gear).
  property string view: "agents"
  // The settings view's keyboard cursor, top to bottom: toggles and choices.
  readonly property var settingKeys: ["herdrNames", "details", "readTranscripts", "showRequests", "notifyBlocked", "notifyDone", "notifyRequests", "seenWhen", "showUsage", "refreshUsage"]
  readonly property var seenModes: ["visible", "focused"]
  readonly property string seenWhen: service ? String(service.setting("seenWhen")) : "visible"
  readonly property var detailModes: readTranscripts ? ["off", "earmark", "transcripts"] : ["off", "earmark"]
  // Transcripts mode with reading off shows (and acts) as Earmark.
  readonly property string shownDetails: !readTranscripts && detailsMode === "transcripts" ? "earmark" : detailsMode
  property int settingsCursor: -1
  function showView(v) {
    view = v
    settingsCursor = -1
    if (v === "agents") cursorKey = rows.length ? rows[0].key : ""
  }
  function activateSetting() {
    var k = settingKeys[settingsCursor]
    if (!k || !service) return
    if (choiceModes(k)) stepChoice(k, 1, true)
    else if (k === "showRequests" && !readTranscripts) return
    else if (k === "refreshUsage") service.saveSetting(k, service.setting(k) !== "never" ? "never" : "auto")
    else service.saveSetting(k, service.setting(k) !== true)
  }
  // The choices (a row of buttons): their values, and the one shown.
  function choiceModes(k) { return k === "details" ? detailModes : (k === "seenWhen" ? seenModes : null) }
  function choiceShown(k) { return k === "details" ? shownDetails : seenWhen }
  function stepChoice(k, d, round) {          // arrows step; Enter (round) goes round
    var modes = choiceModes(k)
    if (!modes || !service) return
    var at = modes.indexOf(choiceShown(k))
    var i = round && at === modes.length - 1 ? 0 : Math.max(0, Math.min(modes.length - 1, at + d))
    if (modes[i] !== choiceShown(k)) service.saveSetting(k, modes[i])
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: {
    if (service) service.panelOpen(opened)
    if (!opened) return
    nowMs = Date.now()
    showView("agents")
    if (service) service.recheck()
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }
  Component.onDestruction: if (opened && service) service.panelOpen(false)
  onRowsChanged: if (cursorKey !== "" && cursor < 0) cursorKey = rows.length ? rows[0].key : ""   // its agent went away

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
  // A row's three texts (Model.rowText): its name, the line under it, and
  // the details at its side.
  function texts(a) {
    return Model.rowText(a, { herdrNames: herdrNames, home: home,
                              details: Model.detailsLine(a, detailsMode, a && a.sessionId ? details[a.sessionId] : null) })
  }
  function name(a) { return texts(a).name }
  function subtitle(a) { return texts(a).line }
  function trailing(a) { return texts(a).side }

  // The count beside the icon: who needs you; with nobody, who's working.
  readonly property string barLabel: counts.needs > 0 ? String(counts.needs)
    : (service && service.setting("showWorking") === true && counts.working > 0 ? String(counts.working) : "")

  readonly property string summary: {
    if (!service) return ""
    // (Herdr not connected matters only to someone who has Herdr sessions.)
    if (counts.total === 0) return service.herdrLive || service.herdrSockets.length === 0 ? "No agents running" : "No agents running · Herdr isn't connected"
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
    // Overherd's mark in the bar's colour; the sweep and the lit sheep turn
    // urgent with the count when someone needs you.
    iconComponent: Component {
      OverherdMark {
        weight: 1.5
        legs: false
        color: button.foreground
        accentColor: button.active && button.useActiveColor ? button.activeColor : button.foreground
      }
    }
    // A count needs room beside the mark: a wider slot while one shows, none
    // on a vertical bar. From Omarchy 4.6 the button widens itself for its
    // label (labelExtent); on 4.5 the slot doubles, as its power widget did.
    labelText: root.bar && root.bar.vertical ? "" : root.barLabel
    slotSize: Style.bar.iconSlot * (labelText !== "" && button.labelExtent === undefined ? 2 : 1)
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
        if (root.view === "settings") {
          if (dy !== 0) root.settingsCursor = Math.max(0, Math.min(root.settingKeys.length - 1, root.settingsCursor + dy))
          else root.stepChoice(root.settingKeys[root.settingsCursor], dx)
          return
        }
        if (dy === 0 || root.rows.length === 0) return
        root.cursorKey = root.rows[Math.max(0, Math.min(root.rows.length - 1, root.cursor + dy))].key
      }
      onActivateRequested: {
        if (root.view === "settings") root.activateSetting()
        else if (root.cursor >= 0) root.jumpTo(root.cursorKey)
      }
      onCloseRequested: if (root.view === "settings") root.showView("agents"); else root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "g" || t === "G") root.showView(root.view === "settings" ? "agents" : "settings")
        else if ((t === "i" || t === "I") && root.view === "agents") root.idleOpen = !root.idleOpen
      }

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

          // ---- the agents view: the mark, the summary, the gear
          PanelHero {
            visible: root.view === "agents"
            width: parent.width
            title: "Overherd"
            meta: root.summary
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              OverherdMark {
                size: Style.font.display
                weight: 1.2
                color: root.foreground
                accentColor: root.counts.needs > 0 ? root.urgent : root.accent
              }
            }
            trailingControl: Component {
              PanelActionButton {
                iconText: String.fromCodePoint(0xF0493)    // md-cog
                tooltipText: "Settings (g)"
                bordered: true
                size: Style.space(30)
                foreground: root.service && root.service.settingsError !== "" ? root.urgent : root.foreground
                fontFamily: root.fontFamily
                onClicked: root.showView("settings")
              }
            }
          }

          SettingsProblem { visible: root.view === "agents" && root.service && (root.service.settingsError !== "" || root.service.saveError !== "") }

          Section { width: column.width; shown: root.view === "agents"; title: "NEEDS YOU"; list: root.needing }
          Section { width: column.width; shown: root.view === "agents"; title: "WORKING"; list: root.working }

          Item {
            visible: root.view === "agents" && root.idle.length > 0
            width: parent.width
            implicitHeight: idleHeader.implicitHeight
            PanelSectionHeader {
              id: idleHeader
              text: (root.idleOpen ? "▾ IDLE " : "▸ IDLE ") + root.idle.length
              foreground: root.foreground
              fontFamily: root.fontFamily
            }
            MouseArea {
              id: idleMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.idleOpen = !root.idleOpen
            }
            PanelToolTip {
              visible: idleMouse.containsMouse
              text: root.idleOpen ? "Hide idle agents (i)" : "Show idle agents (i)"
            }
          }
          Section { width: column.width; shown: root.view === "agents" && root.idleOpen; title: ""; list: root.idle }

          Column {
            visible: root.view === "agents" && root.usage.length > 0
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
                  delegate: UsageRow { required property var modelData; required property int index; width: usageGroup.width; who: index === 0 ? usageGroup.modelData.name : ""; owner: usageGroup.modelData.name; bar: modelData }
                }
              }
            }
          }

          // ---- the settings view: the way back, then the settings
          Row {
            visible: root.view === "settings"
            spacing: Style.space(10)
            PanelActionButton {
              anchors.verticalCenter: parent.verticalCenter
              iconText: String.fromCodePoint(0xF0141)      // md-chevron-left
              tooltipText: "Back (Esc)"
              bordered: true
              size: Style.space(30)
              foreground: root.foreground
              fontFamily: root.fontFamily
              onClicked: root.showView("agents")
            }
            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "Settings"
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }
          }

          Column {
            visible: root.view === "settings"
            width: parent.width
            spacing: Style.space(4)
            SettingsProblem { visible: root.service && (root.service.settingsError !== "" || root.service.saveError !== "") }

            PanelSectionHeader { text: "ROWS"; foreground: root.foreground; fontFamily: root.fontFamily }
            SettingToggle {
              key: "herdrNames"; label: "Use Herdr names"
              description: "Herdr agents named by workspace and tab instead of their own title; agents outside Herdr keep their title"
            }
            Text {
              width: parent.width
              topPadding: Style.space(4)
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              text: root.readTranscripts
                ? "Model and context on rows. Earmark: only what Earmark reports. Transcripts: Earmark's when it reports, else read from each agent's own files while this panel is open (Codex and Grok: exact %; Claude: tokens in use)"
                : "Model and context on rows. Earmark: only what Earmark reports (agent transcripts aren't read)"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
            ButtonGroup {
              options: root.detailModes.map(function(m) { return { value: m, label: m === "off" ? "Off" : (m === "earmark" ? "Earmark" : "Transcripts") } })
              value: root.shownDetails
              cursorIndex: root.settingKeys[root.settingsCursor] === "details" ? root.detailModes.indexOf(root.shownDetails) : -1
              foreground: root.foreground
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              onChanged: function(v) {
                if (root.service) root.service.saveSetting("details", v)
                value = Qt.binding(function() { return root.shownDetails })
              }
            }

            PanelSectionHeader { topPadding: Style.space(8); text: "AGENT TRANSCRIPTS"; foreground: root.foreground; fontFamily: root.fontFamily }
            SettingToggle {
              key: "readTranscripts"; label: "Read agent transcripts"
              description: "Claude's, Codex's and Grok's own session files, only their ends, never on a timer: what a waiting agent asks, titles for agents outside Herdr, model and context on rows. Off: no conversation is read (agents' state still is: Claude's session files, Grok's event log, Codex's thread names)"
            }
            SettingToggle {
              key: "showRequests"; label: "Show what a waiting agent asks"
              description: root.readTranscripts ? "Reads the end of that session's files, only while it waits" : "Needs Read agent transcripts"
              enabled: root.readTranscripts
              opacity: root.readTranscripts ? 1 : 0.45
            }

            PanelSectionHeader { topPadding: Style.space(8); text: "NOTIFICATIONS"; foreground: root.foreground; fontFamily: root.fontFamily }
            SettingToggle { key: "notifyBlocked"; label: "When an agent needs you" }
            SettingToggle { key: "notifyDone"; label: "When an agent finishes" }
            SettingToggle {
              key: "notifyRequests"; label: "With what the agent asks"
              description: "The command or question itself. Notifications stay in Omarchy's history; off, they say only what kind of wait it is"
            }
            Text {
              width: parent.width
              topPadding: Style.space(4)
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              text: "An agent you can see gets no notification and isn't marked finished. Seen when its window is visible (on any screen) or only when it's focused"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }
            ButtonGroup {
              options: [{ value: "visible", label: "Visible" }, { value: "focused", label: "Focused" }]
              value: root.seenWhen
              cursorIndex: root.settingKeys[root.settingsCursor] === "seenWhen" ? root.seenModes.indexOf(root.seenWhen) : -1
              foreground: root.foreground
              fontFamily: root.fontFamily
              fontSize: Style.font.bodySmall
              onChanged: function(v) {
                if (root.service) root.service.saveSetting("seenWhen", v)
                value = Qt.binding(function() { return root.seenWhen })
              }
            }

            PanelSectionHeader { topPadding: Style.space(8); text: "PANEL"; foreground: root.foreground; fontFamily: root.fontFamily }
            SettingToggle {
              key: "showUsage"; label: "Usage bars"
              description: "From Omarchy's usage records, kept fresh by Omarchy's Agents widget or by Refresh usage below"
            }
            // Not a yes/no setting ("never" / "auto" / "always"): on is auto.
            Toggle {
              objectName: "toggle-refreshUsage"
              width: parent ? parent.width : 0
              hasCursor: root.settingKeys[root.settingsCursor] === "refreshUsage"
              onHovered: function(h) { if (h) root.settingsCursor = root.settingKeys.indexOf("refreshUsage") }
              checked: root.service ? root.service.setting("refreshUsage") !== "never" : false
              foreground: root.foreground
              fontFamily: root.fontFamily
              label: "Refresh usage"
              description: "Off by default. On: while Omarchy's Agents widget is off the bar, its usage updater runs from here every 15 minutes and asks each provider for your limits with its stored sign-in, skipping providers switched off in that widget"
              onClicked: if (root.service && enabled) root.service.saveSetting("refreshUsage", checked ? "never" : "auto")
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
    property bool shown: true
    visible: shown && list.length > 0
    spacing: Style.space(2)
    PanelSectionHeader { visible: section.title !== ""; text: section.title; foreground: root.foreground; fontFamily: root.fontFamily }
    Repeater {
      model: ScriptModel { values: section.list; objectProp: "key" }
      delegate: AgentRow { required property var modelData; width: section.width; agent: modelData }
    }
  }

  component AgentRow: Rectangle {
    id: rowItem
    property var agent: null
    readonly property bool lit: (agent && root.cursorKey === agent.key) || hover.hovered
    readonly property var texts: root.texts(agent)
    implicitHeight: textCol.implicitHeight + Style.space(10)
    radius: Style.cornerRadius
    color: lit ? Style.selectedFillFor(root.foreground, root.accent) : "transparent"

    HoverHandler { id: hover; onHoveredChanged: if (hovered && rowItem.agent) root.cursorKey = rowItem.agent.key }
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
        text: rowItem.texts.name
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
      Text {
        width: parent.width
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: rowItem.texts.line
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
        text: rowItem.texts.side
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }
    }
  }

  component UsageRow: Item {
    id: urow
    property string who: ""
    property string owner: ""          // the agent the bar belongs to (only the first row shows it)
    property var bar: null
    readonly property string tipText: Model.usageTip(owner, bar, bar && !bar.stale ? root.untilText(bar.resetsAt) : "")
    implicitHeight: Math.max(nameText.implicitHeight, Style.space(18))
    // The exact use on hover (95% and 99% look alike as a bar); no clicks taken.
    MouseArea {
      id: usageMouse
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.NoButton
    }
    PanelToolTip {
      visible: usageMouse.containsMouse && urow.tipText !== ""
      text: urow.tipText
    }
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

  component SettingsProblem: Text {
    width: parent ? parent.width : 0
    wrapMode: Text.Wrap
    textFormat: Text.PlainText
    color: root.urgent
    font.family: root.fontFamily
    font.pixelSize: Style.font.bodySmall
    text: !root.service ? "" : root.service.settingsError !== ""
      ? "Settings file has a problem (" + root.service.settingsError + "); changes aren't saved until it's fixed."
      : "Couldn't save the settings (" + root.service.saveError + "); the next change tries again."
  }

  component SettingToggle: Toggle {
    property string key: ""
    objectName: "toggle-" + key
    width: parent ? parent.width : 0
    hasCursor: root.settingKeys[root.settingsCursor] === key
    onHovered: function(h) { if (h) root.settingsCursor = root.settingKeys.indexOf(key) }
    checked: root.service ? root.service.setting(key) === true : false
    foreground: root.foreground
    fontFamily: root.fontFamily
    onClicked: if (root.service && enabled) root.service.saveSetting(key, !checked)
  }
}
