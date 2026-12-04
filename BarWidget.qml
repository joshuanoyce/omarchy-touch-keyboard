import QtQuick
import Quickshell
import qs.Ui
import qs.Commons
import qs.Commons as Commons

// Bar button: tap shows/hides the touch keyboard, right-click (or long-press
// with the pen's barrel button) toggles rotation lock.
BarWidget {
  id: root
  moduleName: "joshuanoyce.touch-keyboard"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property var service: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor("joshuanoyce.touch-keyboard") : null
  readonly property bool shown: !!service && service.shown
  readonly property bool locked: !!service && !!service.setting("rotationLocked")

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: String.fromCodePoint(0xF030C)
    active: root.shown
    activeColor: Commons.Color.accent
    tooltipText: root.locked ? strings.t("bar.tooltipLocked") : strings.t("bar.tooltip")
    onPressed: function(b) {
      if (b === Qt.RightButton) {
        if (root.service) root.service.toggleRotationLock()
        else root.bar.run("omarchy-shell touch-keyboard rotationLock")
      } else {
        if (root.service) root.service.toggle()
        else root.bar.run("omarchy-shell touch-keyboard toggle")
      }
    }
  }
}
