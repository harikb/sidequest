# sidequest

Fork your project **and your Claude Code conversation** into a new
[Rex](https://www.superlogical.com/rex) session in one command, so an experiment never
clutters the main thread. Rex is a terminal and multiplexer from Superlogical; sidequest
also works without it.

<img src="https://github.com/user-attachments/assets/8efc7b6e-ef94-4361-b98b-4774a3b28fe7" width="600" alt="Demo: running sidequest in Claude Code clones the project and the conversation, opens a new Rex session, and Claude resumes there in its own folder and branch">

```sh
! sidequest exp1 --note "try the SQLite backend"     # typed at the Claude Code prompt
```

In about a second you have:

- `<project>--exp1/`: an APFS clone of the whole project folder next to the original,
  including uncommitted changes, ignored files (`node_modules`, `.env`, build caches)
  and `.git`. It's an independent repository, and no disk is used until files change.
  In a git project the clone is on a new branch, `sidequest/exp1`; the original stays on
  its own branch.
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
| Experiment, then `/rewind` | The main thread waits while you experiment |
| `/branch` | Copies the conversation, but both copies work in the same folder |
| `/fork` | Runs in the background, and edits in a git worktree, which lacks uncommitted changes and ignored files |
| Fork the session + `git worktree` | Several manual steps; worktrees lack ignored files; the forked session is filed under the original folder |

`sidequest` does the steps in one go: clone the folder, place the forked conversation
where Claude Code looks for it, open a named Rex session. It also keeps a small record
of what each fork was for.

## Commands

```sh
sidequest NAME [--note TEXT] [--session ID] [--no-claude]   # fork and open a Rex session
sidequest list                                              # this project's forks: new commits, changed files, note
sidequest fetch NAME                                        # fork's HEAD -> branch sidequest/NAME in the original
sidequest rm NAME [--yes] [--force]                         # delete the fork and its conversation copy (asks first)
```

- `NAME`: 1–40 characters of `a-z`, `0-9` and `-`.
- Run from inside Claude Code (`! sidequest …`), it forks the session you are in, even if
  other sessions are open in the same project. Run from an ordinary terminal, it forks the
  most recent conversation started in the current folder or, if there is none, the most
  recent one started in the project's top folder. `--session ID` forks a specific one.
- `--no-claude` opens a plain shell in the fork.
- The fork is a new folder to Claude Code, so it first asks "Trust this folder?". "No, exit"
  is preselected: choose "Yes, I trust this folder" to continue the conversation.
- Run it anywhere inside the project. The fork is made from the git top level (or the
  current folder outside git). Linked worktrees and submodules are refused: their `.git`
  points to a repository elsewhere, which the clone would share.
- `rm` lists uncommitted changes and commits that exist only in the fork, then asks.
  `--yes` skips the question (needed with `! sidequest rm …` in Claude Code, which has no
  terminal to answer in), but refuses if there are such commits; `--yes --force`
  deletes them too. A commit is safe if the original has it on a branch or tag (you
  fetched it) or a remote-tracking branch in the fork has it (you pushed it). `rm` doesn't
  close the fork's Rex session; close it yourself.

### Bringing work back

Commit in the fork. Then either push from there and open a pull request:

```sh
git push -u origin sidequest/exp1    # in the fork
```

This is fine: the fork is a full copy of the repository, with the same remotes, and runs
as you with your credentials. Or, to merge, squash or cherry-pick without pushing, run in
the original:

```sh
sidequest fetch exp1                 # creates/updates branch sidequest/exp1
git merge --squash sidequest/exp1    # or cherry-pick, or merge
sidequest rm exp1
```

Uncommitted changes in the fork are not fetched; `fetch` warns about them.

The fetched branch stays in the original after `rm`. To reuse the NAME, delete it first
(`git branch -D sidequest/exp1`).

## Install

Requirements: macOS on APFS, zsh, git. Optional: Rex.app, from which sidequest uses
its `rex` CLI, and Claude Code. Linux isn't supported yet; see
[issue #2](https://github.com/harikb/sidequest/issues/2).

```sh
git clone https://github.com/harikb/sidequest.git
ln -s "$PWD/sidequest/sidequest" ~/.local/bin/sidequest    # any folder on your PATH
```

sidequest finds `rex` on your `PATH`, or inside `/Applications/Rex.app`. In a Rex
terminal, the new session is created on that terminal's Rex server. It then appears
in every Rex client attached to it (the Mac app, or Rex on another device), whichever
machine you're using. sidequest doesn't switch you to the new session; pick it from Rex's
session list when you're ready. Without Rex, sidequest prints the `cd … && claude …`
command to run yourself.

## How it works, and its limits

- **Clone:** `cp -c -pR`, which is `clonefile(2)` per file. Instant and copy-on-write
  on APFS. On other file systems macOS's `cp` silently falls back to a full copy, which
  works but takes time and disk space.
- **Conversation:** Claude Code stores transcripts in
  `~/.claude/projects/<path of the folder claude was started in, with every non-alphanumeric character replaced by '-'>/<session>.jsonl`.
  sidequest copies the session file (and its subagent folder, if any) to the key of the
  matching folder in the clone, then starts `claude --resume <id> --fork-session` there.
  The original transcript is never modified. This layout is **not a public interface**.
  If it changes, sidequest finds no conversation and opens a shell instead of failing
  silently.
- **The brief:** the forked Claude gets an opening message saying it is a side quest,
  that it must work only in the clone, and that the original checkout belongs to the
  main session. Earlier messages mention the original's paths, and without this the
  fork might edit the wrong tree.
- **Records:** `~/.local/state/sidequest/forks.tsv` (name, original, fork, session,
  base commit, time, note, start folder). `rm` deletes only the path recorded for that
  fork, and only if it is exactly `<project>--NAME`.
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
test never touches `~/.claude` or opens a Rex session. After changing how sidequest starts
Rex or Claude, check by hand that a real fork opens in Rex and resumes the conversation.

## License

Apache-2.0. See [LICENSE](LICENSE).
