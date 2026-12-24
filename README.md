# sidequest

Fork your project **and your Claude Code conversation** into a new Rex
session in one command, so an experiment never clutters the main thread.

```sh
! sidequest exp1 --note "try the SQLite backend"     # typed at the Claude Code prompt
```

In about a second you have:

- `<project>--exp1/`: an APFS clone of the whole project folder next to the original,
  including uncommitted changes, ignored files (`node_modules`, `.env`, build caches)
  and `.git`. It's an independent repository, and no disk is used until files change.
- A new Rex session named `exp1`, open in the same subfolder of the clone, running
  `claude --resume <session> --fork-session`. Claude picks up with the main
  conversation's full context, then goes its own way. The main session keeps running
  untouched.

## Why

Side quests while working with a coding agent have awkward options:

| Option | Problem |
|---|---|
| Ask in the main conversation | The main thread's context and scrollback fill up with the detour |
| `/btw` | Can't run tools or change files |
| Fork the session + `git worktree` | Several manual steps; worktrees lack ignored files; the forked session is filed under the original folder |

`sidequest` does the steps in one go: clone the folder, place the forked conversation
where Claude Code looks for it, open a named Rex session. It also keeps a small record
of what each fork was for.

## Commands

```sh
sidequest NAME [--note TEXT] [--session ID] [--no-claude]   # fork and open a Rex session
sidequest list                                              # this project's forks: new commits, changed files, note
sidequest fetch NAME                                        # fork's HEAD -> branch sidequest/NAME in the original
sidequest rm NAME [--yes]                                   # delete the fork and its conversation copy (asks first)
```

- `NAME`: 1–40 characters of `a-z`, `0-9` and `-`.
- `--session ID` forks a specific conversation instead of the project's most recent
  one. Run from inside Claude Code (`! sidequest …`), the most recent one is the
  current session.
- `--no-claude` opens a plain shell in the fork.
- Run it anywhere inside the project. The fork is made from the git top level (or the
  current folder outside git).

### Bringing work back

Commit in the fork, then in the original:

```sh
sidequest fetch exp1          # creates/updates branch sidequest/exp1
git merge --squash sidequest/exp1    # or cherry-pick, or merge
sidequest rm exp1
```

Uncommitted changes in the fork are not fetched; `fetch` warns about them.

## Install

Requirements: macOS on APFS, zsh, git. Optional: Rex.app, from which sidequest uses
its `rex` CLI, and Claude Code.

```sh
git clone git@github.com:harikb/sidequest.git
ln -s "$PWD/sidequest/sidequest" ~/.local/bin/sidequest    # any folder on your PATH
```

sidequest finds `rex` on your `PATH`, or inside `/Applications/Rex.app`. In a Rex
terminal, the new session is created on that terminal's Rex server. It then appears
in every Rex client attached to it (the Mac app, or Rex on another device), whichever
machine you're using. Rex has no command to switch a client to a session, so pick it
from the session list. Without Rex, sidequest prints the `cd … && claude …` command to
run yourself.

## How it works, and its limits

- **Clone:** `cp -c -pR`, which is `clonefile(2)` per file. Instant and copy-on-write
  on APFS; it fails cleanly on other file systems.
- **Conversation:** Claude Code stores transcripts in
  `~/.claude/projects/<folder path with every non-alphanumeric character replaced by '-'>/<session>.jsonl`.
  sidequest copies the session file (and its subagent folder, if any) to the clone's
  folder key, then starts `claude --resume <id> --fork-session` there. The original
  transcript is never modified. This layout is **not a public interface**. If it
  changes, sidequest finds no conversation and opens a shell instead of failing
  silently.
- **The brief:** the forked Claude gets an opening message saying it is a side quest,
  that it must work only in the clone, and that the original checkout belongs to the
  main session. Earlier messages mention the original's paths, and without this the
  fork might edit the wrong tree.
- **Records:** `~/.local/state/sidequest/forks.tsv` (name, original, fork, session,
  base commit, time, note). `rm` deletes only the path recorded for that fork, and
  only if it is exactly `<project>--NAME`.
- **No isolation.** The fork runs as you, with your network, credentials, ports and
  global tools. Two forks running dev servers will collide on ports. For contained
  experiments (an agent running without permission prompts, untrusted code), use a
  sandbox instead, such as a VM-based one.
- **Absolute paths in caches:** some build caches and environments record absolute
  paths (Python virtualenvs, for example) and may need rebuilding in the clone.
- **Copying mid-write:** forking while something is writing (a running build, a
  SQLite database, a git command holding `index.lock`) can copy a half-written file.
  sidequest warns about `index.lock`.

## Tests

```sh
tests/test.sh
```

End to end, using real APFS clones and real git repositories. The Claude transcript
is synthetic, and `rex` is replaced by a script that records its arguments, so the
test never touches `~/.claude` or opens a Rex session. It is worth checking once by
hand that a real `claude --resume … --fork-session` resumes in the fork and that the
Rex session appears in your client.

## License

Apache-2.0. See [LICENSE](LICENSE).
