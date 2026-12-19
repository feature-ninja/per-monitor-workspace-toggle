-- Workspaces numbered across all monitors, as before Omarchy gave each monitor
-- its own 1-10 (omacom/omarchy#15655). Loaded from Omarchy's Hyprland toggles
-- directory, after Omarchy's bindings and the user's.

local workspaces = o.workspaces
if not workspaces then
  return
end

local paths = require("default.hypr.paths")

-- This file patches Omarchy's internals, so it only runs on the Omarchy version
-- it was switched on for (bin/per-monitor-workspaces writes the stamp). After
-- an update Omarchy stays per-monitor until the user approves the new version
-- with `per-monitor-workspaces approve`, or switches off and on again.
local function omarchy_version()
  local pipe = io.popen("omarchy-version 2>/dev/null")
  if not pipe then
    return nil
  end
  local version = (pipe:read("*a") or ""):gsub("%s+$", "")
  pipe:close()
  return version ~= "" and version or nil
end

local function approved()
  local file = io.open(paths.state_home .. "/omarchy/per-monitor-workspaces.version", "r")
  if not file then
    return false
  end
  local stamp = (file:read("*a") or ""):gsub("%s+$", "")
  file:close()
  return stamp == omarchy_version()
end

if not approved() then
  hl.exec_cmd(o.notify("Global workspaces are paused: Omarchy was updated. Run per-monitor-workspaces approve to resume."))
  return
end

local SLOTS = workspaces.slots

local BLOCKS_DIR = paths.state_home .. "/omarchy/monitors"
local BLOCKS_FILE = BLOCKS_DIR .. "/workspaces"
local SAVED_BLOCKS_FILE = BLOCKS_FILE .. ".per-monitor"

-- Omarchy renumbers workspaces into per-monitor blocks on every reload and
-- hotplug through these. The bar and close-all call the same functions.
workspaces.reconcile = function() end

workspaces.workspace_id = function(_, slot)
  return slot
end

workspaces.focus = function(slot)
  return hl.dsp.focus({ workspace = tostring(slot) })
end

workspaces.move_window = function(slot, follow)
  if follow == false then
    return hl.dsp.window.move({ workspace = tostring(slot), follow = false })
  end

  return hl.dsp.window.move({ workspace = tostring(slot) })
end

workspaces.move_to_monitor = function(direction)
  return hl.dsp.workspace.move({ monitor = direction })
end

-- The bar shows the block of ten that this file gives a monitor's connector.
-- Putting every monitor on block 0 makes each bar list workspaces 1-10. The
-- real assignments wait in a copy until the toggle turns per-monitor back on.
local function flatten_blocks()
  local saved = io.open(SAVED_BLOCKS_FILE, "r")
  if saved then
    saved:close()
  else
    os.rename(BLOCKS_FILE, SAVED_BLOCKS_FILE)
  end

  local lines = {}
  for _, monitor in ipairs(hl.get_monitors()) do
    lines[#lines + 1] = "0\t" .. monitor.name .. "\t" .. monitor.name .. "\n"
  end

  local file = io.open(BLOCKS_FILE, "w")
  if not file then
    os.execute("mkdir -p " .. o.shell_quote(BLOCKS_DIR))
    file = io.open(BLOCKS_FILE, "w")
  end
  if file then
    file:write(table.concat(lines))
    file:close()
  end
end

-- Per-monitor mode leaves workspaces past the first block, which Super + 1-0
-- can no longer reach. Bring each into the first block, on its own slot when
-- that is free.
local function compact()
  local strays = {}
  for _, workspace in ipairs(hl.get_workspaces()) do
    if not workspace.special and workspace.id > SLOTS then
      strays[#strays + 1] = workspace.id
    end
  end
  table.sort(strays)

  for _, id in ipairs(strays) do
    local candidates = { (id - 1) % SLOTS + 1 }
    for slot = 1, SLOTS do
      candidates[#candidates + 1] = slot
    end

    for _, slot in ipairs(candidates) do
      if not hl.get_workspace(slot) then
        hl.dispatch(hl.dsp.workspace.change_id({ workspace = tostring(id), id = slot }))
        break
      end
    end
  end
end

local function settle()
  compact()
  flatten_blocks()
end

flatten_blocks()
hl.on("hyprland.start", settle)
hl.on("config.reloaded", settle)
hl.on("monitor.added", flatten_blocks)
hl.on("monitor.removed", flatten_blocks)

if _G.omarchy_default_bindings == false then
  return
end

local bindings = {
  { "SUPER + TAB", "Next workspace", hl.dsp.focus({ workspace = "e+1" }) },
  { "SUPER + SHIFT + TAB", "Previous workspace", hl.dsp.focus({ workspace = "e-1" }) },
  { "SUPER + CTRL + TAB", "Former workspace", hl.dsp.focus({ workspace = "previous" }) },
  { "SUPER + mouse_down", "Scroll active workspace forward", hl.dsp.focus({ workspace = "e+1" }) },
  { "SUPER + mouse_up", "Scroll active workspace backward", hl.dsp.focus({ workspace = "e-1" }) },
  { "SUPER + SHIFT + ALT + LEFT", "Move workspace to left monitor", workspaces.move_to_monitor("l") },
  { "SUPER + SHIFT + ALT + RIGHT", "Move workspace to right monitor", workspaces.move_to_monitor("r") },
  { "SUPER + SHIFT + ALT + UP", "Move workspace to up monitor", workspaces.move_to_monitor("u") },
  { "SUPER + SHIFT + ALT + DOWN", "Move workspace to down monitor", workspaces.move_to_monitor("d") },
}

for workspace = 1, 10 do
  local key = "code:" .. tostring(workspace + 9)
  bindings[#bindings + 1] = { "SUPER + " .. key, "Switch to workspace " .. workspace, workspaces.focus(workspace) }
  bindings[#bindings + 1] = { "SUPER + SHIFT + " .. key, "Move window to workspace " .. workspace, workspaces.move_window(workspace) }
  bindings[#bindings + 1] = {
    "SUPER + SHIFT + ALT + " .. key,
    "Move window silently to workspace " .. workspace,
    workspaces.move_window(workspace, false),
  }
end

-- Keys the user bound in their own bindings.lua stay theirs. This file loads
-- after it, so any key written there between quotes (outside a comment) is
-- left alone, however the user spelled the spacing or case.
local function normalize(keys)
  return (keys:lower():gsub("%s+", ""))
end

local function user_keys()
  local keys = {}
  local file = io.open(paths.config_home .. "/hypr/bindings.lua", "r")
  if not file then
    return keys
  end

  for raw in file:lines() do
    local line = raw:gsub("%-%-.*$", "")
    for quoted in line:gmatch('"([^"]+)"') do
      keys[normalize(quoted)] = true
    end
    for quoted in line:gmatch("'([^']+)'") do
      keys[normalize(quoted)] = true
    end
  end

  file:close()
  return keys
end

local mine = user_keys()

for _, binding in ipairs(bindings) do
  if not mine[normalize(binding[1])] then
    o.rebind(binding[1], binding[2], binding[3])
  end
end
