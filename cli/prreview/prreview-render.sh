#!/bin/sh
# Prints <cache-dir>/prs.json as prreview's colored fzf rows, most recently
# updated first.
# Usage: prreview-render.sh <cache-dir> <w-updated> <w-repo> <w-status> <w-submitter> <w-title>
cache_dir="$1"
prreview_dir="$HOME/projects/dotfiles/cli/prreview"
. "$prreview_dir/prreview-config.sh"

w_upd="${2:-16}"
w_repo="${3:-35}"
w_status="${4:-8}"
w_sub="${5:-18}"
w_title="${6:-60}"

[ -s "$cache_dir/prs.json" ] || exit 0

jq -r -f "$prreview_dir/rows.jq" "$cache_dir/prs.json" | \
  awk -F'\t' -v w_upd="$w_upd" -v w_repo="$w_repo" -v w_status="$w_status" -v w_sub="$w_sub" -v w_title="$w_title" \
      -v show_build="$PRREVIEW_SHOW_BUILD" -v show_approval="$PRREVIEW_SHOW_APPROVAL" \
      -v show_uptodate="$PRREVIEW_SHOW_UPTODATE" -v show_unresolved="$PRREVIEW_SHOW_UNRESOLVED" \
      -v jira_url="$PRREVIEW_JIRA_URL" \
      -f "$prreview_dir/format-rows.awk"
