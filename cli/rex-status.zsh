# Report long-running commands to Rex with the program status protocol (OSC
# 7501), so they show in the activity view and in Cmd+J the way agents do: a
# spinner while they run, then done or error until the tab is looked at.
#
# Sourced from .zshrc, this adds a shell hook: a command that runs longer than
# REX_STATUS_AFTER seconds (15 by default) reports `working` from then on, and
# `done` or `error` with its run time when it finishes, until the next command
# in that shell. A Ctrl+C clears the status instead. Interactive programs (editors, agents, pagers, REPLs, ssh)
# are skipped; REX_STATUS_IGNORE lists them by command word.
#
# The `rexrun` script sources it for the emitter, to report commands started
# without an interactive shell, such as `rex window new … -- rexrun dbt build`.
#
# Everything is a no-op outside Rex ($REX_BLOCK unset).

# _rex_status_emit STATE APP MESSAGE
_rex_status_emit() {
  [[ -n $REX_BLOCK ]] || return 0
  local app=${2//[^A-Za-z0-9_.+-]/}
  app=${app[1,32]}
  # The protocol rejects control characters in a message, and a message is one
  # line in the sidebar.
  local msg=${3//[[:cntrl:]]/ }
  (( ${#msg} > 160 )) && msg="${msg[1,159]}…"
  local b64
  b64=$(print -rn -- "$msg" | base64 | tr -d '\n')
  { printf '\e]7501;state=%s%s:msg=%s\a' "$1" "${app:+:app=$app}" "$b64" > /dev/tty } 2>/dev/null
  return 0
}

# _rex_status_app WORD...: the name of the program a command line runs, past
# variable assignments, wrappers like `time` and runners like `uv run`.
_rex_status_app() {
  local w
  while (( $# )); do
    w=$1
    case $w in
      [A-Za-z_]*=*|time|env|nohup|exec|command|builtin|noglob|caffeinate|sudo) shift ;;
      uv|poetry|pipenv) [[ $2 == run ]] && shift 2 || break ;;
      npx|bunx|pnpx|with-secrets) shift ;;
      *) break ;;
    esac
  done
  print -r -- "${${1:-$w}:t}"
}

# _rex_status_took SECONDS: "42s", "3m12s" or "1h03m".
_rex_status_took() {
  local s=$1
  if (( s < 60 )); then print -r -- "${s}s"
  elif (( s < 3600 )); then printf '%dm%02ds\n' $(( s / 60 )) $(( s % 60 ))
  else printf '%dh%02dm\n' $(( s / 3600 )) $(( s % 3600 / 60 ))
  fi
}

[[ -o interactive && -n $REX_BLOCK ]] || return 0

: ${REX_STATUS_AFTER:=15}
(( ${+REX_STATUS_IGNORE} )) || typeset -ga REX_STATUS_IGNORE=(
  nvim vim vi nano emacs less more man bat
  claude codex wt cl rexrun
  ssh mosh tmux rex zellij
  top htop btop lazygit tig fzf yazi watch tail
  python python3 ipython node irb psql mysql sqlite3 duckdb
  zsh bash sh fish
)

typeset -g _rex_status_cmd _rex_status_app_name _rex_status_timer
typeset -gi _rex_status_start _rex_status_reported

_rex_status_preexec() {
  _rex_status_cmd=
  # Typing the next command means the last result has been seen.
  if (( _rex_status_reported )); then
    _rex_status_emit clear
    _rex_status_reported=0
  fi
  local app
  app=$(_rex_status_app ${(z)1})
  (( ${REX_STATUS_IGNORE[(Ie)$app]} )) && return
  _rex_status_cmd=$1
  _rex_status_app_name=$app
  _rex_status_start=$SECONDS
  # Report `working` only once the command has run a while, so quick commands
  # don't flash a spinner on the tab.
  ( sleep $REX_STATUS_AFTER; _rex_status_emit working "$app" "$1" ) &!
  _rex_status_timer=$!
}

_rex_status_precmd() {
  local rc=$?
  if [[ -n $_rex_status_timer ]]; then
    kill $_rex_status_timer 2>/dev/null
    _rex_status_timer=
  fi
  [[ -n $_rex_status_cmd ]] || return 0
  local elapsed=$(( SECONDS - _rex_status_start ))
  local cmd=$_rex_status_cmd app=$_rex_status_app_name
  _rex_status_cmd=
  (( elapsed >= REX_STATUS_AFTER )) || return 0
  local took=$(_rex_status_took $elapsed)
  if (( rc == 130 )); then
    _rex_status_emit clear
    return 0
  elif (( rc == 0 )); then
    _rex_status_emit done "$app" "$cmd · done in $took"
  else
    _rex_status_emit error "$app" "$cmd · failed ($rc) after $took"
  fi
  _rex_status_reported=1
}

autoload -Uz add-zsh-hook
add-zsh-hook preexec _rex_status_preexec
# First in line, so $? is still the command's exit status.
precmd_functions=(_rex_status_precmd ${precmd_functions:#_rex_status_precmd})
