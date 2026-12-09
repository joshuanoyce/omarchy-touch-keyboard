import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

// Touch window dragging. Omarchy's floating windows have hyprbars title bars,
// but those (and Super + drag) only answer the mouse, so in tablet mode this
// lays a touch target over each title bar, leaving its buttons alone. Without
// title bars it falls back to a pill on the window's top edge. Grips on the
// two bottom corners resize (the top corners belong to the title bar buttons).
//
// The surface covers the screen but only the pills take input (mask), so
// everything else passes through to the windows below.
//
// Title-bar buttons: Omarchy's title bars accept a touch on their close /
// tile / maximize / minimize buttons only when the *mouse pointer* is over
// that window too. With the Type Cover attached the pointer stays wherever the
// touchpad left it, so taps on those buttons are ignored. With the
// touchButtons setting on (any mode) this lays its own targets over the
// buttons and runs the same commands Omarchy gives them. A mouse click on a
// target does the same thing, and the target draws the hover highlight the
// title bar would.
PanelWindow {
  id: win

  required property var ctl

  readonly property var scr: ctl.keyboardScreen
  // Title drag + corner grips: tablet mode only. Button targets: any mode.
  readonly property bool dragActive: ctl.handlesActive
  readonly property bool buttonsActive: ctl.buttonsActive
  readonly property bool active: (dragActive || buttonsActive) && !!scr

  screen: scr
  visible: active
  color: "transparent"
  anchors { top: true; bottom: true; left: true; right: true }
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.namespace: "omarchy-touch-handles"
  WlrLayershell.layer: WlrLayer.Top
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  readonly property real pillW: Math.round(Math.max(64, Style.space(72)))
  readonly property real pillH: Math.round(Math.max(6, Style.space(6)))
  // The touch target is far bigger than the drawn pill: fingers are blunt.
  readonly property real hitW: pillW + 48
  readonly property real hitH: 34

  // Title bar height from hyprbars; 0 when it isn't loaded.
  property int titleH: 0
  readonly property int titleButtonsW: 110

  // Omarchy's title-bar buttons (default/hypr/workspace-modes.lua), from the
  // right edge inwards: close, tile, maximize, minimize. Size 20, laid out by
  // bar_padding / bar_button_padding like the titlebars plugin does.
  readonly property int buttonSize: 20
  property int barPadding: 10
  property int buttonPadding: 8
  readonly property int buttonCount: 4

  // How many buttons fit on a bar this wide (titlebars' getVisibleButtonCount).
  function visibleButtons(w) {
    var space = w - barPadding * 2
    var n = 0
    while (n < buttonCount && space >= buttonSize + buttonPadding) { space -= buttonSize + buttonPadding; n++ }
    return n
  }

  // Windows Omarchy gives no title bar (helpers.lua self_framed_apps, plus the
  // no_bar rules in workspace-modes.lua). Chromium browsers only get one when
  // set to the system title bar, which can't be seen from here, so they are
  // left alone rather than risk covering the browser's own buttons.
  readonly property var noBarClass: /^((google-)?[cC]hrom(e|ium)|[bB]rave-(browser|origin)|[mM]icrosoft-edge|Vivaldi-stable|helium)$|^WebcamOverlay-(small|medium|large)$/
  function hasTitleBar(c) {
    if (titleH <= 0) return false
    if (noBarClass.test(String(c.class || ""))) return false
    var tags = c.tags || []
    for (var i = 0; i < tags.length; i++) if (String(tags[i]).replace(/\*$/, "") === "pip") return false
    if (c.class === "Hermes" && c.title === "Hermes HUD") return false
    return true
  }

  function runButton(a, index) {
    if (!isAddress(a)) return
    var target = "window = \"address:" + a + "\""
    if (index === 0) Hyprland.dispatch("hl.dsp.window.close({ " + target + " })")
    else if (index === 1) Quickshell.execDetached(["omarchy-hyprland-window-tile", a])
    else if (index === 2) toggleMaximized(a)
    else if (index === 3) Quickshell.execDetached(["omarchy-hyprland-window-minimize", a])
    refresh()
  }

  Process {
    id: titleProbe
    command: ["hyprctl", "-j", "getoption", "plugin:hyprbars:bar_height"]
    stdout: StdioCollector {
      onStreamFinished: {
        try { win.titleH = Math.max(0, Number(JSON.parse(text).int) || 0) } catch (e) { win.titleH = 0 }
      }
    }
  }
  Process {
    id: paddingProbe
    command: ["sh", "-c", "hyprctl -j getoption plugin:hyprbars:bar_padding; hyprctl -j getoption plugin:hyprbars:bar_button_padding"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var parts = text.trim().split(/\n(?=\{)/)
          win.barPadding = Math.max(0, Number(JSON.parse(parts[0]).int) || 10)
          win.buttonPadding = Math.max(0, Number(JSON.parse(parts[1]).int) || 8)
        } catch (e) {}
      }
    }
  }
  Component.onCompleted: { titleProbe.running = true; paddingProbe.running = true }

  property var monitorInfo: null
  property var handles: []
  property var dragging: null        // { address, ... } while a finger holds a handle

  function monitorFor() {
    var ms = Hyprland.monitors.values
    for (var i = 0; i < ms.length; i++)
      if (scr && ms[i].name === scr.name) return ms[i].lastIpcObject
    return null
  }

  // Windows that get a handle: floating, mapped, not fullscreen, on this
  // screen's visible workspaces, and whose top edge isn't covered by a window
  // above them (focus order stands in for stacking order with floating windows).
  function rebuild() {
    var mon = monitorFor()
    monitorInfo = mon
    if (!mon) { handles = []; return }
    var visibleWs = [mon.activeWorkspace ? mon.activeWorkspace.id : -1,
                     mon.specialWorkspace ? mon.specialWorkspace.id : 0]
    var wins = []
    var tops = Hyprland.toplevels.values
    for (var i = 0; i < tops.length; i++) {
      var c = tops[i].lastIpcObject
      if (!c || !c.at || !c.size || !c.mapped || c.hidden) continue
      if (!c.workspace || visibleWs.indexOf(c.workspace.id) < 0 || c.workspace.id === 0) continue
      wins.push(c)
    }
    var out = []
    for (var j = 0; j < wins.length; j++) {
      var w = wins[j]
      // Maximized (fullscreen mode 1) keeps its title bar, so it keeps a
      // handle for double-tap-to-restore; real fullscreen gets nothing.
      var maximized = w.fullscreen === 1
      if (!w.floating || (w.fullscreen && !maximized)) continue
      var coveredAt = function(px, py) {
        for (var k = 0; k < wins.length; k++) {
          var o = wins[k]
          if (o === w || o.focusHistoryID >= w.focusHistoryID) continue
          var top = o.at[1] - (o.floating ? titleH : 0)
          if (px >= o.at[0] && px <= o.at[0] + o.size[0] && py >= top && py <= o.at[1] + o.size[1]) return true
        }
        return false
      }
      var bottom = w.at[1] + w.size[1]
      var title = dragActive && !coveredAt(w.at[0] + w.size[0] / 2, titleH > 0 ? w.at[1] - titleH / 2 : w.at[1] + 6)
      var gripBL = dragActive && !maximized && !coveredAt(w.at[0] + 4, bottom - 4)
      var gripBR = dragActive && !maximized && !coveredAt(w.at[0] + w.size[0] - 4, bottom - 4)
      var buttons = []
      if (buttonsActive && hasTitleBar(w)) {
        var n = visibleButtons(w.size[0])
        var off = barPadding
        for (var b = 0; b < n; b++) {
          var bx = w.size[0] - buttonSize - off            // relative to the window's left edge
          if (!coveredAt(w.at[0] + bx + buttonSize / 2, w.at[1] - titleH / 2)) buttons.push({ index: b, x: bx })
          off += buttonSize + buttonPadding
        }
      }
      if (!title && !gripBL && !gripBR && buttons.length === 0) continue
      out.push({
        address: String(w.address),
        x: w.at[0] - mon.x, y: w.at[1] - mon.y, w: w.size[0], h: w.size[1],
        focused: w.focusHistoryID === 0, title: title, gripBL: gripBL, gripBR: gripBR, maximized: maximized,
        buttons: buttons
      })
    }
    handles = out
  }

  function refresh() {
    if (!active || dragging) return
    Hyprland.refreshMonitors()
    Hyprland.refreshToplevels()
    rebuildTimer.restart()
  }

  Timer { id: rebuildTimer; interval: 60; onTriggered: win.rebuild() }
  // Apps resize themselves without telling Hyprland's event socket, so poll
  // gently while the handles are up.
  Timer { interval: win.dragActive ? 1000 : 3000; repeat: true; running: win.active; onTriggered: win.refresh() }
  onActiveChanged: refresh()
  onDragActiveChanged: refresh()
  onButtonsActiveChanged: refresh()

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var n = event ? String(event.name) : ""
      if (["openwindow", "closewindow", "movewindow", "movewindowv2", "changefloatingmode", "workspace",
           "workspacev2", "activewindow", "activewindowv2", "fullscreen", "activespecial",
           "activespecialv2", "focusedmon", "monitoradded", "monitorremoved"].indexOf(n) >= 0) win.refresh()
      if (n === "configreloaded") { titleProbe.running = true; paddingProbe.running = true }
    }
  }

  // ---------------------------------------------------------------- moving

  function isAddress(a) { return /^0x[0-9a-fA-F]+$/.test(a) }

  // ---------------------------------------------------------------- dragging

  readonly property int minW: 220
  readonly property int minH: 140
  readonly property real gripSize: 44

  property var pending: null          // { x, y, w, h, resize } waiting to be sent

  function queue(geo) {
    pending = geo
    if (!moveTimer.running) moveTimer.start()
  }

  // One dispatch per frame or so, sent over the Hyprland socket.
  Timer {
    id: moveTimer
    interval: 16
    repeat: true
    onTriggered: if (!win.sendPending()) stop()
  }

  function sendPending() {
    if (!pending || !dragging) return false
    var g = pending
    pending = null
    var a = dragging.address
    if (!isAddress(a)) return false
    var target = ", window = \"address:" + a + "\" })"
    var mon = monitorInfo
    var ox = mon ? mon.x : 0, oy = mon ? mon.y : 0
    // Hyprland resizes around the window's centre, so move it back into
    // place afterwards to keep the opposite corner still.
    if (g.resize) Hyprland.dispatch("hl.dsp.window.resize({ x = " + g.w + ", y = " + g.h + target)
    Hyprland.dispatch("hl.dsp.window.move({ x = " + (g.x + ox) + ", y = " + (g.y + oy) + target)
    return true
  }

  function focusWindow(a) {
    if (isAddress(a)) Hyprland.dispatch("hl.dsp.focus({ window = \"address:" + a + "\" })")
  }

  // mode: "move", "bl" or "br"
  function beginDrag(h, mode, gx, gy) {
    var m = h.modelData
    h.gx = m.x; h.gy = m.y; h.gw = m.w; h.gh = m.h
    dragging = { address: m.address, mode: mode, x0: m.x, y0: m.y, w0: m.w, h0: m.h, gx0: gx, gy0: gy,
                 t0: Date.now(), moved: false, maximized: !!m.maximized }
    focusWindow(m.address)
  }

  function updateDrag(h, gx, gy) {
    var d = dragging
    if (!d || d.address !== h.modelData.address) return
    var dx = gx - d.gx0, dy = gy - d.gy0
    if (Math.abs(dx) > 10 || Math.abs(dy) > 10) d.moved = true
    if (!d.moved || d.maximized) return
    var sw = win.width, sh = win.height
    var x = d.x0, y = d.y0, w = d.w0, hh = d.h0
    if (d.mode === "move") {
      // Keep at least part of the window and its title bar on screen.
      x = Math.max(-w + 80, Math.min(sw - 80, d.x0 + dx))
      y = Math.max(titleH, Math.min(sh - 40, d.y0 + dy))
    } else {
      hh = Math.max(minH, Math.min(sh - d.y0, d.h0 + dy))
      if (d.mode === "br") {
        w = Math.max(minW, Math.min(sw - d.x0, d.w0 + dx))
      } else {
        w = Math.max(minW, Math.min(d.x0 + d.w0, d.w0 - dx))
        x = d.x0 + d.w0 - w
      }
    }
    x = Math.round(x); y = Math.round(y); w = Math.round(w); hh = Math.round(hh)
    h.gx = x; h.gy = y; h.gw = w; h.gh = hh
    queue({ x: x, y: y, w: w, h: hh, resize: d.mode !== "move" })
  }

  // Double-tap a title bar to maximize or restore, like the mouse double-click
  // Omarchy's title bars already do.
  property var lastTap: null
  function toggleMaximized(a) {
    if (isAddress(a)) Hyprland.dispatch("hl.dsp.window.fullscreen({ mode = \"maximized\", action = \"toggle\", window = \"address:" + a + "\" })")
  }

  function endDrag() {
    sendPending()
    moveTimer.stop()
    var d = dragging
    if (d && d.mode === "move" && !d.moved && Date.now() - d.t0 < 350) {
      var now = Date.now()
      if (lastTap && lastTap.address === d.address && now - lastTap.t < 450) {
        lastTap = null
        toggleMaximized(d.address)
      } else {
        lastTap = { address: d.address, t: now }
      }
    } else {
      lastTap = null
    }
    Qt.callLater(function() {
      win.dragging = null
      win.refresh()
    })
  }

  // ---------------------------------------------------------------- handles

  mask: Region { regions: win.hitRegions }
  property var hitRegions: []
  function collectRegions() {
    var list = []
    for (var i = 0; i < repeater.count; i++) {
      var it = repeater.itemAt(i)
      if (!it) continue
      if (it.modelData.title) list.push(it.titleRegion)
      if (it.modelData.gripBL) list.push(it.blRegion)
      if (it.modelData.gripBR) list.push(it.brRegion)
      for (var b = 0; b < it.buttonRegions.length; b++) list.push(it.buttonRegions[b])
    }
    hitRegions = list
  }
  onHandlesChanged: Qt.callLater(collectRegions)

  // The two-stroke corner mark drawn on a resize grip.
  component Grip: Item {
    id: grip
    property bool rightCorner: true
    property bool lit: false
    readonly property color ink: lit ? Color.accent : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.6)
    Rectangle {
      width: 16; height: 3; radius: 1.5; color: grip.ink
      x: grip.rightCorner ? grip.width / 2 - width + 1 : grip.width / 2 - 1
      y: grip.height / 2 - height + 1
    }
    Rectangle {
      width: 3; height: 16; radius: 1.5; color: grip.ink
      x: grip.rightCorner ? grip.width / 2 - width + 1 : grip.width / 2 - 1
      y: grip.height / 2 - height + 1
    }
  }

  Repeater {
    id: repeater
    model: win.handles

    // A zero-size holder; its children sit at screen coordinates.
    delegate: Item {
      id: handle
      required property var modelData
      readonly property bool held: !!win.dragging && win.dragging.address === modelData.address
      readonly property string heldMode: held ? win.dragging.mode : ""
      // Live geometry while a finger holds this window, else Hyprland's.
      property real gx: 0
      property real gy: 0
      property real gw: 0
      property real gh: 0
      readonly property real wx: held ? gx : modelData.x
      readonly property real wy: held ? gy : modelData.y
      readonly property real ww: held ? gw : modelData.w
      readonly property real wh: held ? gh : modelData.h
      readonly property bool onTitle: win.titleH > 0
      readonly property bool lit: held || modelData.focused

      property Region titleRegion: Region { item: titleArea }
      property Region blRegion: Region { item: gripBL }
      property Region brRegion: Region { item: gripBR }
      property var buttonRegions: []
      function collectButtons() {
        var list = []
        for (var i = 0; i < buttonRepeater.count; i++) {
          var b = buttonRepeater.itemAt(i)
          if (b) list.push(b.region)
        }
        buttonRegions = list
        Qt.callLater(win.collectRegions)
      }

      // Targets over the title bar's buttons: one bar-high column per button,
      // as wide as the button plus the gap beside it, so a fingertip that
      // lands between two buttons still picks the nearer one.
      Repeater {
        id: buttonRepeater
        model: handle.modelData.buttons || []
        onCountChanged: Qt.callLater(handle.collectButtons)
        delegate: Item {
          id: btn
          required property var modelData
          readonly property real pitch: win.buttonSize + win.buttonPadding
          property Region region: Region { item: btn }
          x: Math.round(handle.wx + modelData.x - win.buttonPadding / 2)
          y: Math.round(handle.wy - win.titleH)
          width: pitch
          height: win.titleH
          onXChanged: Qt.callLater(win.collectRegions)
          onYChanged: Qt.callLater(win.collectRegions)
          Component.onCompleted: Qt.callLater(handle.collectButtons)

          // The title bar's own hover look: a disc in the bar's text colour.
          Rectangle {
            x: win.buttonPadding / 2
            y: Math.round((win.titleH - win.buttonSize) / 2)
            width: win.buttonSize
            height: win.buttonSize
            radius: width / 2
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.18)
            visible: btnMA.pressed || btnMA.containsMouse
          }

          MouseArea {
            id: btnMA
            anchors.fill: parent
            hoverEnabled: true
            onClicked: win.runButton(handle.modelData.address, btn.modelData.index)
          }
        }
      }

      function globalPos(area, mouse) {
        var p = area.mapToItem(null, mouse.x, mouse.y)
        return { x: p.x, y: p.y }
      }

      Item {
        id: titleArea
        visible: handle.modelData.title
        x: handle.onTitle ? Math.round(handle.wx + 8) : Math.round(handle.wx + handle.ww / 2 - width / 2)
        y: handle.onTitle ? Math.round(handle.wy - win.titleH) : Math.round(Math.max(0, handle.wy - height / 2 + 4))
        width: handle.onTitle ? Math.max(60, handle.ww - 8 - win.titleButtonsW) : win.hitW
        height: handle.onTitle ? win.titleH : win.hitH
        onXChanged: Qt.callLater(win.collectRegions)
        onYChanged: Qt.callLater(win.collectRegions)
        onWidthChanged: Qt.callLater(win.collectRegions)

        Rectangle {
          // On a title bar: a slim line along its top; otherwise a pill.
          anchors.horizontalCenter: parent.horizontalCenter
          anchors.verticalCenter: handle.onTitle ? undefined : parent.verticalCenter
          anchors.top: handle.onTitle ? parent.top : undefined
          anchors.topMargin: 3
          width: win.pillW
          height: handle.onTitle ? (handle.heldMode === "move" ? 5 : 3) : (handle.heldMode === "move" ? win.pillH + 2 : win.pillH)
          radius: height / 2
          color: handle.lit ? Color.accent : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.55)
          border.width: 1
          border.color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.6)
        }

        MouseArea {
          id: titleMA
          anchors.fill: parent
          preventStealing: true
          onPressed: (mouse) => { var g = handle.globalPos(titleMA, mouse); win.beginDrag(handle, "move", g.x, g.y) }
          onPositionChanged: (mouse) => { var g = handle.globalPos(titleMA, mouse); win.updateDrag(handle, g.x, g.y) }
          onReleased: win.endDrag()
          onCanceled: win.endDrag()
        }
      }

      Grip {
        id: gripBL
        rightCorner: false
        width: win.gripSize
        height: win.gripSize
        visible: handle.modelData.gripBL
        lit: handle.heldMode === "bl" || handle.modelData.focused
        // The corner mark sits just inside the window's corner.
        x: Math.round(handle.wx - width / 2 + 10)
        y: Math.round(handle.wy + handle.wh - height / 2 - 10)
        onXChanged: Qt.callLater(win.collectRegions)
        onYChanged: Qt.callLater(win.collectRegions)
        MouseArea {
          id: blMA
          anchors.fill: parent
          preventStealing: true
          onPressed: (mouse) => { var g = handle.globalPos(blMA, mouse); win.beginDrag(handle, "bl", g.x, g.y) }
          onPositionChanged: (mouse) => { var g = handle.globalPos(blMA, mouse); win.updateDrag(handle, g.x, g.y) }
          onReleased: win.endDrag()
          onCanceled: win.endDrag()
        }
      }

      Grip {
        id: gripBR
        width: win.gripSize
        height: win.gripSize
        visible: handle.modelData.gripBR
        lit: handle.heldMode === "br" || handle.modelData.focused
        x: Math.round(handle.wx + handle.ww - width / 2 - 10)
        y: Math.round(handle.wy + handle.wh - height / 2 - 10)
        onXChanged: Qt.callLater(win.collectRegions)
        onYChanged: Qt.callLater(win.collectRegions)
        MouseArea {
          id: brMA
          anchors.fill: parent
          preventStealing: true
          onPressed: (mouse) => { var g = handle.globalPos(brMA, mouse); win.beginDrag(handle, "br", g.x, g.y) }
          onPositionChanged: (mouse) => { var g = handle.globalPos(brMA, mouse); win.updateDrag(handle, g.x, g.y) }
          onReleased: win.endDrag()
          onCanceled: win.endDrag()
        }
      }
    }
  }
}
