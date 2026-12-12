#!/usr/bin/env python3
"""PreToolUse hook for Bash: inside a Rex terminal, send watchable commands to a Rex tab.

When $REX_BLOCK is set, Claude is running in a Rex terminal and the user wants
long-running or interactive commands (dbt, tests, builds, dev servers, log
tails, background jobs) to run in their own Rex tab rather than inside the
hidden Bash tool. This hook denies such commands and tells Claude how to run
them with `rex window new` instead. Quick commands pass through untouched.

Escape hatch: a command containing the comment `# rex-ok` is always allowed.
"""

import json
import os
import re
import shlex
import sys

# Command word -> subcommands that should be visible. None means every use.
WATCHED = {
    "dbt": None,
    "dbtf": None,
    "pytest": None,
    "jest": None,
    "vitest": None,
    "tail": {"-f", "-F", "--follow"},  # matched as flags, see below
    "watch": None,
    "npm": {"test", "t", "start", "run", "exec"},
    "yarn": {"test", "start", "dev", "build", "run", "watch"},
    "pnpm": {"test", "start", "dev", "build", "run", "watch"},
    "bun": {"test", "run", "dev", "build"},
    "gradle": None,
    "./gradlew": None,
    "gradlew": None,
    "mvn": None,
    "cargo": {"build", "test", "run", "watch", "bench"},
    "go": {"test", "build", "run"},
    "make": None,
    "docker": {"build", "run", "up", "logs"},  # also `docker compose up/logs`
    "docker-compose": {"up", "logs", "build", "run"},
    "terraform": {"plan", "apply", "destroy", "init"},
    "airflow": None,
    "astro": {"dev"},
    "flowrs": None,
    "snow": None,
    "snowsql": None,
}

# Wrappers whose following words are the real command.
PREFIXES = {"time", "env", "nohup", "exec", "command", "sudo", "caffeinate"}
RUNNERS = {  # runner -> words that introduce the real command
    "uv": {"run"},
    "poetry": {"run"},
    "pipenv": {"run"},
    "npx": None,
    "bunx": None,
    "pnpx": None,
}
SHELLS = {"sh", "bash", "zsh", "/bin/sh", "/bin/bash", "/bin/zsh"}
QUICK_FLAGS = {"--help", "-h", "--version", "-V", "version"}

SEPARATORS = {"&&", "||", ";", "|", "&", "\n", "(", ")", ";;", "|&"}


def segments(command):
    """Split a shell command into simple commands, respecting quotes."""
    lex = shlex.shlex(command, posix=True, punctuation_chars="();<>|&\n")
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    lex.commenters = "#"
    try:
        tokens = list(lex)
    except ValueError:
        tokens = command.split()
    current = []
    for tok in tokens:
        if tok in SEPARATORS or (tok and set(tok) <= set(";|&\n")):
            if current:
                yield current
            current = []
        else:
            current.append(tok)
    if current:
        yield current


def strip_wrappers(words):
    while words:
        w = words[0]
        if re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", w) or w in PREFIXES:
            words = words[1:]
            continue
        if w in RUNNERS:
            rest = words[1:]
            needed = RUNNERS[w]
            if needed is None:
                while rest and rest[0].startswith("-"):
                    rest = rest[1:]
                words = rest
                continue
            if rest and rest[0] in needed:
                words = rest[1:]
                continue
            return words
        if os.path.basename(w).startswith("python") and len(words) > 2 and words[1] == "-m":
            words = words[2:]
            continue
        return words
    return words


def is_rex(word):
    return word == "rex" or word.endswith("/rex")


def watched(words):
    """Return a short description of the watched command, or None."""
    words = strip_wrappers(words)
    if not words:
        return None
    cmd = words[0]
    base = os.path.basename(cmd)
    args = words[1:]

    if base in SHELLS and "-c" in args:
        i = args.index("-c")
        if i + 1 < len(args):
            return check_command(args[i + 1])
        return None
    if is_rex(cmd):
        return None
    if any(a in QUICK_FLAGS for a in args[:2]):
        return None

    key = cmd if cmd in WATCHED else base
    if key not in WATCHED:
        return None
    subs = WATCHED[key]
    if key == "tail":
        return "tail -f" if any(a in subs for a in args) else None
    if subs is None:
        return key
    positional = [a for a in args if not a.startswith("-")]
    if key == "docker" and positional[:1] == ["compose"]:
        positional = positional[1:]
    if positional and positional[0] in subs:
        return f"{key} {positional[0]}"
    return None


def check_command(command):
    for words in segments(command):
        hit = watched(words)
        if hit:
            return hit
    return None


def main():
    if not os.environ.get("REX_BLOCK"):
        return 0
    try:
        payload = json.load(sys.stdin)
    except ValueError:
        return 0
    if payload.get("tool_name") != "Bash":
        return 0
    tool_input = payload.get("tool_input") or {}
    command = tool_input.get("command") or ""
    if "# rex-ok" in command:
        return 0

    hit = check_command(command)
    if not hit and tool_input.get("run_in_background"):
        hit = "a background command"
    if not hit:
        return 0

    reason = (
        f"This session runs in a Rex terminal, and the user wants to watch {hit} "
        "in its own Rex tab instead of the hidden Bash tool. Run it with:\n"
        '  rex window new <label> --focus=false -c "$PWD" --json -- rexrun <command>\n'
        "rexrun reports the command's progress to Rex and runs .zshrc aliases and functions; "
        "leave it off for servers and watchers. "
        "Do not use `rex split`. Add --keep-open when the result matters, then get the exit "
        "status with `rex wait <block_id>` (block_ids[0] in the JSON). "
        "Read the output with `rex capture -b <block_id> --trim`. Use `rexrun sh -c '...'` "
        "for pipes or &&. If the command truly must run in the Bash tool, append `# rex-ok`."
    )
    json.dump(
        {
            "hookSpecificOutput": {
                "hookEventName": "PreToolUse",
                "permissionDecision": "deny",
                "permissionDecisionReason": reason,
            }
        },
        sys.stdout,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
