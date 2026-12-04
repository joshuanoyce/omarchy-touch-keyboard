// tkbd-helper: the Wayland side of the touch-keyboard shell plugin.
//
// The shell (Quickshell) cannot inject keys or learn when a text field gains
// focus, so this small process does both and talks to the plugin over
// stdin/stdout, one line per message:
//
//   stdin  key <keysym-name> <modmask>   tap a key with modifiers held
//          text <utf-8>                  type text (IM commit when a field is focused)
//          im on | im off                take or release the input-method slot
//   stdout {"ev":"ready","vk":true}
//          {"ev":"im","state":"bound"|"released"|"unavailable"|"missing"}
//          {"ev":"activate","purpose":N,"hint":N,"ctx":bool,"before":"..."}
//          {"ev":"deactivate"}
//          {"ev":"surrounding","before":"..."}
//
// modmask bits: 1 shift, 4 ctrl, 8 alt, 64 super.
// Text typed while no field is focused uses a keymap grown on demand with
// the needed keysyms, the same approach wtype takes.

#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <wayland-client.h>
#include <xkbcommon/xkbcommon.h>

#include "input-method-unstable-v2-client-protocol.h"
#include "virtual-keyboard-unstable-v1-client-protocol.h"

// Keys live where they sit on a US keyboard (evdev codes), so Hyprland binds
// written against key positions, such as Omarchy's SUPER + code:10..19 for
// workspaces, fire from the touch keyboard too. Anything else (accents,
// emoji, uppercase typed as text) borrows a slot from a spare range.
#define DYN_FIRST 184
#define DYN_LAST 247
#define MAX_KEYS 256

struct slot { xkb_keysym_t sym; int code; };  // code = evdev keycode
static const struct slot US[] = {
  {XKB_KEY_Escape, 1}, {XKB_KEY_1, 2}, {XKB_KEY_2, 3}, {XKB_KEY_3, 4}, {XKB_KEY_4, 5}, {XKB_KEY_5, 6},
  {XKB_KEY_6, 7}, {XKB_KEY_7, 8}, {XKB_KEY_8, 9}, {XKB_KEY_9, 10}, {XKB_KEY_0, 11}, {XKB_KEY_minus, 12},
  {XKB_KEY_equal, 13}, {XKB_KEY_BackSpace, 14}, {XKB_KEY_Tab, 15}, {XKB_KEY_q, 16}, {XKB_KEY_w, 17},
  {XKB_KEY_e, 18}, {XKB_KEY_r, 19}, {XKB_KEY_t, 20}, {XKB_KEY_y, 21}, {XKB_KEY_u, 22}, {XKB_KEY_i, 23},
  {XKB_KEY_o, 24}, {XKB_KEY_p, 25}, {XKB_KEY_bracketleft, 26}, {XKB_KEY_bracketright, 27},
  {XKB_KEY_Return, 28}, {XKB_KEY_Control_L, 29}, {XKB_KEY_a, 30}, {XKB_KEY_s, 31}, {XKB_KEY_d, 32},
  {XKB_KEY_f, 33}, {XKB_KEY_g, 34}, {XKB_KEY_h, 35}, {XKB_KEY_j, 36}, {XKB_KEY_k, 37}, {XKB_KEY_l, 38},
  {XKB_KEY_semicolon, 39}, {XKB_KEY_apostrophe, 40}, {XKB_KEY_grave, 41}, {XKB_KEY_Shift_L, 42},
  {XKB_KEY_backslash, 43}, {XKB_KEY_z, 44}, {XKB_KEY_x, 45}, {XKB_KEY_c, 46}, {XKB_KEY_v, 47},
  {XKB_KEY_b, 48}, {XKB_KEY_n, 49}, {XKB_KEY_m, 50}, {XKB_KEY_comma, 51}, {XKB_KEY_period, 52},
  {XKB_KEY_slash, 53}, {XKB_KEY_Alt_L, 56}, {XKB_KEY_space, 57}, {XKB_KEY_F1, 59}, {XKB_KEY_F2, 60},
  {XKB_KEY_F3, 61}, {XKB_KEY_F4, 62}, {XKB_KEY_F5, 63}, {XKB_KEY_F6, 64}, {XKB_KEY_F7, 65},
  {XKB_KEY_F8, 66}, {XKB_KEY_F9, 67}, {XKB_KEY_F10, 68}, {XKB_KEY_F11, 87}, {XKB_KEY_F12, 88},
  {XKB_KEY_Print, 99}, {XKB_KEY_Home, 102}, {XKB_KEY_Up, 103}, {XKB_KEY_Prior, 104},
  {XKB_KEY_Left, 105}, {XKB_KEY_Right, 106}, {XKB_KEY_End, 107}, {XKB_KEY_Down, 108},
  {XKB_KEY_Next, 109}, {XKB_KEY_Insert, 110}, {XKB_KEY_Delete, 111}, {XKB_KEY_Super_L, 125},
};
#define CODE_SHIFT 42
#define CODE_CTRL 29
#define CODE_ALT 56
#define CODE_SUPER 125

static struct wl_display *display;
static struct wl_seat *seat;
static struct zwp_virtual_keyboard_manager_v1 *vk_manager;
static struct zwp_input_method_manager_v2 *im_manager;
static struct zwp_virtual_keyboard_v1 *vk;
static struct zwp_input_method_v2 *im;

static xkb_keysym_t keymap_syms[MAX_KEYS];   // indexed by evdev code; 0 = unused
static int next_dyn = DYN_FIRST;
static bool keymap_dirty = true;

static bool im_wanted;
static bool im_active, pending_active;
static uint32_t im_serial;
static uint32_t pending_purpose, pending_hint;
static char *pending_surrounding;
static uint32_t pending_cursor;
static bool pending_surrounding_set;

static void out(const char *s) {
  fputs(s, stdout);
  fputc('\n', stdout);
  fflush(stdout);
}

// JSON string with control characters and quotes escaped; the plugin treats
// it as untrusted plain text anyway.
static void json_escape(const char *s, char *dst, size_t cap) {
  size_t o = 0;
  for (; *s && o + 7 < cap; s++) {
    unsigned char c = (unsigned char)*s;
    if (c == '"' || c == '\\') { dst[o++] = '\\'; dst[o++] = c; }
    else if (c < 0x20) o += snprintf(dst + o, cap - o, "\\u%04x", c);
    else dst[o++] = c;
  }
  dst[o] = 0;
}

// The last few characters before the cursor, cut on a UTF-8 boundary: enough
// for auto-capitalisation and double-space-period, without echoing the text.
static void tail_before_cursor(const char *text, uint32_t cursor, char *dst, size_t cap) {
  size_t len = strlen(text);
  if (cursor > len) cursor = len;
  size_t start = cursor > 12 ? cursor - 12 : 0;
  while (start > 0 && start < cursor && ((unsigned char)text[start] & 0xC0) == 0x80) start++;
  char raw[32];
  size_t n = cursor - start;
  if (n >= sizeof raw) n = sizeof raw - 1;
  memcpy(raw, text + start, n);
  raw[n] = 0;
  json_escape(raw, dst, cap);
}

// The evdev code that types `sym`, borrowing a spare slot if it has none.
static int keysym_code(xkb_keysym_t sym) {
  for (int c = 1; c < MAX_KEYS; c++)
    if (keymap_syms[c] == sym) return c;
  if (next_dyn > DYN_LAST) {
    // Out of spare slots: recycle them all; rarely reached.
    for (int c = DYN_FIRST; c <= DYN_LAST; c++) keymap_syms[c] = 0;
    next_dyn = DYN_FIRST;
  }
  keymap_syms[next_dyn] = sym;
  keymap_dirty = true;
  return next_dyn++;
}

static void upload_keymap(void) {
  if (!keymap_dirty || !vk) return;
  size_t cap = 4096 + (size_t)MAX_KEYS * 96;
  char *buf = malloc(cap);
  size_t o = 0;
  o += snprintf(buf + o, cap - o, "xkb_keymap {\nxkb_keycodes \"tkbd\" {\nminimum = 8;\nmaximum = 255;\n");
  for (int c = 1; c < MAX_KEYS; c++)
    if (keymap_syms[c]) o += snprintf(buf + o, cap - o, "<K%d> = %d;\n", c, c + 8);
  o += snprintf(buf + o, cap - o, "};\nxkb_types \"tkbd\" { include \"complete\" };\n"
                "xkb_compatibility \"tkbd\" { include \"complete\" };\nxkb_symbols \"tkbd\" {\n");
  for (int c = 1; c < MAX_KEYS; c++) {
    if (!keymap_syms[c]) continue;
    char name[64];
    if (xkb_keysym_get_name(keymap_syms[c], name, sizeof name) < 0) strcpy(name, "NoSymbol");
    o += snprintf(buf + o, cap - o, "key <K%d> {[ %s ]};\n", c, name);
  }
  o += snprintf(buf + o, cap - o, "modifier_map Shift { <K%d> };\nmodifier_map Control { <K%d> };\n"
                "modifier_map Mod1 { <K%d> };\nmodifier_map Mod4 { <K%d> };\n};\n};\n",
                CODE_SHIFT, CODE_CTRL, CODE_ALT, CODE_SUPER);

  int fd = memfd_create("tkbd-keymap", MFD_CLOEXEC);
  if (fd < 0 || ftruncate(fd, (off_t)o + 1) < 0) { free(buf); if (fd >= 0) close(fd); return; }
  char *map = mmap(NULL, o + 1, PROT_WRITE, MAP_SHARED, fd, 0);
  if (map != MAP_FAILED) {
    memcpy(map, buf, o + 1);
    munmap(map, o + 1);
    zwp_virtual_keyboard_v1_keymap(vk, WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1, fd, (uint32_t)o + 1);
    keymap_dirty = false;
  }
  close(fd);
  free(buf);
}

static uint32_t now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (uint32_t)(ts.tv_sec * 1000 + ts.tv_nsec / 1000000);
}

static void key_event(int code, bool down) {
  zwp_virtual_keyboard_v1_key(vk, now_ms(), (uint32_t)code,
                              down ? WL_KEYBOARD_KEY_STATE_PRESSED : WL_KEYBOARD_KEY_STATE_RELEASED);
}

static void tap_sym(xkb_keysym_t sym, uint32_t mods) {
  if (!vk || sym == XKB_KEY_NoSymbol) return;
  int code = keysym_code(sym);
  upload_keymap();
  // Hold the modifier keys themselves too, so apps tracking key presses
  // (and Hyprland binds) see a real chord.
  static const uint32_t bits[4] = {1, 4, 8, 64};
  static const int codes[4] = {CODE_SHIFT, CODE_CTRL, CODE_ALT, CODE_SUPER};
  for (int i = 0; i < 4; i++) if (mods & bits[i]) key_event(codes[i], true);
  if (mods) zwp_virtual_keyboard_v1_modifiers(vk, mods, 0, 0, 0);
  key_event(code, true);
  key_event(code, false);
  if (mods) zwp_virtual_keyboard_v1_modifiers(vk, 0, 0, 0, 0);
  for (int i = 3; i >= 0; i--) if (mods & bits[i]) key_event(codes[i], false);
  wl_display_flush(display);
}

static void type_utf8_via_keys(const char *s) {
  // Decode UTF-8 by hand; each code point becomes one keysym.
  const unsigned char *p = (const unsigned char *)s;
  while (*p) {
    uint32_t cp; int n;
    if (*p < 0x80) { cp = *p; n = 1; }
    else if ((*p & 0xE0) == 0xC0) { cp = *p & 0x1F; n = 2; }
    else if ((*p & 0xF0) == 0xE0) { cp = *p & 0x0F; n = 3; }
    else if ((*p & 0xF8) == 0xF0) { cp = *p & 0x07; n = 4; }
    else { p++; continue; }
    int k = 1;
    for (; k < n && p[k]; k++) cp = (cp << 6) | (p[k] & 0x3F);
    p += k;
    if (cp == '\n') { tap_sym(XKB_KEY_Return, 0); continue; }
    if (cp == '\t') { tap_sym(XKB_KEY_Tab, 0); continue; }
    if (cp < 0x20 || cp == 0x7F) continue;
    tap_sym(xkb_utf32_to_keysym(cp), 0);
  }
}

static void type_text(const char *s) {
  // Emoji and other multi-code-point clusters survive intact only as an IM
  // commit; keys are the fallback when no field has reported focus.
  if (im && im_active) {
    zwp_input_method_v2_commit_string(im, s);
    zwp_input_method_v2_commit(im, im_serial);
    wl_display_flush(display);
  } else {
    type_utf8_via_keys(s);
  }
}

// ---------------------------------------------------------------- input method

static void im_activate(void *d, struct zwp_input_method_v2 *m) {
  (void)d; (void)m;
  pending_active = true;
  pending_purpose = pending_hint = 0;
  free(pending_surrounding);
  pending_surrounding = NULL;
  pending_surrounding_set = false;
}
static void im_deactivate(void *d, struct zwp_input_method_v2 *m) { (void)d; (void)m; pending_active = false; }
static void im_surrounding(void *d, struct zwp_input_method_v2 *m, const char *text, uint32_t cursor, uint32_t anchor) {
  (void)d; (void)m; (void)anchor;
  free(pending_surrounding);
  pending_surrounding = strdup(text ? text : "");
  pending_cursor = cursor;
  pending_surrounding_set = true;
}
static void im_change_cause(void *d, struct zwp_input_method_v2 *m, uint32_t c) { (void)d; (void)m; (void)c; }
static void im_content_type(void *d, struct zwp_input_method_v2 *m, uint32_t hint, uint32_t purpose) {
  (void)d; (void)m;
  pending_hint = hint;
  pending_purpose = purpose;
}
static void im_done(void *d, struct zwp_input_method_v2 *m) {
  (void)d; (void)m;
  im_serial++;
  char before[128] = "";
  if (pending_surrounding_set && pending_surrounding)
    tail_before_cursor(pending_surrounding, pending_cursor, before, sizeof before);
  char line[256];
  if (pending_active && !im_active) {
    snprintf(line, sizeof line, "{\"ev\":\"activate\",\"purpose\":%u,\"hint\":%u,\"ctx\":%s,\"before\":\"%s\"}",
             pending_purpose, pending_hint, pending_surrounding_set ? "true" : "false", before);
    out(line);
  } else if (!pending_active && im_active) {
    out("{\"ev\":\"deactivate\"}");
  } else if (pending_active && pending_surrounding_set) {
    snprintf(line, sizeof line, "{\"ev\":\"surrounding\",\"before\":\"%s\",\"purpose\":%u,\"hint\":%u}",
             before, pending_purpose, pending_hint);
    out(line);
  }
  im_active = pending_active;
  pending_surrounding_set = false;
}
static void im_unavailable(void *d, struct zwp_input_method_v2 *m) {
  (void)d;
  // Another input method (fcitx5) holds the seat's single slot.
  zwp_input_method_v2_destroy(m);
  im = NULL;
  if (im_active) out("{\"ev\":\"deactivate\"}");
  im_active = pending_active = false;
  out("{\"ev\":\"im\",\"state\":\"unavailable\"}");
}

static const struct zwp_input_method_v2_listener im_listener = {
  .activate = im_activate,
  .deactivate = im_deactivate,
  .surrounding_text = im_surrounding,
  .text_change_cause = im_change_cause,
  .content_type = im_content_type,
  .done = im_done,
  .unavailable = im_unavailable,
};

static void im_bind(void) {
  if (im) return;
  if (!im_manager || !seat) { out("{\"ev\":\"im\",\"state\":\"missing\"}"); return; }
  im = zwp_input_method_manager_v2_get_input_method(im_manager, seat);
  zwp_input_method_v2_add_listener(im, &im_listener, NULL);
  im_serial = 0;
  im_active = pending_active = false;
  wl_display_roundtrip(display);
  if (im) out("{\"ev\":\"im\",\"state\":\"bound\"}");
}

static void im_release(void) {
  if (!im) return;
  zwp_input_method_v2_destroy(im);
  im = NULL;
  if (im_active) out("{\"ev\":\"deactivate\"}");
  im_active = pending_active = false;
  wl_display_flush(display);
  out("{\"ev\":\"im\",\"state\":\"released\"}");
}

// ---------------------------------------------------------------- registry

static void reg_global(void *d, struct wl_registry *r, uint32_t name, const char *iface, uint32_t ver) {
  (void)d; (void)ver;
  if (!strcmp(iface, wl_seat_interface.name) && !seat)
    seat = wl_registry_bind(r, name, &wl_seat_interface, 1);
  else if (!strcmp(iface, zwp_virtual_keyboard_manager_v1_interface.name))
    vk_manager = wl_registry_bind(r, name, &zwp_virtual_keyboard_manager_v1_interface, 1);
  else if (!strcmp(iface, zwp_input_method_manager_v2_interface.name))
    im_manager = wl_registry_bind(r, name, &zwp_input_method_manager_v2_interface, 1);
}
static void reg_remove(void *d, struct wl_registry *r, uint32_t name) { (void)d; (void)r; (void)name; }
static const struct wl_registry_listener reg_listener = { reg_global, reg_remove };

// ---------------------------------------------------------------- commands

static void handle_line(char *line) {
  size_t n = strlen(line);
  while (n && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = 0;
  if (!strncmp(line, "key ", 4)) {
    char name[64] = "";
    unsigned mods = 0;
    if (sscanf(line + 4, "%63s %u", name, &mods) >= 1) {
      xkb_keysym_t sym = xkb_keysym_from_name(name, XKB_KEYSYM_NO_FLAGS);
      tap_sym(sym, mods & (1 | 4 | 8 | 64));
    }
  } else if (!strncmp(line, "text ", 5)) {
    type_text(line + 5);
  } else if (!strcmp(line, "im on")) {
    im_wanted = true;
    im_bind();
  } else if (!strcmp(line, "im off")) {
    im_wanted = false;
    im_release();
  }
}

int main(void) {
  display = wl_display_connect(NULL);
  if (!display) { fprintf(stderr, "tkbd-helper: no Wayland display\n"); return 1; }
  struct wl_registry *reg = wl_display_get_registry(display);
  wl_registry_add_listener(reg, &reg_listener, NULL);
  wl_display_roundtrip(display);
  if (!seat || !vk_manager) { fprintf(stderr, "tkbd-helper: compositor lacks virtual-keyboard\n"); return 1; }

  vk = zwp_virtual_keyboard_manager_v1_create_virtual_keyboard(vk_manager, seat);
  for (size_t i = 0; i < sizeof US / sizeof *US; i++) keymap_syms[US[i].code] = US[i].sym;
  upload_keymap();
  wl_display_roundtrip(display);
  out(im_manager ? "{\"ev\":\"ready\",\"vk\":true,\"im\":true}" : "{\"ev\":\"ready\",\"vk\":true,\"im\":false}");

  static char inbuf[65536];
  size_t inlen = 0;
  struct pollfd fds[2] = {
    { .fd = wl_display_get_fd(display), .events = POLLIN },
    { .fd = STDIN_FILENO, .events = POLLIN },
  };
  for (;;) {
    while (wl_display_prepare_read(display) != 0) wl_display_dispatch_pending(display);
    wl_display_flush(display);
    if (poll(fds, 2, -1) < 0) {
      wl_display_cancel_read(display);
      if (errno == EINTR) continue;
      break;
    }
    if (fds[0].revents & POLLIN) wl_display_read_events(display);
    else wl_display_cancel_read(display);
    if (wl_display_dispatch_pending(display) < 0) break;
    if (fds[0].revents & (POLLERR | POLLHUP)) break;

    if (fds[1].revents & (POLLIN | POLLHUP)) {
      // Raw read so poll() and our buffer never disagree about pending lines.
      ssize_t got = read(STDIN_FILENO, inbuf + inlen, sizeof inbuf - 1 - inlen);
      if (got <= 0) break;  // shell went away
      inlen += (size_t)got;
      char *start = inbuf, *nl;
      while ((nl = memchr(start, '\n', inlen - (size_t)(start - inbuf)))) {
        *nl = 0;
        handle_line(start);
        start = nl + 1;
      }
      inlen -= (size_t)(start - inbuf);
      memmove(inbuf, start, inlen);
      if (inlen == sizeof inbuf - 1) inlen = 0;  // absurd line; drop it
    }
  }
  return 0;
}
