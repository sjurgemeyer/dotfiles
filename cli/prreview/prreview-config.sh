#!/bin/sh
# Loads prreview configuration into PRREVIEW_* variables, creating a default
# config file on first run. Must be sourced, not executed:
#   . "$HOME/projects/dotfiles/cli/prreview/prreview-config.sh"
PRREVIEW_CONF_DIR="$HOME/.config/prreview"
PRREVIEW_CONF_FILE="$PRREVIEW_CONF_DIR/prreview.conf"

if [ ! -f "$PRREVIEW_CONF_FILE" ]; then
  mkdir -p "$PRREVIEW_CONF_DIR"
  default_user=$(gh api user --jq .login 2>/dev/null)
  cat > "$PRREVIEW_CONF_FILE" <<EOF
# prreview configuration

# GitHub username, used to match your own PRs for the "My PRs" filter.
PRREVIEW_GITHUB_USER="${default_user}"

# Repos to search, as "owner/repo", space-separated. Leave empty to
# auto-discover via \`gh api user/subscriptions\` (everything you're watching).
PRREVIEW_REPOS=""

# Whether to list every open PR in those repos, as well as the PRs that
# involve you (review requested, authored, commented, mentioned), which are
# always listed. Each scan query keeps its PRREVIEW_SCAN_LIMIT most recently
# updated PRs.
PRREVIEW_SCAN=true
PRREVIEW_SCAN_LIMIT=50

# Which status icons to show in the STATUS column.
PRREVIEW_SHOW_BUILD=true
PRREVIEW_SHOW_APPROVAL=true
PRREVIEW_SHOW_UPTODATE=true
PRREVIEW_SHOW_UNRESOLVED=true

# Base URL for linking Jira ticket references found in PR titles, e.g.
# "[EDP-854]" links to "\$PRREVIEW_JIRA_URL/EDP-854". Leave empty to disable.
PRREVIEW_JIRA_URL=""
EOF
fi

# Defaults if the config file omits a setting.
PRREVIEW_GITHUB_USER=""
PRREVIEW_REPOS=""
PRREVIEW_SCAN=true
PRREVIEW_SCAN_LIMIT=50
PRREVIEW_SHOW_BUILD=true
PRREVIEW_SHOW_APPROVAL=true
PRREVIEW_SHOW_UPTODATE=true
PRREVIEW_SHOW_UNRESOLVED=true
PRREVIEW_JIRA_URL=""

# shellcheck disable=SC1090
. "$PRREVIEW_CONF_FILE"

# The REPO column's width: $2 when it's a number, otherwise the longest repo
# name in the cache $1, at most 35.
prreview_repo_width() {
  case "$2" in ''|*[!0-9]*) ;; *) echo "$2"; return ;; esac
  w=$(jq '[.[].repo_name | length] | max // 4' "$1/prs.json" 2>/dev/null)
  case "$w" in ''|*[!0-9]*) w=20 ;; esac
  [ "$w" -lt 4 ] && w=4
  [ "$w" -gt 35 ] && w=35
  echo "$w"
}

# The DESCRIPTION column's width: $5 when it's a number, otherwise what the
# window leaves after the other four columns ($1-$4), the two-space gaps
# between them, and fzf's pointer and scrollbar. fzf sets FZF_COLUMNS for the
# commands it runs.
prreview_title_width() {
  case "$5" in ''|*[!0-9]*) ;; *) echo "$5"; return ;; esac
  cols="${FZF_COLUMNS:-$(tput cols 2>/dev/null)}"
  case "$cols" in ''|*[!0-9]*) cols=120 ;; esac
  w=$((cols - $1 - $2 - $3 - $4 - 11))
  [ "$w" -lt 20 ] && w=20
  echo "$w"
}
