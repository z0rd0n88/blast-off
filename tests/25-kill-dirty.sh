#!/usr/bin/env bash
# 25-kill-dirty: a child the runner ends (timeout kill, death) with uncommitted paths does not stop the
# chain (issue #55): the runner names each path in checkpoint.md, in backticks, in a line under
# `## Next action` and one at the end of the Progress list, and the next child launches. A path whose
# name holds a newline cannot be named, more than 50 paths are not written into the checkpoint, and a
# child that set status done before the kill gets no note: exit 7 as before. A child that ends its own turn on a dirty tree
# still exits 7 (22-dirty-tree).
source "$REPO/tests/lib.sh"
use_fakes
export CLAUDE_FLAGS="--model fake --effort low" GH_TOKEN=dummy-not-a-token JOB_CHILD_TIMEOUT=4
unset JOB_CHILD_MARGIN # the margin warning below names the default; a margin set outside (a child window) would change it
bo="$REPO/bin/blast-off"
repo() { # repo: make the job's workdir a git repo with one commit; the job dir stays untracked
  local w; w="$(dirname "$JOB")"
  git -C "$w" init -q && git -C "$w" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
}

# timeout kill on a dirty tree -> paths named in Next action and Progress, child 2 runs and ends done
new_job kill dirty-hang 'done'
repo
printf '\n## Current phase: 0\n**Progress**\n- earlier step\n\n## Completed phases\n' >> "$JOB/checkpoint.md"
rc=0; "$bo" run "$JOB" > kill.out 2>&1 || rc=$?
log="$JOB/run.log" cp="$JOB/checkpoint.md"
[ "$rc" -eq 0 ] || fail "timeout kill on a dirty tree: run exit $rc, want 0: $(cat kill.out; cat "$log")"
grep -q 'child 1 timed out after 4s; killing it, next child resumes from checkpoint (no step: line)' "$log" || fail "no timeout line: $(cat "$log")"
grep -q "tree after child 1, ended by the runner's kill at JOB_CHILD_TIMEOUT 4s: the runner named its uncommitted paths in checkpoint.md" "$log" ||
  fail "no runner-named line: $(cat "$log")"
grep -q 'tree after child 1: uncommitted, named in checkpoint.md: killed.txt wip$' "$log" || fail "paths not read as named after the note: $(cat "$log")"
grep -q 'dirty tree after child 1' "$log" && fail "exit 7 path taken after a timeout kill: $(cat "$log")"
grep -q 'child 2 launched' "$log" || fail "no next child after a timeout kill on a dirty tree: $(cat "$log")"
grep -q '^child=2 .*mode=done' "$JOB/fake-marker" || fail "child 2 never ran: $(cat "$JOB/fake-marker")"
na="$(sed -n '/^## Next action$/{n;p;q}' "$cp")"
[[ $na == "Runner "*", after child 1: the child was ended by the runner's kill at JOB_CHILD_TIMEOUT 4s and left uncommitted \`killed.txt\`, \`wip\`. Commit each that is finished and passes its checks, restore the rest, delete this line, then take the action below." ]] ||
  fail "Next action note: '$na': $(cat "$cp")"
[ "$(sed -n '/^## Next action$/{n;n;p;q}' "$cp")" = none ] || fail "the earlier Next action is gone: $(cat "$cp")"
pg="$(sed -n '/^- earlier step$/{n;p;q}' "$cp")"
[[ $pg == "- "*" runner, after child 1: the child was ended by the runner's kill at JOB_CHILD_TIMEOUT 4s and left uncommitted \`killed.txt\`, \`wip\`; Next action says commit or restore them." ]] ||
  fail "Progress note: '$pg': $(cat "$cp")"
[ "$(grep -c 'runner, after child' "$cp")" -eq 1 ] || fail "one Progress note wanted: $(cat "$cp")"
# the runner's note is not the child's progress: child 1 added its own step line, so no stall either way
grep -q 'stall' "$log" && fail "a stall counted: $(cat "$log")"
# JOB_CHILD_TIMEOUT 4 with the default margin 1200: run.log warns once, the run goes on
[ "$(grep -c 'warning: JOB_CHILD_MARGIN 1200 is not below JOB_CHILD_TIMEOUT 4: ' "$log")" -eq 1 ] || fail "no margin warning: $(cat "$log")"

# a child that dies on its own with a dirty tree -> named, next child; no Progress list, Next action only
new_job died dirty-die 'done'
repo
rc=0; "$bo" run "$JOB" > died.out 2>&1 || rc=$?
log="$JOB/run.log" cp="$JOB/checkpoint.md"
[ "$rc" -eq 0 ] || fail "dead child on a dirty tree: run exit $rc, want 0: $(cat died.out; cat "$log")"
grep -q 'child 1 exited without its Stop hook' "$log" || fail "no dead-child line: $(cat "$log")"
grep -q 'tree after child 1, ended by its death (exit 3): the runner named its uncommitted paths' "$log" || fail "no runner-named line: $(cat "$log")"
grep -q 'child 2 launched' "$log" || fail "no next child after a dead child on a dirty tree: $(cat "$log")"
grep -q '^Runner .*, after child 1: the child was ended by its death (exit 3) and left uncommitted `died.txt`\.' "$cp" || fail "no Next action note: $(cat "$cp")"
grep -q 'runner, after child' "$cp" && fail "a Progress note with no Progress list: $(cat "$cp")"

# a name holding a newline cannot be named: exit 7, its porcelain in run.log, no next child
new_job nl dirty-hang-nl 'done'
repo
rc=0; "$bo" run "$JOB" > nl.out 2>&1 || rc=$?
log="$JOB/run.log"
[ "$rc" -eq 7 ] || fail "timeout kill leaving a newline name: run exit $rc, want 7: $(cat nl.out; cat "$log")"
grep -q 'dirty tree after child 1: checkpoint.md does not name' "$log" || fail "no exit 7 line: $(cat "$log")"
grep -q 'child 2 launched' "$log" && fail "child 2 launched on a path the runner cannot name"
grep -q 'Runner ' "$JOB/checkpoint.md" && fail "runner wrote a note it could not complete: $(cat "$JOB/checkpoint.md")"

# a child that set status done, then was killed on a dirty tree: exit 7, no note (no child would read it)
new_job donedirty dirty-hang-done 'done'
repo
rc=0; "$bo" run "$JOB" > donedirty.out 2>&1 || rc=$?
log="$JOB/run.log"
[ "$rc" -eq 7 ] || fail "timeout kill of a child that set done, dirty tree: run exit $rc, want 7: $(cat donedirty.out; cat "$log")"
grep -q 'dirty tree after child 1: checkpoint.md does not name' "$log" || fail "no exit 7 line: $(cat "$log")"
grep -q 'Runner ' "$JOB/checkpoint.md" && fail "runner wrote a note on a done job: $(cat "$JOB/checkpoint.md")"
grep -q 'job done' "$log" && fail "job accepted done on a dirty tree: $(cat "$log")"

# more than 50 paths: exit 7, no note (a killed npm install would flood the checkpoint)
new_job many dirty-hang-many 'done'
repo
rc=0; "$bo" run "$JOB" > many.out 2>&1 || rc=$?
log="$JOB/run.log"
[ "$rc" -eq 7 ] || fail "timeout kill leaving 51 paths: run exit $rc, want 7: $(cat many.out; cat "$log")"
grep -q 'child 2 launched' "$log" && fail "child 2 launched after 51 paths"
grep -q 'Runner ' "$JOB/checkpoint.md" && fail "runner wrote 51 paths into the checkpoint"
echo ok
