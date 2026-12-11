start_time=$(date +%s%N)
# self-correct $SHELL — see .bashrc for why this is needed
export SHELL=/bin/zsh
setopt NO_BEEP
export PROJECT_DIR=$HOME/projects
export DOTFILES_DIR=$PROJECT_DIR/dotfiles
export PATH=/opt/homebrew/bin:$HOME/.rvm/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:/usr/X11/bin:/usr/local/share/npm/bin:/opt/local/bin:/opt/local/sbin:/usr/local/sbin:/usr/local/groovy/bin:/usr/local/mysql/bin:/usr/local/tomcat/bin:/usr/local/scripts:/usr/local/gradle/bin:/usr/local/Cellar/ruby/2.0.0-p247/bin:$HOME/.node/bin:$HOME/app/dasht-2.0.0/bin:/usr/local/Cellar/ctags/5.8_1/bin/:~/Library/Python/3.9/bin:$DOTFILES_DIR/cli/:/usr/local/lib/docker/cli-plugins:/Applications/Docker.app/Contents//Resources/bin/:$HOME/go/bin:/opt/homebrew/Cellar/dateutils/0.4.11/bin/:$PROJECT_DIR/screenpipe-scripts/:/.local/bin:$HOME/.local/bin:/Users/sjurgemeyer/Library/Python/3.9/bin:/opt/homebrew/opt/rustup/bin:/opt/homebrew/opt/trash-cli/bin/:$PATH
setopt auto_cd

#VI/VIM defaults
export EDITOR=nvim
export XDG_CONFIG_HOME=$HOME/.config/

# use better versions of commands
alias cat=bat
alias ls=lsd
alias ll='lsd -la'
alias rm='/opt/homebrew/opt/trash-cli/bin/trash'
alias trash='/opt/homebrew/opt/trash-cli/bin/trash'

alias ping='prettyping --nolegend'
alias top=htop
alias diff=diff-so-fancy
alias python=python3

#VI Mode (set before the fzf/atuin key bindings so they land in the vi keymaps)
bindkey -v

# fzf functions
alias preview="fzf --preview 'bat --color \"always\" {}'"
# add support for ctrl+o to open selected file in VS Code
export FZF_DEFAULT_OPTS="--bind='ctrl-o:execute(code {})+abort' --history=$HOME/.fzf_history"
export FZF_DEFAULT_COMMAND='rg --files'
alias x=exit

fid() {
  local out file key
  IFS=$'\n' out=("$(fzf-tmux --preview="bat {} --color=always" --query="$1" --exit-0 --expect=ctrl-o,ctrl-e)")
  key=$(head -1 <<< "$out")
  file=$(head -2 <<< "$out" | tail -1)
  if [ -n "$file" ]; then
    [ "$key" = ctrl-o ] && open "$file" || ${EDITOR:-vim} "$file"
  fi
}
source <(fzf --zsh)
#end fzf functions

export TABLEAU_SERVICE_ACCOUNT=SA_DE_SNF_TABLEAU_UAT
export ATLASSIAN_EMAIL="sjurgemeyer@ritchiebros.com"
export CONFLUENCE_BASE="https://ritchiebros.atlassian.net"

# 1Password secrets. Each `op read` is a round trip to the 1Password app, so
# zsh-defer runs them one at a time after the first prompt, while the shell is
# idle. Without zsh-defer they load inline.
_op_secret() { export "$1=$(op read "$2")"; }
_op_secrets=(
  GITHUB_PACKAGE_TOKEN 'op://Private/github-package-token/credential'
  TABLEAU_PAT          'op://Private/tableau-pat-dev/credential'
  ATLASSIAN_API_TOKEN  'op://Private/atlassian-api-token/credential'
)
[ -f ~/.zsh/zsh-defer/zsh-defer.plugin.zsh ] && source ~/.zsh/zsh-defer/zsh-defer.plugin.zsh
for _name _ref in "${_op_secrets[@]}"; do
  if (( $+functions[zsh-defer] )); then
    zsh-defer _op_secret "$_name" "$_ref"
  else
    _op_secret "$_name" "$_ref"
  fi
done
unset _name _ref _op_secrets

source $DOTFILES_DIR/cli/json.sh
source $DOTFILES_DIR/cli/prreview.sh
[ -f $DOTFILES_DIR/cli/wt.sh ] && source $DOTFILES_DIR/cli/wt.sh
[ -f $DOTFILES_DIR/cli/adgroups.sh ] && source $DOTFILES_DIR/cli/adgroups.sh

alias serve='python -m SimpleHTTPServer'

################################ Git ###############################
alias gs='git status'
alias ga='git add'
alias gaa='git add --all'
# Work account is the default for gh and for tools that read GITHUB_TOKEN.
# env -u keeps an inherited GITHUB_TOKEN from masking the keyring lookup.
export GITHUB_TOKEN=$(env -u GITHUB_TOKEN gh auth token -u sjurgemeyer_rba)
# ghp — run gh as the personal account (GH_TOKEN overrides GITHUB_TOKEN)
ghp() { GH_TOKEN=$(env -u GITHUB_TOKEN gh auth token -u sjurgemeyer) gh "$@"; }

# gpr — open the current branch's PR if it exists, else GitHub's compare view
gpr() {
  gh pr view --web 2>/dev/null && return
  local branch repo
  branch=$(git branch --show-current) || return
  repo=$(gh repo view --json url -q .url) || return
  open "$repo/compare/main...$branch"
}

###################### Completion ###########################
autoload -Uz compinit
compinit
# cl: open Claude in a directory or shortcut (sourced after compinit for its completion)
[ -f $DOTFILES_DIR/cli/cl.sh ] && source $DOTFILES_DIR/cli/cl.sh
# Cortex CLI completion (disable via /settings in cortex)
[[ -s ~/.zsh/completions/cortex.zsh ]] && source ~/.zsh/completions/cortex.zsh
# Fuzzy matching: case-insensitive, then partial-word, then substring
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' menu no
zstyle ':completion:*:descriptions' format '[%d]'
zstyle ':fzf-tab:complete:cd:*' fzf-preview 'lsd -1 --color=always $realpath'
# fzf-tab must load after compinit and before autosuggestions/syntax-highlighting
[ -f ~/.zsh/fzf-tab/fzf-tab.plugin.zsh ] && source ~/.zsh/fzf-tab/fzf-tab.plugin.zsh

###################### Generic Shell stuff ###########################
alias dot='cd $DOTFILES_DIR'
alias tobash='exec bash'
alias mkdir='mkdir -p' #create intermediate directories
# mkdir and cd
mkcd () { mkdir -p "$@" && cd "$@"; }

# grep for process
function p() {
  ps -el | grep "$@"
}

# Allow for more open files on OSX
ulimit -S -n 10000

# NVM
export NVM_DIR="$HOME/.nvm"
[ -s "/opt/homebrew/opt/nvm/nvm.sh" ] && \. "/opt/homebrew/opt/nvm/nvm.sh"  # This loads nvm
[ -s "/opt/homebrew/opt/nvm/etc/bash_completion.d/nvm" ] && \. "/opt/homebrew/opt/nvm/etc/bash_completion.d/nvm"  # This loads nvm bash_completion

eval "$(zoxide init zsh)"
eval "$(navi widget zsh)"
eval "$(starship init zsh)"

# bun - typescript
# bun completions adds ~ 25ms
#  [ -s "/Users/sjurgemeyer/.bun/_bun" ] && source "/Users/sjurgemeyer/.bun/_bun"
export BUN_INSTALL="$HOME/.bun"
export PATH="$BUN_INSTALL/bin:$PATH"

# SDKMAN - java/gradle/etc. version manager
export SDKMAN_DIR="$HOME/.sdkman"
[ -s "$SDKMAN_DIR/bin/sdkman-init.sh" ] && source "$SDKMAN_DIR/bin/sdkman-init.sh"

#  # pyenv - adds ~200ms
# export PYENV_ROOT="$HOME/.pyenv"
# [[ -d $PYENV_ROOT/bin ]] && export PATH="$PYENV_ROOT/bin:$PATH"
# eval "$(pyenv init - zsh)"

alias afdev='eval "$(aws configure export-credentials --profile dev --format env)" && flowrs run'
alias afqa='eval "$(aws configure export-credentials --profile qa --format env)" && flowrs run'
alias afprod='eval "$(aws configure export-credentials --profile prod --format env)" && flowrs run'

# Change cursor shape for vi modes
function zle-keymap-select {
  if [[ ${KEYMAP} == vicmd ]] || [[ $1 = 'block' ]]; then
    echo -ne '\e[2 q'  # block cursor for normal mode
  elif [[ ${KEYMAP} == main ]] || [[ ${KEYMAP} == viins ]] || [[ $1 = 'beam' ]]; then
    echo -ne '\e[6 q'  # beam cursor for insert mode
  fi
}
zle -N zle-keymap-select

# Start with beam cursor
function zle-line-init {
  echo -ne '\e[6 q'
}
zle -N zle-line-init

# atuin owns ctrl+r (loaded after fzf so its binding wins)
eval "$(atuin init zsh)"

# Inline suggestions and command highlighting; syntax-highlighting must be sourced last
source /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh
source /opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

end_time=$(date +%s%N)
elapsed=$(( (end_time - start_time) / 1000000 ))
echo "Startup time: ${elapsed}ms"

# Auto-activate .venv/.env if this shell started inside a wtm worktree.
# (Placed last so it runs after every PATH modification above.)
type wt_autoactivate >/dev/null 2>&1 && wt_autoactivate
