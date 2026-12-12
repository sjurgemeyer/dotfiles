-- Key bindings migrated from kitty (~/.config/kitty/kitty.conf).

-- Splits (kitty.conf:1104, 1105)
rex.bind("cmd+enter", "pane.split", { direction = "right" })
rex.bind("shift+cmd+enter", "pane.split", { direction = "down" })

-- Zoom the focused pane (kitty.conf:2802)
rex.bind("ctrl+enter", "pane.zoom")

-- Rename tab (kitty.conf:3199)
rex.bind("shift+cmd+i", "client.tab.rename")

-- Pane navigation (kitty.conf:3203-3206)
rex.bind("ctrl+h", "pane.focus", { direction = "left" })
rex.bind("ctrl+j", "pane.focus", { direction = "down" })
rex.bind("ctrl+k", "pane.focus", { direction = "up" })
rex.bind("ctrl+l", "pane.focus", { direction = "right" })

local home = os.getenv("HOME")

-- Rex for Mac runs actions with launchd's PATH (/usr/bin:/bin:/usr/sbin:/sbin),
-- and a terminal started from an action gets the login shell's environment,
-- which has Homebrew (.zprofile) but none of .zshrc's PATH. These helpers give
-- programs that actions start the full PATH an interactive login zsh sets up.

-- Terminal options that run argv through an interactive login zsh, merged with
-- opts (cwd and so on).
local function zsh_terminal(argv, opts)
  local command = { "/bin/zsh", "-lic", 'exec "$@"', "zsh" }
  for _, arg in ipairs(argv) do command[#command + 1] = arg end
  local options = { shell = "none", command = command }
  for k, v in pairs(opts or {}) do options[k] = v end
  return options
end

-- The PATH an interactive login zsh sets up, read on first use.
local user_path
local function get_user_path()
  if user_path == nil then
    local r = rex.exec({ "/bin/zsh", "-lic", 'print -rn -- "<<PATH>>$PATH"' })
    user_path = r and r.stdout:match("<<PATH>>(.*)$")
      or "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
  end
  return user_path
end

-- rex.exec with the user's PATH, for actions that run Homebrew tools.
local function exec(argv, opts)
  opts = opts or {}
  opts.env = opts.env or {}
  opts.env.PATH = opts.env.PATH or get_user_path()
  return rex.exec(argv, opts)
end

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
        options = zsh_terminal({ "claude" }, { cwd = dir }),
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
