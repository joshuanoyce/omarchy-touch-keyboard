.pragma library

// Key definitions for the touch keyboard, modelled on the Windows 11 touch
// keyboard: Default, Split, Small (floating Default) and Traditional layouts,
// two symbol pages, a phone-style number pad for numeric fields, and an
// emoji page drawn separately by EmojiPanel.qml.
//
// A key is { a: action, l: label, w: width in units, ... }:
//   a: "char"  -> types `v` (or `s` when shifted); long-press offers `alt`
//      "sym"   -> taps keysym `v` (BackSpace, Return, Left, ...)
//      "shift" | "ctrl" | "alt" | "super" | "fn" -> modifiers
//      "page"  -> switches to page `v` (abc, sym1, sym2, num, emoji)
//      "space", "hide", "pad" (an empty gap), "text" (types `v` literally)

var G = function(cp) { return String.fromCodePoint(cp) }

var ICON = {
  backspace: G(0xF030D),
  enter: G(0xF0311),
  tab: G(0xF0312),
  shift: G(0xF0636),
  caps: G(0xF0632),
  hide: G(0xF030F),
  keyboard: G(0xF030C),
  emoji: G(0xF118),
  cog: G(0xF013),
  close: G(0xF00D),
  clipboard: G(0xF0EA),
  rotate: G(0xF01E),
  lock: G(0xF023),
  unlock: G(0xF09C),
  move: G(0xF047),
  left: G(0xF053),
  right: G(0xF054),
  up: G(0xF077),
  down: G(0xF078),
  dock: G(0xF066),
  undock: G(0xF065),
}

// Long-press alternatives, as on Windows. Uppercase forms come from
// toUpperCase() when Shift is on.
var ACCENTS = {
  a: "à á â ä æ ã å ā", c: "ç ć č", d: "ð ď", e: "è é ê ë ē ė ę ě", g: "ğ",
  i: "ì í î ï ī į ı", l: "ł", n: "ñ ń ň", o: "ò ó ô ö õ ø œ ō", r: "ř",
  s: "ß ś š", t: "þ ť", u: "ù ú û ü ū ů", y: "ý ÿ", z: "ž ź ż",
  "$": "¢ £ € ¥ ₹", "?": "¿", "!": "¡", ".": "… · •", "-": "– — ±",
  "'": "‘ ’ ‚ `", "\"": "“ ” „ « »", "0": "° ∅", "%": "‰", "&": "§ ¶",
  "1": "¹ ½ ⅓ ¼", "2": "² ⅔", "3": "³ ¾", "*": "× ★", "/": "÷ \\",
  "=": "≠ ≈ ≤ ≥", "<": "≤ ‹ «", ">": "≥ › »", ",": "; „",
}

// Ctrl shows what common shortcuts do, like the Windows keyboard.
var CTRL_HINTS = {
  a: "ctrl.selectAll", c: "ctrl.copy", v: "ctrl.paste", x: "ctrl.cut",
  z: "ctrl.undo", y: "ctrl.redo", b: "ctrl.bold", i: "ctrl.italic", u: "ctrl.underline",
}

function ch(v, w) {
  var k = { a: "char", v: v, l: v, w: w || 1 }
  var low = v.toLowerCase()
  if (ACCENTS[low]) k.alt = ACCENTS[low].split(" ")
  return k
}
function chars(s) {
  var out = []
  var parts = s.split(" ")
  for (var i = 0; i < parts.length; i++) out.push(ch(parts[i]))
  return out
}
function sym(v, l, w, repeat) { return { a: "sym", v: v, l: l, w: w || 1, repeat: !!repeat } }
function act(a, l, w, v) { return { a: a, l: l, w: w || 1, v: v || "" } }
function pad(w) { return { a: "pad", l: "", w: w } }

function backspace(w) { return sym("BackSpace", ICON.backspace, w, true) }
function enter(w) { return sym("Return", ICON.enter, w) }
function shiftKey(w) { return act("shift", ICON.shift, w) }

// ------------------------------------------------------------------ pages

function defaultPage(purpose) {
  // Email and URL fields trade the apostrophe and question mark for the
  // keys those fields need, as Windows does.
  var email = purpose === 6, url = purpose === 5
  var r2tail = email ? ch("@") : (url ? ch("/") : ch("'"))
  var r3tail = (email || url) ? { a: "text", v: ".com", l: ".com", w: 1 } : ch("?")
  return [
    [sym("Tab", ICON.tab, 1)].concat(chars("q w e r t y u i o p"), [backspace(1)]),
    [pad(0.5)].concat(chars("a s d f g h j k l"), [r2tail, enter(1.5)]),
    [shiftKey(1)].concat(chars("z x c v b n m , ."), [r3tail, shiftKey(1)]),
    [act("page", "&123", 1.25, "sym1"), act("ctrl", "Ctrl", 1), act("super", "Super", 1.25),
     act("page", ICON.emoji, 1, "emoji"), act("space", "", 4.5), sym("Left", ICON.left, 1, true), sym("Right", ICON.right, 1, true),
     act("hide", ICON.hide, 1)],
  ]
}

function symPage(n) {
  var a = n === 1 ? "! @ # $ % &" : "~ ` | { } [",
      b = n === 1 ? "( ) - _ = +" : "] < > ^ € £",
      c = n === 1 ? "\\ ; : ' \" /" : "° § © ® ™ ¥"
  return [
    [sym("Tab", ICON.tab, 1)].concat(chars(a), chars("1 2 3"), [backspace(2)]),
    [act("ctrl", "Ctrl", 1)].concat(chars(b), chars("4 5 6"), [enter(2)]),
    [act("page", n === 1 ? "1/2" : "2/2", 1, n === 1 ? "sym2" : "sym1")].concat(chars(c), chars("7 8 9"), chars("* ?")),
    [act("page", "abc", 1.25, "abc"), act("super", "Super", 1), act("page", ICON.emoji, 1, "emoji"),
     act("space", "", 2.75),
     ch("0", 2), ch(",", 1), ch(".", 1), sym("Left", ICON.left, 1, true), sym("Right", ICON.right, 1, true)],
  ]
}

function numPad() {
  return [
    chars("1 2 3").concat([backspace(1)]),
    chars("4 5 6").concat([enter(1)]),
    chars("7 8 9").concat([ch("-")]),
    [act("page", "abc", 1, "abc"), ch("0"), ch("."), ch(",")],
  ]
}

function traditionalPage(fn) {
  var top = fn
    ? [sym("Escape", "Esc", 1)].concat(
        [1,2,3,4,5,6,7,8,9,10,11,12].map(function(i) { return sym("F" + i, "F" + i, 1) }),
        [sym("Delete", "Del", 1, true), sym("Print", "PrtSc", 1)])
    : [sym("Escape", "Esc", 1), ch("`")].concat(chars("1 2 3 4 5 6 7 8 9 0 - ="), [backspace(1)])
  return [
    top,
    [sym("Tab", ICON.tab, 1.5)].concat(chars("q w e r t y u i o p [ ]"), [ch("\\", 1.5)]),
    [act("caps", "Caps", 1.75)].concat(chars("a s d f g h j k l ; '"), [enter(2.25)]),
    [shiftKey(2.25)].concat(chars("z x c v b n m , . /"),
      [fn ? sym("Prior", "PgUp", 1, true) : sym("Up", ICON.up, 1, true), shiftKey(1.75)]),
    [act("fn", "Fn", 1), act("ctrl", "Ctrl", 1.25), act("super", "Super", 1), act("alt", "Alt", 1),
     act("page", ICON.emoji, 1), act("space", "", 4.75), act("alt", "Alt", 1), act("ctrl", "Ctrl", 1),
     fn ? sym("Home", "Home", 1, true) : sym("Left", ICON.left, 1, true),
     fn ? sym("Next", "PgDn", 1, true) : sym("Down", ICON.down, 1, true),
     fn ? sym("End", "End", 1, true) : sym("Right", ICON.right, 1, true)],
  ]
}

// Emoji key in the traditional layout opens the emoji page.
function fixEmojiKey(rows) {
  for (var r = 0; r < rows.length; r++)
    for (var i = 0; i < rows[r].length; i++)
      if (rows[r][i].a === "page" && rows[r][i].l === ICON.emoji) rows[r][i].v = "emoji"
  return rows
}

function rowsFor(layout, page, purpose, fn) {
  if (page === "num") return numPad()
  if (page === "sym1") return symPage(1)
  if (page === "sym2") return symPage(2)
  if (layout === "traditional") return fixEmojiKey(traditionalPage(fn))
  return defaultPage(purpose)
}

// Split cuts each row of the Default page in two, the way Windows' split
// keyboard puts one half under each thumb.
var SPLIT_AT = [6, 6, 5, 4]  // the second row counts its half-key indent

// ------------------------------------------------------------------ geometry

function rowUnits(row) {
  var u = 0
  for (var i = 0; i < row.length; i++) u += row[i].w
  return u
}

function maxUnits(rows) {
  var m = 0
  for (var i = 0; i < rows.length; i++) m = Math.max(m, rowUnits(rows[i]))
  return m
}

// Lay rows out into absolute key rectangles inside (x0, y0, w, h).
function placeBlock(rows, x0, y0, w, h, unitW, alignRight) {
  var out = []
  var rowH = h / rows.length
  for (var r = 0; r < rows.length; r++) {
    var row = rows[r]
    var width = rowUnits(row) * unitW
    var x = alignRight ? x0 + w - width : x0 + (w - width) / 2
    for (var i = 0; i < row.length; i++) {
      var k = row[i]
      var kw = k.w * unitW
      if (k.a !== "pad") out.push({ key: k, x: x, y: y0 + r * rowH, w: kw, h: rowH, row: r })
      x += kw
    }
  }
  return out
}

function layoutKeys(layout, page, purpose, fn, width, height, portrait) {
  var rows = rowsFor(layout, page, purpose, fn)
  if (page === "num") {
    var unit = Math.min(width / 4, height / rows.length * 1.9)
    return placeBlock(rows, 0, 0, width, height, unit, false)
  }
  if (layout === "split" && !portrait && page === "abc") {
    var left = [], right = []
    for (var r = 0; r < rows.length; r++) {
      left.push(rows[r].slice(0, SPLIT_AT[r]))
      right.push(rows[r].slice(SPLIT_AT[r]))
    }
    // Each thumb gets its own piece of the space bar.
    var last = rows.length - 1
    if (right[last].length && right[last][0].a === "space") {
      left[last].push(act("space", "", 2.5))
      right[last][0] = act("space", "", 2.5)
    }
    // The first row's half-key indent belongs to the left half only.
    var halfUnits = Math.max(maxUnits(left), maxUnits(right))
    var halfW = width * 0.36
    var u = halfW / halfUnits
    var keys = placeBlock(left, 0, 0, halfW, height, u, false)
    // Split rows keep their left edges aligned under the thumb.
    for (var i = 0; i < keys.length; i++) keys[i].x -= (halfW - rowUnits(left[keys[i].row]) * u) / 2
    return keys.concat(placeBlock(right, width - halfW, 0, halfW, height, u, true))
  }
  return placeBlock(rows, 0, 0, width, height, width / maxUnits(rows), false)
}
