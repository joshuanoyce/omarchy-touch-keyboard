import QtQuick
import qs.Commons

// Keyboard settings, opened from the gear in the toolbar: layout, size,
// typing behaviour and rotation, like the Windows keyboard settings menu.
Rectangle {
  id: sheet
  required property var ctl
  required property var view

  color: view.bg
  z: 20

  MouseArea { anchors.fill: parent }

  Flickable {
    anchors.fill: parent
    anchors.margins: Style.space(6)
    contentHeight: column.height
    clip: true
    boundsBehavior: Flickable.StopAtBounds

    Column {
      id: column
      width: parent.width
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: sheet.ctl.t("settings.layout")
        color: sheet.view.tint(sheet.view.fg, 0.6)
        font.family: Style.font.family
        font.pixelSize: Math.round(sheet.view.labelPx * 0.6)
      }
      Flow {
        width: parent.width
        spacing: Style.space(6)
        Repeater {
          model: ["default", "split", "small", "traditional"]
          delegate: Chip {
            required property var modelData
            view: sheet.view
            label: sheet.ctl.t("layout." + modelData)
            on: sheet.ctl.layout === modelData
            onTapped: { sheet.ctl.set("layout", modelData); sheet.ctl.page = "abc" }
          }
        }
        Chip {
          view: sheet.view
          label: "−"
          onTapped: sheet.ctl.set("size", Math.max(0.7, Math.round((Number(sheet.ctl.setting("size")) - 0.1) * 10) / 10))
        }
        Chip {
          view: sheet.view
          label: sheet.ctl.t("settings.size").arg(Math.round(Number(sheet.ctl.setting("size")) * 100))
          onTapped: sheet.ctl.set("size", 1.0)
        }
        Chip {
          view: sheet.view
          label: "+"
          onTapped: sheet.ctl.set("size", Math.min(1.4, Math.round((Number(sheet.ctl.setting("size")) + 0.1) * 10) / 10))
        }
      }

      Text {
        textFormat: Text.PlainText
        text: sheet.ctl.t("settings.behaviour")
        color: sheet.view.tint(sheet.view.fg, 0.6)
        font.family: Style.font.family
        font.pixelSize: Math.round(sheet.view.labelPx * 0.6)
      }
      Flow {
        width: parent.width
        spacing: Style.space(6)
        Repeater {
          model: ["docked", "autoShow", "autoCap", "doubleSpacePeriod", "autoRotate", "rotationLocked", "swapPortrait", "windowHandles", "touchButtons", "dockStaysOpen"]
          delegate: Chip {
            required property var modelData
            view: sheet.view
            label: sheet.ctl.t("settings." + modelData)
            on: !!sheet.ctl.setting(modelData)
            onTapped: sheet.ctl.set(modelData, !sheet.ctl.setting(modelData))
          }
        }
      }

      Text {
        width: parent.width
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        text: sheet.ctl.t("settings.status")
          .arg(sheet.ctl.tabletMode ? sheet.ctl.t("status.tablet") : sheet.ctl.t("status.laptop"))
          .arg(sheet.ctl.imState === "bound" ? sheet.ctl.t("status.imOn") : sheet.ctl.t("status.imOff"))
        color: sheet.view.tint(sheet.view.fg, 0.5)
        font.family: Style.font.family
        font.pixelSize: Math.round(sheet.view.labelPx * 0.55)
      }
    }
  }
}
