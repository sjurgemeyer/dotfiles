# prreview in Rex: design

A design for moving prreview from an fzf picker you have to remember to run
into something Rex shows you on its own: PRs that need you appear in the
sidebar, in Cmd+J and in Cmd+K, the same way agents that need you do.

## What exists today

**prreview** (`cli/prreview.sh` + `cli/prreview/`)

- An fzf picker with 7 filters (All, My PRs, My Approved, All Approved,
  Others', Drafts, My Drafts) cycled with Ctrl+F. Each filter is an fzf query
  that matches Nerd Font glyphs and the GitHub login in the rendered row.
- `prreview-fetch.sh` lists every subscribed repo, then runs `gh pr list` per
  repo, then per PR one GraphQL call for unresolved threads and one REST call
  per base branch to check whether the PR is behind. That is N repos + M PRs
  of API calls, which is why a refresh takes 10–20 s.
- The cache is already-colored TSV (`~/.cache/prreview/list.tsv`). Background
  refresh uses a lock dir. New data only shows up on the next keypress after
  the background refresh finishes.
- Enter opens the PR in the browser. That is the only action.

**Rex pieces you've already built**

| Piece | What it gives this design |
| --- | --- |
| `pick_session` (Cmd+K) | `rex.ui.pick` with status dots in `detail`, ordered by urgency. The model for the PR picker. |
| `next_agent` (Cmd+J) | Walks every pane's OSC 7501 records, honoring the Mac app's "seen" receipts. Anything that reports status in a pane gets into this flow for free. |
| `rex-status.zsh` / `rexrun` | The OSC 7501 emitter (`_rex_status_emit`), ready to reuse from shell. |
| `open_link` | A picker in a floating layer over the current window. |
| `worktree.lua` + `wt` | One session per worktree. `wt <branch>` already checks out a remote branch and opens the Code tab (nvim / claude / terminal). |
| `env.lua` | `env.exec` / `env.zsh_terminal` so actions see Homebrew's `gh` and `jq`. |

**Rex capabilities that matter here**

- `rex.ui.pick`: title, subtitle, `detail`, an icon, up to 2,000 items,
  `multiple`. No colors and no custom keys, so filters can't be cycled with a
  key inside the picker.
- OSC 7501 **child records**: one terminal can report up to 256 records with
  ids like `pr/anvil/1234`, each with its own state, title and message.
- `rex.exec.start{ detach = true }` from an action, to start a background
  refresh without blocking.
- Timers (`rex.every`) and `rex.on` only work in `rex do` scripts, not in
  `init.lua`. So polling has to live in a long-running process, not the config.

## The design in one picture

```
            ┌──────────────────────── prreview-sync ─────────────────────────┐
GitHub ───▶ │ one GraphQL search  →  prs.json (structured, with "bucket")    │
            └───────────────┬───────────────────────────┬────────────────────┘
                            │                           │
        ┌───────────────────▼─────────┐     ┌───────────▼───────────────────────┐
        │ "PRs" tab (prreview watch)  │     │ Cmd+O P  pr_inbox action          │
        │  • fzf list, auto-reloads   │     │  • rex.ui.pick over prs.json      │
        │  • OSC 7501 records per PR  │     │  • then: open / review / claude   │
        └───────────────┬─────────────┘     └───────────────────────────────────┘
                        │ status records
          ┌─────────────▼──────────────┐
          │ sidebar · Cmd+J · Cmd+K    │   (no changes needed to those)
          └────────────────────────────┘
```

There are three parts: a data layer that both front ends read, a status-reporting
tab that feeds the attention system you already have, and a palette action
for jumping to a PR and acting on it.

## Part 1: data layer (`prreview-sync`)

Replace the per-repo loop with one GraphQL query (or two or three) and write
structured JSON. Render the colored rows from that JSON afterwards.

**Fetch.** GitHub's `search(type: ISSUE)` takes the same qualifiers as the
web search, and returns everything the TSV has today in one round trip per
query:

- `is:open is:pr review-requested:@me`
- `is:open is:pr author:@me`
- `is:open is:pr involves:@me` (for "Others'")

For each PR, `search.graphql` requests `reviewDecision`, `isDraft`,
`mergeable`, the last commit's `statusCheckRollup { state }`,
`reviewThreads { isResolved }`, `latestReviews { author state submittedAt }`,
and `baseRefOid` with `baseRef { target { oid } }`. "Behind" is
`mergeable == CONFLICTING` or a base tip that differs from `baseRefOid`, which
removes the per-base-branch REST calls. `mergeStateStatus` is left out because
GitHub computes it per PR: it took 4 s for 50 PRs and timed out on large repos.

The broad "All" view scans `PRREVIEW_REPOS` (or every watched repo) with
`repo:` qualifiers, a few repos per query to stay under search's 256-character
limit. Each scan query keeps its `PRREVIEW_SCAN_LIMIT` (50) most recently
updated PRs, and a failed scan query is skipped rather than failing the sync.
The three personal searches are paginated fully, and if one fails the sync fails.

Measured: a full sync over 63 watched repos takes about 7 s, all queries in
parallel. The personal searches alone take about 1 s.

**Classify.** Give each PR a `bucket`, decided in one place (a jq function),
so the fzf list, the picker and the status records agree:

| Bucket | Rule | Status record |
| --- | --- | --- |
| `review` | My review is requested and I haven't reviewed since the last push | `blocked`, kind `question` |
| `fix` | My PR, and changes requested, or CI failing, or unresolved threads | `error` |
| `ready` | My PR, approved, CI green, not behind | `done` |
| `waiting` | My PR, waiting on others | none (or `idle`) |
| `fyi` | Everything else | none |

**Cache.** Write `~/.cache/prreview/prs.json` atomically, with the existing
lock-dir logic. Keep the TSV renderer as `jq … | awk -f format-rows.awk`, so
the current `prreview` function keeps working unchanged until the new tab
replaces it.

Filters become jq predicates on fields such as `.mine`, `.approved` and `.draft`,
not glyph matching. The 7 fzf filters keep working: ctrl-f
can `reload` with a filter argument, which matches on fields and no longer
depends on the rendered icons.

## Part 2: the "PRs" tab (ambient status)

A long-running `prreview watch` in its own tab, started on demand by an action
and reused afterwards. That tab is what makes PRs show up without you asking.

**What's in the pane.** The same fzf list, but started with `--listen`. A
background poller in the same process runs `prreview-sync` every 2–3 minutes
and then POSTs `reload(...)` to fzf's listen socket, so the list updates
without a keypress. This also fixes the "new data only shows on the next
keypress" limitation.

**What it reports.** After each sync the poller writes OSC 7501 to the pane's
tty, reusing `_rex_status_emit` with an `id`:

- **Root record**: a summary such as `blocked` · "2 reviews requested · 1 PR to fix",
  or `idle` when nothing needs you. This is what the tab spinner, the sidebar
  and Cmd+K's "🔴 needs you" show.
- **Child records** `pr/<repo>/<number>`, one for each PR in `review`, `fix` or `ready`,
  with `title` = "PR#1234 anvil" and `msg` = the PR title. The sidebar can group
  them, and you can read them back through `program_status` (see Part 3).
- A PR that leaves those buckets gets `state=clear` for its id.

**One rule matters: only emit when something changed.** Your Cmd+J "seen"
logic compares the Mac app's receipt time with each record's `updated_at`.
Re-sending an identical record every poll gives it a new `updated_at`, so
`done` and `error` PRs would come back as unread every 3 minutes. Keep the last
emitted `state|msg` per id in a file next to the cache, and write only the
ids whose value changed.

**What you get with no changes to `init.lua`:**

- The PRs tab gets a spinner or blocked badge like an agent tab.
- Cmd+J lands on it when a review is requested (`blocked` ranks first, never
  auto-dismissed) or when your PR is ready or broken (`done` / `error`,
  dismissed once you've looked).
- Cmd+K shows the session with "🔴 needs you" and "N needs you".

**Where the tab lives.** A `pr_dashboard` action (say Cmd+O Shift+P) focuses
the tab labelled `PRs` if one exists in any session, and otherwise creates
it with `env.zsh_terminal({ "prreview", "watch" })` in its own `prs` session,
so Cmd+K lists PRs as their own row. Optionally, report an OSC 7577 resume
record so Rex restarts the watcher after a restart (a resume rule for
`prreview watch` in `init.lua`).

**Choice: blocked vs done for review requests.** `blocked` keeps nagging until
the request goes away, which suits reviews you owe. If that's too loud, use
`done` for new requests (dismissed once seen) and escalate to `blocked` when a
request is more than N hours old. Start with `blocked` and see how it feels.

## Part 3: `pr_inbox` palette action (Cmd+O P)

A native picker for jumping to a PR from anywhere without switching tabs,
following the pattern of `pick_session`.

**First pick: the PR list.** Read `prs.json` (instant). If it's older than 5
minutes, start `prreview-sync` with `rex.exec.start{ detach = true }` and
show the cached data anyway. Each item:

- `title`: `PR#1234 Add backfill for orders [EDP-854]`
- `subtitle`: `anvil · alice · updated 3h ago` (the palette filters on this
  too, so typing a repo or an author narrows the list)
- `detail`: the bucket as a dot, the same vocabulary as Cmd+K:
  🔴 review requested · 🟠 needs a fix · 🔵 ready to merge · ⚪ waiting · 📝 draft
- `icon`: `branch`
- Order: `review` → `fix` → `ready` → `waiting` → `fyi`, newest first in each.

`rex.ui.pick` can't cycle filters with Ctrl+F, so a scope argument does that job:
`pr_inbox` takes `scope = "mine" | "review" | "all"` (default: everything that
needs you, then the rest). Bind the common scopes as key sequences
(`cmd+o>p`, `cmd+o>shift+p`) or add a first row "Show all PRs…" that re-opens
the picker unfiltered.

**Second pick: what to do with it.**

| Choice | Does |
| --- | --- |
| Open in browser | `rex open <url>`, which works from any host |
| Review in a worktree session | Finds the local wtm container for the repo (the same lookup `rex-wt-paths` uses), then reuses `worktree.lua`'s path: a session named `pr-<number>` whose first tab runs `wt <headRefName>`. If that session already exists, it jumps there. |
| Review with Claude | As above, then types `/code-review <number>` into the Code tab's claude pane (`input` with a paste + enter, as `wt build` does) |
| Show in floating pane | `session.new_layer` running `gh pr view <url> --comments \| less -R`, like `open_link` |
| Copy URL / branch | `pbcopy` through `rex.exec` |

"Review in a worktree session" connects this to the rest of your setup: the
review gets its own session, Cmd+K lists it, and the Claude pane's status
feeds Cmd+J from then on.

## What I'd leave out

- **A `rex do` daemon in place of the tab.** It could poll with `rex.every` and
  set a window label like "PRs (3)", but a script can't create OSC 7501 records
  for a pane, so it would bypass the Cmd+J and Cmd+K integration.
- **Changes to `next_agent` and `pick_session`.** The status records reach them
  with no changes. One optional later tweak: when Cmd+J lands on the PRs tab, read
  its child records and open `pr_inbox` filtered to them, not just focus the
  tab.
- **Desktop notifications.** Rex may add push from status records later (its
  docs mention it). Building our own now would duplicate that.

## What was built

| Piece | Where |
| --- | --- |
| Sync to `prs.json`, with the refresh lock | `cli/prreview/prreview-sync.sh`, `search.graphql`, `normalize.jq` |
| Picker and PRs tab (`prreview`, `prreview watch`) | `cli/prreview/prreview`; `cli/prreview.sh` is now a thin wrapper |
| Status records, sent only when they change | `cli/prreview/prreview-status.sh`, `status.jq` |
| `pr_inbox` (Cmd+P P, with M, O, D, A for narrower lists) and `pr_dashboard` (Cmd+P Shift+P) | `.config/rex/prreview.lua` |
| Worktree sessions opened from other modules | `.config/rex/worktree.lua` returns `open` and `go_to` |
| Prefilled Claude prompt | `wt <name> --prompt <text>` |
| Finding the local clone of a GitHub repo | `rex-wt-paths repo OWNER/NAME` |

Where it differs from the plan above:

- **Picker keys.** In Rex, the picker's enter opens the PR in the browser and
  ctrl-a opens the PR actions. In the PRs tab, enter opens the actions and
  ctrl-o opens the browser. Esc in the PRs tab clears the query, so the tab
  doesn't close by accident.
- **Picker lists.** The palette can't take a Ctrl+F binding, so each of the
  CLI's useful filters has its own key after Cmd+P: P for all open PRs, M for
  mine, O for others', D for my drafts and A for my approved PRs. Mine and
  others' leave drafts out, as the CLI filters do. Rows put the repo, number,
  age and build, approval, thread and conflict marks on the second line, since
  the palette's width is fixed.
- **Actions from the PRs tab need Remote Control.** Enter in the tab runs
  `rex do pr_inbox url=…`. The palette prompt works without Remote Control,
  but switching the app to a new review session from `rex do` needs Remote
  Control on (Settings → General). Without it, the session is still created
  and made active on the server, and the app stays where it is. From Cmd+P P
  the switch works either way.
- **Review with Claude** uses the worktree session and prefills
  `/code-review <number>` when the repo is a wtm container. For a plain clone
  or a fork PR, it opens Claude in a new tab in the clone with the prompt
  already submitted.
- **Cmd+J and the PRs tab.** Review requests are blocked records, which Cmd+J
  normally counts as needing you until they clear. For prreview's records it
  counts them only until you look at the tab, and again when one changes, and
  Cmd+J moves on to other panes when the only one needing you is the one
  you're on.
- **Not built:** the OSC 7577 resume record (it needs the terminal's signed
  token handshake; Cmd+P Shift+P reopens the tab instead), the Cmd+J tweak
  that opens the picker on the PRs tab, and escalating old review requests.

## Decisions

- **Team review requests count.** Use `review-requested:@me`, which includes
  requests to teams you're on, not `user-review-requested:@me`.
- **Keep the "Others'" view.** The `involves:@me` query stays in the sync.
- **The PRs tab gets its own `prs` session**, so it has its own row in Cmd+K.
