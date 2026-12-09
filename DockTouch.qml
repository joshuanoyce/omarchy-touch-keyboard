import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

// Keeps Omarchy's auto-hidden dock out after a finger brings it up.
//
// The dock comes out while the *pointer* is at its edge and hides 150 ms after
// the pointer leaves. A finger isn't the pointer, so a swipe up from the edge
// only flashes it. Plugins can't reach the dock itself (the shell only hands a
// plugin its own services), so this works through the pointer instead:
//
//  - A thin strip along the dock's edge (overlay layer) catches a finger that
//    touches or swipes in from that edge, and parks the (hidden) pointer on
//    the dock's edge. The dock sees the pointer there and stays out.
//  - While it's held, a see-through catcher covers the rest of the screen. A
//    tap there, a window opening or taking focus (an app started from the
//    dock), or a workspace change moves the pointer off and the dock tucks
//    away by itself.
//  - The mouse and touchpad keep the dock's own behaviour: when they reach the
//    strip it steps aside (no input region) until the pointer has moved well
//    away from that edge again.
Item {
  id: dt

  required property var ctl

  readonly property string shellJson: ctl.home + "/.config/omarchy/shell.json"
  property string dockPosition: "bottom"
  property string dockVisibility: "first-app"

  FileView {
    id: shellFile
    path: dt.shellJson
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var d = JSON.parse(shellFile.text() || "{}").dock || {}
        var pos = String(d.position || "bottom")
        dt.dockPosition = ["bottom", "top", "left", "right"].indexOf(pos) >= 0 ? pos : "bottom"
        var vis = String(d.visibility || (d.autohide === true ? "hidden" : "first-app"))
        dt.dockVisibility = vis
      } catch (e) {}
    }
  }

  readonly property var scr: ctl.keyboardScreen
  // "always" never hides and "off" never shows, so only the other two need help.
  readonly property bool active: ctl.settingsLoaded && ctl.setting("dockStaysOpen") && !!scr
                                 && (dockVisibility === "hidden" || dockVisibility === "first-app")
  readonly property bool vertical: dockPosition === "left" || dockPosition === "right"

  property bool pinned: false
  property bool mouseBypass: false      // the mouse is near the edge: let it reach the dock
  property double pinnedAt: 0

  readonly property int stripDepth: 8
  // How far in from the edge the dock's icons reach; the catcher leaves this
  // band alone so the icons stay tappable.
  readonly property int dockDepth: 76

  // ------------------------------------------------------------ pointer

  // Global position of a point given in this screen's coordinates.
  function globalX(x) { return Math.round((scr ? scr.x : 0) + x) }
  function globalY(y) { return Math.round((scr ? scr.y : 0) + y) }

  function warp(x, y) {
    Hyprland.dispatch("hl.dsp.cursor.move({ x = " + globalX(x) + ", y = " + globalY(y) + " })")
  }

  // A spot on the dock's edge, mid-way along it: inside the zone that keeps
  // the dock out, but below the icons so none of them shows as hovered.
  function parkPoint() {
    var w = scr.width, h = scr.height, inset = 3
    if (dockPosition === "top") return { x: w / 2, y: inset }
    if (dockPosition === "left") return { x: inset, y: h / 2 }
    if (dockPosition === "right") return { x: w - inset, y: h / 2 }
    return { x: w / 2, y: h - inset }
  }

  function pin() {
    if (!active) return
    var p = parkPoint()
    warp(p.x, p.y)
    pinned = true
    pinnedAt = Date.now()
  }

  // Put the dock away by moving the pointer off it: to where the screen was
  // tapped, or the middle of the focused window.
  function unpin(x, y) {
    if (!pinned) return
    pinned = false
    if (x !== undefined) warp(x, y)
    else activeProbe.running = true
  }

  Process {
    id: activeProbe
    command: ["hyprctl", "-j", "activewindow"]
    stdout: StdioCollector {
      onStreamFinished: {
        var x = dt.scr ? dt.scr.width / 2 : 0, y = dt.scr ? dt.scr.height / 2 : 0
        try {
          var c = JSON.parse(text)
          if (c && c.at && c.size) {
            x = c.at[0] + c.size[0] / 2 - (dt.scr ? dt.scr.x : 0)
            y = c.at[1] + c.size[1] / 2 - (dt.scr ? dt.scr.y : 0)
          }
        } catch (e) {}
        dt.warp(x, y)
      }
    }
  }

  onActiveChanged: if (!active) { pinned = false; mouseBypass = false }

  // The focused window's address. Hyprland repeats activewindowv2 whenever the
  // focused window's title changes, so only a different address counts.
  property string focusedAddress: ""
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var n = event ? String(event.name) : ""
      var changedFocus = false
      if (n === "activewindowv2") {
        var addr = String(event.data || "")
        changedFocus = addr !== dt.focusedAddress
        dt.focusedAddress = addr
      }
      if (!dt.pinned) return
      // The pointer parked on the dock can itself cause a focus event; ignore
      // the first moments after pinning.
      if (Date.now() - dt.pinnedAt < 400) return
      if (changedFocus || ["openwindow", "workspacev2", "activespecialv2", "fullscreen", "monitorremoved"].indexOf(n) >= 0) dt.unpin()
    }
  }

  // While the mouse has the strip out of the way, watch for it to leave.
  Process {
    id: cursorProbe
    command: ["hyprctl", "-j", "cursorpos"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var c = JSON.parse(text)
          var x = c.x - (dt.scr ? dt.scr.x : 0), y = c.y - (dt.scr ? dt.scr.y : 0)
          var w = dt.scr.width, h = dt.scr.height
          var dist = dt.dockPosition === "top" ? y : dt.dockPosition === "left" ? x
                   : dt.dockPosition === "right" ? w - x : h - y
          if (dist > dt.dockDepth + 60) dt.mouseBypass = false
        } catch (e) { dt.mouseBypass = false }
      }
    }
  }
  Timer {
    interval: 400
    repeat: true
    running: dt.mouseBypass && dt.active
    onTriggered: if (!cursorProbe.running) cursorProbe.running = true
  }

  // ------------------------------------------------------------ edge strip

  PanelWindow {
    id: strip
    visible: dt.active
    screen: dt.scr
    color: "transparent"
    anchors {
      bottom: dt.dockPosition === "bottom" || dt.vertical
      top: dt.dockPosition === "top" || dt.vertical
      left: dt.dockPosition === "left" || !dt.vertical
      right: dt.dockPosition === "right" || !dt.vertical
    }
    implicitWidth: dt.vertical ? dt.stripDepth : 0
    implicitHeight: dt.vertical ? 0 : dt.stripDepth
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-touch-dock-edge"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // No input while the dock is held or the mouse is about.
    mask: Region { item: dt.pinned || dt.mouseBypass ? null : stripArea }

    Item {
      id: stripArea
      anchors.fill: parent

      HoverHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onHoveredChanged: if (hovered) dt.mouseBypass = true
      }
      PointHandler {
        acceptedDevices: PointerDevice.TouchScreen
        onActiveChanged: if (active) dt.pin()
      }
    }
  }

  // ------------------------------------------------------------ catcher

  PanelWindow {
    id: catcher
    visible: dt.active && dt.pinned
    screen: dt.scr
    color: "transparent"
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "omarchy-touch-dock-catcher"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Item {
      id: dockBand
      x: dt.dockPosition === "right" ? catcher.width - dt.dockDepth : 0
      y: dt.dockPosition === "bottom" ? catcher.height - dt.dockDepth : 0
      width: dt.vertical ? dt.dockDepth : catcher.width
      height: dt.vertical ? catcher.height : dt.dockDepth
    }

    mask: Region {
      item: catcher.contentItem
      Region { item: dockBand; intersection: Intersection.Subtract }
    }

    MouseArea {
      anchors.fill: parent
      onPressed: (mouse) => dt.unpin(mouse.x, mouse.y)
    }
  }
}
