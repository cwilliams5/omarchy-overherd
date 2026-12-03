# Spike A2: Claude Code's session files, live (2026-12-02)

**Result: the file is a reliable, hook-free state source, but it names the
kind of wait, not the question.** Claude Code 2.1.334, one throwaway Haiku
session in a scratch folder inside a private tmux server, user settings
skipped (`--setting-sources project --strict-mcp-config`), the sessions
folder watched read-only with `inotifywait`.

Run: `./run.sh --persist` (`--no-session-persistence` only works with
`--print`). It prints the scratch folder and the session's transcript path;
delete both by exact path afterwards, plus the project folder Claude made
for the scratch path under `~/.claude/projects/` (it holds the transcript
and an empty `memory/`). Trusting the scratch folder also adds an entry to
Claude's global state file; that one is left alone (harmless, and the file
is in use by every live session).

## What the file says

`~/.claude/sessions/<pid>.json` (pid = the `claude` process):

| Moment | `status` | `waitingFor` |
|---|---|---|
| Ready, between turns | `idle` | (absent) |
| Mid-turn (answering) | `busy` | (absent) |
| A permission prompt on screen | `waiting` | `permission prompt` |
| An AskUserQuestion on screen | `waiting` | `input needed` |
| After answering / denying | `idle` | (absent) |
| After `/exit` | the file is deleted | |

Also `kind: interactive` and an auto-generated `name` (from the folder) plus
`statusUpdatedAt` (epoch ms).

- **Written only on change:** about one or two `CLOSE_WRITE`s per state
  change, `CREATE` at start, `DELETE` at exit. Nothing while a state holds,
  so an inotify watch on the folder costs nothing at idle.
- **The folder holds stale files** from crashed or killed sessions (seen in
  the review: 34 files for 16 live processes, some `shell`). Check the pid
  is alive and its start time matches `procStart` before trusting one.
- **`waitingFor` is a category, not the question.** The actual request (the
  command a permission prompt is about, the question text) is only in the
  session's transcript, `~/.claude/projects/<encoded cwd>/<sessionId>.jsonl`:
  its last `tool_use` entry. Reading it is optional, bounded (the tail only)
  and private data: a decision for the spec, not a requirement.
- **Auto permission mode is now the default:** with it, safe commands run
  without a prompt (the `touch` did), so `waiting` / `permission prompt`
  shows up only for what the classifier holds back. `--permission-mode manual`
  restores prompts for every tool use.
- **Gotcha for any Claude test harness:** the folder-trust dialog's default
  is "No, exit"; Enter quits. Select "Yes" (Down, Enter).

## Design consequences

1. For Claude outside Herdr: `waiting` = needs you (show the category:
   "permission" or "question"), `busy` = working, `idle` = idle. There is no
   "finished but unseen" (Herdr's `done`); if wanted, Overherd can derive it
   (`busy` -> `idle` while that window isn't focused).
2. Join with Herdr by `sessionId` (Herdr's `agent_session.value` is the same
   id), not only by pid; prefer Herdr's state for agents it knows (it has
   `done`), and use the file to add the wait category.
3. Watch the folder with a `FileView`/inotify-style watch, never a timer.
