---
name: cleanup-tabs
description: Close Chrome tabs that are no longer needed (login pages, merged PRs, duplicates, stale Confluence pages, logged-out consoles, anything idle over two weeks) while leaving tab groups and pinned tabs alone. Use when the user runs /cleanup-tabs or asks to clean up, tidy or prune their Chrome tabs.
---

# Clean up Chrome tabs

Do not use the `mcp__claude-in-chrome__*` tools. They only see their own tab group.
Use the bundled script instead. It reads every tab via AppleScript and joins in tab
group and last-active time from Chrome's session file.

```
SCRIPT=~/.claude/skills/cleanup-tabs/scripts/chrome_tabs.py
python3 $SCRIPT list --check-prs > "$SCRATCH/tabs.json"   # JSON: tabs[] with id, url, title, group, pinned, last_active, idle_days, pr_state
python3 $SCRIPT close ID [ID ...]                          # closes by id, logs closed tabs to ~/.cache/cleanup-tabs/
```

Write the JSON to the scratchpad and analyze it with a short Python snippet. Don't dump
all of it into context.

## Rules

Go through them in order. The first rule that matches decides what happens to the tab.

1. **Keep** if `group` is set (any tab group) or `pinned` is true.
2. **Keep** if `in_session_file` is false (just opened, no metadata yet).
3. **Close one-time-use tabs.** Examples:
   - Login, SSO or OAuth pages and callbacks: `login.microsoftonline.com`, `*.okta.com`, `/oauth`, `/saml`, `/sso`, `/signin`, `/login`, `device` code pages, `localhost` auth callbacks.
   - "You have been signed out" or "You can close this window" pages.
   - Zoom, Teams or Webex meeting launcher pages.
   - Download, file-share and redirect landing pages, `chrome://newtab`, `about:blank`, `chrome://whats-new`.
4. **Close merged PRs**, meaning `pr_state` is `MERGED`. Also close `CLOSED` ones. Keep `OPEN` ones, and keep PRs whose state is `unknown`.
5. **Close duplicates.** Compare URLs after dropping the `#fragment` and a trailing `/`. In each set, keep the tab with the newest `last_active` and close the rest. A grouped or pinned copy counts as the keeper. Ungrouped copies of it get closed.
6. **Confluence** (`*.atlassian.net/wiki/...`):
   - Keep it if it's in edit mode. That means a URL containing `/edit-v2/`, `/pages/edit`, `resumedraft.action` or `editpage.action`, or a title starting with "Editing".
   - Otherwise close it if `idle_days` > 7.
7. **Close logged-out or expired service consoles.** This covers Snowflake (`app.snowflake.com`, `*.snowflakecomputing.com`), AWS (`*.console.aws.amazon.com`, `*.awsapps.com`), Datadog (`app.datadoghq.com`) and similar consoles such as Airflow/Astro, Tableau, Okta, Azure and GCP.
   - Close it if the URL or title shows a login, session-expired or signed-out state.
   - Also close it if `idle_days` > 1, since SSO sessions on these expire within a day.
8. **Close anything left with `idle_days` > 14.**
9. Keep everything else.

When a tab doesn't clearly fit a rule, keep it. Leaving a tab open costs less than
closing one the user wanted.

## Run

1. List the tabs and classify them using the rules.
2. Close all the matched tabs with one `close` call. The user asked for cleanup, so
   don't ask for confirmation first. If the user passed `dry-run` as an argument, skip
   this step and only report.
3. Report in this format:
   - The totals: open before, closed, kept.
   - The closed tabs grouped by rule, one line each with the title, shortened.
   - Any tabs you weren't sure about and kept.
   - The path to the closed-tabs log, which has every URL in case one needs reopening.
     Mention that Cmd+Shift+T in Chrome also restores recently closed tabs.
