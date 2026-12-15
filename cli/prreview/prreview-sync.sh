#!/bin/sh
# Fetches open PRs from GitHub and writes them to <cache-dir>/prs.json, one
# record per PR (see normalize.jq for the fields and the bucket rules), then
# stamps <cache-dir>/last_updated. The cache is replaced atomically and left
# alone when a fetch fails.
#
# The PRs come from GitHub's search, so a whole refresh is a handful of
# GraphQL calls run in parallel:
#   - review-requested:@me, author:@me and involves:@me, every page
#   - the scanned repos (PRREVIEW_REPOS, or every watched repo when that is
#     empty), a few repos per query to stay under the search API's 256-character
#     limit, keeping each query's PRREVIEW_SCAN_LIMIT most recently updated PRs
# A failed personal search fails the sync. A failed scan query is reported on
# stderr and skipped, so one oversized public repo can't hold up the rest.
#
# Only one sync runs at a time, guarded by <cache-dir>/refresh.lock (the
# picker's spinner watches it too). When another sync holds the lock, this one
# exits 0 at once, or with --wait, once that sync finishes. A lock older than
# two minutes is taken to be left over from a killed sync and cleared.
#
# Usage: prreview-sync.sh [--wait] <cache-dir>
wait_for_other=
if [ "$1" = "--wait" ]; then wait_for_other=1; shift; fi
cache_dir="${1:?usage: prreview-sync.sh [--wait] <cache-dir>}"
prreview_dir="$HOME/projects/dotfiles/cli/prreview"
. "$prreview_dir/prreview-config.sh"

query_file="$prreview_dir/search.graphql"
base="is:open is:pr archived:false"
max_query=256

me="$PRREVIEW_GITHUB_USER"
[ -n "$me" ] || me=$(gh api user --jq .login) || exit 1

mkdir -p "$cache_dir"
lock_dir="$cache_dir/refresh.lock"

lock_age() {
  lock_mtime=$(stat -f %m "$lock_dir" 2>/dev/null || stat -c %Y "$lock_dir" 2>/dev/null || echo 0)
  echo $(( $(date +%s) - lock_mtime ))
}

[ -d "$lock_dir" ] && [ "$(lock_age)" -gt 120 ] && rmdir "$lock_dir" 2>/dev/null
if ! mkdir "$lock_dir" 2>/dev/null; then
  if [ -n "$wait_for_other" ]; then
    while [ -d "$lock_dir" ] && [ "$(lock_age)" -le 120 ]; do sleep 1; done
  fi
  exit 0
fi

work=$(mktemp -d) || { rmdir "$lock_dir"; exit 1; }
trap 'rm -rf "$work"; rmdir "$lock_dir" 2>/dev/null' EXIT

# search <name> <src> <query> [paginate]: runs one search in the background,
# writing {src, pr} lines to $work/<name>.out and its exit status to
# $work/<name>.rc.
search() {
  name="$1" src="$2" q="$3" paginate="$4"
  (
    if [ -n "$paginate" ]; then
      gh api graphql --paginate -F query=@"$query_file" -f q="$q" \
        --jq ".data.search.nodes[] | {src: \"$src\", pr: .}"
    else
      gh api graphql -F query=@"$query_file" -F first="$PRREVIEW_SCAN_LIMIT" -f q="$q" \
        --jq ".data.search.nodes[] | {src: \"$src\", pr: .}"
    fi > "$work/$name.out" 2> "$work/$name.err"
    echo $? > "$work/$name.rc"
  ) &
}

search p-review  review   "$base review-requested:@me" paginate
search p-author  author   "$base author:@me" paginate
search p-involve involves "$base involves:@me" paginate

if [ "$PRREVIEW_SCAN" = "true" ]; then
  if [ -n "$PRREVIEW_REPOS" ]; then
    printf '%s\n' $PRREVIEW_REPOS
  else
    gh api --paginate user/subscriptions --jq '.[].full_name'
  fi > "$work/repos" || { echo "prreview-sync: couldn't list repos" >&2; exit 1; }

  chunk=0
  q="$base sort:updated-desc"
  while read -r repo; do
    [ -n "$repo" ] || continue
    next="$q repo:$repo"
    if [ ${#next} -gt $max_query ] && [ "$q" != "$base sort:updated-desc" ]; then
      search "s-$chunk" scan "$q"
      chunk=$((chunk + 1))
      next="$base sort:updated-desc repo:$repo"
    fi
    q="$next"
  done < "$work/repos"
  [ "$q" != "$base sort:updated-desc" ] && search "s-$chunk" scan "$q"
fi

wait

for rc in "$work"/*.rc; do
  name=$(basename "$rc" .rc)
  [ "$(cat "$rc")" = 0 ] && continue
  case "$name" in
    p-*)
      echo "prreview-sync: search $name failed: $(head -c 300 "$work/$name.err")" >&2
      exit 1
      ;;
    *)
      echo "prreview-sync: skipped scan query $name: $(head -c 300 "$work/$name.err")" >&2
      rm -f "$work/$name.out"
      ;;
  esac
done

tmp_file=$(mktemp "$cache_dir/prs.json.XXXXXX") || exit 1
if cat "$work"/*.out | jq -s --arg me "$me" -f "$prreview_dir/normalize.jq" > "$tmp_file"; then
  mv "$tmp_file" "$cache_dir/prs.json"
  date '+%Y-%m-%d %H:%M:%S' > "$cache_dir/last_updated"
else
  rm -f "$tmp_file"
  exit 1
fi
