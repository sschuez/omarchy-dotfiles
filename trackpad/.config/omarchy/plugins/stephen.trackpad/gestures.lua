-- Trackpad: gestures and speed for the stephen.trackpad shell plugin, adapted
-- from Swipe Control (io.github.workingtitle.gestures, see README.md).
--
-- Loaded from ~/.config/hypr/overrides.lua. Settings are written by the plugin's
-- bar popup to ~/.local/state/omarchy/gestures-settings.conf as plain
-- key=value lines, which are parsed, never executed. The plugin calls
-- OmarchyGestures.reload() through `hyprctl eval` after each change, so a
-- settings tweak never needs a full Hyprland reload.
--
-- Hyprland allows one gesture per finger count and axis, so the horizontal
-- swipe cannot mean two things at once. Instead the gesture set is swapped:
-- while a bar popup (layer "omarchy-keyboard-panel") is on screen, left/right
-- step between popups and up closes it; while Mission Control (layer
-- "omarchy-gestures-expose") is on screen, down closes it; otherwise left/right
-- is the 1:1 workspace swipe, up opens Mission Control and down opens a popup.
--
-- The same swipe with Shift held carries the focused window to the
-- neighbouring workspace and follows it. Gestures with modifiers are matched
-- separately, so this never collides with the plain swipe.

local M = {}

local SETTINGS_PATH = (os.getenv("HOME") or "") .. "/.local/state/omarchy/gestures-settings.conf"
local PANEL_NAMESPACE = "omarchy-keyboard-panel"
local EXPOSE_NAMESPACE = "omarchy-gestures-expose"
local IPC = "omarchy-shell -q stephen.trackpad "

-- Every gesture is on four fingers: three-finger drag (overrides.lua) takes
-- three-finger swipes.
local FINGERS = 4

local DEFAULTS = {
  workspaceSwipe = true,
  stopAtLastWorkspace = true,
  swipeUpExpose = true,
  swipeDownPanels = true,
  windowSwipe = true,
  resizeOnEdges = true,
  shortSwipe = true,
  pinchFullscreen = true,
  pinchMaximize = false,
  pointerSpeed = 5,
  scrollSpeed = 5,
}

-- The speed sliders go from 1 to SPEED_LEVELS, as macOS's do.
local SPEED_LEVELS = 10

local function speed_level(value)
  return math.max(1, math.min(SPEED_LEVELS, value))
end

local registered = {}
-- Layer addresses on screen per namespace, and the mode they add up to.
local open_layers = { [PANEL_NAMESPACE] = {}, [EXPOSE_NAMESPACE] = {} }
local mode = "normal"

local function load_settings()
  local settings = {}
  for key, value in pairs(DEFAULTS) do settings[key] = value end

  local file = io.open(SETTINGS_PATH, "r")
  if file then
    for line in file:lines() do
      local key, raw = line:match("^%s*([%a_]+)%s*=%s*(%S+)%s*$")
      local default = key and DEFAULTS[key]
      if type(default) == "boolean" and (raw == "true" or raw == "false") then
        settings[key] = raw == "true"
      elseif type(default) == "number" and tonumber(raw) then
        settings[key] = speed_level(tonumber(raw))
      end
    end
    file:close()
  end

  return settings
end

local function run(cmd)
  return function() hl.dispatch(hl.dsp.exec_cmd(cmd)) end
end

-- The workspace next to the active one on the same monitor, in the direction
-- given, skipping ids that do not exist the way the workspace swipe does.
-- Past the last one this is a fresh workspace: stopAtLastWorkspace is only for
-- the plain swipe, since carrying a window onto a new workspace is useful.
local function neighbour_workspace(direction)
  local active = hl.get_active_workspace()
  if not active or active.id < 1 then return nil end

  local monitor = active.monitor and active.monitor.name
  local best
  for _, ws in ipairs(hl.get_workspaces()) do
    local same_monitor = not monitor or (ws.monitor and ws.monitor.name == monitor)
    if ws.id >= 1 and same_monitor then
      if direction > 0 and ws.id > active.id and (not best or ws.id < best) then best = ws.id end
      if direction < 0 and ws.id < active.id and (not best or ws.id > best) then best = ws.id end
    end
  end

  if best then return best end
  -- Omarchy numbers each monitor's workspaces in a block of its own (1-10,
  -- 11-20, ...): a fresh workspace past the block's end is another monitor's.
  local fresh = active.id + direction
  local slots = o.workspaces.slots
  local same_monitor = (fresh - 1) // slots == (active.id - 1) // slots
  return same_monitor and fresh or nil
end

local function move_window(direction)
  return function()
    if not hl.get_active_window() then return end
    local target = neighbour_workspace(direction)
    if target then hl.dispatch(hl.dsp.window.move({ workspace = tostring(target) })) end
  end
end

-- clear() unsets only the gestures this function added: Hyprland rejects
-- unsetting one that does not exist, and gestures on other finger counts
-- stay put.
local function add(fingers, direction, action, mods, extra)
  local spec = { fingers = fingers, direction = direction, action = action, mods = mods }
  for key, value in pairs(extra or {}) do spec[key] = value end
  hl.gesture(spec)
  table.insert(registered, { fingers = fingers, direction = direction, mods = mods })
end

local function clear()
  for _, g in ipairs(registered) do
    hl.gesture({ fingers = g.fingers, direction = g.direction, action = "unset", mods = g.mods })
  end
  registered = {}
end

-- Omarchy has four-finger gestures of its own (default/hypr/gestures.lua),
-- and Hyprland refuses a second one on the same fingers and direction, so
-- they are unset first, as that file says to: once per load, since a Hyprland
-- reload brings them back. Unsetting a gesture that isn't there is an error
-- Lua can't catch: should an Omarchy update change its gestures, Hyprland's
-- error banner points here, and this list is what to bring in line.
local OMARCHY_GESTURES = { "left", "right", "down" }

local function unset_omarchy_gestures()
  if _G.omarchy_default_gestures == false then return end
  for _, direction in ipairs(OMARCHY_GESTURES) do
    hl.gesture({ fingers = FINGERS, direction = direction, action = "unset" })
  end
end

-- Whether the focused window is fullscreen or maximized right now.
local active_fullscreen = false

local function current_fullscreen()
  local window = hl.get_active_window()
  return window ~= nil and (tonumber(window.fullscreen) or 0) ~= 0
end

-- The whole gesture set, for the mode at hand.
local function add_gestures(s)
  local f = FINGERS

  -- Opposite sense to the workspace swipe: the window is dragged along with
  -- the fingers, so fingers right carries it to the workspace on the right.
  if s.windowSwipe then
    add(f, "right", move_window(1), "SHIFT")
    add(f, "left", move_window(-1), "SHIFT")
  end

  -- Spread to go fullscreen, pinch to come back, as on macOS. Hyprland's
  -- fullscreen gesture follows the fingers but only toggles, so only the
  -- direction that fits the focused window is registered. Hyprland names the
  -- directions by scale: "pinchin" is fingers spreading (scale above 1),
  -- "pinchout" is fingers closing.
  if s.pinchFullscreen and mode ~= "expose" then
    add(f, active_fullscreen and "pinchout" or "pinchin", "fullscreen", nil,
      { mode = s.pinchMaximize and "maximize" or "fullscreen" })
  end

  if mode == "expose" then
    -- Workspaces still switch underneath, and Mission Control follows.
    if s.workspaceSwipe then add(f, "horizontal", "workspace") end
    add(f, "down", run(IPC .. "closeExpose"))
    return
  end

  if mode == "popup" and s.swipeDownPanels then
    -- The popups sit in a row along the bar, so they move with the fingers
    -- like a scrolled list: fingers right steps to the popup on the right.
    add(f, "right", run(IPC .. "next"))
    add(f, "left", run(IPC .. "previous"))
    add(f, "up", run(IPC .. "closePanel"))
    return
  end

  if s.workspaceSwipe then add(f, "horizontal", "workspace") end
  if s.swipeUpExpose then add(f, "up", run(IPC .. "expose")) end
  if s.swipeDownPanels then add(f, "down", run(IPC .. "openPanel")) end
end

local function apply()
  clear()
  active_fullscreen = current_fullscreen()

  local s = M.settings
  hl.config({ gestures = { workspace_swipe_create_new = not s.stopAtLastWorkspace } })

  add_gestures(s)
end

-- Omarchy turns blur off globally, and a layer rule cannot blur on its own, so
-- blur is switched on only while Mission Control is on screen and the user's
-- values are put back afterwards.
local EXPOSE_BLUR = { enabled = true, size = 10, passes = 3 }
local saved_blur

local function set_expose_blur(on)
  if on and not saved_blur then
    saved_blur = {}
    for key in pairs(EXPOSE_BLUR) do saved_blur[key] = hl.get_config("decoration.blur." .. key) end
    hl.config({ decoration = { blur = EXPOSE_BLUR } })
  elseif not on and saved_blur then
    hl.config({ decoration = { blur = saved_blur } })
    saved_blur = nil
  end
end

local function update_mode()
  local next_mode = "normal"
  if next(open_layers[EXPOSE_NAMESPACE]) then next_mode = "expose"
  elseif next(open_layers[PANEL_NAMESPACE]) then next_mode = "popup" end
  if next_mode == mode then return end
  mode = next_mode
  set_expose_blur(mode == "expose")
  apply()
end

-- For `hyprctl repl 'return OmarchyGestures.describe()'`.
function M.describe()
  local parts = {}
  for _, g in ipairs(registered) do table.insert(parts, g.fingers .. ":" .. (g.mods and g.mods .. "+" or "") .. g.direction) end
  return mode .. " " .. table.concat(parts, ",")
end

-- Exposed for testing: `hyprctl repl 'return OmarchyGestures.neighbour_workspace(1)'`.
M.neighbour_workspace = neighbour_workspace

-- Resize windows by dragging their edges and corners, as on macOS. Omarchy
-- turns this off; while the setting is on, it is switched on with a grab zone
-- wide enough to hit the edge inside the gap, and switching the setting off
-- puts the previous values back.
local EDGE_GRAB_AREA = 20
-- Hyprland's corner zone: rounding + border + 10 px, and Omarchy has no
-- rounding.
local EDGE_CORNER = 12
-- A tiled edge this close to the usable area's border sits against the
-- screen edge or the bar and has nothing to trade space with.
local EDGE_SCREEN_TOLERANCE = 40
local saved_edges
local edge_icon
local edge_timer

local function xy(v)
  if type(v) ~= "table" then return 0, 0 end
  return v.x or v[1] or 0, v.y or v[2] or 0
end

-- Hyprland shows the resize cursor on every edge, also where a tiled window
-- touches the screen and cannot be resized. Whether the cursor is on such an
-- edge decides if the resize cursor may show.
local function edge_icon_allowed()
  local cursor = hl.get_cursor_pos()
  local monitor = hl.get_monitor_at_cursor()
  if not cursor or not monitor then return true end

  local workspace = monitor.active_workspace
  local scale = monitor.scale or 1
  local reserved = type(monitor.reserved) == "table" and monitor.reserved or {}
  local area = {
    l = monitor.x + (reserved.left or 0),
    t = monitor.y + (reserved.top or 0),
    r = monitor.x + monitor.width / scale - (reserved.right or 0),
    b = monitor.y + monitor.height / scale - (reserved.bottom or 0),
  }

  local grab = EDGE_GRAB_AREA + (tonumber(hl.get_config("general.border_size")) or 0)
  local cx, cy = cursor.x, cursor.y
  local found
  for _, w in ipairs(hl.get_windows()) do
    if w.mapped and not w.hidden and w.workspace and workspace and w.workspace.id == workspace.id then
      local x, y = xy(w.at)
      local width, height = xy(w.size)
      if cx >= x - grab and cx <= x + width + grab and cy >= y - grab and cy <= y + height + grab then
        if not found or (w.floating and not found.floating) then
          found = { floating = w.floating, x = x, y = y, w = width, h = height }
        end
      end
    end
  end
  if not found or found.floating then return true end

  local f = found
  if cx >= f.x and cx <= f.x + f.w and cy >= f.y and cy <= f.y + f.h then return true end

  local sides = {}
  if cx < f.x + EDGE_CORNER then sides.l = true elseif cx > f.x + f.w - EDGE_CORNER then sides.r = true end
  if cy < f.y + EDGE_CORNER then sides.t = true elseif cy > f.y + f.h - EDGE_CORNER then sides.b = true end

  local stuck = {
    l = f.x - area.l <= EDGE_SCREEN_TOLERANCE,
    r = area.r - (f.x + f.w) <= EDGE_SCREEN_TOLERANCE,
    t = f.y - area.t <= EDGE_SCREEN_TOLERANCE,
    b = area.b - (f.y + f.h) <= EDGE_SCREEN_TOLERANCE,
  }
  -- A corner counts as resizable when either of its sides is.
  for side in pairs(sides) do
    if not stuck[side] then return true end
  end
  return next(sides) == nil
end

local last_cursor

local function update_edge_icon()
  -- Nothing to decide while the pointer rests.
  local cursor = hl.get_cursor_pos()
  local key = cursor and (math.floor(cursor.x) .. "," .. math.floor(cursor.y)) or ""
  if key == last_cursor and edge_icon ~= nil then return end
  last_cursor = key

  local allowed = edge_icon_allowed()
  if allowed == edge_icon then return end
  edge_icon = allowed
  hl.config({ general = { hover_icon_on_border = allowed } })
end

local function set_resize_on_edges(on)
  if on then
    if not saved_edges then
      saved_edges = {
        resize_on_border = hl.get_config("general.resize_on_border"),
        extend_border_grab_area = hl.get_config("general.extend_border_grab_area"),
        hover_icon_on_border = hl.get_config("general.hover_icon_on_border"),
      }
    end
    hl.config({ general = {
      resize_on_border = true,
      extend_border_grab_area = math.max(tonumber(saved_edges.extend_border_grab_area) or 0, EDGE_GRAB_AREA),
    } })
    -- Only worth watching when the resize cursor is wanted at all.
    if saved_edges.hover_icon_on_border ~= false then
      edge_icon = nil
      if edge_timer then edge_timer:set_enabled(true)
      else edge_timer = hl.timer(update_edge_icon, { timeout = 40, type = "repeat" }) end
    end
  elseif saved_edges then
    if edge_timer then edge_timer:set_enabled(false) end
    edge_icon = nil
    hl.config({ general = saved_edges })
    saved_edges = nil
  end
end

-- On macOS a short flick is enough to move on to the next Space. Hyprland
-- snaps back unless the swipe covered half its distance or was fast; the short
-- swipe lowers both thresholds and puts the previous values back when off.
local SHORT_SWIPE = { workspace_swipe_cancel_ratio = 0.3, workspace_swipe_min_speed_to_force = 15 }
local saved_swipe

local function set_short_swipe(on)
  if on then
    if not saved_swipe then
      saved_swipe = {}
      for key in pairs(SHORT_SWIPE) do saved_swipe[key] = hl.get_config("gestures." .. key) end
    end
    hl.config({ gestures = SHORT_SWIPE })
  elseif saved_swipe then
    hl.config({ gestures = saved_swipe })
    saved_swipe = nil
  end
end

-- Speed. A slider's level becomes a factor between the slowest and fastest
-- below, each step the same ratio faster than the last, so a step feels alike
-- at both ends. The ranges put what suits the MacBook Air's trackpad at 5 and
-- Omarchy's own scroll speed at 10.
local POINTER_SPEED = { slowest = 0.09, fastest = 0.9 } -- scale of the acceleration curve
local SCROLL_SPEED = { slowest = 0.01, fastest = 0.4 } -- Hyprland's scroll_factor

local function speed_at(level, range)
  local position = (level - 1) / (SPEED_LEVELS - 1)
  return range.slowest * (range.fastest / range.slowest) ^ position
end

-- Pointer speed scales an acceleration curve modelled on macOS's (from the
-- Trackpad plugin, xuanping.trackpad). libinput ignores sensitivity with a
-- custom curve, so the curve itself sets the speed. Hyprland sets acceleration
-- per device, not per touchpad, so the curve goes on Apple's trackpads by
-- name; a name that isn't connected does nothing, and another maker's
-- touchpad keeps libinput's curve. Only the first name is tried and tested:
-- a trackpad the slider doesn't reach goes in the list under the name
-- `hyprctl devices` gives it (a Bluetooth one may carry the name it was
-- given when paired).
local MACOS_ACCEL_STEP = 0.5
local MACOS_ACCEL_POINTS = {
  0.0, 0.05, 0.11, 0.195, 0.32, 0.494, 0.735, 1.06, 1.488, 2.05, 2.775,
  3.69, 4.83, 6.235, 7.95, 9.994, 12.4, 15.2, 17.1, 18.05, 19.0, 19.95,
}
local APPLE_TRACKPADS = {
  "apple-mtp-multi-touch", -- built in, Apple Silicon (Asahi)
  "bcm5974", -- built in, Intel MacBooks
  "apple-inc.-magic-trackpad", -- Magic Trackpad (and the -1, -2 Hyprland adds for more)
  "apple-inc.-magic-trackpad-1",
  "apple-inc.-magic-trackpad-2",
}

local function set_pointer_speed(scale)
  local points = {}
  for i, point in ipairs(MACOS_ACCEL_POINTS) do
    points[i] = string.format("%.3f", point * scale)
  end
  local accel_profile = "custom " .. MACOS_ACCEL_STEP .. " " .. table.concat(points, " ")
  for _, name in ipairs(APPLE_TRACKPADS) do
    hl.device({ name = name, sensitivity = 0, accel_profile = accel_profile })
  end
end

-- Omarchy gives terminals a scroll factor of their own (default/hypr/input.lua),
-- and a window's rule replaces the touchpad's factor rather than scaling it:
-- left alone, terminals would scroll at Omarchy's speed whatever the slider
-- says. So each terminal gets a rule from here too, later than Omarchy's and
-- so winning, as far from the slider's factor as Omarchy has it from its own.
-- The rules are named, so setting them again replaces them. The list mirrors
-- Omarchy's: a terminal it adds keeps Omarchy's speed until it's added here.
local OMARCHY_SCROLL = 0.4
local OMARCHY_TERMINALS = {
  { name = "alacritty-kitty", class = "(Alacritty|kitty)", title = "(Alacritty|kitty)", scroll = 1.5 },
  { name = "foot", class = "foot", title = "foot", scroll = 1.5 },
  { name = "ghostty", class = "com.mitchellh.ghostty", title = "Ghostty", scroll = 0.2 },
}
-- TUIs under an app-id of their own, which Omarchy matches by the terminal's
-- name in their initial title.
local OMARCHY_TUI_CLASS = "(org\\.omarchy\\..*|TUI\\..*)"

local function set_scroll_speed(factor)
  -- A touchpad setting, so it reaches touchpads only.
  hl.config({ input = { touchpad = { scroll_factor = factor } } })

  for _, terminal in ipairs(OMARCHY_TERMINALS) do
    local rule = "trackpad-scroll-" .. terminal.name
    local scroll = terminal.scroll * factor / OMARCHY_SCROLL
    hl.window_rule({ name = rule, match = { class = terminal.class }, scroll_touchpad = scroll })
    hl.window_rule({
      name = rule .. "-tui",
      match = { class = OMARCHY_TUI_CLASS, initial_title = terminal.title },
      scroll_touchpad = scroll,
    })
  end
end

function M.reload()
  M.settings = load_settings()
  set_short_swipe(M.settings.shortSwipe)
  set_resize_on_edges(M.settings.resizeOnEdges)
  set_pointer_speed(speed_at(M.settings.pointerSpeed, POINTER_SPEED))
  set_scroll_speed(speed_at(M.settings.scrollSpeed, SCROLL_SPEED))
  apply()
end

-- Switching popups closes one and opens the next, in either order, so the
-- mode follows the set of layers on screen rather than the last event.
-- The events alone can drift (a layer can close while the shell restarts, and
-- Hyprland reuses addresses), so shortly after each event the tracked set is
-- checked against the layers Hyprland actually has mapped.
local function reconcile()
  for namespace, tracked in pairs(open_layers) do
    local present = {}
    for _, layer in ipairs(hl.get_layers({ namespace = namespace })) do
      if layer.mapped ~= false then present[layer.address] = true end
    end
    for address in pairs(tracked) do
      if not present[address] then tracked[address] = nil end
    end
    for address in pairs(present) do tracked[address] = true end
  end
  update_mode()
end

local function reconcile_soon()
  hl.timer(reconcile, { timeout = 150, type = "oneshot" })
end

-- Focus moving to another window, or a window entering or leaving fullscreen,
-- can flip which pinch direction fits.
local function refresh_pinch()
  if M.settings and M.settings.pinchFullscreen and current_fullscreen() ~= active_fullscreen then apply() end
end

hl.on("window.active", refresh_pinch)
hl.on("window.fullscreen", refresh_pinch)

hl.on("layer.opened", function(layer)
  local tracked = layer and open_layers[layer.namespace]
  if not tracked then return end
  tracked[layer.address] = true
  update_mode()
  reconcile_soon()
  -- Lets the plugin remember popups opened by mouse or hotkey as well.
  if layer.namespace == PANEL_NAMESPACE then run(IPC .. "panelOpened")() end
end)

hl.on("layer.closed", function(layer)
  local tracked = layer and open_layers[layer.namespace]
  if not tracked then return end
  tracked[layer.address] = nil
  update_mode()
  reconcile_soon()
end)

-- Blur what is behind Mission Control, and let it animate itself.
hl.layer_rule({ match = { namespace = EXPOSE_NAMESPACE }, blur = true, no_anim = true, animation = "none" })

unset_omarchy_gestures()
M.reload()
-- Popups or Mission Control may already be open when Hyprland reloads.
reconcile_soon()

OmarchyGestures = M
return M
