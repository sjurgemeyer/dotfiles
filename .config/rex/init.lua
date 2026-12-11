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

-- Open Claude in a new tab. `target` is a name from claude_dirs or a path;
-- a leading ~ is expanded. claude is given by full path because the tab's
-- shell doesn't load .zshrc, which puts ~/.local/bin on PATH.
local home = os.getenv("HOME")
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
        options = { cwd = dir, command = { home .. "/.local/bin/claude" } },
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

-- Cmd+O, then a letter: open Claude in a frequently used directory
rex.bind("cmd+o>a", "cl", { target = "anvil" })
rex.bind("cmd+o>d", "cl", { target = "dot" })
rex.bind("cmd+o>n", "cl", { target = "notes" })
