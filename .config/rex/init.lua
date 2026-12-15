-- Key bindings migrated from kitty (~/.config/kitty/kitty.conf).

-- Splits (kitty.conf:1104, 1105)
rex.bind("cmd+enter", "pane.split", { direction = "right" })
rex.bind("shift+cmd+enter", "pane.split", { direction = "down" })

-- Zoom the focused pane (kitty.conf:2802)
rex.bind("ctrl+enter", "pane.zoom")

-- Rename tab (kitty.conf:3199)
rex.bind("shift+cmd+i", "client.tab.rename")

-- Tab navigation runs up and down the vertical tab list: Ctrl+Cmd+J/K or
-- Ctrl+Cmd+Down/Up, next to Rex's Ctrl+Shift+Up/Down for moving a tab.
rex.bind("ctrl+cmd+j", "client.tab.next")
rex.bind("ctrl+cmd+down", "client.tab.next")
rex.bind("ctrl+cmd+k", "client.tab.previous")
rex.bind("ctrl+cmd+up", "client.tab.previous")

-- Pane navigation (kitty.conf:3203-3206). Ctrl+h/j/k/l move between Neovim
-- windows and Rex panes as one grid: in a pane whose foreground program is
-- Neovim the key goes to Neovim, which moves between its own windows and runs
-- `rex focus` at its edge (.config/nvim/lua/config/rex.lua). Anywhere else the
-- key moves between panes.
local NAV_TERMINAL = "com.superlogical.terminal"
local function runs_nvim(ctx)
  if not ctx.block_id then return false end
  local p = rex.block.call(NAV_TERMINAL, "process", { session_id = ctx.session_id, block_id = ctx.block_id })
  return p ~= nil and p.foreground ~= nil and p.foreground.name == "nvim"
end
for key, direction in pairs({ h = "left", j = "down", k = "up", l = "right" }) do
  rex.action{
    name  = "navigate_" .. direction,
    title = "Move to the Neovim Window or Pane " .. direction:gsub("^%l", string.upper),
    keywords = "pane window focus navigate neovim vim " .. direction,
    run   = function(ctx)
      if runs_nvim(ctx) then
        rex.client.queue("pane.send_key", { key = "ctrl+" .. key })
      else
        rex.client.queue("pane.focus", { direction = direction })
      end
    end,
  }
  rex.bind("ctrl+" .. key, "navigate_" .. direction)
end

local home = os.getenv("HOME")
local env  = require("env")

-- One Rex session per git worktree: a folder picker, then `wt` (Cmd+O W), and
-- Cmd+T tabs that open in the session's worktree.
require("worktree")

-- PRs that need you: a picker on Cmd+O P and a PRs tab on Cmd+O Shift+P whose
-- status shows in the sidebar, Cmd+J and Cmd+K.
require("prreview")

-- Open Claude in a new tab. `target` is a name from claude_dirs or a path;
-- a leading ~ is expanded.
local claude_dirs = {
  anvil = home .. "/projects/data-platform-anvil",
  dot   = home .. "/projects/dotfiles",
  notes = home .. "/Documents/Notes/_config",
}

rex.action{
  name  = "cl",
  title = "Open Claude In…",
  args  = { target = "string" },
  run   = function(ctx, args)
    local dir = claude_dirs[args.target] or args.target:gsub("^~", home)
    local _, err = rex.session.new_window{
      window_label = "claude: " .. args.target,
      layout = rex.layout.block{
        flavor  = "com.superlogical.terminal.shell",
        options = env.zsh_terminal({ "with-secrets", "claude" }, { cwd = dir }),
      },
    }
    if err ~= nil then error(err, 0) end
  end,
}

-- Pick a web link from the focused pane's screen and scrollback and open it
-- in the default browser. The picker runs in a floating layer over the
-- current window and closes when it exits.
rex.action{
  name  = "open_link",
  title = "Open Link From Pane…",
  run   = function(ctx)
    local _, err = rex.session.new_layer{
      bounds = { 0.15, 0.15, 0.7, 0.6 },
      focus  = true,
      layout = rex.layout.block{
        flavor  = "com.superlogical.terminal.shell",
        options = {
          shell   = "none",
          command = { home .. "/projects/dotfiles/cli/rex-link-picker", ctx.block_id },
        },
      },
    }
    if err ~= nil then error(err, 0) end
  end,
}

rex.bind("shift+cmd+o", "open_link")

-- Jump to the next pane that needs you, across every session. Agents report
-- their state to Rex (OSC 7501). Panes that need you come in this order:
--   1. blocked on a question or permission, longest-waiting first
--   2. errored and not yet looked at, oldest first
--   3. done with a turn and not yet looked at, most recent first
-- Pressing it on one of those panes moves on to the next, wrapping around.
-- When nothing needs you, or only the pane you're on does, it goes through
-- every pane with a status instead: working ones first, then the rest, each
-- most recently updated first. A blocked record from an app in INBOXES lasts
-- until you act on it outside Rex, so like an error it counts only until you
-- look at the pane, and again once it changes.
local TERMINAL  = "com.superlogical.terminal"
local ATTENTION = { blocked = 1, error = 2, done = 3 }
local INBOXES   = { prreview = true }

-- Seconds since 1970 (UTC) for an ISO 8601 time such as
-- 2026-12-12T14:04:45.906821-06:00 or 2026-12-12T20:04:45Z, whole seconds only.
local function epoch(iso)
  local y, mo, d, h, mi, s, rest = (iso or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)[%.%d]*(.*)$")
  if not y then return nil end
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  -- Days from civil date (Howard Hinnant's algorithm).
  if mo <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (mo + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  local days = era * 146097 + doe - 719468
  local t = days * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(s)
  local sign, oh, om = rest:match("^([+-])(%d+):(%d+)$")
  if sign then
    local offset = tonumber(oh) * 3600 + tonumber(om) * 60
    t = sign == "+" and t - offset or t + offset
  end
  return t
end

-- When the app last showed you each pane's status: block ID -> the update time
-- of the status record it showed, in seconds. The server keeps a done or error
-- record until something replaces it, while Rex for Mac keeps these receipts in
-- its preferences (Workspace.programActivitySeen), to the second.
local function seen_receipts()
  local seen = {}
  local r = rex.exec({ "/usr/bin/defaults", "export", "com.superlogical.rex", "-" })
  local xml = r and r.code == 0 and r.stdout or ""
  local start = xml:find("<key>Workspace.programActivitySeen</key>", 1, true)
  local list = start and xml:match("<key>receipts</key>%s*<array>(.-)</array>", start)
  for entry in (list or ""):gmatch("<dict>(.-)</dict>") do
    local block = entry:match("<key>block</key>%s*<string>(.-)</string>")
    local t = epoch(entry:match("<key>date</key>%s*<date>(.-)</date>"))
    if block and t and (seen[block] == nil or t > seen[block]) then seen[block] = t end
  end
  return seen
end

-- Every pane with a status record, as two ordered lists: the panes that need
-- you, and the rest (working first) for when none do. Also returns the sessions
-- in sidebar order, each with its label and number of tabs.
local function agent_panes()
  local attention, others, sessions = {}, {}, {}
  local seen = seen_receipts()
  local list = rex.call("session.list")
  for _, s in ipairs(list and list.sessions or {}) do
    -- A session's blocks can only be listed once this connection is attached.
    rex.call("session.attach", { session_id = s.session_id })
    local blocks = rex.call("session.list_blocks", { session_id = s.session_id })
    local session = { session_id = s.session_id, label = s.label, tabs = 0 }
    sessions[#sessions + 1] = session
    local windows = {}
    for _, b in ipairs(blocks and blocks.blocks or {}) do
      if b.placement == "placed" and b.window_id and not windows[b.window_id] then
        windows[b.window_id] = true
        session.tabs = session.tabs + 1
      end
      if b.creator_name == TERMINAL and b.placement == "placed" then
        local status = rex.block.call(TERMINAL, "program_status",
          { session_id = s.session_id, block_id = b.block_id })
        local rank, since, working, latest
        for _, rec in ipairs(status and status.records or {}) do
          local at = epoch(rec.updated_at) or 0
          local r = ATTENTION[rec.state]
          if r and (r ~= ATTENTION.blocked or INBOXES[rec.app]) then
            local saw = seen[b.block_id]
            if saw and saw >= at then r = nil end
          end
          if r and (rank == nil or r < rank) then rank, since = r, at end
          if rec.state == "working" then working = true end
          if latest == nil or at > latest then latest = at end
        end
        local pane = { session_id = s.session_id, window_id = b.window_id, block_id = b.block_id }
        if rank then
          pane.rank, pane.since = rank, since
          attention[#attention + 1] = pane
        elseif latest then
          pane.rank, pane.since = working and 1 or 2, latest
          others[#others + 1] = pane
        end
      end
    end
  end
  table.sort(attention, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.since ~= b.since then
      if a.rank == ATTENTION.done then return a.since > b.since end
      return a.since < b.since
    end
    return a.block_id < b.block_id
  end)
  table.sort(others, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.since ~= b.since then return a.since > b.since end
    return a.block_id < b.block_id
  end)
  return attention, others, sessions
end

local function index_of(panes, block_id)
  for i, p in ipairs(panes) do
    if p.block_id == block_id then return i end
  end
end

-- The pane the last jump through the fallback list landed on, so pressing again
-- there carries on down the list. Arriving anywhere else starts from the top.
local last_fallback

rex.action{
  name     = "next_agent",
  title    = "Go to Next Agent Needing Attention",
  keywords = "agent blocked waiting done working attention next jump",
  run      = function(ctx)
    local attention, others = agent_panes()
    local target
    local only_here = #attention == 1 and attention[1].block_id == ctx.block_id
    if #attention > 0 and not only_here then
      local i = index_of(attention, ctx.block_id)
      target = attention[i and i % #attention + 1 or 1]
      last_fallback = nil
    elseif #others > 0 then
      local i = ctx.block_id == last_fallback and index_of(others, ctx.block_id)
      target = others[i and i % #others + 1 or 1]
      if target.block_id == ctx.block_id and #others > 1 then target = others[2] end
      last_fallback = target.block_id
    else
      return
    end
    rex.call("session.focus_block", { session_id = target.session_id, block_id = target.block_id })
    rex.client.queue("session.select", { session_id = target.session_id, window_id = target.window_id })
  end,
}

rex.bind("cmd+j", "next_agent")

-- Cmd+K: switch session, with each session's agent status beside it, from the
-- same status records Cmd+J uses. Sessions come in Cmd+J's order, by their most
-- urgent pane, and sessions with no status follow in sidebar order. Picking a
-- session with a pane that needs you goes straight to that pane. Picker rows
-- can't be colored, so a colored dot marks each status.
local SESSION_STATUS = {
  { key = "blocked", label = "needs you", dot = "🔴" },
  { key = "error",   label = "error",     dot = "🟠" },
  { key = "done",    label = "unread",    dot = "🔵" },
  { key = "working", label = "working",   dot = "🟡" },
}

-- The picker's rows, one per session, and the pane to land on in each session
-- that has one needing you.
local function session_items(ctx)
  local attention, others, sessions = agent_panes()
  local counts, first = {}, {}
  local function count(pane, key)
    local c = counts[pane.session_id] or {}
    counts[pane.session_id] = c
    c[key] = (c[key] or 0) + 1
  end
  local by_rank = { "blocked", "error", "done" }
  for _, p in ipairs(attention) do
    count(p, by_rank[p.rank])
    first[p.session_id] = first[p.session_id] or p
  end
  for _, p in ipairs(others) do
    if p.rank == 1 then count(p, "working") end
  end

  local ordered, placed = {}, {}
  local function place(session_id)
    if not placed[session_id] then
      placed[session_id] = true
      ordered[#ordered + 1] = session_id
    end
  end
  for _, p in ipairs(attention) do place(p.session_id) end
  for _, p in ipairs(others) do place(p.session_id) end
  local by_id = {}
  for _, s in ipairs(sessions) do
    by_id[s.session_id] = s
    place(s.session_id)
  end

  local items = {}
  for _, id in ipairs(ordered) do
    local s = by_id[id]
    local c, status, parts = counts[s.session_id] or {}, nil, {}
    if s.session_id == ctx.session_id then parts[#parts + 1] = "current" end
    parts[#parts + 1] = s.tabs == 1 and "1 tab" or (s.tabs .. " tabs")
    for _, st in ipairs(SESSION_STATUS) do
      if c[st.key] then
        status = status or (st.dot .. " " .. st.label)
        parts[#parts + 1] = c[st.key] .. " " .. st.label
      end
    end
    items[#items + 1] = {
      id       = s.session_id,
      title    = s.label or s.session_id,
      subtitle = table.concat(parts, " · "),
      detail   = status,
      icon     = "terminal",
    }
  end
  return items, first
end

rex.action{
  name     = "pick_session",
  title    = "Change Session (with Status)…",
  keywords = "session switch jump go status agent",
  run      = function(ctx)
    local items, first = session_items(ctx)
    local id = rex.ui.pick{ title = "Change Session", placeholder = "Filter sessions", items = items }
    if id == nil then return end
    local pane = first[id]
    if pane then
      rex.call("session.focus_block", { session_id = pane.session_id, block_id = pane.block_id })
      rex.client.queue("session.select", { session_id = pane.session_id, window_id = pane.window_id })
    else
      rex.client.queue("session.select", { session_id = id })
    end
  end,
}

rex.bind("cmd+k", "pick_session")
