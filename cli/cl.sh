# cl: open Claude Code in a directory.
#   cl <shortcut|path> [claude args...]
# A shortcut name resolves through _cl_dirs; anything else is treated as a path.
# With no argument, Claude opens in the current directory.

typeset -gA _cl_dirs=(
  anvil "$HOME/projects/data-platform-anvil"
  dot   "$HOME/projects/dotfiles"
  notes "$HOME/Documents/Notes/_config"
)

cl() {
  local target="${1:-.}"
  (( $# )) && shift
  local dir="${_cl_dirs[$target]:-$target}"
  if [[ ! -d "$dir" ]]; then
    echo "cl: no such directory or shortcut: $target" >&2
    echo "cl: shortcuts: ${(kj:, :)_cl_dirs}" >&2
    return 1
  fi
  (cd "$dir" && claude "$@")
}

_cl() {
  _alternative \
    "shortcuts:shortcut:(${(k)_cl_dirs})" \
    'directories:directory:_directories'
}
(( $+functions[compdef] )) && compdef _cl cl
