# Touch keyboard for Omarchy

An Omarchy shell plugin that makes 2-in-1 tablets (Surface Pro and similar) usable without a keyboard cover:

- **On-screen keyboard** modelled on the Windows 11 touch keyboard, themed by your Omarchy theme.
- **Auto-rotation** of the built-in display, touch and pen from the accelerometer, with the keyboard re-laying itself out for portrait.
- **Touch window management**: drag floating windows by their title bar, resize them from the bottom corners, and double-tap the title bar to maximize. Hyprland only does these with a mouse.
- **Super key** on every layout, with hints showing what each Omarchy shortcut does.

![Super latched: every key shows its Omarchy shortcut](docs/super-hints.png)

## Install

```bash
omarchy plugin add https://github.com/joshuanoyce/omarchy-touch-keyboard.git --enable
```

On first start the plugin compiles a small helper (see [How it works](#how-it-works)). That needs a C compiler and the Wayland development files, which most Omarchy installs already have:

```bash
omarchy pkg add base-devel wayland wayland-protocols libxkbcommon
```

A keyboard icon appears on the bar. Tap it to show or hide the keyboard; right-click it to lock rotation.

## The keyboard

![Traditional, split, symbols, emoji and settings](docs/layouts.png)

- **Layouts:** Default, Split (one half under each thumb), Small (floating), and Traditional (Esc, number row, Fn row, Ctrl/Super/Alt, arrows). Every layout has Tab and Super.
- **Pages:** `&123` with two symbol pages and a number pad, an emoji page with kaomoji, and a phone-style number pad that opens on its own for numeric fields.
- **Typing like Windows:**
  - Long-press for accents (é, ñ, ß…).
  - Flick up on the top row for digits.
  - Tap Shift for one capital, double-tap it for Caps Lock.
  - Double-tap Space for a period; sentences start capitalised.
  - Drag along the space bar to move the cursor.
  - Email and URL fields get `@`, `/` and `.com` keys.
- **Modifiers:** Ctrl, Alt and Super latch until the next key. Ctrl shows Copy, Paste, Undo… on the keys. Super shows each key's Omarchy shortcut, read from Hyprland's binding descriptions so it follows your own bindings.
- **Docked or floating:** docked keeps apps above the keyboard; floating can be dragged anywhere.
- **Toolbar:** settings, emoji, clipboard history (Omarchy's clipboard manager), rotation lock, dock/undock and close.
- **Pops up on text fields** in tablet mode and hides when you leave them.
- **Several fingers at once:** two thumbs can type together.

## Tablet mode

Tablet mode means the cover keyboard is detached. In tablet mode the plugin:

- takes the input-method slot from fcitx5, so it can see when a text field is focused (fcitx5 gets it back when the cover returns);
- shows the window grab handles and corner resize grips.

## Touch on the title bar and dock

These work with the cover attached as well as in tablet mode:

- **Title-bar buttons:** Omarchy's title bars only take a tap on close, tile, maximize or minimize when the mouse pointer is over that window too, so with the cover attached a finger often did nothing. The plugin lays touch targets over those buttons and runs the same commands. Chromium browsers and other windows Omarchy gives no title bar are left alone. Turn off with **Touch title-bar buttons**.
- **Dock:** an auto-hidden dock only stays out while the pointer is at its edge, so a swipe up just flashed it. Now a finger on the dock's edge keeps it out until you tap somewhere else, open an app or switch windows. It does this by parking the hidden pointer on the dock's edge; the mouse and touchpad still reveal the dock as before. Turn off with **Keep dock open after a swipe**.

## Rotation

![Portrait](docs/portrait.png)

The plugin reads the accelerometer straight from sysfs (`iio` device `accel_3d`), so `iio-sensor-proxy` is not needed. It rotates the display and the touch and pen input together, ignores the tablet lying flat, and puts the rotation back after a Hyprland config reload. If portrait comes out upside down on your device, turn on **Swap portrait direction** in the keyboard settings.

## Settings

Most settings are in the keyboard's gear menu. Everything is saved in `~/.local/state/omarchy/touch-keyboard.json`. A few device settings are only in that file:

| Key | Default | Meaning |
| --- | --- | --- |
| `monitor` | `eDP-1` | The built-in display to rotate and show the keyboard on |
| `coverKeyboard` | `Microsoft Surface Type Cover Keyboard` | Input device whose absence means tablet mode (see `/proc/bus/input/devices`) |
| `manageFcitx` | `true` | Stop/start `omarchy-fcitx5.service` to hand over the input-method slot |

## Scripting

```bash
omarchy-shell touch-keyboard toggle | show | hide | state
omarchy-shell touch-keyboard layout default|split|small|traditional
omarchy-shell touch-keyboard rotationLock
omarchy-shell touch-keyboard handles          # window grab handles on/off
omarchy-shell touch-keyboard dockPin|dockUnpin  # hold the dock out / let it go
omarchy-shell touch-keyboard key k 64         # send a key (mods: 1 shift, 4 ctrl, 8 alt, 64 super)
```

## How it works

The shell can't type into apps or tell when a text field has focus, so `helper/tkbd-helper.c` does both:

- It holds a Wayland **virtual keyboard** (`zwp_virtual_keyboard_v1`). Its keymap puts keys at their US-keyboard positions, so position-based binds such as Omarchy's `SUPER + code:10` workspace shortcuts fire.
- In tablet mode it holds the **input method** (`zwp_input_method_v2`). That reports text-field focus, field type (email, number, password…) and the text before the cursor, and it lets emoji be committed directly.

The plugin and the helper talk over stdin/stdout, one line per message. Window moves go through Hyprland's socket (`hl.dsp.window.move` / `resize`).

## Status

Written and used on a Surface Pro 6 (linux-surface kernel, Hyprland 0.56, Omarchy shell). These are tested on that device:

- every layout
- auto-rotation into portrait both ways, and back
- auto pop-up on text fields
- Super shortcuts (workspace switching, the keybindings menu)
- dragging, resizing and double-tap-to-maximize windows by finger
- swiping the dock up and having it stay out until dismissed
- closing, tiling, maximizing and minimizing windows by tapping their title-bar buttons, with the cover attached

Not yet confirmed on other devices:

- the portrait direction (there is a setting to flip it)
- tablet-mode detection when the cover keyboard has a different name (set `coverKeyboard`)

Swipe typing, handwriting, voice typing and word suggestions are not included.

## License

MIT. See [LICENSE](LICENSE).
