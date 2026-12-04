import QtQuick
import qs.Commons
import "Emoji.js" as Emoji
import "Layouts.js" as Layouts

// Emoji page: a sideways-scrolling grid like Windows', category tabs below,
// recently used first.
Item {
  id: panel
  required property var ctl
  required property var view

  readonly property var recent: ctl.setting("recentEmoji") || []
  property int category: -2           // -2 = choose on first show, -1 = recent
  readonly property int shownCategory: category === -2 ? (recent.length ? -1 : 0) : category
  readonly property var items: shownCategory === -1 ? recent : Emoji.items(shownCategory)
  readonly property bool kaomoji: shownCategory >= 0 && Emoji.CATEGORIES[shownCategory].id === "kaomoji"
  readonly property real tabH: Math.round(height * 0.22)
  readonly property int gridRows: kaomoji ? 3 : 4
  readonly property real cell: (height - tabH) / gridRows

  GridView {
    id: grid
    anchors { left: parent.left; right: parent.right; top: parent.top; bottom: tabs.top }
    flow: GridView.FlowTopToBottom
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    cellHeight: panel.cell
    cellWidth: panel.kaomoji ? panel.cell * 3.2 : panel.cell * 1.15
    model: panel.items
    delegate: Item {
      required property var modelData
      width: grid.cellWidth
      height: grid.cellHeight
      Rectangle {
        anchors.fill: parent
        anchors.margins: 2
        radius: panel.view.radius
        color: tap.pressed ? panel.view.tint(panel.view.accent, 0.45) : "transparent"
      }
      Text {
        anchors.centerIn: parent
        width: parent.width - 4
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight
        textFormat: Text.PlainText
        text: modelData
        color: panel.view.fg
        font.family: Style.font.family
        font.pixelSize: panel.kaomoji ? Math.round(panel.cell * 0.28) : Math.round(panel.cell * 0.52)
      }
      MouseArea { id: tap; anchors.fill: parent; onClicked: panel.ctl.typeEmoji(modelData) }
    }
  }

  Text {
    anchors.centerIn: grid
    visible: panel.items.length === 0
    textFormat: Text.PlainText
    text: panel.ctl.t("emoji.noRecent")
    color: panel.view.tint(panel.view.fg, 0.5)
    font.family: Style.font.family
    font.pixelSize: Math.round(panel.view.labelPx * 0.8)
  }

  Row {
    id: tabs
    anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
    height: panel.tabH
    readonly property var labels: ["abc", "🕘"].concat(Emoji.CATEGORIES.map(function(c) { return c.icon }), [Layouts.ICON.backspace])
    readonly property real tabW: width / labels.length

    Repeater {
      model: tabs.labels
      delegate: Item {
        required property var modelData
        required property int index
        readonly property int cat: index - 2
        readonly property bool current: index >= 1 && index < tabs.labels.length - 1 && cat === panel.shownCategory
        width: tabs.tabW
        height: tabs.height
        Rectangle {
          anchors.fill: parent
          anchors.margins: 2
          radius: panel.view.radius
          color: tabTap.pressed ? panel.view.tint(panel.view.accent, 0.45)
            : current ? panel.view.tint(panel.view.accent, 0.22) : panel.view.tint(panel.view.fg, 0.055)
        }
        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: modelData
          color: current ? panel.view.accent : panel.view.fg
          font.family: Style.font.family
          font.pixelSize: Math.round(parent.height * 0.42)
        }
        MouseArea {
          id: tabTap
          anchors.fill: parent
          onClicked: {
            if (index === 0) panel.ctl.page = "abc"
            else if (index === tabs.labels.length - 1) panel.ctl.tapSym("BackSpace")
            else { panel.category = cat; grid.positionViewAtBeginning() }
          }
        }
      }
    }
  }
}
