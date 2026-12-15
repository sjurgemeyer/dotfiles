# wt — git worktree helper that wraps wtm (worktree manager). bash + zsh.
#
# Worktrees live as sibling directories under a wtm-managed bare repo
# "container" (the parent of the git common dir), nested by their full branch
# name — e.g. branch feat/foo lives at <container>/feat/foo. `wtm` itself only
# runs from that container, but `wt` is meant to be run from anywhere inside the
# repo, so it derives the container and cd's for you — hence a sourced function,
# not a standalone script (a subprocess can't change the parent shell's cwd).
#
#   wt <name> [base] [--model <m>] [--permission-mode <p>]
#                      Go to worktree <name>. <name> is the full worktree name
#                      (e.g. feat/foo); a unique trailing segment (foo) also
#                      resolves. If it doesn't exist yet:
#                        - branch exists  -> check it out
#                        - otherwise      -> create it from <base>
#                      <base>, if not given explicitly, defaults to "main" —
#                      unless you're currently inside a worktree (not the bare
#                      container root), in which case it defaults to that
#                      worktree's branch instead. After landing, activates
#                      the worktree's .venv and .env, and (inside Rex or kitty) opens
#                      the three-pane "Code" tab (nvim / claude / terminal).
#                      --model <m> and --permission-mode <p> are passed through
#                      to the claude pane; permission-mode defaults to "auto".
#   wt <name> ... --prompt <text>
#                      In Rex, also prefill claude's input box, unsubmitted,
#                      with <text>.
#   wt build <ticket> [base] [--model <m>] [--permission-mode <p>]
#                      `wt <ticket>`, plus: nvim opens the ticket's plan (the
#                      first match for plans/<ticket>* in the worktree, else in
#                      the worktree wt was run from) and claude's input box is
#                      prefilled, not submitted, with "Implement the plan at
#                      <plan path>". Both need Rex.
#   wt list [--merged] Table of every worktree: directory, lock flag, checked-out
#                      branch, last commit date, the branch's PR if GitHub has
#                      one (green open, gray draft, purple merged or closed),
#                      and the commit subject. Ordered by last commit, newest
#                      first. --merged shows only worktrees whose PR has merged.
#                      Built straight from git + gh rather than `wtm list`,
#                      which only prints paths.
#   wt delete <name> [-f|--force]
#   wt delete --merged [-f|--force]
#                      Delete a worktree and the matching local branch. Refuses
#                      if the worktree's checked-out branch doesn't match its
#                      path, or if the worktree is locked (supacode locks the
#                      ones it manages). -f/--force skips the branch check,
#                      unlocks first, and force-deletes. --merged deletes every
#                      worktree whose PR has merged (same lookup as `wt list
#                      --merged`), showing the table and confirming first; each
#                      one still gets the checks above, so a locked or
#                      mismatched worktree is skipped and reported unless
#                      --force is given too.
#   wt pr              Check gh for a PR on the current branch and update the
#                      current tab's title to reflect it.
#
# Knobs:  WT_NO_CODE=1        don't open the Code tab
#         WT_AUTO_ACTIVATE=0  don't auto-activate .venv/.env in new worktree shells
#         WT_LIST_NO_PR=1     skip the gh lookup in `wt list` (offline / faster)

# Resolve the wtm bare-repo container for the current git repo.
# Prints the absolute container path; returns non-zero if we're not inside a
# wtm-managed (bare) repo.
_wt_container() {
  local common container
  common=$(git rev-parse --git-common-dir 2>/dev/null) || return 1
  # git may hand back a relative path (e.g. ".bare") when cwd is the container.
  case "$common" in
    /*) ;;
    *) common="$PWD/$common" ;;
  esac
  # -P (physical path): `git worktree list` reports symlink-resolved paths, and
  # we strip this prefix off them to get a worktree's relative name.
  container=$(cd "$(dirname "$common")" 2>/dev/null && pwd -P) || return 1
  # wtm requires the container to be a bare repository.
  [ "$(git -C "$container" config --get core.bare 2>/dev/null)" = "true" ] || return 1
  printf '%s\n' "$container"
}

# Registered worktree directories (absolute), excluding the bare entry.
_wt_paths() {
  local container="$1"
  git -C "$container" worktree list --porcelain 2>/dev/null \
    | awk '/^worktree /{print $2}' \
    | while IFS= read -r p; do
        [ "$p" = "$container" ] && continue
        [ "$p" = "$container/.bare" ] && continue
        printf '%s\n' "$p"
      done
}

# Print a worktree's lock reason (possibly empty) and return 0 if it's locked;
# return 1 if it isn't. supacode locks every worktree it adopts, writing a JSON
# reason like {"owner":"supacode",...} — git then refuses to remove the
# worktree at all (even `remove --force`, which is all wtm passes through), so
# `wt delete --force` unlocks first.
# NB: don't name a local "path" here — in zsh that's tied to $PATH.
_wt_lock_reason() {
  local container="$1" wtpath="$2"
  git -C "$container" worktree list --porcelain 2>/dev/null \
    | awk -v target="$wtpath" '
        $1 == "worktree" { cur = substr($0, 10) }
        cur == target && $1 == "locked" {
          found = 1
          if (length($0) > 7) reason = substr($0, 8)
          exit
        }
        END { if (found) { print reason; exit 0 } else exit 1 }
      '
}

# ---- wt list -----------------------------------------------------------------
# Column widths (the message column takes whatever's left over). The directory
# column sizes itself to the longest name rather than being fixed, since nested
# worktree paths vary a lot between repos; this is the ceiling it won't grow past.
_WT_LIST_W_DIR_MAX=48
_WT_LIST_W_BRANCH=28
_WT_LIST_W_DATE=14
_WT_LIST_W_PR=13
_WT_LIST_W_MSG_MIN=20
# How many PRs to pull when matching branches. GitHub returns them newest-first,
# so a branch whose PR is older than this window shows a blank PR column.
_WT_LIST_PR_LIMIT=300

# One record per worktree from `git worktree list --porcelain`, as
# dir<US>branch<US>locked<US>sha. Skips the bare container entry.
_wt_list_records() {
  local container="$1"
  git -C "$container" worktree list --porcelain 2>/dev/null \
    | awk -v container="$container" '
        function emit(   dir) {
          if (wtpath == "" || wtpath == container || wtpath == container "/.bare") return
          # Plain prefix strip, not sub() — the container path is a literal, and
          # any "." in it would otherwise act as a regex wildcard.
          dir = (substr(wtpath, 1, length(container) + 1) == container "/") \
                  ? substr(wtpath, length(container) + 2) : wtpath
          printf "%s\037%s\037%s\037%s\n", dir, branch, locked, head
        }
        $1 == "worktree" { emit(); wtpath = substr($0, 10); branch = ""; locked = ""; head = "" }
        $1 == "HEAD"     { head = $2 }
        $1 == "branch"   { branch = substr($0, 8); sub("^refs/heads/", "", branch) }
        $1 == "detached" { branch = "(detached)" }
        $1 == "locked"   { locked = "1" }
        END { emit() }
      '
}

# Every worktree joined with its commit metadata and its branch's PR, newest
# commit first. The join happens in a single awk pass over a tagged stream —
# C records (commit metadata), then P records (pull requests), then W records
# (the worktrees themselves) — so this costs one `git worktree list`, one
# `git log` and one `gh pr list` regardless of how many worktrees there are.
# Fields are \037-delimited because commit subjects can contain tabs.
#
# Emits: dir<US>branch<US>locked<US>reldate<US>subject<US>prnum<US>prstate<US>prdraft
# Returns 1 when the repo has no worktrees at all.
_wt_rows() {
  local container="$1" records
  records=$(_wt_list_records "$container")
  [ -n "$records" ] || return 1

  {
    # C: commit metadata for every checked-out HEAD, in one git call. The revs
    # go in on stdin rather than as arguments — zsh doesn't word-split an
    # unquoted expansion, so a "$shas" variable would arrive as a single rev.
    printf '%s\n' "$records" | awk -F'\037' '{ print $4 }' | sort -u \
      | git -C "$container" log --no-walk=unsorted --stdin \
          --format="C%x1f%H%x1f%cr%x1f%ct%x1f%s" 2>/dev/null

    # P: pull requests keyed by head branch. Best-effort — no gh, no auth or no
    # network just leaves the column blank.
    if [ "${WT_LIST_NO_PR:-0}" = 0 ] && command -v gh >/dev/null 2>&1; then
      ( cd "$container" && gh pr list --state all --limit "$_WT_LIST_PR_LIMIT" \
          --json number,state,isDraft,headRefName \
          --jq '.[] | ["P", .headRefName, (.number|tostring), .state, (.isDraft|tostring)] | join("\u001f")' 2>/dev/null )
    fi

    printf '%s\n' "$records" | awk '{ print "W\037" $0 }'
  } | awk -F'\037' '
      $1 == "C" { rel[$2] = $3; ts[$2] = $4; subj[$2] = $5; next }
      $1 == "P" {
        # Newest first from gh, so keep the first PR seen for a branch unless a
        # later one is still open — an open PR is what you care about.
        if (!($2 in num) || ($4 == "OPEN" && state[$2] != "OPEN")) {
          num[$2] = $3; state[$2] = $4; draft[$2] = $5
        }
        next
      }
      {
        dir = $2; branch = $3; locked = $4; sha = $5
        printf "%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\037%s\n",
          (sha in ts ? ts[sha] : 0), dir, branch, locked,
          (sha in rel ? rel[sha] : ""), (sha in subj ? subj[sha] : ""),
          (branch in num ? num[branch] : ""),
          (branch in state ? state[branch] : ""),
          (branch in draft ? draft[branch] : "")
      }
    ' | sort -t"$(printf '\037')" -k1,1nr | cut -d"$(printf '\037')" -f2-
}

# Render the worktree table, newest commit first. A non-empty $2 filters the
# listing down to worktrees whose PR has merged.
_wt_list() {
  local container="$1" only_merged="$2" cols msgw dirw branchw avail rows
  cols="${COLUMNS:-0}"
  [ "$cols" -gt 0 ] 2>/dev/null || cols=$(tput cols 2>/dev/null) || cols=120
  [ "$cols" -gt 0 ] 2>/dev/null || cols=120

  rows=$(_wt_rows "$container") || { printf 'wt: no worktrees\n' >&2; return 0; }
  if [ -n "$only_merged" ]; then
    rows=$(printf '%s\n' "$rows" | awk -F'\037' '$7 == "MERGED"')
    if [ -z "$rows" ]; then
      printf 'wt: no worktrees with a merged PR\n' >&2
      return 0
    fi
  fi

  # A row is: dir + 1 + lock(1) + 2 + branch + 2 + date + 2 + pr + 2 + message,
  # so the columns and gutters cost dir+branch+date+pr+message+10. Size the
  # directory column to the longest name actually present (never narrower than
  # its header), then give the message whatever's left, borrowing from the two
  # widest columns rather than letting the row run past the terminal and wrap.
  dirw=$(printf '%s\n' "$rows" | awk -F'\037' -v cap="$_WT_LIST_W_DIR_MAX" '
    { if (length($1) > m) m = length($1) }
    END { print (m > cap ? cap : (m < 9 ? 9 : m)) }')
  branchw=$_WT_LIST_W_BRANCH
  avail=$((cols - _WT_LIST_W_DATE - _WT_LIST_W_PR - 10))
  while [ $((avail - dirw - branchw)) -lt "$_WT_LIST_W_MSG_MIN" ]; do
    if [ "$branchw" -gt "$dirw" ] && [ "$branchw" -gt 12 ]; then
      branchw=$((branchw - 1))
    elif [ "$dirw" -gt 12 ]; then
      dirw=$((dirw - 1))
    else
      break   # already as tight as it goes; the message takes the hit
    fi
  done
  msgw=$((avail - dirw - branchw))
  [ "$msgw" -ge 1 ] || msgw=1

  # Header. The unlabelled single-column gap after DIRECTORY is the lock flag.
  printf '\033[90m%-*s    %-*s  %-*s  %-*s  %s\033[0m\n' \
    "$dirw" "DIRECTORY" \
    "$branchw" "BRANCH" \
    "$_WT_LIST_W_DATE" "LAST COMMIT" \
    "$_WT_LIST_W_PR" "PR" "MESSAGE"

  printf '%s\n' "$rows" | awk -F'\037' \
        -v w_dir="$dirw" -v w_branch="$branchw" \
        -v w_date="$_WT_LIST_W_DATE" -v w_pr="$_WT_LIST_W_PR" -v w_msg="$msgw" '
      function pad(s, n,   d) { d = n - length(s); return d > 0 ? s sprintf("%*s", d, "") : s }
      function fit(s, n) { return pad(substr(s, 1, n), n) }
      BEGIN {
        e = sprintf("%c", 27)
        cyan = e "[36m"; yellow = e "[33m"; green = e "[32m"
        white = e "[37m"; gray = e "[90m"; purple = e "[38;5;99m"; reset = e "[0m"
        lock_icon = "\xef\x80\xa3"
      }
      {
        dir = $1; branch = $2; locked = $3; reldate = $4; subj = $5
        prnum = $6; prstate = $7; prdraft = $8
        lock_cell = locked == "1" ? yellow lock_icon reset : " "

        if (prnum != "") {
          if (prstate == "OPEN" && prdraft == "true") { pc = gray;   pl = "#" prnum " draft" }
          else if (prstate == "OPEN")                 { pc = green;  pl = "#" prnum }
          else if (prstate == "MERGED")               { pc = purple; pl = "#" prnum " merged" }
          else                                         { pc = purple; pl = "#" prnum " closed" }
        } else { pc = gray; pl = "" }

        printf "%s%s%s %s  %s%s%s  %s%s%s  %s%s%s  %s%s%s\n",
          cyan, fit(dir, w_dir), reset, lock_cell,
          yellow, fit(branch, w_branch), reset,
          green, fit(reldate, w_date), reset,
          pc, pad(substr(pl, 1, w_pr), w_pr), reset,
          white, substr(subj, 1, w_msg), reset
      }
    '
}

# Resolve an existing worktree matching $2: exact relative path, or a unique
# trailing path segment. Prints its absolute path on success (rc 0). rc 1 = no
# match; rc 2 = ambiguous (candidates printed to stderr).
_wt_find() {
  local container="$1" name="$2" p leaf match count=0
  if [ -d "$container/$name" ]; then
    printf '%s\n' "$container/$name"
    return 0
  fi
  while IFS= read -r p; do
    leaf="${p##*/}"
    if [ "$leaf" = "$name" ]; then
      match="$p"
      count=$((count + 1))
    fi
  done < <(_wt_paths "$container")
  if [ "$count" -eq 1 ]; then
    printf '%s\n' "$match"
    return 0
  elif [ "$count" -gt 1 ]; then
    printf "wt: '%s' is ambiguous; use the full name:\n" "$name" >&2
    while IFS= read -r p; do
      leaf="${p##*/}"
      [ "$leaf" = "$name" ] && printf '  %s\n' "${p#$container/}" >&2
    done < <(_wt_paths "$container")
    return 2
  fi
  return 1
}

# Activate the current directory's Python venv and load its .env.
# wtm's post_create hook has already finished by this point (wtm runs it
# synchronously during create/checkout). Always returns 0.
_wt_activate() {
  [ -f .venv/bin/activate ] && source .venv/bin/activate
  if [ -f .env ]; then
    # Auto-export so the values are actually usable as environment variables.
    set -a
    source .env
    set +a
  fi
  return 0
}

# Run the Rex CLI that belongs to the Rex terminal we're in.
_wt_rex() {
  if [ -n "$REX_BIN_DIR" ] && [ -x "$REX_BIN_DIR/rex" ]; then
    "$REX_BIN_DIR/rex" "$@"
  else
    command rex "$@"
  fi
}

# Print the ID of the Rex window (tab) titled "Code: <proj>" or
# "PR #N...: <proj>", if one exists in the current session.
_wt_rex_find_code_tab() {
  _wt_rex session inspect "$REX_BLOCK" --json 2>/dev/null | jq -r --arg p "$1" '
    .windows[]
    | select((.label // "") | capture("^(Code|PR #[0-9]+[^:]*): (?<rest>.*)$")?
             | .rest | (. == $p or startswith($p + " ")))
    | .window_id' 2>/dev/null | head -1
}

# Print "<window_id> <block_count>" for the Rex window holding $REX_BLOCK.
_wt_rex_current_tab() {
  _wt_rex session inspect "$REX_BLOCK" --json 2>/dev/null | jq -r --arg b "$REX_BLOCK" '
    [.windows[] | select([.layers[].blocks[].block_id] | index($b))][0]
    | if . == null then empty
      else "\(.window_id) \([.layers[].blocks[]] | length)" end' 2>/dev/null
}

# Type $2 into the claude session in Rex block $1 once its input box is ready,
# without pressing Enter. Claude Code reports its state to Rex (OSC 7501):
# "idle" once it is waiting for input, "blocked" while the trust-folder dialog
# is up, so the text waits until that dialog is answered. Gives up after about
# two minutes.
_wt_rex_prefill() {
  local block="$1" text="$2" i=0
  # -s takes the block's own ID, so this keeps working after wt closes the tab
  # that $REX_BLOCK points at.
  while [ "$i" -lt 240 ]; do
    if _wt_rex block call -s "$block" -b "$block" program_status 2>/dev/null |
      jq -e '[.records[]?.state] | index("idle")' >/dev/null 2>&1; then
      _wt_rex send -s "$block" -b "$block" "$text"
      return $?
    fi
    sleep 0.5
    i=$((i + 1))
  done
  return 1
}

# Rex version of the three-pane "Code" tab:
#   +------------------+-----------+
#   |       nvim       |  claude   |
#   +------------------+-----------+
#   |            terminal          |
#   +------------------------------+
# nvim and claude start through an interactive shell so .zshrc/.bashrc run
# wt_autoactivate and they get the worktree's .venv and .env; the bottom pane is
# a plain shell, which does the same on its own. Nothing from .env is passed via
# --env, because Rex saves those values with the terminal.
# $3, if set, is a file for nvim to open; $4, if set, is text typed into
# claude's input box once it's ready, without pressing Enter.
_wt_open_code_rex() {
  local model="$1" permmode="${2:-auto}" file="$3" prompt="$4"
  command -v jq >/dev/null 2>&1 || { printf 'wt: jq is required to open the Rex Code tab\n' >&2; return 0; }
  local proj="${PWD##*/}" existing orig_tab="" orig_solo=0 info created nvim_block claude_block

  existing=$(_wt_rex_find_code_tab "$proj")
  if [ -n "$existing" ]; then
    _wt_rex focus "$existing" >/dev/null
    return 0
  fi

  # A tab holding only this shell was almost certainly opened just to type
  # `wt`; close it once the Code tab exists rather than leave it behind.
  info=$(_wt_rex_current_tab)
  if [ -n "$info" ]; then
    orig_tab="${info%% *}"
    [ "${info##* }" = 1 ] && orig_solo=1
  fi

  local -a claude_cmd
  claude_cmd=(with-secrets claude --permission-mode "$permmode")
  [ -n "$model" ] && claude_cmd+=(--model "$model")

  local -a nvim_cmd
  nvim_cmd=(nvim)
  [ -n "$file" ] && nvim_cmd+=("$file")

  created=$(_wt_rex window new "Code: $proj" -c "$PWD" --interactive --json -- "${nvim_cmd[@]}") || return 1
  nvim_block=$(printf '%s' "$created" | jq -er '.block_ids[0]') || return 1
  _wt_rex split -b "$nvim_block" --split=below --ratio 10 -c "$PWD" \
    --label terminal --focus=false >/dev/null || return 1
  created=$(_wt_rex split -b "$nvim_block" --split=right -c "$PWD" --interactive \
    --label claude --focus=false --json -- "${claude_cmd[@]}") || return 1

  if [ -n "$prompt" ]; then
    claude_block=$(printf '%s' "$created" | jq -r '.block_ids[0] // .block_id // empty' 2>/dev/null)
    if [ -n "$claude_block" ]; then
      # Subshell-within-subshell detaches the poller from job control in both
      # bash and zsh, so wt returns at once with no "[1] 1234" notice.
      ( _wt_rex_prefill "$claude_block" "$prompt" >/dev/null 2>&1 & )
    else
      printf 'wt: could not find the claude pane to prefill its prompt\n' >&2
    fi
  fi

  if [ "$orig_solo" = 1 ]; then
    _wt_rex window close "$orig_tab" >/dev/null 2>&1 || true
  fi
}

# Open the three-pane "Code" tab for the current worktree, in Rex or kitty,
# whichever terminal we're in. No-op elsewhere or when WT_NO_CODE=1. If a Code
# tab for this worktree already exists, focus it instead of stacking a
# duplicate. $1/$2, if set, are the model and permission-mode to pass through
# to the claude pane; the permission mode defaults to "auto". $3 is a file for
# nvim to open and $4 is text to leave in claude's input box, unsubmitted; both
# are Rex-only.
_wt_open_code() {
  local model="$1" permmode="$2" file="$3" prompt="$4"
  [ "${WT_NO_CODE:-0}" = 0 ] || return 0
  if [ -n "$REX_BLOCK" ]; then
    _wt_open_code_rex "$model" "$permmode" "$file" "$prompt"
    return $?
  fi
  if [ -n "$file$prompt" ] && [ -n "$KITTY_WINDOW_ID" ]; then
    printf 'wt: opening the plan and prefilling claude are Rex-only; plan is %s\n' "$file" >&2
  fi
  [ -n "$KITTY_WINDOW_ID" ] || return 0
  command -v kitty >/dev/null 2>&1 || return 0
  local dotfiles="${DOTFILES_DIR:-$HOME/projects/dotfiles}"
  local proj="${PWD##*/}"
  # Prefix match (not exact): `wt pr` replaces the "Code:" label with
  # "PR #N:" (plus optional draft/merged note), so match either label.
  # Require the next char (if any) to be a space so "proj" doesn't also
  # match a differently-named tab like "proj2".
  if kitty @ focus-tab --match "title:^(Code|PR #[0-9]+[^:]*): ${proj}( |\$)" >/dev/null 2>&1; then
    return 0
  fi

  # If the tab we're running in has only this one window, it was almost
  # certainly opened just to type this `wt` command — remember it so we can
  # close it below, once the new Code tab exists, instead of leaving a bare
  # extra tab behind.
  local orig_tab_id="" orig_solo=0 info
  if command -v jq >/dev/null 2>&1; then
    info=$(kitty @ ls 2>/dev/null | jq -r --argjson wid "$KITTY_WINDOW_ID" '
      [.[].tabs[] | select(.windows[]?.id == $wid)][0]
      | if . == null then empty else "\(.id) \(.windows | length)" end
    ' 2>/dev/null) || info=""
    if [ -n "$info" ]; then
      orig_tab_id="${info%% *}"
      [ "${info##* }" = 1 ] && orig_solo=1
    fi
  fi

  local -a opts=()
  [ -n "$model" ] && opts+=(--model "$model")
  [ -n "$permmode" ] && opts+=(--permission-mode "$permmode")
  "$dotfiles/kitty/new-coding-tab.sh" "${opts[@]}"

  if [ "$orig_solo" = 1 ]; then
    kitty @ close-tab --match "id:$orig_tab_id" >/dev/null 2>&1 || true
  fi
}

# Delete one worktree and its matching local branch.
# Usage: _wt_delete_one <container> <name> <force>
# Refuses on a branch/path mismatch or a lock unless <force> is 1. Doesn't
# touch the caller's cwd — that's the caller's job if it deleted its own dir.
_wt_delete_one() {
  local container="$1" name="$2" force="$3"
  local wtpath relpath branch frc reason rc

  # Resolve the target worktree and the branch it currently has checked out.
  wtpath=$(_wt_find "$container" "$name"); frc=$?
  if [ "$frc" -ne 0 ]; then
    [ "$frc" -eq 1 ] && printf "wt: no worktree matching '%s'\n" "$name" >&2
    return 1   # frc 2 (ambiguous) already printed candidates
  fi
  relpath="${wtpath#$container/}"
  branch=$(git -C "$wtpath" symbolic-ref --quiet --short HEAD 2>/dev/null)

  # Safety: the checked-out branch must match the worktree's path, else we
  # might delete an unrelated branch. --force skips this check.
  if [ "$force" -eq 0 ] && [ "$branch" != "$relpath" ]; then
    printf "wt: worktree '%s' is on branch '%s', which does not match its path.\n" \
      "$relpath" "${branch:-<detached HEAD>}" >&2
    printf "    Refusing to delete. Re-run with --force to override.\n" >&2
    return 1
  fi

  # Locked worktrees (supacode locks the ones it manages) can't be removed
  # by wtm at all: it only ever passes a single --force to `git worktree
  # remove`, and git needs `-f -f` to break a lock. Unlock first instead.
  if reason=$(_wt_lock_reason "$container" "$wtpath"); then
    if [ "$force" -eq 0 ]; then
      printf "wt: worktree '%s' is locked%s.\n" "$relpath" \
        "${reason:+ (${reason})}" >&2
      printf "    Refusing to delete. Re-run with --force to break the lock.\n" >&2
      return 1
    fi
    git -C "$container" worktree unlock "$wtpath" || return 1
  fi

  # Build wtm's args ourselves rather than forwarding "$@": wtm only
  # recognises the long --force (not -f), and its flag parser swallows the
  # next bare word as the flag's value, so --force has to come last.
  local -a wtm_args=("$relpath")
  [ "$force" -eq 1 ] && wtm_args+=(--force)
  ( cd "$container" && wtm delete "${wtm_args[@]}" )
  rc=$?

  # wtm removes the worktree but leaves its branch behind — delete it too.
  # Use -D, not -d: wtm points the branch's upstream at a (usually absent)
  # origin/<name>, so -d would spuriously report it unmerged and refuse. The
  # branch/path match check above is what guards against deleting the wrong
  # branch (and unpushed commits, if any, go with it).
  if [ "$rc" -eq 0 ] && [ -n "$branch" ]; then
    git -C "$container" branch -D "$branch"
  fi
  return $rc
}

# Delete every worktree whose branch has a merged PR, using the same PR lookup
# as `wt list --merged`. Always shows the table and asks first — this is a bulk
# destructive operation. <force> is passed through to each delete.
_wt_delete_merged() {
  local container="$1" force="$2" rows targets reply here dir rc=0 failed=0

  if [ "${WT_LIST_NO_PR:-0}" != 0 ] || ! command -v gh >/dev/null 2>&1; then
    printf 'wt: --merged needs gh to look up PR state (and WT_LIST_NO_PR unset)\n' >&2
    return 1
  fi

  rows=$(_wt_rows "$container") || { printf 'wt: no worktrees\n' >&2; return 0; }
  targets=$(printf '%s\n' "$rows" | awk -F'\037' '$7 == "MERGED" { print $1 }')
  if [ -z "$targets" ]; then
    printf 'wt: no worktrees with a merged PR\n' >&2
    return 0
  fi

  printf 'These worktrees have merged PRs and will be deleted, with their branches:\n\n'
  _wt_list "$container" merged
  printf '\nDelete all %s? [y/N] ' "$(printf '%s\n' "$targets" | wc -l | tr -d ' ')"
  read -r reply
  case "$reply" in
    [yY]*) ;;
    *) printf 'Aborted.\n'; return 1 ;;
  esac

  # Step out first if we're standing in (or under) something about to go away —
  # command substitution from a deleted cwd misbehaves. Compare physical paths:
  # $PWD is logical, while the container came from `pwd -P`.
  here=$(pwd -P 2>/dev/null) || here="$PWD"
  while IFS= read -r dir; do
    case "$here" in
      "$container/$dir"|"$container/$dir"/*) cd "$container" || return 1; break ;;
    esac
  done <<EOF
$targets
EOF

  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    _wt_delete_one "$container" "$dir" "$force" || { failed=$((failed + 1)); rc=1; }
  done <<EOF
$targets
EOF

  # Belt and braces: if anything else left us in a directory that's now gone.
  [ -d "$PWD" ] || cd "$container"

  [ "$failed" -gt 0 ] && printf 'wt: %s worktree(s) could not be deleted\n' "$failed" >&2
  return $rc
}

# Print the plan for Jira ticket $1: the first entry matching plans/<ticket>*
# in the current worktree, as a relative path, else in worktree $2 (where `wt`
# was run from, so a plan that isn't committed to the base yet is still found),
# as an absolute path. Returns 1 if neither has one.
_wt_find_plan() {
  local ticket="$1" fallback="$2" dir p
  # zsh aborts on a glob with no matches unless null_glob is set.
  [ -n "$ZSH_VERSION" ] && setopt local_options null_glob
  for dir in "$PWD" "$fallback"; do
    [ -n "$dir" ] && [ -d "$dir/plans" ] || continue
    for p in "$dir/plans/$ticket"*; do
      [ -e "$p" ] || continue
      if [ "$dir" = "$PWD" ]; then printf '%s\n' "${p#$PWD/}"; else printf '%s\n' "$p"; fi
      return 0
    done
  done
  return 1
}

# Land in the current worktree and open its Code tab. With a ticket in $3, nvim
# opens that ticket's plan and claude's input box is prefilled with a request to
# implement it. $4 is the worktree `wt` was run from, for the plan lookup. $5,
# if set, is text to prefill claude's input box with instead.
_wt_land() {
  local model="$1" permmode="$2" ticket="$3" origin="$4" plan="" prompt="$5"
  _wt_activate
  if [ -n "$ticket" ]; then
    if plan=$(_wt_find_plan "$ticket" "$origin"); then
      [ -n "$prompt" ] || prompt="Implement the plan at $plan"
    else
      printf 'wt: no plan matching plans/%s* found\n' "$ticket" >&2
    fi
  fi
  _wt_open_code "$model" "$permmode" "$plan" "$prompt"
}

# Navigate to (creating/checking out as needed) a worktree.
# Usage: _wt_go <name> [base] [--model <model>] [--permission-mode <mode>]
#               [--plan <ticket>] [--prompt <text>]
# (flags may appear anywhere)
_wt_go() {
  local name="" base="" model="" permmode="" container target reply found rc
  local base_explicit=0 cur_branch prompt_base offer_main_fallback ticket="" origin prompt=""
  origin=$(git rev-parse --show-toplevel 2>/dev/null)
  while [ $# -gt 0 ]; do
    case "$1" in
      --plan)
        if [ $# -lt 2 ]; then printf 'wt: --plan requires a ticket\n' >&2; return 1; fi
        ticket="$2"; shift 2 ;;
      --prompt)
        if [ $# -lt 2 ]; then printf 'wt: --prompt requires text\n' >&2; return 1; fi
        prompt="$2"; shift 2 ;;
      --model)
        if [ $# -lt 2 ]; then printf 'wt: --model requires a value\n' >&2; return 1; fi
        model="$2"; shift 2 ;;
      --model=*) model="${1#--model=}"; shift ;;
      --permission-mode)
        if [ $# -lt 2 ]; then printf 'wt: --permission-mode requires a value\n' >&2; return 1; fi
        permmode="$2"; shift 2 ;;
      --permission-mode=*) permmode="${1#--permission-mode=}"; shift ;;
      *)
        if [ -z "$name" ]; then name="$1"
        elif [ -z "$base" ]; then base="$1"
        fi
        shift ;;
    esac
  done
  [ -n "$base" ] && base_explicit=1
  [ -n "$base" ] || base="main"
  if [ -z "$name" ]; then printf 'wt: worktree name required\n' >&2; return 1; fi
  container=$(_wt_container) || { printf 'wt: not inside a wtm-managed repo\n' >&2; return 1; }

  # Already exists? Just go there.
  found=$(_wt_find "$container" "$name")
  rc=$?
  if [ "$rc" -eq 0 ]; then
    cd "$found" || return 1
    _wt_land "$model" "$permmode" "$ticket" "$origin" "$prompt"
    return 0
  elif [ "$rc" -eq 2 ]; then
    return 1   # ambiguous — message already printed
  fi

  # Doesn't exist yet — check out an existing branch, or offer to create.
  target="$container/$name"
  if git -C "$container" show-ref --verify --quiet "refs/heads/$name"; then
    # Local branch exists but has no worktree — add one directly (wtm checkout
    # only handles remote branches).
    ( cd "$container" && git worktree add "$target" "$name" ) || return 1
  elif [ -n "$(git -C "$container" ls-remote --heads origin "$name" 2>/dev/null)" ]; then
    # Remote branch exists — let wtm check it out.
    ( cd "$container" && wtm checkout "$name" ) || return 1
  else
    # If the caller didn't pin a base explicitly and we're inside a worktree
    # (not the bare container root), default to branching off the current
    # worktree's branch instead of main — that's usually what's wanted when
    # starting a new worktree while already working on something.
    prompt_base="$base"
    offer_main_fallback=0
    if [ "$base_explicit" -eq 0 ] \
       && [ "$(git rev-parse --is-bare-repository 2>/dev/null)" = "false" ]; then
      cur_branch=$(git symbolic-ref --quiet --short HEAD 2>/dev/null)
      if [ -n "$cur_branch" ] && [ "$cur_branch" != "$base" ]; then
        prompt_base="$cur_branch"
        offer_main_fallback=1
      fi
    fi

    # Worktrees are created without asking, since the Rex worktree picker already
    # confirms the name. To ask first, uncomment the prompt below and remove the
    # next line.
    base="$prompt_base"
    # printf "Worktree '%s' does not exist. Create it from '%s'? [y/N] " "$name" "$prompt_base"
    # read -r reply
    # case "$reply" in
    #   [yY]*) base="$prompt_base" ;;
    #   *)
    #     if [ "$offer_main_fallback" -eq 1 ]; then
    #       printf "Create it from '%s' instead? [y/N] " "$base"
    #       read -r reply
    #       case "$reply" in
    #         [yY]*) ;;
    #         *) printf 'Aborted.\n'; return 1 ;;
    #       esac
    #     else
    #       printf 'Aborted.\n'
    #       return 1
    #     fi
    #     ;;
    # esac
    ( cd "$container" && wtm create "$name" --from "$base" --no-shell ) || return 1
  fi

  if [ ! -d "$target" ]; then
    printf 'wt: expected worktree at %s but it was not created\n' "$target" >&2
    return 1
  fi

  cd "$target" || return 1
  _wt_land "$model" "$permmode" "$ticket" "$origin" "$prompt"
}

# Check for a PR on the current branch and reflect it in the current Rex or kitty
# tab's title, replacing the "Code:" label with "PR #123:" (draft/merged
# noted too), e.g. "PR #123: myproject". Resets to the bare "Code: <project>"
# title when there's no open PR.
_wt_set_tab_title() {
  if [ -n "$REX_BLOCK" ]; then
    local tab
    tab=$(_wt_rex_current_tab) && [ -n "$tab" ] || return 1
    _wt_rex window rename "${tab%% *}" "$1" >/dev/null
  else
    kitty @ set-tab-title "$1"
  fi
}

_wt_pr_title() {
  if [ -z "$REX_BLOCK" ]; then
    [ -n "$KITTY_WINDOW_ID" ] || { printf 'wt: not inside Rex or kitty\n' >&2; return 1; }
    command -v kitty >/dev/null 2>&1 || { printf 'wt: kitty not found\n' >&2; return 1; }
  else
    command -v jq >/dev/null 2>&1 || { printf 'wt: jq not found\n' >&2; return 1; }
  fi
  command -v gh >/dev/null 2>&1 || { printf 'wt: gh (GitHub CLI) not found\n' >&2; return 1; }
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
    || { printf 'wt: not inside a git repo\n' >&2; return 1; }

  local proj label title pr_json number state draft
  proj="${PWD##*/}"

  pr_json=$(gh pr view --json number,state,isDraft -q '[.number,.state,.isDraft]|@tsv' 2>/dev/null)
  if [ -z "$pr_json" ]; then
    _wt_set_tab_title "Code: $proj"
    printf 'wt: no PR found for this branch; title reset\n'
    return 0
  fi

  IFS=$'\t' read -r number state draft <<<"$pr_json"
  case "$state" in
    MERGED) label="PR #$number merged" ;;
    CLOSED) label="Code" ;;
    *)
      if [ "$draft" = "true" ]; then
        label="PR #$number draft"
      else
        label="PR #$number"
      fi
      ;;
  esac
  title="$label: $proj"
  _wt_set_tab_title "$title"
  printf 'wt: tab title -> %s\n' "$title"
}

wt() {
  local sub="$1" container here rc
  case "$sub" in
    list|ls)
      shift
      container=$(_wt_container) \
        || { printf 'wt: not inside a wtm-managed repo\n' >&2; return 1; }
      local only_merged="" larg
      for larg in "$@"; do
        [ "$larg" = "--merged" ] && only_merged=merged
      done
      _wt_list "$container" "$only_merged"
      ;;
    delete|rm)
      shift
      container=$(_wt_container) \
        || { printf 'wt: not inside a wtm-managed repo\n' >&2; return 1; }

      # Pull out the worktree name and the flags. --force skips the branch/path
      # safety check, breaks any lock, and force-deletes; --merged deletes every
      # worktree whose PR has merged instead of a single named one.
      local force=0 merged=0 name="" arg
      for arg in "$@"; do
        case "$arg" in
          --force|-f) force=1 ;;
          --merged) merged=1 ;;
          -*) ;;
          *) [ -z "$name" ] && name="$arg" ;;
        esac
      done

      if [ "$merged" -eq 1 ]; then
        _wt_delete_merged "$container" "$force"
        return $?
      fi

      if [ -z "$name" ]; then printf 'wt: delete requires a worktree name (or --merged)\n' >&2; return 1; fi
      here="$PWD"
      _wt_delete_one "$container" "$name" "$force"
      rc=$?
      # If we just deleted the worktree we were standing in, step out to the
      # container so we're not left in a phantom directory.
      [ -d "$here" ] || cd "$container"
      return $rc
      ;;
    pr)
      shift
      _wt_pr_title "$@"
      ;;
    build)
      shift
      local ticket="" skip=0 barg
      for barg in "$@"; do
        if [ "$skip" = 1 ]; then skip=0; continue; fi
        case "$barg" in
          --model|--permission-mode) skip=1 ;;
          -*) ;;
          *) ticket="$barg"; break ;;
        esac
      done
      if [ -z "$ticket" ]; then printf 'wt: build requires a Jira ticket\n' >&2; return 1; fi
      _wt_go "$@" --plan "$ticket"
      ;;
    ""|-h|--help|help)
      cat <<'EOF'
wt — git worktree helper (wraps wtm)

  wt <name> [base] [--model <m>] [--permission-mode <p>]
                     Go to worktree <name>; create or check it out if missing.
                     New worktrees are created from <base> if given, else
                     "main" — unless run from inside a worktree, in which
                     case that worktree's branch is offered first (declining
                     falls back to offering "main"). Activates .venv/.env and
                     opens the Code tab (Rex or kitty). --model <m> and
                     --permission-mode <p> pass through to the claude pane;
                     permission-mode defaults to "auto".
  wt <name> ... --prompt <text>
                     In Rex, also prefill claude's input box, unsubmitted,
                     with <text>.
  wt build <ticket> [base] [--model <m>] [--permission-mode <p>]
                     Same as `wt <ticket>`, but (in Rex) nvim opens the plan
                     at plans/<ticket>* and claude's input box is prefilled,
                     unsubmitted, with "Implement the plan at <plan path>".
  wt list [--merged] Table of every worktree: directory, lock flag, branch,
                     last commit date, the branch's PR (green open, gray
                     draft, purple merged/closed) and the commit subject,
                     ordered by last commit, newest first. --merged lists
                     only worktrees whose PR has merged.
  wt delete <name> [-f|--force]
  wt delete --merged [-f|--force]
                     Delete a worktree and its matching local branch.
                     Refuses on a branch/path mismatch, or if the worktree
                     is locked; -f/--force skips the check, unlocks, and
                     force-deletes. --merged deletes every worktree whose PR
                     has merged, after showing them and confirming.
  wt pr              Check gh for a PR on the current branch and update the
                     current tab's title to reflect it, replacing the
                     "Code:" label (e.g. "PR #123: myproject"), noting
                     draft/merged state. Resets to the bare title if there's
                     no PR.
EOF
      ;;
    *)
      _wt_go "$@"
      ;;
  esac
}

# Auto-activate .venv/.env when an interactive shell starts inside a worktree.
# This is what gives every code-view pane (and any shell opened in a worktree)
# the venv + env, even though the shell rc rebuilds PATH on startup.
wt_autoactivate() {
  case $- in *i*) ;; *) return 0 ;; esac
  [ "${WT_AUTO_ACTIVATE:-1}" = 1 ] || return 0
  _wt_container >/dev/null 2>&1 || return 0                       # in a wtm repo?
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0 # a worktree, not the bare root
  _wt_activate
}

# ---- completion --------------------------------------------------------------
if [ -n "$BASH_VERSION" ]; then
  _wt_complete_bash() {
    local cur="${COMP_WORDS[COMP_CWORD]}" container names
    [ "$COMP_CWORD" -eq 1 ] || return 0
    names="list delete pr build"
    container=$(_wt_container 2>/dev/null)
    if [ -n "$container" ]; then
      names="$names $(_wt_paths "$container" | sed "s#^$container/##")"
    fi
    COMPREPLY=( $(compgen -W "$names" -- "$cur") )
  }
  complete -F _wt_complete_bash wt
elif [ -n "$ZSH_VERSION" ]; then
  # Wrapped in eval so bash never parses the zsh-only syntax below.
  eval '
    _wt() {
      if (( CURRENT == 2 )); then
        local container; container=$(_wt_container 2>/dev/null)
        local -a names
        if [[ -n "$container" ]]; then
          names=(${(f)"$(_wt_paths "$container" | sed "s#^$container/##")"})
        fi
        _alternative "commands:command:(list delete pr build)" "worktrees:worktree:(${names})"
      fi
    }
    (( $+functions[compdef] )) && compdef _wt wt
  '
fi
