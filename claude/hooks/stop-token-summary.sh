#!/bin/bash
# Writes per-response token usage to a temp file for the status line to display
input=$(cat)
transcript=$(echo "$input" | jq -r '.transcript_path // empty')
[ -z "$transcript" ] && exit 0
[ ! -f "$transcript" ] && exit 0

usage=$(python3 -c "
import json
lines = []
with open('$transcript') as f:
    for line in f:
        line = line.strip()
        if line:
            try: lines.append(json.loads(line))
            except: pass
for entry in reversed(lines):
    if entry.get('type') == 'assistant':
        u = entry.get('message', {}).get('usage', {})
        if u:
            inp = u.get('input_tokens', 0)
            cr  = u.get('cache_read_input_tokens', 0)
            cc  = u.get('cache_creation_input_tokens', 0)
            out = u.get('output_tokens', 0)
            print(f'{inp},{cr},{cc},{out}')
            break
" 2>/dev/null)

[ -z "$usage" ] && exit 0

echo "$usage" > /tmp/claude-last-tokens.txt
