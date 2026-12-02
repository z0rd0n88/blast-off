#!/usr/bin/env bash
# 24-deadline: each child gets its kill time as JOB_CHILD_DEADLINE (UTC, launch + JOB_CHILD_TIMEOUT, also
# in its launch line in run.log) and JOB_CHILD_MARGIN (default 1200); a child that checks the time left
# before each round, and commits each round, hands back before the kill, and every round it logged in
# checkpoint.md is a commit (issue #57). A JOB_CHILD_MARGIN that is no whole number refuses the run.
source "$REPO/tests/lib.sh"
use_fakes
export CLAUDE_FLAGS="--model fake --effort low" GH_TOKEN=dummy-not-a-token
unset JOB_CHILD_MARGIN
bo="$REPO/bin/blast-off"
repo() { # repo: make the job's workdir a git repo with one commit; the job dir stays untracked
  local w; w="$(dirname "$JOB")"
  git -C "$w" init -q && git -C "$w" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
}
# clock <child> <field>: a field of that child's clock line in fake-marker
clock() { sed -n "s/^clock child=$1 .*\\b$2=\\([^ ]*\\).*/\\1/p" "$JOB/fake-marker" | tail -n 1; }

# a short timeout and margin: the round loop hands back before the kill, each round committed
new_job hand deadline 'done'
repo
rc=0; JOB_CHILD_TIMEOUT=12 JOB_CHILD_MARGIN=6 "$bo" run "$JOB" > hand.out 2>&1 || rc=$?
log="$JOB/run.log" w="$(dirname "$JOB")"
[ "$rc" -eq 0 ] || fail "deadline run exit $rc, want 0: $(cat hand.out; cat "$log")"
grep -q 'timed out' "$log" && fail "child killed at the timeout, not handed back: $(cat "$log")"
dl="$(clock 1 deadline)" st="$(clock 1 started)"
[[ $dl =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || fail "JOB_CHILD_DEADLINE '$dl' is not UTC ISO: $(cat "$JOB/fake-marker")"
grep -q "child 1 launched  window=%[0-9]*  deadline=$dl  (watch: " "$log" || fail "launch line lacks deadline=$dl: $(cat "$log")"
d=$(($(date -d "$dl" +%s) - st))
[ "$d" -ge 7 ] && [ "$d" -le 12 ] || fail "deadline is $d s after the child started, want launch + 12 s (7 to 12): $(cat "$JOB/fake-marker")"
[ "$(clock 1 margin)" = 6 ] || fail "child 1 margin '$(clock 1 margin)', want 6: $(cat "$JOB/fake-marker")"
hb="$(sed -n 's/^handed_back left=\(-*[0-9]*\) rounds=\([0-9]*\)$/\1 \2/p' "$JOB/fake-marker")"
read -r left rounds <<< "$hb"
[ -n "$hb" ] && [ "$left" -ge 0 ] && [ "$left" -lt 6 ] && [ "$rounds" -ge 1 ] || fail "hand-back line '$hb': want 0 <= left < 6, rounds >= 1: $(cat "$JOB/fake-marker")"
[ "$(grep -c '^- fake child 1 round [0-9]* committed$' "$JOB/checkpoint.md")" -eq "$rounds" ] || fail "Progress has not $rounds round lines: $(cat "$JOB/checkpoint.md")"
for ((i = 1; i <= rounds; i++)); do
  grep -qx "round $i" <<< "$(git -C "$w" log --format=%s)" || fail "round $i in checkpoint.md but not in git: $(git -C "$w" log --oneline)"
  git -C "$w" ls-files --error-unmatch "round-$i.txt" > /dev/null 2>&1 || fail "round-$i.txt not committed"
done
[ -z "$(git -C "$w" status --porcelain -- 'round-*')" ] || fail "uncommitted round work: $(git -C "$w" status --porcelain)"
grep -q 'child 2 launched' "$log" || fail "no child after the hand-back: $(cat "$log")"
[ "$(clock 2 margin)" = 6 ] || fail "child 2 margin '$(clock 2 margin)', want 6"
# child 2's own deadline: launch 2 + 12 s. Child 1's would be about 4 s past child 2's start, so a deadline set
# once for the run (not per window) fails here.
dl2="$(clock 2 deadline)"
[ "$dl2" != "$dl" ] || fail "child 2 got child 1's deadline $dl: $(cat "$JOB/fake-marker")"
d=$(($(date -d "$dl2" +%s) - $(clock 2 started)))
[ "$d" -ge 7 ] && [ "$d" -le 12 ] || fail "child 2's deadline is $d s after its start, want launch + 12 s (7 to 12): $(cat "$JOB/fake-marker")"
grep -q "child 2 launched  window=%[0-9]*  deadline=$dl2  (watch: " "$log" || fail "child 2 launch line lacks deadline=$dl2: $(cat "$log")"

# defaults: JOB_CHILD_TIMEOUT 7200 and JOB_CHILD_MARGIN 1200 reach the child
new_job def 'done'
unset JOB_CHILD_TIMEOUT
rc=0; "$bo" run "$JOB" > def.out 2>&1 || rc=$?
[ "$rc" -eq 0 ] || fail "default run exit $rc: $(cat def.out; cat "$JOB/run.log")"
[ "$(clock 1 margin)" = 1200 ] || fail "default margin '$(clock 1 margin)', want 1200: $(cat "$JOB/fake-marker")"
d=$(($(date -d "$(clock 1 deadline)" +%s) - $(clock 1 started)))
[ "$d" -ge 7195 ] && [ "$d" -le 7200 ] || fail "default deadline $d s after start, want about 7200: $(cat "$JOB/fake-marker")"

# a margin that is no whole number refuses the run before any child, in run.log too
new_job bad 'done'
rc=0; JOB_CHILD_MARGIN=20m "$bo" run "$JOB" > bad.out 2>&1 || rc=$?
[ "$rc" -eq 1 ] || fail "JOB_CHILD_MARGIN=20m run exit $rc, want 1: $(cat bad.out)"
grep -q "JOB_CHILD_MARGIN='20m' is not a whole number" "$JOB/run.log" || fail "refusal not in run.log: $(cat "$JOB/run.log" 2>&1)"
[ ! -e "$JOB/fake-marker" ] || fail "a child ran with a bad margin"
echo ok
