#!/bin/zsh
# End-to-end test of sidequest with real APFS clones and real git repositories.
# The Claude Code transcript is synthetic and Rex is replaced by a script that records
# its arguments, so nothing touches ~/.claude or opens a Rex session.
# Run on macOS (APFS): tests/test.sh
emulate -L zsh
setopt no_unset pipe_fail

ROOT=${0:A:h:h}
SQ=$ROOT/sidequest
T=$(mktemp -d "${TMPDIR:-/tmp}/sidequest-test.XXXXXX")
T=${T:A}
trap 'rm -rf -- "$T"' EXIT

failures=0
ok() { print -r -- "ok: $1"; }
fail() { print -r -- "FAIL: $1"; (( failures++ )); }
check() { local what=$1; shift; if "$@"; then ok "$what"; else fail "$what"; fi; }
key() { print -r -- "${1//[^A-Za-z0-9]/-}"; }

unset CLAUDE_CODE_SESSION_ID   # set when the tests are run from inside Claude Code
export SIDEQUEST_CLAUDE_PROJECTS=$T/projects SIDEQUEST_STATE=$T/state SIDEQUEST_REX=$T/fakerex
print -r -- '#!/bin/zsh
for a in "$@"; do print -r -- "$a"; done > "${0:h}/rex-args"' > $T/fakerex
chmod +x $T/fakerex

# A project with a commit, an uncommitted change, and ignored files.
P=$T/proj
mkdir -p $P/src $P/node_modules/pkg
git -C $P init -q
printf 'node_modules\n.env\n' > $P/.gitignore
print a > $P/src/a.txt
git -C $P add -A
git -C $P -c user.name=t -c user.email=t@example.com commit -qm init
MAIN=$(git -C $P branch --show-current)
print dirty >> $P/src/a.txt
print SECRET=synthetic > $P/.env
print m > $P/node_modules/pkg/index.js

# Two synthetic conversations; the newer one must be picked.
mkdir -p $T/projects/$(key $P)
print '{"old":true}' > $T/projects/$(key $P)/11111111-aaaa.jsonl
touch -t 202001010000 $T/projects/$(key $P)/11111111-aaaa.jsonl
print '{"synthetic":true}' > $T/projects/$(key $P)/22222222-bbbb.jsonl

cd $P/src
out=$($SQ exp1 --note "try sqlite" 2>&1); rc=$?
check "fork succeeds" test $rc -eq 0
F=$P--exp1
check "fork has the commit" test "$(git -C $F log --oneline | wc -l | tr -d ' ')" = 1
check "fork has the uncommitted change" grep -q dirty $F/src/a.txt
check "fork has ignored .env" grep -q SECRET=synthetic $F/.env
check "fork has ignored node_modules" test -f $F/node_modules/pkg/index.js
check "original is untouched" test "$(git -C $P status --porcelain)" = " M src/a.txt"
check "newest conversation copied for the fork" test -f $T/projects/$(key $F/src)/22222222-bbbb.jsonl
check "older conversation not copied" test ! -e $T/projects/$(key $F/src)/11111111-aaaa.jsonl
check "the fork is on branch sidequest/exp1" test "$(git -C $F branch --show-current)" = sidequest/exp1
check "the original stays on its branch" test "$(git -C $P branch --show-current)" = "$MAIN"
check "the original gets no new branch" test -z "$(git -C $P branch --list 'sidequest/*')"
check "original conversation still there" test -f $T/projects/$(key $P)/22222222-bbbb.jsonl

args=("${(@f)$(<$T/rex-args)}")
joined="|${(j:|:)args}|"
has() { [[ "$joined" == *"|$1|"* ]]; }
check "rex new NAME" test "$args[1] $args[2]" = "new exp1"
check "rex starts in the same subfolder of the fork" has "--cwd|$F/src"
check "rex never autostarts a server" has "--autostart=false"
check "claude resumes the conversation as a fork" has "claude|--resume|22222222-bbbb|--fork-session"
check "the brief names the fork and says the original belongs to the main session" test "${args[-1]}" != "${args[-1]/$F/}" -a "${args[-1]}" != "${args[-1]/belongs to the main session/}"

out=$($SQ exp1 2>&1); rc=$?
check "duplicate NAME refused" test $rc -ne 0 -a "$out" != "${out/already exists/}"
out=$($SQ 'Bad;Name' 2>&1); rc=$?
check "malformed NAME refused" test $rc -ne 0
out=$($SQ exp9 --session ../../etc 2>&1); rc=$?
check "--session must be an ID" test $rc -ne 0 -a "$out" != "${out/--session must be a session ID/}" -a ! -e $P--exp9

out=$($SQ exp1 --rm 2>&1); rc=$?
check "--rm points to the rm subcommand" test $rc -ne 0 -a "$out" = "sidequest: unknown option --rm; to delete a side quest, run 'sidequest rm exp1'"
out=$($SQ exp9 --bogus 2>&1); rc=$?
check "an unknown option points to --help" test $rc -ne 0 -a "$out" = "sidequest: unknown option --bogus; 'sidequest --help' lists the options" -a ! -e $P--exp9

out=$($SQ list)
check "list shows the fork and its note" test "$out" != "${out/try sqlite/}"
git -C $F -c user.name=t -c user.email=t@example.com commit -qam "exp work"
out=$($SQ list)
check "list counts the fork's new commit" test "$out" != "${out/1 new commits/}"
$SQ fetch exp1 >/dev/null 2>&1
check "fetch makes branch sidequest/exp1" test "$(git -C $P log -1 --format=%s sidequest/exp1 2>/dev/null)" = "exp work"
check "fetch leaves the original's working tree alone" test "$(git -C $P status --porcelain)" = " M src/a.txt"

out=$($SQ rm exp1 </dev/null 2>&1); rc=$?
check "rm without a terminal and without --yes keeps the fork" test $rc -ne 0 -a -d $F
check "rm without a terminal says to add --yes" test "$out" != "${out/no terminal to confirm in; add --yes/}"
$SQ rm exp1 --yes >/dev/null 2>&1
check "rm --yes deletes the fork" test ! -e $F
check "rm deletes the fork's conversation copy" test ! -e $T/projects/$(key $F/src)
check "rm keeps the original" test -d $P/src -a -f $T/projects/$(key $P)/22222222-bbbb.jsonl
check "rm drops the record, and list says there are no side quests" test "$($SQ list)" = "no side quests for $P"
check "list says so before the first fork too" test "$(SIDEQUEST_STATE=$T/no-state $SQ list)" = "no side quests for $P"

out=$(SIDEQUEST_REX=$T/missing-rex $SQ exp2 --no-claude 2>&1); rc=$?
check "without rex the fork still succeeds" test $rc -eq 0 -a -d $P--exp2
check "without rex it prints how to start the fork" test "$out" != "${out/cd /}"
$SQ rm exp2 --yes >/dev/null 2>&1

commit() { git -C $1 -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m "$2"; }
has_text() { [[ "$1" == *"$2"* ]]; }

# The branch left by `fetch` blocks a second fork of the same NAME.
rm -f $T/rex-args
out=$($SQ exp1 2>&1); rc=$?
check "existing branch sidequest/NAME: fork fails and says why" test $rc -ne 0 -a "$out" != "${out/could not create branch sidequest\/exp1/}"
check "existing branch: the clone is removed and Rex is not opened" test ! -e $F -a ! -e $T/rex-args

# A linked worktree shares its repository, so its clone would too.
git -C $P worktree add -q -b wt $T/wt
out=$(cd $T/wt && $SQ exp1 2>&1); rc=$?
check "linked worktree refused" test $rc -ne 0 -a ! -e $T/wt--exp1 -a "$(git -C $T/wt branch --show-current)" = wt

# Records with an empty session field.
$SQ exp4 --no-claude --note "no chat" >/dev/null 2>&1
commit $P--exp4 "exp4 work"
out=$($SQ list)
check "list is right for a fork without a conversation" eval '[[ "$out" =~ "^exp4  20[0-9-]+T[0-9:]+Z  1 new commits, 1 changed files  — no chat$" ]]'

# rm and commits that exist only in the fork.
out=$($SQ rm exp4 --yes 2>&1); rc=$?
check "rm --yes refuses unsaved commits and keeps the fork" test $rc -ne 0 -a -d $P--exp4
check "rm lists the unsaved commit and how to save it" has_text "$out" "1 commit(s) that exist only there:
  $(git -C $P--exp4 log -1 --format='%h %s')
to keep them, run 'sidequest fetch exp4'"
$SQ fetch exp4 >/dev/null 2>&1
commit $P "original moves on"
$SQ rm exp4 --yes >/dev/null 2>&1; rc=$?
check "rm --yes deletes the fork once its commits are fetched" test $rc -eq 0 -a ! -e $P--exp4

git init -q --bare $T/remote.git
$SQ exp5 --no-claude >/dev/null 2>&1
commit $P--exp5 "pushed work"
git -C $P--exp5 remote add origin $T/remote.git
git -C $P--exp5 push -q -u origin sidequest/exp5 2>/dev/null
$SQ rm exp5 --yes >/dev/null 2>&1; rc=$?
check "rm --yes counts pushed commits as saved" test $rc -eq 0 -a ! -e $P--exp5

$SQ exp6 --no-claude >/dev/null 2>&1
git -C $P--exp6 switch -qc other
for i in {1..7}; do commit $P--exp6 "work $i"; done
git -C $P--exp6 switch -q sidequest/exp6
out=$($SQ rm exp6 --yes 2>&1); rc=$?
check "rm finds unsaved commits on the fork's other branches" test $rc -ne 0 -a -d $P--exp6
check "rm lists 5 commits and the count" eval 'has_text "$out" "has 7 commit(s)" && has_text "$out" "work 3" && ! has_text "$out" "work 2" && has_text "$out" "and 2 more"'
$SQ rm exp6 --yes --force >/dev/null 2>&1; rc=$?
check "rm --yes --force deletes despite unsaved commits" test $rc -eq 0 -a ! -e $P--exp6

# A conversation filed under the subfolder claude was started in wins over the top folder's.
mkdir -p $T/projects/$(key $P/src)/33333333-cccc/subagents
print '{"sub":true}' > $T/projects/$(key $P/src)/33333333-cccc.jsonl
touch -t 202001010000 $T/projects/$(key $P/src)/33333333-cccc.jsonl
print '{}' > $T/projects/$(key $P/src)/33333333-cccc/subagents/a.jsonl
$SQ exp7 >/dev/null 2>&1
G=$T/projects/$(key $P--exp7/src)
check "subfolder conversation copied to the fork's subfolder key" test -f $G/33333333-cccc.jsonl -a -f $G/33333333-cccc/subagents/a.jsonl
check "claude resumes the subfolder conversation" grep -qx 33333333-cccc $T/rex-args
# p--exp7/src and p--exp7-src have the same key; removing one must not cost the other.
$SQ exp7-src --no-claude >/dev/null 2>&1
$SQ rm exp7-src --yes >/dev/null 2>&1
check "rm keeps a conversation folder another fork uses" test -f $G/33333333-cccc.jsonl
$SQ rm exp7 --yes >/dev/null 2>&1
check "rm deletes the subfolder conversation copy" test ! -e $G
$SQ exp8 --session 22222222-bbbb >/dev/null 2>&1
check "--session falls back to the top folder" test -f $T/projects/$(key $P--exp8/src)/22222222-bbbb.jsonl
$SQ rm exp8 --yes >/dev/null 2>&1

# Run from inside Claude Code: the session it is run from, not the newest one.
CLAUDE_CODE_SESSION_ID=11111111-aaaa $SQ cur1 >/dev/null 2>&1
G=$T/projects/$(key $P--cur1/src)
check "the current session is forked although others are newer" test -f $G/11111111-aaaa.jsonl -a ! -e $G/22222222-bbbb.jsonl -a ! -e $G/33333333-cccc.jsonl
check "claude resumes the current session" grep -qx 11111111-aaaa $T/rex-args
$SQ rm cur1 --yes >/dev/null 2>&1
CLAUDE_CODE_SESSION_ID=11111111-aaaa $SQ cur2 --session 22222222-bbbb >/dev/null 2>&1
check "--session wins over the current session" grep -qx 22222222-bbbb $T/rex-args
$SQ rm cur2 --yes >/dev/null 2>&1
mkdir -p $T/projects/-elsewhere
print '{}' > $T/projects/-elsewhere/44444444-dddd.jsonl
CLAUDE_CODE_SESSION_ID=44444444-dddd $SQ cur3 >/dev/null 2>&1
check "the current session is found when claude was started in another folder" test -f $T/projects/$(key $P--cur3/src)/44444444-dddd.jsonl
$SQ rm cur3 --yes >/dev/null 2>&1
out=$(CLAUDE_CODE_SESSION_ID=55555555-eeee $SQ cur4 2>&1); rc=$?
check "a current session with no saved conversation opens a shell, not another conversation" test $rc -eq 0 -a "$out" != "${out/no saved conversation for the current Claude Code session/}" -a ! -e $T/projects/$(key $P--cur4/src) -a -z "$(grep -x claude $T/rex-args)"
$SQ rm cur4 --yes >/dev/null 2>&1

# Outside git: no branch, and list and rm still work.
mkdir $T/plain
print a > $T/plain/a
out=$(cd $T/plain && $SQ exp1 --no-claude 2>&1 && $SQ list); rc=$?
check "a folder outside git can be forked and listed" test $rc -eq 0 -a -f $T/plain--exp1/a -a "$out" != "${out/not a git repository/}"
(cd $T/plain && $SQ rm exp1 --yes) >/dev/null 2>&1; rc=$?
check "a fork outside git can be removed" test $rc -eq 0 -a ! -e $T/plain--exp1

rm -rf $T/projects/$(key $P) $T/projects/$(key $P/src)
out=$($SQ exp3 2>&1); rc=$?
check "without a conversation the fork opens a shell" test $rc -eq 0 -a "$out" != "${out/opens a shell/}"
$SQ rm exp3 --yes >/dev/null 2>&1

if (( failures )); then print -r -- "$failures failure(s)"; exit 1; fi
print -r -- "all passed"
