import QtQuick
import Quickshell
import qs.Commons
import qs.Ui

// Bar pill for the Daily Background service: an image glyph that dims while
// paused and spins while a download runs. Left click opens a card with
// today's picture, title and credit, a provider switcher and refresh / pause /
// open buttons. Right click refreshes, middle click pauses or resumes.
// All state lives in Service.qml; this widget only reads it and calls it.
BarWidget {
  id: root
  moduleName: "debuggingmadejoyful.daily-background"

  readonly property var service: bar?.shell?.serviceFor("debuggingmadejoyful.daily-background")
  readonly property var current: service ? service.current : null
  readonly property bool paused: service ? service.paused : false
  readonly property bool running: service ? service.running : false
  readonly property string provider: service ? service.provider : "bing"
  readonly property string lastError: service ? service.lastError : ""
  readonly property var history: service ? service.history : []
  readonly property bool canFetchOlder: service ? service.canFetchOlder : false

  readonly property string title: current && current.title ? current.title : (lastError ? "No picture yet" : "Fetching today's picture")
  readonly property string credit: current && current.credit ? current.credit : ""
  readonly property string providerLabel: service && service.providerLabels[provider] ? service.providerLabels[provider] : provider
  readonly property string imageUrl: current && current.path ? Util.fileUrl(current.path) : ""

  property bool popupOpen: false

  // Shape contract for the bar's one-popup-at-a-time coordinator.
  readonly property bool opened: popupOpen
  function open() { popupOpen = true }
  function close() { popupOpen = false }
  function toggle() { popupOpen = !popupOpen }

  function refresh() { if (service) service.check(true) }
  function togglePause() { if (service) service.setPaused(!paused) }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.running ? "󰑐" : "󰋩"
    slotSize: Style.bar.statusSlot
    opacity: root.paused ? 0.45 : 1.0
    tooltipText: root.paused ? "Daily background paused" : (root.title + (root.credit ? " — " + root.credit : ""))

    Behavior on opacity { NumberAnimation { duration: 160 } }

    onPressed: function(b) {
      if (b === Qt.RightButton) root.refresh()
      else if (b === Qt.MiddleButton) root.togglePause()
      else root.toggle()
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(320))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      anchors.fill: parent
      spacing: Style.space(10)

      // Today's picture
      BorderSurface {
        width: parent.width
        height: Math.round(width * 9 / 16)
        radius: Style.spacing.labelGap
        color: Style.normalFillFor(root.bar.foreground, Color.accent)
        borderSpec: Border.controlSpec("normal", root.bar.foreground, Color.accent)
        clip: true

        Image {
          anchors.fill: parent
          anchors.margins: Style.space(2)
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          cache: false
          sourceSize.width: Style.space(640)
          source: root.imageUrl
          visible: source !== ""
        }

        Text {
          anchors.centerIn: parent
          visible: root.imageUrl === ""
          text: root.running ? "󰑐" : "󰋩"
          color: root.bar.foreground
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.displayLarge
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: root.current && root.current.link ? Qt.PointingHandCursor : Qt.ArrowCursor
          onClicked: if (root.service) root.service.openLink()
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(3)

        Text {
          textFormat: Text.PlainText
          text: root.title
          color: root.bar.foreground
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.subtitle
          font.bold: true
          wrapMode: Text.WordWrap
          maximumLineCount: 2
          elide: Text.ElideRight
          width: parent.width
        }

        Text {
          textFormat: Text.PlainText
          text: root.credit
          color: Qt.darker(root.bar.foreground, 1.3)
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.WordWrap
          maximumLineCount: 2
          elide: Text.ElideRight
          width: parent.width
          visible: text !== ""
        }

        Text {
          textFormat: Text.PlainText
          text: root.providerLabel + (root.current && root.current.day ? "  ·  " + root.current.day : "")
            + (root.paused ? "  ·  paused" : "")
          color: Qt.darker(root.bar.foreground, 1.6)
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
          width: parent.width
        }

        Text {
          textFormat: Text.PlainText
          text: root.lastError
          color: root.bar.urgent
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
          maximumLineCount: 3
          elide: Text.ElideRight
          width: parent.width
          visible: text !== ""
        }
      }

      // Actions
      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Style.space(6)

        Button {
          iconText: "󰑐"
          text: "Refresh"
          foreground: root.bar.foreground
          iconSpinning: root.running
          enabled: !root.running
          opacity: enabled ? 1.0 : 0.5
          tooltipText: "Download today's picture again"
          onClicked: root.refresh()
        }

        Button {
          iconText: root.paused ? "󰐊" : "󰏤"
          text: root.paused ? "Resume" : "Pause"
          foreground: root.bar.foreground
          onClicked: root.togglePause()
        }

        Button {
          iconText: "󰖟"
          text: "Open"
          foreground: root.bar.foreground
          enabled: root.current && root.current.link
          opacity: enabled ? 1.0 : 0.5
          tooltipText: "Open the picture's page"
          onClicked: if (root.service) root.service.openLink()
        }
      }

      PanelSeparator {
        foreground: root.bar.foreground
        visible: root.history.length > 0 || root.canFetchOlder
      }

      // Previous days: one thumbnail per download, newest first, plus a
      // button that fetches the day before the oldest one.
      Flickable {
        id: strip
        width: parent.width
        height: Style.space(40)
        visible: root.history.length > 0 || root.canFetchOlder
        contentWidth: stripRow.width
        contentHeight: height
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        Row {
          id: stripRow
          spacing: Style.space(6)
          height: parent.height

          Repeater {
            model: root.history

            BorderSurface {
              id: thumb
              required property var modelData
              readonly property bool selected: modelData.applied === true
              width: Style.space(62)
              height: Style.space(40)
              radius: Style.spacing.labelGap
              color: selected ? Style.selectedFillFor(root.bar.foreground, Color.accent) : Style.normalFillFor(root.bar.foreground, Color.accent)
              borderSpec: selected ? Border.controlSpec("selected", root.bar.foreground, Color.accent) : Border.controlSpec("normal", root.bar.foreground, Color.accent)
              clip: true

              Image {
                anchors.fill: parent
                anchors.margins: Style.space(2)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                sourceSize.width: Style.space(124)
                source: thumb.modelData.path ? Util.fileUrl(thumb.modelData.path) : ""
                opacity: thumb.selected || thumbMouse.containsMouse ? 1.0 : 0.75
              }

              MouseArea {
                id: thumbMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: if (root.bar) root.bar.showTooltip(thumb, thumb.modelData.day + (thumb.modelData.title ? "  ·  " + thumb.modelData.title : ""))
                onExited: if (root.bar) root.bar.hideTooltip(thumb)
                onClicked: if (root.service) root.service.selectDay(thumb.modelData.day)
              }
            }
          }

          Button {
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰁍"
            text: "Older"
            foreground: root.bar.foreground
            fontSize: Style.font.bodySmall
            visible: root.canFetchOlder
            enabled: !root.running
            opacity: enabled ? 1.0 : 0.5
            tooltipText: root.service ? "Fetch " + root.service.olderDay : ""
            onClicked: if (root.service) root.service.fetchOlder()
          }
        }

        // Wheel scrolls the strip sideways.
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.NoButton
          onWheel: function(wheel) {
            var delta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.angleDelta.x
            strip.contentX = Math.max(0, Math.min(strip.contentWidth - strip.width, strip.contentX - delta))
          }
        }
      }

      PanelSeparator {
        foreground: root.bar.foreground
      }

      // Provider switcher
      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Style.space(6)

        Repeater {
          model: root.service ? root.service.providers : []

          Button {
            required property string modelData
            text: root.service ? root.service.providerLabels[modelData] : modelData
            foreground: root.bar.foreground
            selected: root.provider === modelData
            fontSize: Style.font.bodySmall
            onClicked: if (root.service) root.service.setProvider(modelData)
          }
        }
      }
    }
  }
}
