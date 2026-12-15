#!/bin/sh
# Prints the program status reports (OSC 7501) that bring the PRs tab's records
# up to date with <cache-dir>/prs.json (see status.jq), and records what it
# reported in <emitted-file>.
#
# Only records whose state or text changed are reported, and PRs that no longer
# need you are cleared. Rex stamps a record with the time of its last report,
# and Cmd+J treats a done or error record as unread until you've looked at it
# after that time, so reporting an unchanged record again would bring it back.
# Start with an empty <emitted-file> for a new terminal, which has no records.
#
# Usage: prreview-status.sh <cache-dir> <emitted-file> > /dev/tty
cache_dir="$1"
emitted="$2"
prreview_dir="$HOME/projects/dotfiles/cli/prreview"

[ -s "$cache_dir/prs.json" ] || exit 0
touch "$emitted"
desired=$(mktemp) || exit 1
trap 'rm -f "$desired"' EXIT
jq -r -f "$prreview_dir/status.jq" "$cache_dir/prs.json" > "$desired" || exit 1

b64() { printf '%s' "$1" | base64 | tr -d '\n'; }

report() {
  id="$1" state="$2" kind="$3" title="$4" msg="$5"
  body="state=$state:app=prreview"
  [ "$id" != "-" ] && body="$body:id=$id"
  [ -n "$kind" ] && body="$body:kind=$kind"
  [ -n "$title" ] && body="$body:title=$(b64 "$title")"
  [ -n "$msg" ] && body="$body:msg=$(b64 "$msg")"
  printf '\033]7501;%s\033\\' "$body"
}

us=$(printf '\037')

# Clear the records that are no longer wanted.
cut -d "$us" -f1 "$emitted" | while IFS= read -r id; do
  [ -n "$id" ] || continue
  if ! cut -d "$us" -f1 "$desired" | grep -qxF -- "$id"; then
    if [ "$id" = "-" ]; then report "-" idle "" "PRs" "No PRs need you"
    else printf '\033]7501;state=clear:id=%s\033\\' "$id"
    fi
  fi
done

# Report the records that are new or changed.
while IFS="$us" read -r id state kind title msg; do
  [ -n "$id" ] || continue
  line=$(printf "%s$us%s$us%s$us%s$us%s" "$id" "$state" "$kind" "$title" "$msg")
  grep -qxF -- "$line" "$emitted" || report "$id" "$state" "$kind" "$title" "$msg"
done < "$desired"

cp "$desired" "$emitted"
