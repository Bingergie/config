-- app_switcher.lua
-- Launch-or-focus hotkeys with per-app rules.
--
-- Core behavior: focus the front-most window of the app IN THE CURRENT SPACE.
-- If the app has no window in this space, run that app's rule
-- (appRules[bundleID].onNoWindowInSpace). Apps without a rule fall back to
-- app:activate(), which is your original behavior (macOS may switch spaces).

local M = {}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- Visible windows of this app in the current space, front-most first.
-- (hs.window.orderedWindows() only returns windows visible on screen,
-- i.e. the current space of each display.)
local function windowsInCurrentSpace(bundleID)
  local out = {}
  for _, win in ipairs(hs.window.orderedWindows()) do
    local app = win:application()
    if app and app:bundleID() == bundleID then
      table.insert(out, win)
    end
  end
  return out
end

-- Poll `predicate` every 50 ms until it returns something truthy (then call
-- onReady with it) or until `timeout` seconds pass (then call onTimeout).
local function waitFor(predicate, onReady, onTimeout, timeout)
  local deadline = hs.timer.secondsSinceEpoch() + (timeout or 2)
  local t
  t = hs.timer.doEvery(0.05, function()
    local result = predicate()
    if result then
      t:stop()
      onReady(result)
    elseif hs.timer.secondsSinceEpoch() > deadline then
      t:stop()
      if onTimeout then onTimeout() end
    end
  end)
end

---------------------------------------------------------------------------
-- App rules
---------------------------------------------------------------------------

-- Terminals: how to open a new window via the menu bar.
-- If the menu path isn't found, we fall back to sending Cmd+N.
-- (Check paths in the Hammerspoon console with:
--    hs.application.frontmostApplication():getMenuItems() )
local terminalNewWindowMenu = {
  ["net.kovidgoyal.kitty"] = { "Shell", "New OS Window" },
  ["com.apple.Terminal"] = { "Shell", "New Window" },
  ["com.googlecode.iterm2"] = { "Shell", "New Window" },
  ["com.mitchellh.ghostty"] = { "File", "New Window" },
}

-- Create a new window for `app`, then focus it once it shows up in this space.
-- `fallback` is { modifiers, key } sent to the app if the menu item isn't
-- found (default: Cmd+N). Note: menu titles are language-dependent.
local function makeNewWindowRule(menuPath, fallback)
  fallback = fallback or { { "cmd" }, "n" }
  return function(app)
    local bundleID = app:bundleID()

    -- Create the window first, WITHOUT activating the app: activating it
    -- would make macOS jump to the space where its other windows are.
    if not app:selectMenuItem(menuPath) then
      hs.eventtap.keyStroke(fallback[1], fallback[2], 0, app)
    end

    waitFor(
      function() return windowsInCurrentSpace(bundleID)[1] end,
      function(win) win:focus() end,
      function() app:activate() end, -- window never appeared here; old behavior
      2
    )
  end
end

local appRules = {}
for bundleID, menuPath in pairs(terminalNewWindowMenu) do
  appRules[bundleID] = { onNoWindowInSpace = makeNewWindowRule(menuPath) }
end

-- Finder: new Finder window (Cmd+N)
appRules["com.apple.finder"] = {
  onNoWindowInSpace = makeNewWindowRule({ "File", "New Finder Window" }),
}

-- Mail: new viewer window, i.e. the mailbox browser (Opt+Cmd+N).
-- (Use { "File", "New Message" } with the default Cmd+N fallback if you'd
-- rather get a compose window.)
appRules["com.apple.mail"] = {
  onNoWindowInSpace = makeNewWindowRule(
    { "File", "New Viewer Window" },
    { { "cmd", "alt" }, "n" }
  ),
}

-- TextEdit: new document (Cmd+N)
appRules["com.apple.TextEdit"] = {
  onNoWindowInSpace = makeNewWindowRule({ "File", "New" }),
}

-- Browsers: new window (Cmd+N)
for _, bundleID in ipairs({
  "com.apple.Safari",
  "com.google.Chrome",
  "org.mozilla.firefox",
}) do
  appRules[bundleID] = {
    onNoWindowInSpace = makeNewWindowRule({ "File", "New Window" }),
  }
end

-- Pages: new document (Cmd+N; opens the template chooser)
appRules["com.apple.iWork.Pages"] = {
  onNoWindowInSpace = makeNewWindowRule({ "File", "New" }),
}

-- Add more app-specific rules here.

---------------------------------------------------------------------------
-- Main entry point
---------------------------------------------------------------------------
local function focusOrHandle(app, bundleID)
  local wins = windowsInCurrentSpace(bundleID)
  if #wins > 0 then
    wins[1]:focus()
    return
  end

  local rule = appRules[bundleID]
  if rule and rule.onNoWindowInSpace then
    rule.onNoWindowInSpace(app)
  else
    app:activate()
  end
end

local function launchOrFocusByBundleID(bundleID)
  local app = hs.application.applicationsForBundleID(bundleID)[1]

  if not app then
    -- Not running: launching creates a window in the current space.
    hs.application.launchOrFocusByBundleID(bundleID)
    return
  end

  -- Hidden apps have no "visible" windows, so unhide before checking.
  if app:isHidden() then
    app:unhide()
    hs.timer.doAfter(0.1, function() focusOrHandle(app, bundleID) end)
  else
    focusOrHandle(app, bundleID)
  end
end

M.launchOrFocusByBundleID = launchOrFocusByBundleID

---------------------------------------------------------------------------
-- Hotkeys
---------------------------------------------------------------------------
local mods = { "shift", "ctrl", "alt" }

hs.hotkey.bind(mods, "s", nil, function() -- Safari
  launchOrFocusByBundleID("com.apple.Safari")
end)

hs.hotkey.bind(mods, "c", nil, function() -- Chrome
  launchOrFocusByBundleID("com.google.Chrome")
end)

hs.hotkey.bind(mods, "x", nil, function() -- Firefox
  launchOrFocusByBundleID("org.mozilla.firefox")
end)

hs.hotkey.bind(mods, "n", nil, function() -- Notes
  launchOrFocusByBundleID("com.apple.Notes")
end)

hs.hotkey.bind(mods, "k", nil, function() -- terminal
  launchOrFocusByBundleID("net.kovidgoyal.kitty") -- Kitty
end)

hs.hotkey.bind(mods, "f", nil, function() -- file manager
  launchOrFocusByBundleID("com.apple.finder")
end)

hs.hotkey.bind(mods, "m", nil, function() -- mail
  launchOrFocusByBundleID("com.apple.mail")
end)

hs.hotkey.bind(mods, "v", nil, function() -- viewer (pdf)
  launchOrFocusByBundleID("net.sourceforge.skim-app.skim") -- Skim
end)

hs.hotkey.bind(mods, "p", nil, function() -- Pages
  launchOrFocusByBundleID("com.apple.iWork.Pages")
end)

hs.hotkey.bind(mods, "t", nil, function() -- text editor
  launchOrFocusByBundleID("com.apple.TextEdit")
end)

hs.hotkey.bind(mods, "0", nil, function()
  launchOrFocusByBundleID("com.avid.sibelius") -- Sibelius
end)

return M
