#!/usr/bin/env bash
# 27-notify-unit: the exit notice under a real unit (issue 56). The template has ExecStopPost= `notify %f`; `start`
# turns it into the transient unit's property with this checkout's bin and the job dir, and passes
# BLAST_OFF_NOTIFY_EMAIL by name. A runner killed by SIGKILL gets one mail (the fake msmtp) within 60 s; a runner
# that ends done with no address gets one run.log line and no mail.
source "$REPO/tests/lib.sh"
use_fakes
unset BLAST_OFF_NOTIFY_AGENT BLAST_OFF_EXIT_HOOK
export CLAUDE_FLAGS="--model fake --effort low" GH_TOKEN=dummy-not-a-token BLAST_OFF_TRUST_SECONDS=45
bo="$REPO/bin/blast-off"
grep -qx 'ExecStopPost=-@BLAST_OFF@ notify %f' "$REPO/systemd/blast-off@.service" || fail "template has no ExecStopPost= notify line"

# killed runner, address set: one mail within 60 s; the exit hook (D9) runs in its own unit after the runner's is gone
new_job kill hang
work="$(dirname "$JOB")"; unit="$TEST_ID-kill.service"
printf '#!/bin/sh\nsleep 3\necho "$1 $2" > "$1/hook-ran"\n' > "$work/hook.sh"; chmod +x "$work/hook.sh"
BLAST_OFF_EXIT_HOOK="$work/hook.sh" BLAST_OFF_NOTIFY_EMAIL=owner@example.invalid "$bo" start "$JOB" > start.out 2>&1 || fail "start: $(cat start.out)"
grep -qF -- "-p ExecStopPost=-\"$REPO/bin/blast-off\" notify \"$JOB\" " start.out || fail "start has no ExecStopPost= property: $(cat start.out)"
grep -q -- '--setenv=BLAST_OFF_NOTIFY_EMAIL ' start.out || fail "start does not pass BLAST_OFF_NOTIFY_EMAIL: $(cat start.out)"
wait_until 20 grep -q '^grandchild=' "$JOB/fake-marker" || fail "hanging child never ran: $(cat "$JOB/run.log" 2>&1)"
post="$(systemctl --user show "$unit" -p ExecStopPost --value)"; echo "$post"
[[ $post == *"argv[]=$REPO/bin/blast-off notify $JOB ;"* ]] || fail "unit ExecStopPost: $post"
[[ $post == *"ignore_errors=yes"* ]] || fail "unit ExecStopPost has no - prefix: $post"
[ ! -e "$work/fake-mail" ] || fail "mail before the runner exited: $(cat "$work/fake-mail")"
t0="$(date +%s)"
systemctl --user kill -s KILL --kill-whom=main "$unit"
wait_until 60 test -s "$work/fake-mail" || fail "no mail within 60 s of the kill: $(tail -5 "$JOB/run.log"); $(journalctl --user -u "$unit" -n 20 --no-pager 2>&1)"
echo "mail after $(( $(date +%s) - t0 )) s"
wait_until 60 not_active "$unit" || fail "runner unit still $(unit_state "$unit")"
[ "$(grep -c '^==== to: ' "$work/fake-mail")" = 1 ] || fail "expected one mail: $(cat "$work/fake-mail")"
grep -qx "Subject: blast-off $(basename "$work") exited 137 (SIGKILL)" "$work/fake-mail" || fail "subject: $(cat "$work/fake-mail")"
grep -q ' notify: .* exited 137 (SIGKILL) at .* · mailed$' "$JOB/run.log" || fail "no mailed line: $(tail -3 "$JOB/run.log")"
grep -q -- '--setenv=BLAST_OFF_EXIT_HOOK ' start.out || fail "start does not pass BLAST_OFF_EXIT_HOOK: $(cat start.out)"
grep -q " exit hook: started $TEST_ID-kill-exit-hook: $work/hook.sh $JOB 137$" "$JOB/run.log" || fail "no hook line: $(tail -3 "$JOB/run.log")"
# the hook sleeps 3 s, so it outlives the runner unit's stop only in its own unit
wait_until 30 test -s "$JOB/hook-ran" || fail "exit hook never ran: $(journalctl --user -u "$TEST_ID-kill-exit-hook" -n 10 --no-pager 2>&1)"
[ "$(cat "$JOB/hook-ran")" = "$JOB 137" ] || fail "hook args: $(cat "$JOB/hook-ran")"
"$bo" stop "$JOB" > stop.out 2>&1 || fail "stop: $(cat stop.out)"  # the child scope outlives a SIGKILLed runner

# blast-off stop: the runner's TERM trap exits 143; one mail, the exit from systemd (no runner-end)
new_job stopper hang
work="$(dirname "$JOB")"; unit="$TEST_ID-stopper.service"
BLAST_OFF_NOTIFY_EMAIL=owner@example.invalid "$bo" start "$JOB" > start4.out 2>&1 || fail "start (stopper): $(cat start4.out)"
wait_until 20 grep -q '^grandchild=' "$JOB/fake-marker" || fail "stopper child never ran: $(cat "$JOB/run.log" 2>&1)"
"$bo" stop "$JOB" > stop4.out 2>&1 || fail "stop (stopper): $(cat stop4.out)"
wait_until 60 test -s "$work/fake-mail" || fail "no mail within 60 s of stop: $(tail -5 "$JOB/run.log")"
[ ! -e "$JOB/runner-end" ] || fail "stopper has a runner-end; the exit could come from it"
wait_until 60 not_active "$unit" || fail "stopper unit still $(unit_state "$unit")"
[ "$(grep -c '^==== to: ' "$work/fake-mail")" = 1 ] || fail "stop: expected one mail: $(cat "$work/fake-mail")"
grep -qx "Subject: blast-off $(basename "$work") exited 143" "$work/fake-mail" || fail "stop subject: $(cat "$work/fake-mail")"

# done, no address: one line, no mail
new_job plain "done"
work="$(dirname "$JOB")"; unit="$TEST_ID-plain.service"
env -u BLAST_OFF_NOTIFY_EMAIL "$bo" start "$JOB" > start2.out 2>&1 || fail "start (plain): $(cat start2.out)"
wait_until 60 not_active "$unit" || fail "plain runner unit still $(unit_state "$unit")"
wait_until 10 grep -q ' notify: ' "$JOB/run.log" || fail "no notify line: $(tail -5 "$JOB/run.log")"
grep -q ' notify: .* runner exited 0 at .*status: done.* · mail not sent: BLAST_OFF_NOTIFY_EMAIL unset$' "$JOB/run.log" || fail "plain line: $(grep ' notify: ' "$JOB/run.log")"
[ "$(grep -c ' notify: ' "$JOB/run.log")" = 1 ] || fail "expected one notify line: $(grep ' notify: ' "$JOB/run.log")"
[ ! -e "$work/fake-mail" ] || fail "mail with no address"

# agent email on (D5): the plain mail, then the agent's from its own unit, both within 60 s of the runner's end
new_job agent "done"
work="$(dirname "$JOB")"; unit="$TEST_ID-agent.service"
BLAST_OFF_NOTIFY_AGENT=1 BLAST_OFF_NOTIFY_EMAIL=owner@example.invalid "$bo" start "$JOB" > start3.out 2>&1 || fail "start (agent): $(cat start3.out)"
grep -q -- '--setenv=BLAST_OFF_NOTIFY_AGENT ' start3.out || fail "start does not pass BLAST_OFF_NOTIFY_AGENT: $(cat start3.out)"
wait_until 60 not_active "$unit" || fail "agent runner unit still $(unit_state "$unit")"
# The agent logs "mailed" only after msmtp exits, so both mails are whole once it is there (the fake writes
# the ==== line before the body).
wait_until 60 grep -q ' agent email: mailed$' "$JOB/run.log" ||
  fail "no agent mailed line: $(cat "$work/fake-mail" 2>&1); $(tail -4 "$JOB/run.log"); $(journalctl --user -u "$TEST_ID-agent.notify-agent-*" -n 10 --no-pager 2>&1)"
[ "$(grep -c "^==== to: " "$work/fake-mail" 2>/dev/null)" = 2 ] || fail "expected two mails: $(cat "$work/fake-mail" 2>&1)"
grep -qx "Subject: blast-off $(basename "$work") exited 0" "$work/fake-mail" || fail "plain subject: $(cat "$work/fake-mail")"
grep -qx "Subject: blast-off $(basename "$work") exited 0: what happened" "$work/fake-mail" && grep -qx 'fake agent summary' "$work/fake-mail" ||
  fail "agent mail: $(cat "$work/fake-mail")"
grep -qE " agent email: started $TEST_ID-agent\.notify-agent-[0-9]+$" "$JOB/run.log" ||
  fail "agent lines: $(grep 'agent email' "$JOB/run.log")"
echo ok
