import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import "Layouts.js" as Layouts

// Touch keyboard service: a Windows 11 style on-screen keyboard plus
// accelerometer auto-rotation for the internal display.
//
// Keys reach apps through tkbd-helper (helper/tkbd-helper.c), which owns a
// Wayland virtual keyboard and, in tablet mode, the input-method slot that
// tells us when a text field is focused so the keyboard can pop up.
//
// IPC: omarchy-shell touch-keyboard toggle|show|hide|state|rotationLock|layout <name>
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")
  readonly property string home: Quickshell.env("HOME")
  readonly property string helperPath: home + "/.local/share/touch-keyboard/tkbd-helper"
  readonly property string statePath: home + "/.local/state/omarchy/touch-keyboard.json"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }
  function t(key) { return strings.t(key) }

  // ------------------------------------------------------------ settings

  readonly property var defaults: ({
    layout: "default",          // default | split | small | traditional
    docked: true,
    size: 1.0,                  // 0.7 .. 1.4
    autoShow: true,             // pop up on text fields in tablet mode
    autoCap: true,
    doubleSpacePeriod: true,
    autoRotate: true,
    rotationLocked: false,
    swapPortrait: false,        // flips which way counts as left/right portrait
    monitor: "eDP-1",
    coverKeyboard: "Microsoft Surface Type Cover Keyboard",
    manageFcitx: true,
    fcitxStopped: false,
    windowHandles: true,        // touch grab handles on floating windows, tablet mode only
    touchButtons: true,         // touch targets over title-bar buttons, any mode
    dockStaysOpen: true,        // a dock brought up by touch stays until dismissed
    floatX: -1,
    floatY: -1,
    recentEmoji: []
  })
  property var settings: defaults
  property bool settingsLoaded: false

  function setting(name) {
    return settings[name] === undefined ? defaults[name] : settings[name]
  }

  function set(name, value) {
    var next = ({})
    for (var k in settings) next[k] = settings[k]
    next[name] = value
    settings = next
    if (settingsLoaded) saveTimer.restart()
  }

  FileView {
    id: stateFile
    path: root.statePath
    printErrors: false
    blockLoading: true
    onLoaded: {
      try {
        var parsed = JSON.parse(stateFile.text() || "{}")
        var merged = ({})
        for (var k in root.defaults) merged[k] = root.defaults[k]
        for (var p in parsed) if (p in root.defaults && typeof parsed[p] === typeof root.defaults[p]) merged[p] = parsed[p]
        root.settings = merged
      } catch (e) {
        console.warn("touch-keyboard: ignoring unreadable state file")
      }
      root.settingsLoaded = true
    }
    onLoadFailed: root.settingsLoaded = true
  }

  Timer {
    id: saveTimer
    interval: 400
    onTriggered: stateFile.setText(JSON.stringify(root.settings, null, 2) + "\n")
  }

  // ------------------------------------------------------------ keyboard state

  property bool shown: false
  property bool autoShown: false
  property string page: "abc"          // abc | sym1 | sym2 | num | emoji
  property int shift: 0                // 0 off, 1 next letter, 2 caps lock
  property bool ctrl: false
  property bool alt: false
  property bool superKey: false
  property bool fn: false
  property bool menuOpen: false

  property string imState: ""          // bound | released | unavailable | missing
  property bool fieldFocused: false
  property int purpose: 0
  property int hint: 0
  property string history: ""          // the text just before the cursor, as far as we know
  property bool historyKnown: false
  property double lastSpaceAt: 0

  readonly property string layout: setting("layout")
  readonly property bool docked: layout === "small" ? false : setting("docked")

  readonly property var keyboardScreen: {
    var name = setting("monitor")
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) if (screens[i].name === name) return screens[i]
    return screens.length > 0 ? screens[0] : null
  }
  readonly property bool portrait: !!keyboardScreen && keyboardScreen.height > keyboardScreen.width

  function show(auto) {
    hideTimer.stop()
    if (!shown) autoShown = !!auto
    else if (!auto) autoShown = false
    shown = true
  }

  property double hiddenAt: 0

  function hide() {
    hideTimer.stop()
    hiddenAt = Date.now()
    shown = false
    autoShown = false
    menuOpen = false
    ctrl = alt = superKey = fn = false
    if (shift === 1) shift = 0
    if (page === "emoji" || page === "sym1" || page === "sym2") page = "abc"
  }

  function toggle() { if (shown) hide(); else show(false) }

  Timer {
    id: hideTimer
    interval: 350
    onTriggered: if (root.autoShown && !root.fieldFocused) root.hide()
  }

  // ------------------------------------------------------------ typing

  function send(line) {
    if (helper.running) helper.write(line + "\n")
  }

  function modMask() {
    return (ctrl ? 4 : 0) | (alt ? 8 : 0) | (superKey ? 64 : 0)
  }

  function clearOneShots() {
    ctrl = alt = superKey = false
    if (shift === 1) shift = 0
  }

  function keysymFor(v) {
    if (/^[a-z0-9]$/.test(v)) return v
    if (/^[A-Z]$/.test(v)) return v.toLowerCase()
    var cp = v.codePointAt(0)
    return "U" + cp.toString(16).toUpperCase().padStart(4, "0")
  }

  function sendKey(sym, mods) {
    if (!/^[A-Za-z0-9_]+$/.test(sym)) return
    send("key " + sym + " " + (mods | 0))
  }

  function sendText(text) {
    // Newlines would split the helper's line protocol; Return is a key.
    var clean = String(text).replace(/[\r\n]/g, "")
    if (clean.length > 0) send("text " + clean)
  }

  function remember(text) {
    history = (history + text).slice(-12)
  }

  function sentenceStart() {
    return history === "" || /[.!?]\s+$/.test(history) || /\n\s*$/.test(history)
  }

  // Auto-capitalise only where the field told us what precedes the cursor and
  // the field is ordinary prose (not a terminal, password, address, number).
  function maybeAutoCap() {
    if (!setting("autoCap") || !fieldFocused || !historyKnown) return
    if ([0, 1, 7].indexOf(purpose) < 0 || (hint & 8)) return
    if (shift === 0 && sentenceStart()) shift = 1
  }

  function typeChar(v) {
    var mods = modMask()
    if (mods) {
      sendKey(keysymFor(v), mods | (shift ? 1 : 0))
      clearOneShots()
      return
    }
    var out = shift ? v.toUpperCase() : v
    sendText(out)
    remember(out)
    if (shift === 1) shift = 0
    maybeAutoCap()
  }

  function typeText(v) {
    sendText(v)
    remember(v)
    if (shift === 1) shift = 0
  }

  function typeEmoji(e) {
    sendText(e)
    remember(e)
    var recent = (setting("recentEmoji") || []).filter(function(x) { return x !== e })
    recent.unshift(e)
    set("recentEmoji", recent.slice(0, 32))
  }

  function tapSym(sym) {
    sendKey(sym, modMask() | (shift ? 1 : 0))
    if (sym === "BackSpace") history = history.slice(0, -1)
    else if (sym === "Return") { history = ""; remember("\n") }
    else if (sym !== "Left" && sym !== "Right" && sym !== "Up" && sym !== "Down") history = ""
    clearOneShots()
    if (sym === "BackSpace" || sym === "Return") maybeAutoCap()
  }

  function space() {
    if (modMask()) { sendKey("space", modMask()); clearOneShots(); return }
    var now = Date.now()
    // Windows: double-tap Space after a word types a period.
    if (setting("doubleSpacePeriod") && now - lastSpaceAt < 700 && /[A-Za-z0-9\u00C0-\u024F\u0370-\u04FF] $/.test(history)) {
      sendKey("BackSpace", 0)
      sendText(". ")
      history = history.slice(0, -1) + ". "
      lastSpaceAt = 0
      maybeAutoCap()
      return
    }
    lastSpaceAt = now
    sendText(" ")
    remember(" ")
    if (shift === 1) shift = 0
    maybeAutoCap()
  }

  // Double-tap Shift for Caps Lock, as on Windows.
  property double lastShiftAt: 0
  function tapShift() {
    var now = Date.now()
    if (shift === 2) shift = 0
    else if (shift === 1 && now - lastShiftAt < 400) shift = 2
    else shift = shift === 1 ? 0 : 1
    lastShiftAt = now
  }

  function activate(key) {
    if (!key) return
    switch (key.a) {
    case "char": typeChar(key.v); break
    case "text": typeText(key.v); break
    case "sym": tapSym(key.v); break
    case "space": space(); break
    case "shift": tapShift(); break
    case "caps": shift = shift === 2 ? 0 : 2; break
    case "ctrl": ctrl = !ctrl; break
    case "alt": alt = !alt; break
    case "super": superKey = !superKey; break
    case "fn": fn = !fn; break
    case "page": page = key.v; break
    case "hide": hide(); break
    }
  }

  // ------------------------------------------------------------ Super hints

  // What Super (and Super+Shift) + each key does, from Hyprland's own bind
  // descriptions, so the keyboard can label keys like the Ctrl hints.
  property var superHints: ({})       // { "64": { "w": "Close window", ... }, "65": {...} }

  readonly property var bindKeyNames: ({
    slash: "/", comma: ",", period: ".", grave: "`", minus: "-", equal: "=", semicolon: ";",
    apostrophe: "'", bracketleft: "[", bracketright: "]", backslash: "\\"
  })

  Process {
    id: bindsProc
    command: ["hyprctl", "-j", "binds"]
    stdout: StdioCollector {
      onStreamFinished: {
        var list
        try { list = JSON.parse(text) } catch (e) { return }
        if (!Array.isArray(list)) return
        var out = { "64": {}, "65": {} }
        for (var i = 0; i < list.length && i < 2000; i++) {
          var b = list[i]
          if (!b || b.submap || !b.has_description || b.mouse) continue
          var mask = String(b.modmask)
          if (!out[mask]) continue
          var k = String(b.key || "").toLowerCase()
          if (!k) continue
          k = root.bindKeyNames[k] || k
          out[mask][k] = String(b.description || "").slice(0, 60)
        }
        root.superHints = out
      }
    }
  }

  // Hint for a key while Super is latched, or "".
  function superHint(key) {
    if (!superKey || !key) return ""
    var id = key.a === "space" ? "space" : (key.a === "sym" ? String(key.v).toLowerCase() : (key.a === "char" ? key.v : ""))
    if (!id) return ""
    var table = superHints[shift ? "65" : "64"] || {}
    if (table[id]) return table[id]
    // Workspace binds use key positions (code:10..19), which carry no name.
    if (/^[0-9]$/.test(id)) return (shift ? t("super.moveTo") : t("super.workspace")).arg(id === "0" ? "10" : id)
    return ""
  }

  function openClipboard() {
    Quickshell.execDetached(["omarchy-shell", "shell", "toggle", "omarchy.clipboard"])
  }

  // ------------------------------------------------------------ helper process

  function onHelperLine(line) {
    var msg
    try { msg = JSON.parse(line) } catch (e) { return }
    if (!msg || typeof msg.ev !== "string") return
    if (msg.ev === "ready") {
      applyMode()
    } else if (msg.ev === "im") {
      imState = String(msg.state || "")
      if (imState === "unavailable" && tabletMode) imRetry.restart()
    } else if (msg.ev === "activate") {
      fieldFocused = true
      purpose = Number(msg.purpose) | 0
      hint = Number(msg.hint) | 0
      historyKnown = msg.ctx === true
      history = String(msg.before || "").slice(-12)
      var numeric = [2, 3, 4, 9].indexOf(purpose) >= 0
      page = numeric ? "num" : "abc"
      if (shift === 1) shift = 0
      maybeAutoCap()
      if (setting("autoShow")) show(true)
    } else if (msg.ev === "surrounding") {
      historyKnown = true
      history = String(msg.before || "").slice(-12)
      // Closed while the field kept focus, then the field was tapped again:
      // that isn't a new focus, but the app reports its text and cursor anew.
      // Like Windows, bring the keyboard back. The short grace period skips
      // the report some apps send as the keyboard goes away.
      if (!shown && fieldFocused && setting("autoShow") && Date.now() - hiddenAt > 500) show(true)
    } else if (msg.ev === "deactivate") {
      fieldFocused = false
      historyKnown = false
      history = ""
      if (autoShown) hideTimer.restart()
    }
  }

  Process {
    id: helper
    command: [root.helperPath]
    stdinEnabled: true
    running: false
    stdout: SplitParser { onRead: data => root.onHelperLine(data) }
    stderr: SplitParser { onRead: data => console.warn("touch-keyboard helper: " + data) }
    onExited: (code) => {
      root.imState = ""
      root.fieldFocused = false
      if (!root.stopping) helperRestart.restart()
    }
  }
  property bool stopping: false

  // Another input method can grab the slot back (fcitx5 started by hand).
  Timer { id: imRetry; interval: 5000; onTriggered: if (root.tabletMode) root.send("im on") }

  Timer {
    id: helperRestart
    interval: 3000
    onTriggered: root.startHelper()
  }

  // Build the helper the first time, or again if it went missing.
  Process {
    id: helperBuild
    command: ["bash", root.pluginDir + "/helper/build.sh"]
    stderr: SplitParser { onRead: data => console.warn("touch-keyboard build: " + data) }
    onExited: (code) => { if (code === 0) helper.running = true }
  }

  Process {
    id: helperCheck
    command: ["test", "-x", root.helperPath]
    onExited: (code) => {
      if (code === 0) helper.running = true
      else helperBuild.running = true
    }
  }

  function startHelper() {
    if (!helper.running && !helperCheck.running && !helperBuild.running) helperCheck.running = true
  }

  // ------------------------------------------------------------ tablet mode

  // Tablet mode = the Type Cover keyboard is gone. Then the keyboard takes the
  // input-method slot from fcitx5 so it can pop up on text fields; with the
  // cover back, fcitx5 gets the slot again.
  property bool tabletMode: false
  property bool tabletKnown: false

  Process {
    id: coverCheck
    command: ["grep", "-qF", "N: Name=\"" + root.setting("coverKeyboard") + "\"", "/proc/bus/input/devices"]
    onExited: (code) => {
      var tablet = code !== 0
      if (!root.tabletKnown || tablet !== root.tabletMode) {
        root.tabletKnown = true
        root.tabletMode = tablet
        root.applyMode()
      }
    }
  }

  Process {
    id: udevWatch
    command: ["udevadm", "monitor", "--udev", "--subsystem-match=input"]
    running: true
    stdout: SplitParser { onRead: data => coverDebounce.restart() }
    onExited: udevRestart.restart()
  }
  Timer { id: udevRestart; interval: 10000; onTriggered: udevWatch.running = true }
  Timer { id: coverDebounce; interval: 800; onTriggered: if (!coverCheck.running) coverCheck.running = true }
  // udev can miss a burst; a slow poll catches anything it dropped.
  Timer { interval: 30000; running: true; repeat: true; onTriggered: coverDebounce.restart() }

  Process { id: fcitxStop; command: ["systemctl", "--user", "stop", "omarchy-fcitx5.service"]; onExited: root.send("im on") }
  Process { id: fcitxStart; command: ["systemctl", "--user", "start", "omarchy-fcitx5.service"] }

  function applyMode() {
    if (!tabletKnown || !helper.running) return
    if (tabletMode) {
      if (setting("manageFcitx")) {
        set("fcitxStopped", true)
        fcitxStop.running = true
      } else {
        send("im on")
      }
    } else {
      send("im off")
      if (setting("manageFcitx") && setting("fcitxStopped")) {
        set("fcitxStopped", false)
        fcitxStart.running = true
      }
      if (autoShown) hide()
    }
  }

  // ------------------------------------------------------------ auto-rotation

  property int displayTransform: 0            // Hyprland transform of the internal display
  property int candidate: -1
  property int candidateCount: 0
  property string lastReading: ""

  readonly property bool rotationActive: setting("autoRotate") && !setting("rotationLocked") && settingsLoaded

  Process {
    id: accel
    running: root.rotationActive
    command: ["bash", "-c",
      "for f in /sys/bus/iio/devices/iio:device*/name; do [ \"$(cat \"$f\")\" = accel_3d ] && d=${f%/name} && break; done\n" +
      "[ -n \"$d\" ] || exit 3\n" +
      "read -r s <\"$d/in_accel_scale\"\n" +
      "while :; do read -r x <\"$d/in_accel_x_raw\"; read -r y <\"$d/in_accel_y_raw\"; read -r z <\"$d/in_accel_z_raw\"; echo \"$x $y $z $s\"; sleep 0.5; done"]
    stdout: SplitParser { onRead: data => root.onAccel(data) }
    onExited: (code) => { if (code !== 3 && root.rotationActive) accelRestart.restart() }
  }
  Timer { id: accelRestart; interval: 5000; onTriggered: accel.running = root.rotationActive }

  // Readings point the way gravity pulls, in screen axes (x right, y up):
  // upright reads y < 0. Ignore the tablet lying flat or caught mid-turn.
  function orientationFor(x, y, z) {
    var ax = Math.abs(x), ay = Math.abs(y)
    if (Math.abs(z) > 8.0) return -1
    if (Math.max(ax, ay) < 5.0) return -1
    if (ay > ax * 1.4) return y < 0 ? 0 : 2
    if (ax > ay * 1.4) {
      var right = x > 0  // right edge down
      if (setting("swapPortrait")) right = !right
      return right ? 1 : 3
    }
    return -1
  }

  function onAccel(line) {
    var p = String(line).split(" ")
    if (p.length < 4) return
    var s = Number(p[3])
    var x = Number(p[0]) * s, y = Number(p[1]) * s, z = Number(p[2]) * s
    if (!isFinite(x) || !isFinite(y) || !isFinite(z)) return
    lastReading = x.toFixed(1) + " " + y.toFixed(1) + " " + z.toFixed(1)
    var o = orientationFor(x, y, z)
    if (o < 0) { candidateCount = 0; return }
    if (o === candidate) candidateCount++
    else { candidate = o; candidateCount = 1 }
    if (candidateCount >= 2 && o !== displayTransform) applyTransform(o)
  }

  Process {
    id: rotateProc
    property var pending: null
    stderr: SplitParser { onRead: data => console.warn("touch-keyboard rotate: " + data) }
    onExited: if (pending !== null) { var n = pending; pending = null; root.applyTransform(n) }
  }

  function applyTransform(n) {
    var name = setting("monitor")
    if (!/^[A-Za-z0-9._-]+$/.test(name) || [0, 1, 2, 3].indexOf(n) < 0) return
    if (rotateProc.running) { rotateProc.pending = n; return }
    displayTransform = n
    rotateProc.command = ["bash", "-c",
      "m=$1 t=$2\n" +
      "s=$(hyprctl monitors -j | jq -r --arg m \"$m\" '.[] | select(.name == $m) | .scale')\n" +
      "[ -n \"$s\" ] || exit 1\n" +
      "hyprctl eval \"hl.monitor({ output = \\\"$m\\\", mode = \\\"preferred\\\", position = \\\"auto\\\", scale = $s, transform = $t }) " +
      "hl.config({ input = { touchdevice = { transform = $t }, tablet = { transform = $t } } })\" >/dev/null",
      "touch-keyboard-rotate", name, String(n)]
    rotateProc.running = true
  }

  // Locking keeps the current orientation; unlocking lets the sensor take over.
  function toggleRotationLock() { set("rotationLocked", !setting("rotationLocked")) }

  // A Hyprland config reload resets the display to its configured rotation.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event && String(event.name) === "configreloaded") {
        bindsProc.running = true
        if (root.displayTransform !== 0) reapply.restart()
      }
    }
  }
  Timer { id: reapply; interval: 300; onTriggered: root.applyTransform(root.displayTransform) }

  // ------------------------------------------------------------ window

  KeyboardWindow {
    ctl: root
  }

  readonly property bool handlesActive: settingsLoaded && tabletMode && setting("windowHandles")
  readonly property bool buttonsActive: settingsLoaded && setting("touchButtons")
  WindowHandles {
    id: windowHandles
    ctl: root
  }

  DockTouch {
    id: dockTouch
    ctl: root
  }

  ShellIpc {
    target: "touch-keyboard"
    function toggle(): string { root.toggle(); return root.shown ? "shown" : "hidden" }
    function show(): string { root.show(false); return "shown" }
    function hide(): string { root.hide(); return "hidden" }
    function state(): string {
      return JSON.stringify({
        shown: root.shown, layout: root.layout, docked: root.docked, page: root.page,
        tabletMode: root.tabletMode, windowHandles: root.handlesActive, touchButtons: root.buttonsActive,
        dockEdge: dockTouch.active, dockPinned: dockTouch.pinned, dockMouseBypass: dockTouch.mouseBypass, inputMethod: root.imState, fieldFocused: root.fieldFocused,
        transform: root.displayTransform, rotationLocked: root.setting("rotationLocked"),
        accel: root.lastReading
      })
    }
    function rotationLock(): string { root.toggleRotationLock(); return root.setting("rotationLocked") ? "locked" : "unlocked" }
    function layout(name: string): string {
      if (["default", "split", "small", "traditional"].indexOf(name) < 0) return "unknown layout"
      root.set("layout", name)
      return name
    }
    function page(name: string): string {
      if (["abc", "sym1", "sym2", "num", "emoji"].indexOf(name) < 0) return "unknown page"
      root.page = name
      return name
    }
    function settings(): string { root.menuOpen = !root.menuOpen; return root.menuOpen ? "open" : "closed" }
    function superLatch(): string { root.superKey = !root.superKey; return root.superKey ? "latched" : "off" }
    // Send one key, e.g. `key k 64` for Super+K (modmask: 1 shift, 4 ctrl, 8 alt, 64 super).
    function key(sym: string, mods: string): string { root.sendKey(sym, Number(mods) | 0); return "ok" }
    function handleList(): string { return JSON.stringify(windowHandles.handles) }
    function handles(): string {
      root.set("windowHandles", !root.setting("windowHandles"))
      return root.setting("windowHandles") ? "on" : "off"
    }
    // Testing aid: pretend the Type Cover is gone (or back) until it really changes.
    function tablet(on: string): string {
      root.tabletMode = on === "true"
      root.applyMode()
      return root.tabletMode ? "tablet" : "laptop"
    }
    // Testing aids for the dock hold: what a finger on the dock's edge does, and a tap elsewhere.
    function dockPin(): string { dockTouch.pin(); return dockTouch.pinned ? "pinned" : "inactive" }
    function dockUnpin(): string { dockTouch.unpin(); return "released" }
    function rotate(n: string): string { root.applyTransform(Number(n) | 0); return "ok" }
  }

  Component.onCompleted: {
    startHelper()
    coverCheck.running = true
    bindsProc.running = true
  }

  Component.onDestruction: {
    stopping = true
    // Hand the input-method slot back to fcitx5 if we took it; a reloaded
    // copy of the plugin takes it again in tablet mode.
    if (setting("fcitxStopped")) {
      Quickshell.execDetached(["systemctl", "--user", "start", "omarchy-fcitx5.service"])
      set("fcitxStopped", false)
      stateFile.setText(JSON.stringify(settings, null, 2) + "\n")
    }
  }
}
