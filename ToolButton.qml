import QtQuick
import qs.Commons

// A button in the keyboard's top strip.
Item {
  id: tb
  required property var view
  property string glyph: ""
  property string label: ""
  property bool on: false
  signal tapped()

  width: Math.max(view.win.toolbarH * 1.25, row.implicitWidth + Style.space(16))
  height: view.win.toolbarH

  Rectangle {
    anchors.fill: parent
    anchors.margins: 3
    radius: tb.view.radius
    color: area.pressed ? tb.view.tint(tb.view.accent, 0.45) : (tb.on ? tb.view.tint(tb.view.accent, 0.22) : "transparent")
  }
  Row {
    id: row
    anchors.centerIn: parent
    spacing: Style.space(6)
    Text {
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: tb.glyph
      color: tb.on ? tb.view.accent : tb.view.fg
      font.family: Style.font.family
      font.pixelSize: Math.round(tb.view.win.toolbarH * 0.45)
    }
    Text {
      anchors.verticalCenter: parent.verticalCenter
      visible: tb.label !== ""
      textFormat: Text.PlainText
      text: tb.label
      color: tb.on ? tb.view.accent : tb.view.fg
      font.family: Style.font.family
      font.pixelSize: Math.round(tb.view.win.toolbarH * 0.38)
    }
  }
  MouseArea { id: area; anchors.fill: parent; onClicked: tb.tapped() }
}
