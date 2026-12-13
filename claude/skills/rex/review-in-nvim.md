# Opening files for me to review

I usually keep a Neovim pane in the same tab as each Claude session. When you
write a file I need to read or review, open it there. That includes plans
(including the plan file in plan mode, before you ask me to approve it), design
docs, analyses, notes and workbooks such as SQL or notebook files. It doesn't
include ordinary code edits, which I review as a diff.

Run `rex-review <absolute-path> [line]` in the Bash tool. It picks the Neovim to
use in this order:

1. a Neovim pane in the same tab as your pane
2. a Neovim pane in another tab of the same session
3. a new tab named "review" in the session, running Neovim on the file

It opens the file with `:drop`, so a window already showing it is reused and
reloaded, and unsaved changes in my current buffer are never lost. Focus stays
where it is; pass `--focus` only when I ask you to take me there. Give the line
of the part you want me to look at first, such as a section that changed. Then
tell me in one short line where the file opened, using the tab named in the
script's output.

If the file changes again after I've opened it, run `rex-review` again. It
reloads the buffer.
