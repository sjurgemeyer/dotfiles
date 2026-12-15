-- PRs in Rex, from prreview's cache (cli/prreview).
--
-- pr_inbox (Cmd+P P) lists the open PRs in ~/.cache/prreview/prs.json, the
-- ones that need you first, then asks what to do with the one you pick: open
-- it in the browser, review it in a worktree session, review it with Claude,
-- read it in a floating pane, or copy its URL or branch. A cache older than
-- five minutes is listed as it is and refreshed in the background. Its
-- arguments let it run without asking: url picks the PR, action picks what to
-- do, and scope narrows the list: "mine" (Cmd+P M), "others" (Cmd+P O),
-- "drafts" (Cmd+P D), "approved" (Cmd+P A) or "review". The PRs tab runs it
-- with url when you press enter on a PR.
--
-- pr_dashboard (Cmd+P Shift+P) switches to the PRs tab, which runs
-- `prreview watch` in a session labelled prs, and opens it when it isn't
-- running. The tab reports the PRs that need you as program status, so they
-- show in the sidebar, Cmd+J and Cmd+K.

local env      = require("env")
local worktree = require("worktree")

local home      = os.getenv("HOME")
local DIR       = home .. "/projects/dotfiles/cli/prreview"
local PATHS     = home .. "/projects/dotfiles/cli/rex-wt-paths"
local CACHE     = home .. "/.cache/prreview"
local SHELL     = "com.superlogical.terminal.shell"
local MAX_AGE   = 300
local TAB_LABEL = "PRs"
local SESSION   = "prs"

-- What each bucket shows in the list, most urgent first. Picker rows can't be
-- colored, so a colored dot marks each one, as in Cmd+K. The palette has a
-- fixed width, so the labels stay short to leave room for the PR title.
local BUCKETS = {
  review  = { rank = 1, detail = "🔴 review" },
  fix     = { rank = 2, detail = "🟠 fix" },
  ready   = { rank = 3, detail = "🔵 ready" },
  waiting = { rank = 4, detail = "⚪ waiting" },
  fyi     = { rank = 5 },
}

-- Short status marks for a PR's second line, the most actionable first.
local function status_marks(pr)
  local marks = {}
  local function add(s) marks[#marks + 1] = s end
  if pr.build == "FAILURE" then add("✗ build")
  elseif pr.build == "PENDING" then add("⏳ build")
  elseif pr.build == "SUCCESS" then add("✓ build") end
  if pr.review_decision == "CHANGES_REQUESTED" then add("✋ changes")
  elseif pr.approved then add("👍 approved") end
  if (pr.unresolved or 0) > 0 then add("💬 " .. pr.unresolved) end
  if pr.conflicts then add("⚠ conflicts")
  elseif pr.behind then add("↓ behind") end
  return marks
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

-- Seconds since 1970 for a UTC time such as 2026-12-15T16:04:05Z.
local function utc_epoch(iso)
  local y, mo, d, h, mi, s = (iso or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
  if not y then return nil end
  local fields = { year = tonumber(y), month = tonumber(mo), day = tonumber(d),
                   hour = tonumber(h), min = tonumber(mi), sec = tonumber(s), isdst = false }
  -- os.time reads the fields as local standard time; add back the offset.
  local now = os.time()
  return os.time(fields) + (now - os.time(os.date("!*t", now)))
end

local function ago(iso)
  local t = utc_epoch(iso)
  if not t then return nil end
  local s = os.time() - t
  if s < 60 then return "just now"
  elseif s < 3600 then return math.floor(s / 60) .. "m ago"
  elseif s < 86400 then return math.floor(s / 3600) .. "h ago"
  else return math.floor(s / 86400) .. "d ago"
  end
end

local function sh_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- The cached PRs, and the cache's age in seconds (nil when there is none).
local function load_prs()
  local text = read_file(CACHE .. "/prs.json")
  local prs = text and rex.json.decode(text)
  if type(prs) ~= "table" then return {}, nil end
  local r = rex.exec({ "/usr/bin/stat", "-f", "%m", CACHE .. "/prs.json" })
  local mtime = r and r.ok and tonumber((r.stdout:gsub("%s+$", "")))
  return prs, mtime and os.time() - mtime
end

-- Refresh the cache in the background. The sync takes a lock, so this does
-- nothing while another refresh is running.
local function refresh()
  rex.exec.start({ "/bin/sh", DIR .. "/prreview-sync.sh", CACHE }, {
    detach = true, stdout = false, stderr = false, env = { PATH = env.user_path() },
  })
end

local function rank(pr)
  local r = (BUCKETS[pr.bucket] or BUCKETS.fyi).rank
  if pr.bucket == "fyi" and not pr.involved then r = r + 1 end
  return r
end

-- The lists pr_inbox can show: a title, and which PRs belong. They match the
-- CLI's Ctrl+F filters, so "mine" and "others" leave drafts out.
local SCOPES = {
  all      = { title = "Open PRs",          keep = function() return true end },
  mine     = { title = "My PRs",            keep = function(pr) return pr.mine and not pr.draft end },
  others   = { title = "Others' PRs",       keep = function(pr) return not pr.mine and not pr.draft end },
  drafts   = { title = "My Drafts",         keep = function(pr) return pr.mine and pr.draft end },
  approved = { title = "My Approved PRs",   keep = function(pr) return pr.mine and pr.approved and not pr.draft end },
  review   = { title = "PRs to Review",     keep = function(pr) return pr.review_requested end },
}

local function pr_items(prs, scope)
  local list = {}
  for _, pr in ipairs(prs) do
    if scope.keep(pr) then list[#list + 1] = pr end
  end
  table.sort(list, function(a, b)
    local ra, rb = rank(a), rank(b)
    if ra ~= rb then return ra < rb end
    return (a.updated_at or "") > (b.updated_at or "")
  end)

  local items = {}
  for i, pr in ipairs(list) do
    if i > 2000 then break end
    local parts = { pr.repo_name .. "#" .. pr.number }
    if not pr.mine then parts[#parts + 1] = pr.author end
    parts[#parts + 1] = ago(pr.updated_at)
    for _, mark in ipairs(status_marks(pr)) do parts[#parts + 1] = mark end
    local detail = (BUCKETS[pr.bucket] or {}).detail
    if pr.draft then detail = "📝 draft" end
    items[#items + 1] = {
      id       = pr.url,
      title    = pr.title,
      subtitle = table.concat(parts, " · "),
      detail   = detail,
    }
  end
  return items
end

-- The local clone of a PR's repo: its path and "wtm" or "clone", or nil.
local function find_repo(pr)
  local r = env.exec({ PATHS, "repo", pr.repo })
  if not (r and r.ok) then return nil end
  local path, kind = r.stdout:match("^(.-)\t(%a+)")
  return path, kind
end

local function pr_actions(pr)
  local items = {
    { id = "browser", title = "Open in Browser", subtitle = pr.url, icon = "globe" },
  }
  if not pr.from_fork then
    items[#items + 1] = { id = "review", title = "Review in a Worktree Session",
                          subtitle = "wt " .. pr.head_ref, icon = "branch" }
  end
  items[#items + 1] = { id = "claude", title = "Review with Claude",
                        subtitle = "/code-review " .. pr.number, icon = "code" }
  items[#items + 1] = { id = "view", title = "Read in a Floating Pane",
                        subtitle = "gh pr view --comments", icon = "document" }
  items[#items + 1] = { id = "copy_url", title = "Copy URL", icon = "link" }
  items[#items + 1] = { id = "copy_branch", title = "Copy Branch Name",
                        subtitle = pr.head_ref, icon = "tag" }
  return items
end

-- Tell the person something went wrong, in the palette, and offer the browser.
local function fallback(pr, title)
  local choice = rex.ui.pick{
    title = title,
    items = { { id = "browser", title = "Open in Browser Instead", icon = "globe" } },
  }
  if choice == "browser" then rex.exec({ "/usr/bin/open", pr.url }) end
end

-- Claude in a new tab of the current session, in a clone of the repo, asked to
-- review the PR. For PRs a worktree can't be made for, such as ones from forks.
local function claude_tab(pr, dir)
  local _, err = rex.session.new_window{
    window_label = "review: PR#" .. pr.number,
    layout = rex.layout.block{
      flavor  = SHELL,
      options = env.zsh_terminal_held({ "with-secrets", "claude", "/code-review " .. pr.number },
                                 { cwd = dir }),
    },
  }
  if err ~= nil then error(err, 0) end
end

local function review(ctx, pr, with_claude)
  local path, kind = find_repo(pr)
  if not path then
    return fallback(pr, "No clone of " .. pr.repo .. " under ~/projects")
  end
  if kind ~= "wtm" or pr.from_fork then
    if with_claude then return claude_tab(pr, path) end
    return fallback(pr, pr.repo .. " isn't a wtm repo here")
  end
  local wt_args = with_claude and ("--prompt " .. sh_quote("/code-review " .. pr.number)) or nil
  worktree.open(ctx, path, path, pr.head_ref, {
    label   = "PR#" .. pr.number .. " " .. pr.repo_name,
    wt_args = wt_args,
  })
end

local function view(pr)
  local _, err = rex.session.new_layer{
    bounds = { 0.1, 0.08, 0.8, 0.84 },
    focus  = true,
    layout = rex.layout.block{
      flavor  = SHELL,
      -- less without -F, so a short PR doesn't close the pane at once.
      options = env.zsh_terminal_held({ "env", "GH_PAGER=less", "LESS=-R",
                                   "gh", "pr", "view", pr.url, "--comments" }),
    },
  }
  if err ~= nil then error(err, 0) end
end

local function act(ctx, pr, action)
  if action == "browser" then
    rex.exec({ "/usr/bin/open", pr.url })
  elseif action == "review" then
    review(ctx, pr, false)
  elseif action == "claude" then
    review(ctx, pr, true)
  elseif action == "view" then
    view(pr)
  elseif action == "copy_url" then
    rex.exec({ "/usr/bin/pbcopy" }, { stdin = pr.url })
  elseif action == "copy_branch" then
    rex.exec({ "/usr/bin/pbcopy" }, { stdin = pr.head_ref })
  else
    error("pr_inbox: unknown action " .. tostring(action), 0)
  end
end

rex.action{
  name     = "pr_inbox",
  title    = "PRs: Pick a PR…",
  keywords = "pr pull request review github inbox prreview",
  args     = { url = "string?", action = "string?", scope = "string?" },
  run      = function(ctx, args)
    local prs, age = load_prs()
    if age == nil or age > MAX_AGE then refresh() end

    local url = args.url
    if url == nil then
      local scope = SCOPES[args.scope or "all"]
      if scope == nil then error("pr_inbox: unknown scope " .. args.scope, 0) end
      local items = pr_items(prs, scope)
      local title = scope.title
      if #prs == 0 then title = "No PRs cached yet, refreshing"
      elseif #items == 0 then title = scope.title .. ": none" end
      url = rex.ui.pick{ title = title, placeholder = "Filter by title, repo or author", items = items }
      if url == nil then return end
    end

    local pr
    for _, p in ipairs(prs) do
      if p.url == url then pr = p break end
    end
    if pr == nil then error("pr_inbox: " .. url .. " isn't in the cache", 0) end

    local action = args.action or rex.ui.pick{
      title = "PR#" .. pr.number .. " " .. pr.repo_name,
      items = pr_actions(pr),
    }
    if action == nil then return end
    act(ctx, pr, action)
  end,
}

-- The PRs tab, wherever it is: { session_id, window_id }, or nil. Also returns
-- the session labelled prs, if there is one.
local function find_tab()
  local tab, session
  local list = rex.call("session.list")
  for _, s in ipairs(list and list.sessions or {}) do
    if s.label == SESSION then session = s.session_id end
    -- A session's windows can only be viewed once this connection is attached.
    rex.call("session.attach", { session_id = s.session_id })
    local v = rex.call("session.view", { session_id = s.session_id })
    for _, w in ipairs(v and v.windows or {}) do
      if w.label == TAB_LABEL then tab = { session_id = s.session_id, window_id = w.window_id } end
    end
  end
  return tab, session
end

rex.action{
  name     = "pr_dashboard",
  title    = "PRs: Show PRs Tab",
  keywords = "pr pull request review github dashboard tab watch prreview",
  run      = function(ctx)
    local tab, session = find_tab()
    if tab == nil then
      local layout = rex.layout.block{
        flavor  = SHELL,
        options = env.zsh_terminal_held({ DIR .. "/prreview", "watch" }),
      }
      if session then
        local w, err = rex.session.new_window{ session_id = session, window_label = TAB_LABEL, layout = layout }
        if not w then error(err, 0) end
        tab = { session_id = session, window_id = w.window_id }
      else
        local created, err = rex.call("session.create", {
          label = SESSION,
          initial_windows = { { window_label = TAB_LABEL, layout = layout } },
        })
        if not created then error(err, 0) end
        tab = { session_id = created.session_id, window_id = created.initial_windows[1].window_id }
      end
    end
    worktree.go_to(ctx, tab)
  end,
}

rex.bind("cmd+p>p", "pr_inbox")
rex.bind("cmd+p>m", "pr_inbox", { scope = "mine" })
rex.bind("cmd+p>o", "pr_inbox", { scope = "others" })
rex.bind("cmd+p>d", "pr_inbox", { scope = "drafts" })
rex.bind("cmd+p>a", "pr_inbox", { scope = "approved" })
rex.bind("cmd+p>shift+p", "pr_dashboard")
