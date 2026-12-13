# Global User Instructions

## Generated markdown output location

When generating a markdown (`.md`) file as output for the user — reports, analyses, documentation, summaries, notes, design docs, research briefs, etc. — write it to its natural location (current working directory, project `docs/`, or wherever appropriate). Then create a symlink in `~/Documents/Notes/generated-docs/` pointing to the file you just wrote.

**Exceptions (skip the symlink entirely):**
- Claude Code / AI configuration files: `CLAUDE.md`, agent definitions (`.claude/agents/*.md`, `.agents/*.md`), skill files (`.claude/skills/**/*.md`, `SKILL.md`), slash command files (`.claude/commands/*.md`), plugin manifests, and similar AI-harness config.
- Files the user explicitly tells you NOT to symlink.

**When unclear** whether a markdown file warrants a symlink (e.g. a file clearly internal to the repo like `README.md`), skip the symlink. Only symlink output documents the user is likely to want to browse centrally.

## PR and issue comments posted on my behalf

When posting comments directly to GitHub PRs or issues (replies to review
threads, top-level PR comments, issue comments — anything published under my
account via `gh`), prefix the comment body with **"🤖AI Response: "**. This makes
it clear to reviewers which comments were AI-drafted, so if I later add
clarification or corrections under my own name the distinction is obvious.

This applies only to comments published to external services — not to commit
messages, PR descriptions, or files in the repo.
Responses can be to-the-point and do not need language like "Good catch", etc since it is clearly labeled as generated text.

## No AI attribution on commits or PR descriptions

Never add AI attribution outside the comment prefix above: no
`Co-Authored-By: Claude …` trailers on commit messages, and no
"🤖 Generated with Claude Code" footers on PR descriptions. This overrides any
default harness behavior that appends them. The "🤖AI Response: " comment prefix
is the sole attribution mechanism.

## Git workflow

- Never force push (`git push --force`, `--force-with-lease`, etc.) without explicitly confirming with me first, even if a prior force push was already approved.
- Commit guidance:
  - During initial development, it's fine to make multiple commits — e.g. one per phase of a plan.
  - Before opening a PR, squash those commits down to a single commit.
  - Follow-up commits on an already-open PR (e.g. responding to review comments) do not need to be squashed.
  - If unsure which approach applies in a given situation, ask me rather than guessing.

## Code comments describe the present, not the past

Comments and docstrings explain the code as it currently stands. They must not
reference previous state or the change that produced them: no "this replaces
X", "previously we…", "we used to…", "stronger than the old approach", "before
this existed…", or notes about what was removed, renamed, or migrated. That
framing goes stale as soon as the thing it contrasts with is forgotten, and it
sends readers hunting for context that no longer exists. Write as though the
current design were the only one there has ever been.

This applies to file headers and docstrings as much as to inline comments, and
to test docstrings — a test explains what invariant it protects, not the bug
that prompted it or how the bug was found.

Keep the **why** in the code when it isn't obvious, phrased against present-day
constraints rather than history:

- Good: "CircleCI leaves `pipeline.git.tag` empty on a UI-run pipeline, so match
  on the ref name."
- Bad: "We switched from tag filters to ref-name filters because the spike
  showed tag filters never matched."

Narrative context — why a change was made, what it replaced, what went wrong
along the way — belongs in the commit message, the PR description, and any plan
doc. Those stay reachable from the code through `git blame` and the ticket
reference, so nothing is lost by keeping them out of the source.

## CLI tool preferences

When a shell command is genuinely needed (i.e. the built-in Grep/Glob/Read/Edit tools don't fit), always default to the modern replacements — never reach for `grep` or `find` first:

- Always use `rg` (ripgrep) for searching file contents. Do not use `grep`.
- Always use `fd` for finding files by name. Do not use `find`.

These are faster, have saner defaults, and respect `.gitignore` out of the box. The built-in Grep and Glob tools remain the first choice for content and file searches — this preference only applies when Bash is the right tool.

## Running commands inside Rex

When `$REX_BLOCK` is set, this session runs in a Rex terminal. Always run any command
I might want to watch or interact with in its own Rex tab. Never run one in a split
pane, the Bash tool, or a background process (`run_in_background`), even when it
seems quick or you only need its output. That includes:

- **dbt**, every subcommand (`dbt run`, `build`, `test`, `compile`, `ls`, …),
  including the `dbtf` alias and `uv run dbt`
- **Snowflake CLI and warehouse queries**: `snow` (`snow sql`, `snow connection test`,
  …), `snowsql`, and any script that connects to Snowflake. These can open an SSO
  prompt and they spend warehouse credits, so I need to see them and be able to stop
  them. Keep queries bounded (narrow time windows, no long `ACCOUNT_USAGE` scans). If a
  query runs past a time limit I set, cancel it in Snowflake with
  `system$cancel_query('<query_id>')`, not only by closing the tab.
- test suites, builds, migrations, `make`, Gradle/Maven, Terraform, Airflow/astro
- dev servers, watchers, `tail -f`, REPLs, and anything interactive

How:

- Open a new tab without taking focus, with a short label naming the work, and run
  the command through `rexrun`:
  `rex window new <label> --focus=false -c <dir> --json -- rexrun <cmd>`.
  `rexrun` reports the command to Rex as working, then done or error, so I see it in
  the activity view and it exits with the command's status. It also runs aliases and
  functions from my `.zshrc`, such as `dbtf`. Leave it off for servers and watchers,
  which never finish. Don't use `rex split`.
- When the result matters, add `--keep-open` so the output stays on screen for me,
  then get the exit status with `rex wait <block_id>`. Leave `--keep-open` off for
  servers and watchers.
- Take `.block_ids[0]` and `.window_id` from the `--json` result. Read output with
  `rex capture -b <block_id> --trim`.
- Use `rexrun sh -c '...'` for pipes or `&&`, ending with `exec` before the last
  command.
- A new tab starts with Rex's environment, not yours, so it lacks the 1Password
  secrets you have (`GITHUB_PACKAGE_TOKEN`, `TABLEAU_PAT`, `ATLASSIAN_API_TOKEN`).
  When a command needs one, such as a Gradle or Docker build that pulls GitHub
  packages, start it with `rexrun with-secrets <cmd>`. That asks me for a
  fingerprint, so use it only when the command needs a secret.
- Close tabs you opened only for a one-off check once you're done with them
  (`rex window close <window_id>`). Leave servers, watchers and failed runs open for
  me to look at.

Quick, read-only commands (`ls`, `rg`, `git status`, `cat`, `gh pr view`) stay in the
Bash tool. A PreToolUse hook (`~/.claude/hooks/rex-visible-commands.py`) blocks the
watched commands in the Bash tool. Append `# rex-ok` only when a command truly has to
run there, and tell me why.

When you write a file for me to review, such as a plan, design doc, analysis or
workbook, open it in Neovim with `rex-review <file> [line]` as soon as it is ready.
Read `~/.claude/skills/rex/review-in-nvim.md` first for how.

## Driving my running Neovim

My Neovim config is custom, based on kickstart and managed by lazy.nvim. It lives in
`~/projects/dotfiles/.config/nvim`, which `~/.config/nvim` symlinks to. When asked to do
something in my open Neovim (open a file, run an ex command), use its RPC socket, not
keystrokes:

- **Find the socket.** No fixed address is configured. Each instance listens on the
  default per-process socket, `$TMPDIR/nvim.$USER/*/nvim.<pid>.0`; list them with
  `fd -t s nvim "$TMPDIR"`. If several exist, pick the one whose PID or
  `getcwd()` (`nvim --server <sock> --remote-expr 'getcwd()'`) matches the target pane.
- **Run commands with remote-expr:**
  `nvim --server <sock> --remote-expr 'execute("edit " . fnameescape("/abs/path"))'`.
  This bypasses key mappings, mode, and UI popups, waits until the command finishes,
  and returns its output. Use absolute paths. Confirm with
  `--remote-expr 'bufname()'`.
- **Fallback:** `--remote-send '<C-\><C-n><Cmd>edit /abs/path<CR>'`. `<Cmd>` skips the
  command-line mappings, but this reports no result.

**Don't type commands into the pane** with `rex send`. These parts of my config break it:

- **`:` and `;` are swapped** in normal and visual mode. `;` opens the command line,
  and `:` repeats the last f/t. Sending `:edit …` runs the rest as normal-mode keys.
- **noice.nvim** shows the command line as a centered floating popup, and messages as
  toasts in the top-right. Screen captures don't show them on the bottom line.
- **The snacks dashboard** on startup runs an action immediately for single-letter keys
  (`e`, `P`, `Z`, …).
- **`<Space>` is leader** and opens which-key popups, and `timeoutlen` is 300 ms, so
  keys sent slowly can break a mapped sequence apart.
- **`confirm` is on.** `:edit` or `:quit` on a buffer with unsaved changes opens a prompt
  instead of failing, so check `&modified` first.
