# Trackpad

My trackpad panel for the Omarchy bar: pointer and scroll speed as sliders,
and macOS-style gestures.

It is [Swipe Control](https://github.com/workingtitle/omarchy-swipe-control)
by workingtitle (MIT, see `LICENSE`), copied at commit `1d7c532` and changed:

- **Pointer speed** and **Scroll speed** sliders, from 1 to 10 as on macOS,
  applied when the slider is let go. Each step is the same ratio faster than
  the last. 5 is what suits the MacBook Air's trackpad; for scrolling, 10 is
  Omarchy's own speed. What a level means is in `gestures.lua`
  (`POINTER_SPEED`, `SCROLL_SPEED`).
  - Scroll speed reaches every touchpad, and terminals with it: Omarchy gives
    terminals a fixed scroll speed of their own, which would ignore the
    slider, so they are set from here as well, as much faster than other apps
    as Omarchy has them. The list of terminals mirrors Omarchy's.
  - Pointer speed scales an acceleration curve modelled on macOS's, which
    Hyprland can only set per device, so it goes on Apple's trackpads (the
    list is in `gestures.lua`); another maker's touchpad keeps libinput's
    curve and ignores the slider.
- **Four fingers only.** Three-finger drag (in the Hyprland overrides) takes
  three-finger swipes, so the original's choice between three and four fingers
  is gone.
- **Omarchy's own four-finger gestures step aside.** Hyprland refuses a second
  gesture on the same fingers and direction, which the original ran into.
- **Mission Control closes on every monitor** however it is closed (the
  original left the other monitors' open after a click or a key), and opening
  it again while it is still closing works.
- **Shift + swipe stays on its monitor**: past the last of the monitor's ten
  workspaces it stops, where the original moved the window to the next
  monitor's first.
- **A scroll over a speed slider does nothing**; drag it or use the arrow keys.
- **No Super+arrow takeover** while a popup is open: it put Omarchy's plain
  bindings back afterwards, over the ones in my overrides.
- **No setup button.** The original added a block to Omarchy's `input.lua`;
  `gestures.lua` is loaded from `~/.config/hypr/overrides.lua` instead.
- A trackpad icon.

## How it fits together

- `Panel.qml` is the bar widget and its popup, `Expose.qml` Mission Control.
- `gestures.lua` runs inside Hyprland. The panel saves its settings to
  `~/.local/state/omarchy/gestures-settings.conf` as `key=value` lines and
  then calls `OmarchyGestures.reload()`, so a change needs no Hyprland reload.
- The settings live in `~/.config/omarchy/shell.json`, per machine: a
  trackpad's right speed depends on the trackpad. The defaults a new machine
  starts with are in `manifest.json`, `Panel.qml` and `gestures.lua`; keep the
  three the same.

After editing: `omarchy restart shell` for the QML, `hyprctl reload` for
`gestures.lua`. Check with `omarchy plugin validate` and
`omarchy agent look plugin` on this folder.
