-- Rex for Mac runs actions with launchd's PATH (/usr/bin:/bin:/usr/sbin:/sbin),
-- and a terminal started from an action gets the login shell's environment,
-- which has Homebrew (.zprofile) but none of .zshrc's PATH. These helpers give
-- programs that actions start the full PATH an interactive login zsh sets up.

local M = {}

-- Terminal options that run argv through an interactive login zsh, merged with
-- opts (cwd and so on).
function M.zsh_terminal(argv, opts)
  local command = { "/bin/zsh", "-lic", 'exec "$@"', "zsh" }
  for _, arg in ipairs(argv) do command[#command + 1] = arg end
  local options = { shell = "none", command = command }
  for k, v in pairs(opts or {}) do options[k] = v end
  return options
end

-- The PATH an interactive login zsh sets up, read on first use.
local user_path
function M.user_path()
  if user_path == nil then
    local r = rex.exec({ "/bin/zsh", "-lic", 'print -rn -- "<<PATH>>$PATH"' })
    user_path = r and r.stdout:match("<<PATH>>(.*)$")
      or "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
  end
  return user_path
end

-- rex.exec with the user's PATH, for actions that run Homebrew tools.
function M.exec(argv, opts)
  opts = opts or {}
  opts.env = opts.env or {}
  opts.env.PATH = opts.env.PATH or M.user_path()
  return rex.exec(argv, opts)
end

return M
