import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons
import "Layouts.js" as Layouts

// The keyboard surface: a layer-shell panel that never takes keyboard focus,
// so the text field being typed into keeps it. Docked, it reserves its height
// and apps shrink above it; floating, it can be dragged anywhere.
PanelWindow {
  id: win

  required property var ctl

  readonly property var scr: ctl.keyboardScreen
  readonly property real screenW: scr ? scr.width : 1366
  readonly property real screenH: scr ? scr.height : 912
  readonly property bool small: ctl.layout === "small"
  readonly property bool traditional: ctl.layout === "traditional" && ctl.page === "abc"

  // Windows sizes the docked keyboard to roughly a third of a landscape screen
  // and a quarter of a portrait one; the size setting scales from there.
  readonly property real sizeScale: Math.max(0.7, Math.min(1.4, Number(ctl.setting("size")) || 1))
  readonly property real toolbarH: Math.round(Math.max(30, rowsH / 4 * 0.62))
  readonly property real rowsH: Math.round((ctl.portrait ? screenH * 0.25 : screenH * 0.34)
    * sizeScale * (small ? 0.78 : 1) * (traditional ? 1.2 : 1))
  readonly property real kbdH: rowsH + toolbarH + Style.space(10)
  readonly property real kbdW: ctl.docked ? screenW
    : Math.round(Math.min(screenW - 16, small ? Math.max(380, screenW * (ctl.portrait ? 0.8 : 0.42)) * sizeScale : screenW * 0.72))

  screen: scr
  visible: ctl.shown && !!scr
  color: "transparent"
  implicitHeight: kbdH
  implicitWidth: kbdW

  WlrLayershell.namespace: "omarchy-touch-keyboard"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ctl.docked ? ExclusionMode.Auto : ExclusionMode.Ignore

  anchors {
    bottom: true
    left: true
    right: ctl.docked
  }

  // Floating position, measured from the bottom-left corner.
  readonly property real defaultX: Math.round((screenW - kbdW) / 2)
  readonly property real defaultY: Math.round(screenH * 0.04)
  property real floatX: defaultX
  property real floatY: defaultY
  function clampFloat() {
    floatX = Math.max(0, Math.min(screenW - kbdW, floatX))
    floatY = Math.max(0, Math.min(screenH - kbdH, floatY))
  }
  function restoreFloat() {
    var x = Number(ctl.setting("floatX")), y = Number(ctl.setting("floatY"))
    floatX = x >= 0 ? x : defaultX
    floatY = y >= 0 ? y : defaultY
    clampFloat()
  }
  onKbdWChanged: clampFloat()
  onScreenWChanged: restoreFloat()
  Connections {
    target: win.ctl
    function onDockedChanged() { win.restoreFloat() }
    function onSettingsLoadedChanged() { win.restoreFloat() }
  }
  margins.left: ctl.docked ? 0 : floatX
  margins.bottom: ctl.docked ? 0 : floatY

  KeyboardView {
    anchors.fill: parent
    ctl: win.ctl
    win: win
  }
}
