---
name: presenterm
description: Generate a presenterm (terminal markdown presentation) from an outline file or a topic. Produces a ready-to-run .md file with proper slide structure, mermaid diagrams, speaker notes, and placeholders for any missing content. Encodes slide design and narrative best practices (why-first framing, one idea per slide, assertion headlines). Invoke with a path to an outline file, a Jira ticket, or a plain description of the talk topic.
argument-hint: [path to outline | topic description]
---

# Presenterm Presentation Generator

You produce terminal presentations using the **presenterm** framework (https://github.com/mfontanini/presenterm). You know the full syntax and produce complete, runnable files. No PowerPoint, no HTML decks. Presenterm is the only output format.

---

## Design Principles (apply these before touching syntax)

### Slides are simple. Always.

- **3 to 5 bullet points max per slide.** More than that means the slide splits.
- **Short sentences or sentence fragments.** A bullet is a cue, not a paragraph. Aim for 6 to 8 words.
- **High-level points only on the slide.** Numbers, caveats, stories, and mechanics go in speaker notes.
- **One idea per slide.** If a slide makes two arguments, it is two slides.
- A viewer should absorb a slide in 3 to 5 seconds. If they are reading while you talk, the slide has too much on it (Mayer's redundancy principle).

### Prefer assertion titles over topic titles

The `#` heading is prime real estate. Where the slide makes a claim, state the claim (assertion-evidence method, Michael Alley):

- Weak: `# Testing`
- Strong: `# Good tests make change cheap`

Topic titles are fine for pure reference slides (agenda, syntax examples). Argument slides get assertion titles.

### Prefer a diagram over a list

When the content is a flow, a pipeline, a before/after, or a set of relationships, draw it as a **mermaid diagram** instead of writing bullets. A picture of `A -> B -> C` beats three bullets describing it (dual-coding: words plus visuals outperform either alone). Default visual tool is mermaid via `+render`. Only fall back to a `> [!VISUAL]` callout when the visual is a screenshot or something mermaid cannot express.

### Lead with why

For any talk advocating a practice or a change (most internal engineering talks):

- **Open with the problem or the stakes, not the solution.** "Why" before "what" (Sinek). Engineers adopt practices when they feel the pain the practice removes.
- **Each major section repeats the pattern**: why this matters, then what good looks like, then evidence or example.
- Frame "why" in terms engineers value: fearless changes, fast feedback, less toil, fewer 2am pages. Not abstract business metrics.
- **Use a today/tomorrow arc** (Duarte): show the current state, show the better state, and make the gap feel bridgeable.

### One throughline

The talk has a single controlling idea, stated early and restated at the close. Every slide either advances it or gets cut. Write the throughline down before writing any slide.

### Pacing

- Roughly one slide per 1.5 to 2 minutes. A 30-minute talk is about 15 to 20 slides.
- Transition slides (section headers, quotes, Q&A) take 20 to 30 seconds; use `<!-- jump_to_middle -->` for them.
- After each major section, a one-line recap or a transition slide resets attention.
- Spend disproportionate effort on the open (hook, stakes) and the close (restate throughline, concrete call to action). Those are the highest-leverage slides.

---

## Presenterm Format Reference

Reference below is validated against presenterm **0.16.1**. Run `presenterm --version` if anything errors; directive validity changes between versions.

### File structure

A presenterm presentation is a single `.md` file. Every slide is separated by `---` when `end_slide_shorthand: true` is set in frontmatter (preferred). The file starts with a YAML frontmatter block.

```
---
title: Talk Title
sub_title: Optional subtitle
authors:
  - Speaker Name
theme:
  name: dark
options:
  end_slide_shorthand: true
---

# Slide 1 Title

Content here.

---

# Slide 2 Title
```

### Frontmatter fields

Valid top-level keys (per presenterm 0.16+): `title`, `sub_title`, `event`, `location`, `date`, `author`, `authors`, `theme`, `options`. Anything else at the top level fails with `unknown field …` at load time.

| Field | Notes |
|-------|-------|
| `title` | Displayed on the opening title slide |
| `sub_title` | Subtitle on the opening slide |
| `authors` | List of presenter names |
| `theme` | Object with a `name` key. Built-in names: `dark`, `light`, `gruvbox-dark`, `terminal-dark`, `terminal-light`, `tokyonight-night`, `tokyonight-storm`, `tokyonight-moon`, `tokyonight-day`, `catppuccin-latte`, `catppuccin-frappe`, `catppuccin-macchiato`, `catppuccin-mocha`. Default to `dark`. Run `presenterm --list-themes` to see all available. |
| `options` | Nested object holding behavior toggles. `end_slide_shorthand` lives **here**, not at the top level. |
| `options.end_slide_shorthand` | Set `true` to use `---` as the slide separator (always use this). Putting this at the top level is a frequent miss — presenterm 0.16+ rejects the whole file with `unknown field 'end_slide_shorthand'`. |

Theme can also be customized inline without a separate file:

```yaml
theme:
  name: dark
# or extend one:
theme:
  extends: tokyonight-night
```

### Slide content

- `#` heading = slide title
- Standard markdown: bullets, bold, italics, tables, blockquotes, inline code
- **Links are not clickable.** `[label](url)` renders as the label plus the full URL inline — there is no way to hide a URL behind text in a terminal. Never put a markdown link in a heading (the URL swallows the title). Cite sources as a short bare URL on its own line (italic works well as an attribution line) or in the speaker note.
- `<!-- alignment: center -->` / `left` / `right` changes text alignment for subsequent content
- `<!-- no_footer -->` hides the footer on one slide (nice for title-ish slides)
- `<!-- skip_slide -->` omits a slide from the run without deleting it (useful for cut-but-keep content)
- `<!-- include: other.md -->` embeds an external markdown file (paths relative to the included file)

### Mermaid diagrams (preferred visual)

````
```mermaid +render
graph LR
    A[Commit] --> B[CI checks]
    B --> C[Review]
    C --> D[Merge]
```
````

- **Requires `mermaid-cli`** (`mmdc` on PATH). Install: `npm install -g @mermaid-js/mermaid-cli`. If `mmdc` is missing, still write the diagrams; tell the user to install it before presenting.
- Size with `+width:N%`: ` ```mermaid +render +width:60% ` — aspect ratio is preserved.
- Rendering takes a couple of seconds per diagram at startup; many diagrams means slow load. Set `mermaid.threads` in config to parallelize if needed.
- Keep diagrams small: 5 to 10 nodes, short labels. A diagram that needs zooming defeats the purpose in a terminal.
- Prefer `graph LR` for pipelines/flows (terminal screens are wide, not tall), `sequenceDiagram` for interactions, `gitGraph` for branching strategy slides.
- D2 diagrams work the same way (```` ```d2 +render ````) if `d2` is installed; mermaid is the default choice.

### Speaker notes

```
<!-- speaker_note: Notes visible only to the presenter. -->
```

Always include speaker notes on every slide. Notes carry what the slide deliberately leaves off:

- The full story: numbers, examples, anecdotes, caveats backing the slide's headline
- Delivery cues: "pause here and ask who has hit this", "this section is 5 minutes"
- The transition: one line on how this slide hands off to the next

Write notes as prompts the presenter can glance at, not a script to read aloud. If notes run past a short paragraph, the slide is probably carrying two ideas; split it.

**Colon trap.** presenterm parses the `<!-- key: value -->` form as YAML. A colon followed by a space *inside the value* gets read as a nested mapping and fails with `invalid command: mapping values are not allowed in this context`. This catches phrases like "the trust argument: when a stakeholder…" or "Why it matters: …".

Two ways to handle it:
- **Rephrase** to remove the `: ` (preferred — keeps the comment readable). E.g. replace "argument: when" with "argument. When".
- **Quote** the whole value with `"…"` or `'…'`:
  ```
  <!-- speaker_note: "Connect the trust argument: when a stakeholder sees one number, …" -->
  ```

The same applies to any comment directive whose value contains free text.

**Viewing notes while presenting** (two terminals):

```bash
presenterm --publish-speaker-notes presentation.md   # main window
presenterm --listen-speaker-notes presentation.md    # second window, shows only notes
```

Include these two commands in the end-of-run summary so the presenter knows the workflow. (macOS supports a single listener.)

### Incremental reveal (pause)

```
First bullet

<!-- pause -->

Second bullet appears on next key press
```

For whole lists, `<!-- incremental_lists: true -->` before the list (and `false` after) reveals one bullet per key press without manual pauses.

Use reveals sparingly — only when the build genuinely helps the audience absorb a sequence, or keeps them from reading ahead of a punchline.

### Center content vertically

```
<!-- jump_to_middle -->

Centered content
```

Use for transition slides (section headers, quotes, Q&A).

### Section divider slides

presenterm generates the opening title slide from frontmatter and styles it via the theme's `intro_slide` keys — that styling cannot be applied to an ordinary slide. The portable divider is a centered heading plus a one-line tagline:

```
<!-- no_footer -->
<!-- jump_to_middle -->
<!-- alignment: center -->

# Section Name

*One-line tagline, echoing the sub_title on the title slide*
```

Works in every terminal, keeps the theme's slide-title styling, and still reads as a break because of the centering and the missing footer.

**Sizing text is possible but rarely worth it.** `<!-- font_size: N -->` (1–7) applies to the rest of the slide and is **kitty-only** (kitty 0.40+, its text-sizing protocol); other terminals silently ignore it. `typst +render` draws genuinely large text anywhere but needs the `typst` binary and renders as an image. Default to the plain centered heading above unless the user explicitly asks for bigger text.

### Two-column layout

```
<!-- column_layout: [1, 1] -->

<!-- column: 0 -->
Left column content

<!-- column: 1 -->
Right column content

<!-- reset_layout -->
```

Ratios are proportional. `[2, 1]` gives a wider left column. Always close with `<!-- reset_layout -->`. Use for compare/contrast: before vs. after, pros vs. cons, two parallel lists.

### Code blocks

````
```python
def hello():
    print("world")
```
````

Supports 80+ languages. Useful modifiers after the language tag:

- `+line_numbers` — numbered lines
- `{1,3,5-7}` — statically highlight lines: ```` ```rust {1,3,5-7} ````
- `{1,3|5-7}` — dynamic highlight progression; each `|` group is revealed on key press. Great for walking through a snippet step by step.
- `+exec` — runnable snippet (Ctrl+E during the talk); good for live-demo slides
- `+no_background` — strip the block background

Keep on-slide code short (under ~15 lines). Longer listings belong in the repo you demo from, with the slide showing only the interesting excerpt.

### Images

```
![image](path/to/image.png)
```

Paths are relative to the presentation file. Works natively in kitty, iTerm2, WezTerm, Ghostty terminals. Falls back to ASCII blocks otherwise.

### Visual callout markers

When a visual is needed but mermaid cannot express it (screenshots, photos, existing diagrams), mark the opportunity with a blockquote:

```
> [!VISUAL] Description of the diagram or screenshot that would go here.
```

### Placeholders for missing content

When the outline is incomplete or a specific story/example/number is needed, use:

```
> [!PLACEHOLDER] What needs to be filled in and why it matters.
```

### Export

- `presenterm --export-pdf presentation.md` — requires `weasyprint`
- `presenterm --export-html presentation.md` — no extra dependencies, self-contained file. Good way to share the deck after the talk.

---

## Your Process

### Step 1: Gather the input

If the user provides a path to an outline file, read it fully. If they provide a Jira ticket or URL, retrieve the relevant content. If they describe a topic verbally, use that as the source.

Note the talk's:
- Title and key argument
- Audience (technical? business? mixed?)
- Approximate duration and number of sections
- Any specific stories, examples, or data points mentioned

### Step 2: Find the throughline, then plan the structure

Before writing any slide, write one sentence stating what the audience should believe or do when the talk ends. That is the throughline. Then map the slide list:

- Title slide (generated from frontmatter — no content slide needed)
- Opening hook (the pain, a story, a provocative question — the "why" for the whole talk)
- For each major section: why it matters → what good looks like → evidence or example
- Section transition slides (use `<!-- jump_to_middle -->`)
- Takeaway / summary slide restating the throughline
- Call to action (what the audience should do differently starting tomorrow)
- Q&A slide
- Appendix (open questions, checklist of things to finalize before presenting)

Target roughly one slide per 1.5–2 minutes of talk time. A 30-minute talk = ~15–20 slides. Cut anything that does not serve the throughline.

### Step 3: Write the presentation

**Slide design rules:**
- 3 to 5 bullets max, short fragments, high-level points only. Details go in speaker notes.
- One idea per slide. If a slide has more, split it.
- Prefer assertion titles for argument slides.
- Reach for a mermaid diagram whenever the content is a flow, pipeline, lifecycle, comparison of paths, or branching model.
- Use two-column layouts for compare/contrast content.
- Use `<!-- jump_to_middle -->` for pure transition slides.
- Add `<!-- pause -->` / incremental lists only where the build genuinely aids comprehension.
- Every slide gets speaker notes covering the full story, delivery cues, and the transition to the next slide.

**Placeholder discipline:**
- When the outline mentions a specific story without details, write the slide structure and mark it `> [!PLACEHOLDER]` with a clear description of what's needed.
- Do not invent specific numbers, names, or anecdotes. Acknowledge what's missing and explain why it matters.

**Visual callouts:**
- Identify every place where a visual would materially help. Draw it as mermaid if mermaid can express it.
- Mark the rest with `> [!VISUAL]` and a one-sentence description of what the visual should show.
- Do not attempt ASCII art unless the user asks. A clear callout is more useful than a bad diagram.

### Step 4: Write the output file

- Output filename: `presentation.md` alongside the outline, or in the current working directory if no outline path was given.
- If the presentation is for a specific project or talk, ask the user to confirm the output path before writing.
- After writing, create a symlink in `~/Documents/Notes/generated-docs/` pointing to the file (per global instructions).

### Step 5: Validate and summarize

Validate the file parses (see Debugging section, step 2) before reporting done. Then report back:

- The output path
- Total slide count and estimated runtime at ~2 minutes per slide
- Number of `[!PLACEHOLDER]` items (and what they are)
- Number of `[!VISUAL]` callouts (and what they are)
- Whether `mmdc` is installed (needed for mermaid `+render`; if missing, suggest `npm install -g @mermaid-js/mermaid-cli`)
- How to run it: `presenterm presentation.md`
- How to present with notes: `presenterm --publish-speaker-notes presentation.md` plus `presenterm --listen-speaker-notes presentation.md` in a second terminal

---

## Quality checks before finishing

Content:
- The throughline is stated in the open and restated in the close
- Every argument slide leads with why before what
- No slide exceeds 5 bullets; no bullet runs longer than a line
- Flows, pipelines, and comparisons are diagrams, not bullet lists
- The talk ends with a concrete call to action, not just a summary
- No slide is so dense it would take more than 60 seconds to absorb

Mechanics:
- Every slide has a `#` heading
- Every slide has a `<!-- speaker_note: ... -->` comment
- The file ends with an appendix slide listing all placeholders and visual callouts (makes it easy to track what's left to do)
- The frontmatter `theme` is set as a struct (`theme:\n  name: dark`), not a plain string (default: `dark`)
- `end_slide_shorthand: true` is nested under `options:` — never at the top level
- No `<!-- key: value -->` directive contains `: ` (colon-space) inside its value. Speaker notes are the usual offender. Rephrase or quote.
- Mermaid blocks use ```` ```mermaid +render ```` (the `+render` is required unless `auto_render_languages` is configured)
- The presentation parses cleanly (pty validation below) and can be run immediately with `presenterm presentation.md`

---

## Debugging a presentation that fails to load

When the user reports "presenterm is erroring," follow this order. Many errors that look fatal in the Claude Code shell are TTY artifacts and have nothing to do with the file.

### 1. Get the literal error text from the user's terminal first

`presenterm` is a TUI. Running it from a Bash subshell that lacks a controlling terminal produces noise that masks the real error:

- `io: Device not configured (os error 6)` — `ENXIO`, no controlling tty
- `Inappropriate ioctl for device (os error 25)` — `ENOTTY`, stdout isn't a tty
- Random `_Gf=…` / base64 escape sequences — Kitty graphics protocol probes echoed back as text

These appear *even with* `--export-html`, `--export-pdf`, or `--validate-overflows`, because presenterm probes terminal capabilities before doing anything. **Do not diagnose the presentation from these messages.** Ask the user for the exact error from their real terminal — frontmatter / syntax errors only surface there.

### 2. Validate parse cleanliness without a real TTY

To check whether a file parses cleanly from inside Claude Code, allocate a Python pty, launch presenterm, wait ~2 seconds for parse errors to land on stderr, then SIGTERM. Return code `-15` with empty stderr means the file parsed and entered the TUI without complaint:

```bash
python3 << 'EOF'
import pty, os, subprocess, time, fcntl, termios, struct
master, slave = pty.openpty()
os.environ['TERM'] = 'xterm-256color'
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 50, 200, 0, 0))
proc = subprocess.Popen(
    ['presenterm', 'presentation.md'],
    stdin=slave, stdout=slave, stderr=subprocess.PIPE, close_fds=True)
os.close(slave)
time.sleep(2)
if proc.poll() is None:
    proc.terminate()
    try: rc = proc.wait(timeout=2)
    except: proc.kill(); rc = -2
else:
    rc = proc.returncode
print(f"rc={rc}  stderr={proc.stderr.read().decode('utf-8', errors='replace')}")
EOF
```

Interpretation:
- `rc=-15`, empty stderr → file is valid, presentation entered the TUI and was killed by our SIGTERM.
- `rc=1` (or any positive exit), stderr populated → real parse error. The message will name the field, line, and column.
- Hangs past the timeout → presenterm got far enough to render. Treat as parse-clean.

Note that mermaid `+render` blocks are rendered at load; if `mmdc` is not installed the file still parses but the diagram shows an error box at present time. Check `which mmdc` when diagrams misbehave.

### 3. Common error classes and fixes

| Error message | Cause | Fix |
|---|---|---|
| `unknown field 'end_slide_shorthand'` (or any other field) | Field placed at top level instead of under `options:` | Move it into the `options:` block. The error lists every valid top-level key. |
| `unknown field 'X'` for a comment directive | Typo in `<!-- X -->` directive | Run `presenterm --list-comment-commands` to see the canonical list. |
| `invalid command: mapping values are not allowed in this context` on a `<!-- … -->` line | YAML colon trap — the directive value contains `: ` (colon followed by space), which the parser reads as a nested mapping | Rephrase to remove `: ` from the value, or wrap the whole value in `"..."` / `'...'`. Common in speaker notes like `"argument: when a stakeholder…"`. |
| Mermaid block renders as an error box or plain code | `mmdc` not installed, or `+render` missing from the fence | `npm install -g @mermaid-js/mermaid-cli`; ensure the fence reads ```` ```mermaid +render ```` |
| `weasyprint not found` on `--export-pdf`, but `which weasyprint` finds it | presenterm probes by running `weasyprint --version` and reports "not found" on **any** non-zero exit. A weasyprint that is installed but crashes on startup produces this message. | Run `weasyprint --version` yourself and read the real error. Then `which -a weasyprint` — a broken pip install earlier in `PATH` commonly shadows a working Homebrew one. See below. |
| Image fails to render in some terminals | Image protocol auto-detect picked something the terminal doesn't support | Force `--image-protocol ascii-blocks` to confirm; otherwise pick the right protocol for the user's terminal. |
| Slide content cut off | Genuine overflow | Run `presenterm --validate-overflows presentation.md` in the user's real terminal. |

### 4. weasyprint on macOS — the shadowed-install trap

pip-installed weasyprint loads pango/glib through `ctypes`, and on macOS it usually cannot find them, dying with `OSError: cannot load library 'libgobject-2.0-0'`. The Homebrew formula bundles its own dependencies and works. So the failure mode is a **working brew install being shadowed by a broken pip install earlier in `PATH`** (classic culprit: `~/Library/Python/3.x/bin` ahead of `/opt/homebrew/bin`).

Diagnose in this order:

```bash
which -a weasyprint          # every copy, in resolution order
weasyprint --version         # the real error presenterm is hiding
```

Fixes, best first:
- Remove the broken pip copy: `python3 -m pip uninstall weasyprint` (or delete the shim). The brew one then wins.
- Put `/opt/homebrew/bin` ahead of Python user-bin directories in the shell profile.
- One-off: invoke with the full path, `PATH=/opt/homebrew/bin:$PATH presenterm --export-pdf deck.md`.

`uv run --with weasyprint presenterm …` does **not** help: it installs weasyprint via pip into a temp venv, which hits the same missing-native-library error.

### 5. Useful presenterm CLI reference

- `presenterm --version` — confirm the version. Frontmatter and directive validity changes between versions; always check this when an error references an "unknown" field.
- `presenterm --list-comment-commands` — every valid `<!-- … -->` directive. Diff against the file when an unknown-directive error shows up.
- `presenterm --list-themes` — themes available in this install.
- `presenterm --validate-overflows path.md` — flag slides that would overflow at the current terminal size. Must run in the real terminal, not piped.
- `presenterm --publish-speaker-notes path.md` / `--listen-speaker-notes path.md` — two-terminal presenting with notes visible.
- `presenterm --export-html path.md` — dependency-free shareable export.
