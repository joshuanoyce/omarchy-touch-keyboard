import QtQuick
import qs.Commons
import "Layouts.js" as Layouts

// Everything drawn inside the keyboard window: the Windows 11 style toolbar,
// the keys, the long-press accent strip, the emoji page and the settings sheet.
//
// All key input goes through one MultiPointTouchArea that hit-tests the key
// rectangles itself, so two thumbs can type at once; Qt's per-item mouse
// emulation would only follow one finger.
Item {
  id: view

  required property var ctl
  required property var win

  readonly property color fg: Color.foreground
  readonly property color bg: Color.background
  readonly property color accent: Color.accent
  function tint(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  readonly property real pad: Style.space(5)
  readonly property real radius: Math.min(Style.cornerRadius, 8)
  readonly property int keyGap: Math.max(3, Math.round(keyArea.height / 64))
  readonly property real labelPx: Math.max(13, Math.round(keyArea.height / (ctl.layout === "traditional" ? 5 : 4) * 0.34))
  readonly property real rowH: keyArea.height / Math.max(1, rowCount)
  readonly property int rowCount: {
    var rows = 1
    for (var i = 0; i < rects.length; i++) rows = Math.max(rows, rects[i].row + 1)
    return rows
  }

  // Win11 shows digits on the top letter row; flick up on a key to type it.
  readonly property var topDigits: ({ q: "1", w: "2", e: "3", r: "4", t: "5", y: "6", u: "7", i: "8", o: "9", p: "0" })
  readonly property bool showDigits: ctl.page === "abc" && ctl.layout !== "traditional"

  readonly property var rects: Layouts.layoutKeys(ctl.layout, ctl.page, ctl.fieldFocused ? ctl.purpose : 0, ctl.fn,
                                                  keyArea.width, keyArea.height, ctl.portrait)

  Rectangle {
    anchors.fill: parent
    color: view.bg
    radius: view.ctl.docked ? 0 : Math.min(Style.cornerRadius, 12)
    border.width: view.ctl.docked ? 0 : 1
    border.color: view.tint(view.fg, 0.18)
    Rectangle {
      visible: view.ctl.docked
      anchors { left: parent.left; right: parent.right; top: parent.top }
      height: 1
      color: view.tint(view.fg, 0.18)
    }
  }

  // Taps on the background (between controls) must not reach the window below.
  MouseArea { anchors.fill: parent }

  // ---------------------------------------------------------------- toolbar

  Item {
    id: toolbar
    anchors { left: parent.left; right: parent.right; top: parent.top; leftMargin: view.pad; rightMargin: view.pad }
    height: win.toolbarH

    Row {
      anchors { left: parent.left; verticalCenter: parent.verticalCenter }
      ToolButton {
        view: view
        glyph: Layouts.ICON.cog
        on: view.ctl.menuOpen
        onTapped: view.ctl.menuOpen = !view.ctl.menuOpen
      }
      ToolButton {
        view: view
        glyph: Layouts.ICON.emoji
        on: view.ctl.page === "emoji"
        onTapped: { view.ctl.menuOpen = false; view.ctl.page = view.ctl.page === "emoji" ? "abc" : "emoji" }
      }
      ToolButton {
        view: view
        glyph: Layouts.ICON.clipboard
        onTapped: view.ctl.openClipboard()
      }
      ToolButton {
        view: view
        glyph: view.ctl.setting("rotationLocked") ? Layouts.ICON.lock : Layouts.ICON.rotate
        on: view.ctl.setting("rotationLocked")
        visible: view.ctl.setting("autoRotate")
        onTapped: view.ctl.toggleRotationLock()
      }
    }

    // Status of one-shot modifiers, like the Windows key labels.
    Text {
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: view.ctl.shift === 2 ? view.ctl.t("status.caps") : ""
      color: view.accent
      font.family: Style.font.family
      font.pixelSize: Math.round(win.toolbarH * 0.36)
    }

    Row {
      anchors { right: parent.right; verticalCenter: parent.verticalCenter }
      // Drag handle, floating only.
      Item {
        visible: !view.ctl.docked
        width: win.toolbarH * 2
        height: win.toolbarH
        Text {
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: Layouts.ICON.move
          color: view.tint(view.fg, dragArea.pressed ? 1 : 0.6)
          font.family: Style.font.family
          font.pixelSize: Math.round(win.toolbarH * 0.45)
        }
        MouseArea {
          id: dragArea
          anchors.fill: parent
          property real g0x; property real g0y; property real fx0; property real fy0
          function globalPos(mouse) {
            var p = dragArea.mapToItem(null, mouse.x, mouse.y)
            return { x: win.floatX + p.x, y: win.screenH - win.floatY - win.kbdH + p.y }
          }
          onPressed: (mouse) => {
            var g = globalPos(mouse)
            g0x = g.x; g0y = g.y; fx0 = win.floatX; fy0 = win.floatY
          }
          onPositionChanged: (mouse) => {
            var g = globalPos(mouse)
            win.floatX = fx0 + (g.x - g0x)
            win.floatY = fy0 - (g.y - g0y)
            win.clampFloat()
          }
          onReleased: {
            view.ctl.set("floatX", Math.round(win.floatX))
            view.ctl.set("floatY", Math.round(win.floatY))
          }
        }
      }
      ToolButton {
        view: view
        visible: view.ctl.layout !== "small"
        glyph: view.ctl.docked ? Layouts.ICON.undock : Layouts.ICON.dock
        onTapped: view.ctl.set("docked", !view.ctl.setting("docked"))
      }
      ToolButton {
        view: view
        glyph: Layouts.ICON.close
        onTapped: view.ctl.hide()
      }
    }
  }

  // ---------------------------------------------------------------- keys

  Item {
    id: keyArea
    anchors {
      left: parent.left; right: parent.right; top: toolbar.bottom; bottom: parent.bottom
      leftMargin: view.pad; rightMargin: view.pad; bottomMargin: view.pad
    }
    visible: view.ctl.page !== "emoji"

    property var pressed: ({})

    Repeater {
      model: view.rects
      delegate: Item {
        id: keyItem
        required property var modelData
        required property int index
        readonly property var key: modelData.key
        readonly property bool isChar: key.a === "char"
        readonly property bool down: !!keyArea.pressed[index]
        readonly property bool latched: (key.a === "shift" && view.ctl.shift > 0)
          || (key.a === "caps" && view.ctl.shift === 2)
          || (key.a === "ctrl" && view.ctl.ctrl) || (key.a === "alt" && view.ctl.alt)
          || (key.a === "super" && view.ctl.superKey) || (key.a === "fn" && view.ctl.fn)
        readonly property string hintText: view.ctl.superKey ? view.ctl.superHint(key)
          : (isChar && view.ctl.ctrl && Layouts.CTRL_HINTS[key.v] ? view.ctl.t(Layouts.CTRL_HINTS[key.v]) : "")
        readonly property string digit: isChar && view.showDigits ? (view.topDigits[key.v] || "") : ""

        x: modelData.x; y: modelData.y; width: modelData.w; height: modelData.h

        Rectangle {
          anchors.fill: parent
          anchors.margins: view.keyGap / 2
          radius: view.radius
          color: keyItem.down ? view.tint(view.accent, 0.55)
            : keyItem.latched ? view.tint(view.accent, 0.22)
            : (keyItem.isChar || keyItem.key.a === "space" || keyItem.key.a === "text")
              ? view.tint(view.fg, 0.11) : view.tint(view.fg, 0.055)
          border.width: keyItem.latched ? 1 : 0
          border.color: view.accent

          Text {
            anchors.centerIn: parent
            anchors.verticalCenterOffset: keyItem.hintText !== "" ? -parent.height * 0.12 : 0
            textFormat: Text.PlainText
            text: {
              var k = keyItem.key
              if (k.a === "shift") return view.ctl.shift === 2 ? Layouts.ICON.caps : Layouts.ICON.shift
              if (k.a === "char" && view.ctl.shift) return k.l.toUpperCase()
              return k.l
            }
            color: keyItem.latched ? view.accent : view.fg
            font.family: Style.font.family
            font.pixelSize: keyItem.isChar ? view.labelPx : Math.round(view.labelPx * 0.8)
          }
          Text {
            visible: keyItem.digit !== ""
            anchors { right: parent.right; top: parent.top; margins: Math.max(3, parent.height * 0.08) }
            textFormat: Text.PlainText
            text: keyItem.digit
            color: view.tint(view.fg, 0.5)
            font.family: Style.font.family
            font.pixelSize: Math.round(view.labelPx * 0.55)
          }
          Text {
            visible: keyItem.hintText !== ""
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: parent.height * 0.08 }
            width: parent.width - 4
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: keyItem.hintText
            color: view.accent
            font.family: Style.font.family
            font.pixelSize: Math.round(view.labelPx * 0.45)
          }
          // Caps Lock bar, as on Windows.
          Rectangle {
            visible: keyItem.key.a === "shift" && view.ctl.shift === 2
            anchors { horizontalCenter: parent.horizontalCenter; bottom: parent.bottom; bottomMargin: parent.height * 0.12 }
            width: parent.width * 0.3; height: 2
            color: view.accent
          }
        }
      }
    }

    // ------------------------------------------------------------ touch

    property var pointers: ({})

    function keyAt(x, y) {
      var r = view.rects
      for (var i = 0; i < r.length; i++)
        if (x >= r[i].x && x < r[i].x + r[i].w && y >= r[i].y && y < r[i].y + r[i].h) return i
      return -1
    }

    function setPressed(index, on) {
      var next = ({})
      for (var k in pressed) if (pressed[k]) next[k] = true
      if (on) next[index] = true
      else delete next[index]
      pressed = next
    }

    function press(id, x, y) {
      var i = keyAt(x, y)
      if (i < 0) return
      var key = view.rects[i].key
      pointers[id] = { i: i, x0: x, y0: y, lastX: x, mode: "key", fired: false }
      setPressed(i, true)
      if (key.a === "sym" && key.repeat) {
        view.ctl.activate(key)
        pointers[id].fired = true
        repeat.pointer = id
        repeat.key = key
        repeat.interval = 420
        repeat.restart()
      } else if (key.a === "char" && ((key.alt && key.alt.length) || (view.showDigits && view.topDigits[key.v]))) {
        longPress.pointer = id
        longPress.restart()
      }
    }

    function move(id, x, y) {
      var p = pointers[id]
      if (!p) return
      var key = view.rects[p.i] ? view.rects[p.i].key : null
      if (p.mode === "accent") {
        accent.select(x, y)
        return
      }
      if (Math.abs(x - p.x0) > 12 || Math.abs(y - p.y0) > 12) {
        if (longPress.pointer === id) longPress.stop()
      }
      // Space bar works as a cursor trackpad once dragged sideways.
      if (key && key.a === "space") {
        var step = Math.max(12, view.rowH * 0.22)
        if (p.mode !== "drag" && Math.abs(x - p.x0) > step) { p.mode = "drag"; p.lastX = x }
        if (p.mode === "drag") {
          while (x - p.lastX >= step) { view.ctl.tapSym("Right"); p.lastX += step }
          while (p.lastX - x >= step) { view.ctl.tapSym("Left"); p.lastX -= step }
        }
      }
    }

    function release(id, x, y, cancelled) {
      var p = pointers[id]
      if (!p) return
      delete pointers[id]
      setPressed(p.i, false)
      if (repeat.pointer === id) repeat.stop()
      if (longPress.pointer === id) longPress.stop()
      if (cancelled) { if (p.mode === "accent") accent.close(); return }
      var key = view.rects[p.i] ? view.rects[p.i].key : null
      if (!key) return
      if (p.mode === "accent") {
        var choice = accent.chosen()
        accent.close()
        if (choice !== "") view.ctl.typeText(choice)
        return
      }
      if (p.mode === "drag" || p.fired) return
      // Flick up on a top-row letter for its digit.
      if (key.a === "char" && view.showDigits && view.topDigits[key.v] && (p.y0 - y) > view.rowH * 0.35) {
        // typeChar keeps a latched Super/Ctrl, so Super + flick-1 switches workspace.
        view.ctl.typeChar(view.topDigits[key.v])
        return
      }
      view.ctl.activate(key)
    }

    Timer {
      id: repeat
      property var pointer: null
      property var key: null
      repeat: true
      onTriggered: {
        if (!keyArea.pointers[pointer]) { stop(); return }
        interval = 45
        view.ctl.activate(key)
      }
    }

    Timer {
      id: longPress
      property var pointer: null
      interval: 420
      onTriggered: {
        var p = keyArea.pointers[pointer]
        if (!p || p.mode !== "key") return
        var r = view.rects[p.i]
        var key = r.key
        var opts = (key.alt || []).slice()
        if (view.showDigits && view.topDigits[key.v]) opts.unshift(view.topDigits[key.v])
        if (view.ctl.shift) opts = opts.map(function(s) { return s.toUpperCase() })
        if (!opts.length) return
        p.mode = "accent"
        accent.open(r, opts)
      }
    }

    MultiPointTouchArea {
      anchors.fill: parent
      mouseEnabled: true
      maximumTouchPoints: 10
      onPressed: (points) => { for (var i = 0; i < points.length; i++) keyArea.press(points[i].pointId, points[i].x, points[i].y) }
      onUpdated: (points) => { for (var i = 0; i < points.length; i++) keyArea.move(points[i].pointId, points[i].x, points[i].y) }
      onReleased: (points) => { for (var i = 0; i < points.length; i++) keyArea.release(points[i].pointId, points[i].x, points[i].y, false) }
      onCanceled: (points) => { for (var i = 0; i < points.length; i++) keyArea.release(points[i].pointId, points[i].x, points[i].y, true) }
    }

    // ------------------------------------------------------------ accent strip

    Rectangle {
      id: accent
      visible: false
      z: 10
      property var options: []
      property int selected: 0
      property real cellW: 40
      color: view.bg
      radius: view.radius
      border.width: 1
      border.color: view.tint(view.fg, 0.25)
      height: view.rowH * 0.9
      width: cellW * options.length + 8

      function open(r, opts) {
        options = opts
        cellW = Math.max(r.w * 0.9, view.rowH * 0.7)
        selected = 0
        x = Math.max(-view.pad, Math.min(keyArea.width + view.pad - width, r.x + r.w / 2 - cellW / 2 - 4))
        y = Math.max(-(toolbar.height), r.y - height - 2)
        visible = true
      }
      function select(px, py) {
        var i = Math.floor((px - x - 4) / cellW)
        selected = (py < y - height || py > y + height * 2.5) ? -1 : Math.max(0, Math.min(options.length - 1, i))
      }
      function chosen() { return selected >= 0 && selected < options.length ? options[selected] : "" }
      function close() { visible = false; options = [] }

      Row {
        x: 4; anchors.verticalCenter: parent.verticalCenter
        Repeater {
          model: accent.options
          delegate: Rectangle {
            required property var modelData
            required property int index
            width: accent.cellW; height: accent.height - 8
            radius: view.radius
            color: index === accent.selected ? view.accent : "transparent"
            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: modelData
              color: index === accent.selected ? view.bg : view.fg
              font.family: Style.font.family
              font.pixelSize: view.labelPx
            }
          }
        }
      }
    }
  }

  EmojiPanel {
    anchors.fill: keyArea
    visible: view.ctl.page === "emoji"
    ctl: view.ctl
    view: view
  }

  SettingsSheet {
    anchors.fill: keyArea
    visible: view.ctl.menuOpen
    ctl: view.ctl
    view: view
  }
}
