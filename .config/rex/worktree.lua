-- One Rex session per git worktree.
--
-- worktree_session (Cmd+O W) asks for a folder, then for a name (the folder's
-- existing worktrees are listed, or a new name can be typed), and opens a
-- session with that name whose first tab runs `wt <name>` in the folder. wt
-- creates or checks out the worktree, opens its Code tab, and closes the tab it
-- ran in. The folder picker lists data-platform-anvil, recently picked folders,
-- zoxide's most-used git folders and the repos under ~/projects. Typing filters
-- that list; Enter on typed text uses it as a path, and a folder that isn't in
-- a wtm repo opens a list of its subfolders to keep going.
--
-- new_tab (Cmd+T) opens a tab in the session's worktree when the session was
-- started this way, and is the ordinary new tab everywhere else.
--
-- Sessions started here and the recently picked folders are kept in
-- ~/.local/state/rex/worktree-sessions.json.

local env = require("env")

local home     = os.getenv("HOME")
local SHELL    = "com.superlogical.terminal.shell"
local PATHS    = home .. "/projects/dotfiles/cli/rex-wt-paths"
local STATE    = home .. "/.local/state/rex/worktree-sessions.json"
local PINNED   = { home .. "/projects/data-platform-anvil" }
local RECENT_MAX = 15

local function tilde(p)
  if p:sub(1, #home) == home then return "~" .. p:sub(#home + 1) end
  return p
end

local function expand(p)
  p = p:gsub("^%s+", ""):gsub("%s+$", "")
  if p:sub(1, 1) == "~" then p = home .. p:sub(2) end
  if #p > 1 then p = p:gsub("/+$", "") end
  return p
end

-- The palette shows a prompt's title inside its text field and cuts off
-- anything past about 45 characters, so titles name a folder by its last part,
-- shortened to fit.
local function short_name(p, max)
  local name = p:match("([^/]+)/*$") or p
  if #name > max then name = name:sub(1, max - 1) .. "…" end
  return name
end

local function lines(text)
  local out = {}
  for line in (text or ""):gmatch("[^\n]+") do out[#out + 1] = line end
  return out
end

local function is_dir(p)
  local r = rex.exec({ "/bin/test", "-d", p })
  return r ~= nil and r.code == 0
end

local function load_state()
  local state
  local f = io.open(STATE, "r")
  if f then
    state = rex.json.decode(f:read("*a"))
    f:close()
  end
  if type(state) ~= "table" then state = {} end
  state.recent   = state.recent or {}
  state.sessions = state.sessions or {}
  return state
end

local function save_state(state)
  rex.exec({ "/bin/mkdir", "-p", STATE:match("^(.*)/") })
  local f = io.open(STATE .. ".tmp", "w")
  if not f then return end
  f:write(rex.json.encode(state, { indent = true }))
  f:close()
  os.rename(STATE .. ".tmp", STATE)
end

-- IDs of the sessions that still exist.
local function live_sessions()
  local live = {}
  local list = rex.call("session.list")
  for _, s in ipairs(list and list.sessions or {}) do live[s.session_id] = true end
  return live
end

local function folder_items()
  local argv = { PATHS, "list" }
  for _, p in ipairs(PINNED) do argv[#argv + 1] = p end
  local r = env.exec(argv)
  local items = {}
  for _, line in ipairs(lines(r and r.stdout)) do
    local path, kind = line:match("^(.-)\t(.*)$")
    if path then items[#items + 1] = { id = path, title = tilde(path), detail = kind } end
  end
  return items
end

local function subfolder_items(dir)
  local r = env.exec({ PATHS, "subdirs", dir })
  if not r or r.code ~= 0 then return nil end
  local items = {}
  for _, path in ipairs(lines(r.stdout)) do
    items[#items + 1] = { id = path, title = tilde(path) }
  end
  return items
end

local function wtm_container(dir)
  local r = env.exec({ PATHS, "container", dir })
  if r and r.code == 0 then return (r.stdout:gsub("%s+$", "")) end
  return nil
end

-- Ask for a folder inside a wtm repo. Returns the folder and its container, or
-- nil when the person cancels.
local function choose_folder()
  local title, items = "Folder for the worktree", folder_items()
  while true do
    local choice = rex.ui.pick{
      title       = title,
      placeholder = "Pick a folder or type a path",
      items       = items,
      allow_other = true,
    }
    if choice == nil then return nil end
    local dir = expand(type(choice) == "table" and choice.text or choice)
    local container = wtm_container(dir)
    if container then return dir, container end
    local subs = subfolder_items(dir)
    if subs and #subs > 0 then
      title, items = "Not a wtm repo. Inside " .. short_name(dir, 22) .. ":", subs
    elseif subs then
      title, items = "Not a wtm repo: " .. short_name(dir, 28), folder_items()
    else
      title, items = "No such folder: " .. short_name(dir, 28), folder_items()
    end
  end
end

-- The container's worktrees as { dir, branch }, most recent commit first.
local function list_worktrees(container)
  local r = env.exec({ PATHS, "worktrees", container })
  local out = {}
  for _, line in ipairs(lines(r and r.stdout)) do
    local dir, branch = line:match("^(.-)\t(.*)$")
    if dir then out[#out + 1] = { dir = dir, branch = branch } end
  end
  return out
end

-- The open session for each of the container's worktrees, keyed by worktree
-- dir, as { session_id, window_id, block_id }. A session started by
-- worktree_session belongs to its worktree. Any other session belongs to the
-- worktree holding the most of its terminal panes' working folders, so sessions
-- opened with plain `wt` or by hand are found too. A pane in a nested worktree
-- counts for the innermost one.
local TERMINAL = "com.superlogical.terminal"

local function worktree_sessions(container, worktrees)
  local roots = {}
  for _, w in ipairs(worktrees) do roots[#roots + 1] = w.dir end
  table.sort(roots, function(a, b) return #a > #b end)
  local function owner(cwd)
    for _, dir in ipairs(roots) do
      local root = container .. "/" .. dir
      if cwd == root or cwd:sub(1, #root + 1) == root .. "/" then return dir end
    end
  end

  local tracked = {}
  for id, s in pairs(load_state().sessions) do
    if s.container == container then tracked[id] = s.name end
  end

  local found, best = {}, {}
  local list = rex.call("session.list")
  for _, s in ipairs(list and list.sessions or {}) do
    local sid = s.session_id
    -- A session's blocks can only be listed once this connection is attached.
    rex.call("session.attach", { session_id = sid })
    local blocks = rex.call("session.list_blocks", { session_id = sid })
    local counts, first = {}, {}
    for _, b in ipairs(blocks and blocks.blocks or {}) do
      if b.creator_name == TERMINAL and b.placement == "placed" then
        local p = rex.block.call(TERMINAL, "process", { session_id = sid, block_id = b.block_id })
        local dir = p and p.foreground and p.foreground.cwd and owner(p.foreground.cwd)
        if dir then
          counts[dir] = (counts[dir] or 0) + 1
          first[dir] = first[dir] or { session_id = sid, window_id = b.window_id, block_id = b.block_id }
        end
      end
    end
    local dir, n = tracked[sid], math.huge
    if not dir then
      n = 0
      for d, c in pairs(counts) do if c > n then dir, n = d, c end end
    end
    if dir and (best[dir] == nil or n > best[dir]) then
      best[dir] = n
      found[dir] = first[dir] or { session_id = sid }
    end
  end
  return found
end

-- Switch the app to a session, at the given window or pane when there is one.
-- From a key or the palette the app that ran the action switches. From
-- `rex do`, which has no app of its own, every connected app is asked to, which
-- needs Remote Control (Settings > General). Without it the apps stay where they
-- are, and the session's window or pane is still made the active one.
local function go_to(ctx, target)
  if target.block_id then
    rex.call("session.focus_block", { session_id = target.session_id, block_id = target.block_id })
  elseif target.window_id then
    rex.call("session.focus_window", { session_id = target.session_id, window_id = target.window_id })
  end
  local args = { session_id = target.session_id, window_id = target.window_id }
  if ctx.origin ~= "cli" and ctx.origin ~= "api" then
    rex.client.queue("session.select", args)
    return
  end
  local list = rex.call("client.list")
  for _, c in ipairs(list and list.clients or {}) do
    if c.info and c.info.kind == "app" then
      rex.call("client.perform", { client_id = c.client_id, action = "session.select", args = args })
    end
  end
end

-- Forget recorded sessions that no longer exist.
local function prune(state)
  local live = live_sessions()
  for id in pairs(state.sessions) do
    if not live[id] then state.sessions[id] = nil end
  end
end

-- Switch to the session for worktree `name` of `container`, opening one when
-- there is none. A new session runs `wt <name>` in `dir`, followed by
-- opts.wt_args (extra words for wt, already quoted for the shell), and is
-- labelled opts.label, or `name`. Either way the session is recorded as the
-- worktree's, so Cmd+T in it opens in the worktree. `sessions` is
-- worktree_sessions' result when the caller already has it.
local function open_worktree(ctx, dir, container, name, opts, sessions)
  opts = opts or {}
  local state = load_state()
  prune(state)
  sessions = sessions or worktree_sessions(container, list_worktrees(container))

  local existing = sessions[name]
  if existing then
    if not state.sessions[existing.session_id] then
      state.sessions[existing.session_id] = { dir = dir, container = container, name = name }
    end
    save_state(state)
    go_to(ctx, existing)
    return existing
  end

  local input = "wt " .. name
  if opts.wt_args then input = input .. " " .. opts.wt_args end
  local created, err = rex.call("session.create", {
    label = opts.label or name,
    initial_windows = { {
      window_label = "wt " .. name,
      layout = rex.layout.block{
        flavor  = SHELL,
        options = { cwd = dir, initial_input = input .. "\r" },
      },
    } },
  })
  if not created then error(err, 0) end

  state.sessions[created.session_id] = { dir = dir, container = container, name = name }
  save_state(state)
  local target = { session_id = created.session_id, window_id = created.initial_windows[1].window_id }
  go_to(ctx, target)
  return target
end

-- Ask for the session and worktree name: an existing worktree from the list, or
-- a new name such as edp-1234 or feat/foo typed in. Worktrees that already have
-- a session are marked open.
local function choose_name(container, worktrees, sessions)
  local title = "Worktree in " .. short_name(container, 30)
  local items = {}
  for _, w in ipairs(worktrees) do
    local detail = w.branch ~= w.dir and w.branch or nil
    if sessions[w.dir] then detail = "open" .. (detail and " · " .. detail or "") end
    items[#items + 1] = { id = w.dir, title = w.dir, detail = detail }
  end
  while true do
    local choice = rex.ui.pick{
      title       = title,
      placeholder = "Pick a worktree or type a new name",
      items       = items,
      allow_other = true,
    }
    if choice == nil then return nil end
    local name = expand(type(choice) == "table" and choice.text or choice)
    if name:match("^[%w][%w._/-]*$") and not name:find("//", 1, true) then return name end
    title = "Only letters, digits and . _ - / allowed"
  end
end

rex.action{
  name     = "worktree_session",
  title    = "New Worktree Session…",
  keywords = "worktree session wt git branch folder new",
  run      = function(ctx)
    local dir, container = choose_folder()
    if not dir then return end

    local worktrees = list_worktrees(container)
    local sessions = worktree_sessions(container, worktrees)
    local name = choose_name(container, worktrees, sessions)
    if not name then return end

    local state = load_state()
    local recent = { dir }
    for _, p in ipairs(state.recent) do
      if p ~= dir and #recent < RECENT_MAX then recent[#recent + 1] = p end
    end
    state.recent = recent
    save_state(state)

    open_worktree(ctx, dir, container, name, nil, sessions)
  end,
}

rex.action{
  name     = "new_tab",
  title    = "New Tab in Worktree",
  keywords = "tab new worktree folder",
  run      = function(ctx)
    local s = ctx.session_id and load_state().sessions[ctx.session_id]
    if not s then
      rex.client.queue("client.tab.new")
      return
    end
    local root = s.container .. "/" .. s.name
    if not is_dir(root) then root = s.dir end
    local _, err = rex.session.new_window{
      layout = rex.layout.block{ flavor = SHELL, options = { cwd = root } },
    }
    if err ~= nil then error(err, 0) end
  end,
}

rex.bind("cmd+o>w", "worktree_session")
rex.bind("cmd+t", "new_tab")

return {
  open    = open_worktree,
  go_to   = go_to,
}
