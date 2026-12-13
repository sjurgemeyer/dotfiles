# 1Password secrets, loaded on demand rather than at shell startup.
#
# 1Password asks for a fingerprint once per terminal tab or pane, so loading
# these in every new shell means a prompt for every Neovim or scratch shell.
# Instead:
#
#   secrets            load them into the current shell (secrets -f reloads)
#   with-secrets CMD   load them, then run CMD; cancelling the prompt runs CMD
#                      without them
#   claude             starts through `secrets`, so Claude and the commands it
#                      runs in its Bash tool have them
#
# Sourced by .zshrc and by the with-secrets script.

typeset -gA OP_SECRETS=(
  GITHUB_PACKAGE_TOKEN 'op://Private/github-package-token/credential'
  TABLEAU_PAT          'op://Private/tableau-pat-dev/credential'
  ATLASSIAN_API_TOKEN  'op://Private/atlassian-api-token/credential'
)

secrets() {
  local name force=0
  [[ $1 == -f ]] && force=1
  if (( ! force )); then
    local missing=0
    for name in ${(k)OP_SECRETS}; do [[ -n ${(P)name} ]] || missing=1; done
    (( missing )) || return 0
  fi
  # One `op inject` reads them all in a single round trip to the 1Password app.
  local template="" out line
  for name in ${(k)OP_SECRETS}; do
    template+="$name={{ ${OP_SECRETS[$name]} }}"$'\n'
  done
  if ! out=$(print -rn -- "$template" | op inject 2>/dev/null); then
    print -u2 "secrets: not loaded from 1Password"
    return 1
  fi
  for line in ${(f)out}; do
    [[ $line =~ '^[A-Z_]+=' ]] && export "$line"
  done
  return 0
}

claude() {
  secrets
  command claude "$@"
}
