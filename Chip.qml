import QtQuick
import qs.Commons

// A tappable option in the settings sheet.
Rectangle {
  id: chip
  required property var view
  property string label: ""
  property bool on: false
  signal tapped()

  height: Math.round(view.rowH * 0.62)
  width: text.implicitWidth + height * 0.9
  radius: view.radius
  color: area.pressed ? view.tint(view.accent, 0.45) : on ? view.tint(view.accent, 0.22) : view.tint(view.fg, 0.07)
  border.width: on ? 1 : 0
  border.color: view.accent

  Text {
    id: text
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: chip.label
    color: chip.on ? chip.view.accent : chip.view.fg
    font.family: Style.font.family
    font.pixelSize: Math.round(chip.height * 0.4)
  }
  MouseArea { id: area; anchors.fill: parent; onClicked: chip.tapped() }
}
