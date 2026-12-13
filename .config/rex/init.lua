-- Key bindings migrated from kitty (~/.config/kitty/kitty.conf).

-- Splits (kitty.conf:1104, 1105)
rex.bind("cmd+enter", "pane.split", { direction = "right" })
rex.bind("shift+cmd+enter", "pane.split", { direction = "down" })

-- Zoom the focused pane (kitty.conf:2802)
rex.bind("ctrl+enter", "pane.zoom")

-- Rename tab (kitty.conf:3199)
rex.bind("shift+cmd+i", "client.tab.rename")

-- Tab navigation runs up and down the vertical tab list: Ctrl+Cmd+J/K or
-- Ctrl+Cmd+Down/Up, next to Rex's Ctrl+Shift+Up/Down for moving a tab. Ctrl+Tab
-- and Ctrl+Shift+Tab go to the terminal instead, where Neovim uses Ctrl+Tab to
-- select in the Snacks explorer.
rex.bind("ctrl+cmd+j", "client.tab.next")
rex.bind("ctrl+cmd+down", "client.tab.next")
rex.bind("ctrl+cmd+k", "client.tab.previous")
rex.bind("ctrl+cmd+up", "client.tab.previous")
rex.unbind("ctrl+tab")
rex.unbind("ctrl+shift+tab")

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
-- their state to Rex (OSC 7501). Panes come in this order:
--   1. blocked on a question or permission, longest-waiting first
--   2. errored, oldest first
--   3. done with a turn, most recent first
-- Pressing it on one of those panes moves on to the next, wrapping around.
local TERMINAL  = "com.superlogical.terminal"
local ATTENTION = { blocked = 1, error = 2, done = 3 }

local function panes_needing_attention()
  local panes = {}
  local sessions = rex.call("session.list")
  for _, s in ipairs(sessions and sessions.sessions or {}) do
    -- A session's blocks can only be listed once this connection is attached.
    rex.call("session.attach", { session_id = s.session_id })
    local blocks = rex.call("session.list_blocks", { session_id = s.session_id })
    for _, b in ipairs(blocks and blocks.blocks or {}) do
      if b.creator_name == TERMINAL and b.placement == "placed" then
        local status = rex.block.call(TERMINAL, "program_status",
          { session_id = s.session_id, block_id = b.block_id })
        local rank, since
        for _, rec in ipairs(status and status.records or {}) do
          local r = ATTENTION[rec.state]
          if r and (rank == nil or r < rank) then rank, since = r, rec.updated_at end
        end
        if rank then
          panes[#panes + 1] = {
            rank = rank, since = since or "", session_id = s.session_id,
            window_id = b.window_id, block_id = b.block_id,
          }
        end
      end
    end
  end
  table.sort(panes, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if a.since ~= b.since then
      if a.rank == ATTENTION.done then return a.since > b.since end
      return a.since < b.since
    end
    return a.block_id < b.block_id
  end)
  return panes
end

rex.action{
  name     = "next_agent",
  title    = "Go to Next Agent Needing Attention",
  keywords = "agent blocked waiting done attention next jump",
  run      = function(ctx)
    local panes = panes_needing_attention()
    if #panes == 0 then return end
    local target = panes[1]
    for i, p in ipairs(panes) do
      if p.block_id == ctx.block_id then
        target = panes[i % #panes + 1]
        break
      end
    end
    rex.call("session.focus_block", { session_id = target.session_id, block_id = target.block_id })
    rex.client.queue("session.select", { session_id = target.session_id, window_id = target.window_id })
  end,
}

rex.bind("cmd+j", "next_agent")
