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
check "newest conversation copied for the fork" test -f $T/projects/$(key $F)/22222222-bbbb.jsonl
check "older conversation not copied" test ! -e $T/projects/$(key $F)/11111111-aaaa.jsonl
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
out=$($SQ --session ../../etc 2>&1); rc=$?
check "--session must be an ID" test $rc -ne 0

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
$SQ rm exp1 --yes >/dev/null 2>&1
check "rm --yes deletes the fork" test ! -e $F
check "rm deletes the fork's conversation copy" test ! -e $T/projects/$(key $F)
check "rm keeps the original" test -d $P/src -a -f $T/projects/$(key $P)/22222222-bbbb.jsonl
check "rm drops the record" test -z "$($SQ list)"

out=$(SIDEQUEST_REX=$T/missing-rex $SQ exp2 --no-claude 2>&1); rc=$?
check "without rex the fork still succeeds" test $rc -eq 0 -a -d $P--exp2
check "without rex it prints how to start the fork" test "$out" != "${out/cd /}"
$SQ rm exp2 --yes >/dev/null 2>&1

rm -rf $T/projects/$(key $P)
out=$($SQ exp3 2>&1); rc=$?
check "without a conversation the fork opens a shell" test $rc -eq 0 -a "$out" != "${out/opens a shell/}"
$SQ rm exp3 --yes >/dev/null 2>&1

if (( failures )); then print -r -- "$failures failure(s)"; exit 1; fi
print -r -- "all passed"
