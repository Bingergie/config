-- alt_tab.lua
-- Alt-Tab window switcher for Hammerspoon.
--   * Cycles through individual WINDOWS (not apps) in the CURRENT space
--   * Shows thumbnail previews of each window
--   * Most-recently-used order, so a quick Alt-Tab toggles between two windows
--
-- Performance design:
--   * Thumbnails are CACHED (and downscaled once), never captured en masse
--     when you press Alt-Tab.
--   * The focused window is re-captured in the background every couple of
--     seconds, so its cached preview is fresh when you switch away from it.
--   * Windows with no cached thumbnail show their app icon immediately and
--     get their real preview filled in one at a time, so the UI never blocks.
--
-- Usage:
--   Hold Alt, tap Tab        -> next window
--   Hold Alt+Shift, tap Tab  -> previous window
--   Left / Right arrows      -> move selection while Alt is held
--   Esc                      -> cancel
--   Release Alt              -> focus selected window
--
-- Install: save as ~/.hammerspoon/alt_tab.lua and add to init.lua:
--     require("alt_tab")
--
-- Permissions: Hammerspoon needs Accessibility, and Screen Recording
-- (for window thumbnails; without it, app icons are shown instead).

local M = {}

local cfg = {
  cellW = 220,          -- width of each preview cell
  cellH = 170,          -- height of each preview cell
  gap = 14,             -- space between cells
  pad = 22,             -- padding inside the panel
  maxScreenFrac = 0.92, -- max panel width as fraction of screen width
  showDelay = 0.12,     -- seconds before UI appears (quick taps never flash it)
  thumbMaxW = 440,      -- cached thumbnails are downscaled to fit this box
  thumbMaxH = 260,
  refreshInterval = 2,  -- seconds between background refreshes of focused window
  freshFor = 1,         -- don't re-capture the current window if cached < this many seconds ago
  background = { white = 0.08, alpha = 0.88 },
  cellFill = { white = 1, alpha = 0.05 },
  selFill = { white = 1, alpha = 0.16 },
  selStroke = { red = 0.30, green = 0.62, blue = 1.0, alpha = 1 },
  textColor = { white = 1, alpha = 0.95 },
}

local state = {
  active = false,
  gen = 0,
  wins = {},
  idx = 1,
  canvas = nil,
  layout = nil,
  showTimer = nil,
  fillTimer = nil,
  pending = {},
}

local keys = hs.keycodes.map

---------------------------------------------------------------------------
-- Thumbnail cache
---------------------------------------------------------------------------
local cache = {}     -- [windowId] = hs.image (downscaled)
local cacheTime = {} -- [windowId] = hs.timer.secondsSinceEpoch()

-- Downscale once at capture time so redrawing the canvas stays cheap.
local function shrink(img)
  local ok, out = pcall(function()
    local s = img:size()
    local scale = math.min(1, cfg.thumbMaxW / s.w, cfg.thumbMaxH / s.h)
    if scale >= 1 then return img end
    local w, h = math.max(1, math.floor(s.w * scale)), math.max(1, math.floor(s.h * scale))
    local c = hs.canvas.new({ x = 0, y = 0, w = w, h = h })
    c:insertElement({
      type = "image", image = img, imageScaling = "scaleToFit",
      frame = { x = 0, y = 0, w = w, h = h },
    })
    local r = c:imageFromCanvas()
    c:delete()
    return r
  end)
  return (ok and out) or img
end

local function capture(w)
  if not w then return nil end
  local id = w:id()
  if not id then return nil end
  local ok, img = pcall(function() return w:snapshot() end)
  if ok and img then
    cache[id] = shrink(img)
    cacheTime[id] = hs.timer.secondsSinceEpoch()
    return cache[id]
  end
  return nil
end

---------------------------------------------------------------------------
-- Window list: visible, standard windows in the current space, MRU order
---------------------------------------------------------------------------
local function getWindows()
  local out, live = {}, {}
  for _, w in ipairs(hs.window.orderedWindows()) do
    if w:isStandard() and not w:isMinimized() and w:application() then
      table.insert(out, w)
      live[w:id()] = true
    end
  end
  -- prune thumbnails of windows that no longer exist
  for id in pairs(cache) do
    if not live[id] and not hs.window.get(id) then
      cache[id], cacheTime[id] = nil, nil
    end
  end
  return out
end

---------------------------------------------------------------------------
-- UI
---------------------------------------------------------------------------
local function cellFrame(i)
  local L = state.layout
  local col = (i - 1) % L.cols
  local row = math.floor((i - 1) / L.cols)
  return {
    x = cfg.pad + col * (cfg.cellW + cfg.gap),
    y = cfg.pad + row * (cfg.cellH + cfg.gap),
    w = cfg.cellW,
    h = cfg.cellH,
  }
end

local function stopFill()
  if state.fillTimer then
    state.fillTimer:stop()
    state.fillTimer = nil
  end
  state.pending = {}
end

local function destroyUI()
  stopFill()
  if state.canvas then
    state.canvas:delete()
    state.canvas = nil
  end
end

local function updateSelection()
  if state.canvas then
    state.canvas[2].frame = cellFrame(state.idx)
  end
end

-- Capture missing thumbnails one at a time so the UI/event loop stays responsive.
local function fillNext(gen)
  if gen ~= state.gen or not state.active or not state.canvas then return end
  local p = table.remove(state.pending, 1)
  if not p then return end

  local img = capture(p.win)
  if img and state.canvas then
    state.canvas[p.elem].image = img
    state.canvas[p.elem].frame = p.frame
  end
  state.fillTimer = hs.timer.doAfter(0.01, function() fillNext(gen) end)
end

local function showUI()
  state.showTimer = nil
  if not state.active or state.canvas then return end

  local n = #state.wins
  local scr = hs.screen.mainScreen()
  local sf = scr:frame()

  local maxCols = math.max(1, math.floor(
    (sf.w * cfg.maxScreenFrac - 2 * cfg.pad + cfg.gap) / (cfg.cellW + cfg.gap)))
  local cols = math.min(n, maxCols)
  local rows = math.ceil(n / cols)
  state.layout = { cols = cols, rows = rows }

  local W = 2 * cfg.pad + cols * cfg.cellW + (cols - 1) * cfg.gap
  local H = 2 * cfg.pad + rows * cfg.cellH + (rows - 1) * cfg.gap

  local c = hs.canvas.new({
    x = sf.x + (sf.w - W) / 2,
    y = sf.y + (sf.h - H) / 2,
    w = W,
    h = H,
  })
  c:level(hs.canvas.windowLevels.modalPanel)
  c:behavior(hs.canvas.windowBehaviors.canJoinAllSpaces
    + hs.canvas.windowBehaviors.fullScreenAuxiliary)

  -- [1] panel background
  c:insertElement({
    type = "rectangle", action = "fill",
    fillColor = cfg.background,
    roundedRectRadii = { xRadius = 18, yRadius = 18 },
    frame = { x = 0, y = 0, w = W, h = H },
  })

  -- [2] selection highlight (moved on each Tab press)
  c:insertElement({
    type = "rectangle", action = "strokeAndFill",
    fillColor = cfg.selFill,
    strokeColor = cfg.selStroke,
    strokeWidth = 3,
    roundedRectRadii = { xRadius = 12, yRadius = 12 },
    frame = cellFrame(state.idx),
  })

  local genericIcon = hs.image.imageFromName(hs.image.systemImageNames.ApplicationIcon)
  local textH = 22
  state.pending = {}

  for i, w in ipairs(state.wins) do
    local f = cellFrame(i)

    c:insertElement({
      type = "rectangle", action = "fill",
      fillColor = cfg.cellFill,
      roundedRectRadii = { xRadius = 12, yRadius = 12 },
      frame = f,
    })

    local thumbFrame = {
      x = f.x + 10, y = f.y + 10,
      w = f.w - 20, h = f.h - 20 - textH - 4,
    }

    local app = w:application()
    local bundleID = app and app:bundleID()
    local icon = bundleID and hs.image.imageFromAppBundle(bundleID) or nil

    local thumb = cache[w:id()]
    if thumb then
      c:insertElement({
        type = "image", image = thumb,
        imageScaling = "scaleProportionally",
        frame = thumbFrame,
      })
    else
      -- placeholder: big app icon now, real preview swapped in later
      local s = math.min(thumbFrame.w, thumbFrame.h, 80)
      local placeholderFrame = {
        x = thumbFrame.x + (thumbFrame.w - s) / 2,
        y = thumbFrame.y + (thumbFrame.h - s) / 2,
        w = s, h = s,
      }
      c:insertElement({
        type = "image", image = icon or genericIcon,
        imageScaling = "scaleProportionally",
        frame = placeholderFrame,
      })
      table.insert(state.pending, { win = w, elem = #c, frame = thumbFrame })
    end

    local textY = f.y + f.h - textH - 8
    local textX = f.x + 10
    if icon then
      c:insertElement({
        type = "image", image = icon,
        imageScaling = "scaleProportionally",
        frame = { x = f.x + 10, y = textY, w = 20, h = 20 },
      })
      textX = f.x + 36
    end

    local title = w:title()
    if not title or title == "" then
      title = app and app:name() or "Window"
    end
    c:insertElement({
      type = "text",
      text = hs.styledtext.new(title, {
        font = { name = ".AppleSystemUIFont", size = 13 },
        color = cfg.textColor,
        paragraphStyle = { alignment = "left", lineBreak = "truncateTail" },
      }),
      frame = { x = textX, y = textY + 2, w = f.x + f.w - 10 - textX, h = 18 },
    })
  end

  c:show()
  state.canvas = c

  if #state.pending > 0 then
    local gen = state.gen
    state.fillTimer = hs.timer.doAfter(0.01, function() fillNext(gen) end)
  end
end

---------------------------------------------------------------------------
-- Switching logic
---------------------------------------------------------------------------
local function finish(commit)
  if not state.active then return end
  state.active = false

  if state.showTimer then
    state.showTimer:stop()
    state.showTimer = nil
  end
  destroyUI()

  local w = state.wins[state.idx]
  state.wins = {}

  if commit and w and w:id() then
    w:focus()
  end
end

local function step(dir)
  local n = #state.wins
  state.idx = ((state.idx - 1 + dir) % n) + 1
  updateSelection()
end

local function begin()
  local wins = getWindows()
  if #wins < 2 then return false end

  -- Refresh the current window's preview if it's stale (one capture only)
  local cur = wins[1]
  local t = cacheTime[cur:id()]
  if not t or (hs.timer.secondsSinceEpoch() - t) > cfg.freshFor then
    capture(cur)
  end

  state.gen = state.gen + 1
  state.active = true
  state.wins = wins
  state.idx = 1 -- step(1) right after this lands on the previous window
  state.showTimer = hs.timer.doAfter(cfg.showDelay, showUI)
  return true
end

---------------------------------------------------------------------------
-- Event tap
---------------------------------------------------------------------------
M.tap = hs.eventtap.new(
  { hs.eventtap.event.types.keyDown, hs.eventtap.event.types.flagsChanged },
  function(e)
    local t = e:getType()
    local flags = e:getFlags()

    -- Alt released -> commit
    if t == hs.eventtap.event.types.flagsChanged then
      if state.active and not flags.alt then
        finish(true)
      end
      return false
    end

    local code = e:getKeyCode()

    -- Alt+Tab / Alt+Shift+Tab
    if code == keys.tab and flags.alt and not flags.cmd and not flags.ctrl then
      if not state.active and not begin() then
        return true -- nothing to switch to; swallow the key anyway
      end
      step(flags.shift and -1 or 1)
      return true
    end

    if state.active then
      if code == keys.escape then
        finish(false)
      elseif code == keys.right or code == keys.down then
        step(1)
      elseif code == keys.left or code == keys.up then
        step(-1)
      end
      return true -- swallow all keys while the switcher is open
    end

    return false
  end
)
M.tap:start()

-- Keep the focused window's thumbnail fresh in the background
M.refresh = hs.timer.doEvery(cfg.refreshInterval, function()
  if state.active then return end
  local w = hs.window.focusedWindow()
  if w and w:isStandard() then capture(w) end
end)

-- macOS can disable event taps if they stall; make sure ours stays alive
M.watchdog = hs.timer.doEvery(5, function()
  if not M.tap:isEnabled() then M.tap:start() end
end)

return M
