#!/usr/bin/env bash
# 26-notify: `blast-off notify <job-dir>` by hand, no systemd (issue 56). One run.log line on every call;
# with BLAST_OFF_NOTIFY_EMAIL set, one mail through msmtp (the fake) with subject `blast-off <name> exited <code>`
# and the checkpoint's status, phase and step; without it, or when msmtp fails or is missing, the line says why
# and notify exits 0. The exit code comes from systemd's EXIT_CODE/EXIT_STATUS (systemd.exec(5)), else from
# runner-end (done 0, blocked 3), else `unknown`.
source "$REPO/tests/lib.sh"
use_fakes
unset BLAST_OFF_NOTIFY_EMAIL BLAST_OFF_NOTIFY_AGENT BLAST_OFF_EXIT_HOOK EXIT_CODE EXIT_STATUS SERVICE_RESULT
bo="$REPO/bin/blast-off"
new_job n noop
work="$(dirname "$JOB")"; name="$(basename "$work")"
printf 'step: 2.3 round 2 fixes\n' >> "$JOB/checkpoint.md"
cd "$work"  # the fake msmtp writes ./fake-mail, as under the unit's WorkingDirectory
lines() { grep -c ' notify: ' "$JOB/run.log" 2>/dev/null || true; }

# no address: one line, exit 0, no mail
"$bo" notify "$JOB" > out1 2>&1 || fail "notify without an address exited non-zero: $(cat out1)"
[ "$(lines)" = 1 ] || fail "expected one notify line: $(cat "$JOB/run.log")"
grep -q " notify: $name runner exited unknown at [0-9T:-]*Z\. Last checkpoint: status: running; phase: 1 of 1; step: 2.3 round 2 fixes\. · mail not sent: BLAST_OFF_NOTIFY_EMAIL unset$" "$JOB/run.log" ||
  fail "no-address line: $(cat "$JOB/run.log")"
[ ! -e fake-mail ] || fail "mail sent with no address"

# address set: one mail; the exit from systemd's env (exited 7)
export BLAST_OFF_NOTIFY_EMAIL=owner@example.invalid
EXIT_CODE=exited EXIT_STATUS=7 SERVICE_RESULT=exit-code "$bo" notify "$JOB" > out2 2>&1 || fail "notify exited non-zero: $(cat out2)"
[ "$(grep -c '^==== to: ' fake-mail)" = 1 ] || fail "expected one mail: $(cat fake-mail)"
grep -qx '==== to: -- owner@example.invalid' fake-mail || fail "msmtp args: $(head -1 fake-mail)"
grep -qx 'To: owner@example.invalid' fake-mail || fail "no To header: $(cat fake-mail)"
grep -qx "Subject: blast-off $name exited 7" fake-mail || fail "subject: $(cat fake-mail)"
grep -q "^$name runner exited 7 at [0-9T:-]*Z\. Last checkpoint: status: running; phase: 1 of 1; step: 2.3 round 2 fixes\.$" fake-mail || fail "body: $(cat fake-mail)"
grep -qx 'Content-Type: text/plain; charset=UTF-8' fake-mail && grep -qx 'MIME-Version: 1.0' fake-mail || fail "no UTF-8 text headers (B-R1-A-1): $(cat fake-mail)"
grep -q " notify: $name runner exited 7 at .* · mailed$" "$JOB/run.log" || fail "sent line: $(tail -1 "$JOB/run.log")"
[ "$(lines)" = 2 ] || fail "expected one more line: $(cat "$JOB/run.log")"

# killed by a signal: 128+n and the name
rm -f fake-mail
EXIT_CODE=killed EXIT_STATUS=KILL "$bo" notify "$JOB" > out3 2>&1 || fail "notify (killed): $(cat out3)"
grep -qx "Subject: blast-off $name exited 137 (SIGKILL)" fake-mail || fail "killed subject: $(cat fake-mail)"

# by hand after a done the runner accepted: runner-end says done -> 0
rm -f fake-mail; echo "done 2026-12-02T00:00:00Z" > "$JOB/runner-end"
"$bo" notify "$JOB" > out4 2>&1 || fail "notify (runner-end): $(cat out4)"
grep -qx "Subject: blast-off $name exited 0" fake-mail || fail "runner-end subject: $(cat fake-mail)"
rm -f "$JOB/runner-end"

# child-written control characters never reach a header or the line
rm -f fake-mail; sed -i "s/^phase: .*/phase: 1 of 1$(printf '\r')Bcc: x@example.invalid/" "$JOB/checkpoint.md"
"$bo" notify "$JOB" > out5 2>&1 || fail "notify (control char): $(cat out5)"
! grep -q '^Bcc:' fake-mail || fail "checkpoint text became a header: $(cat fake-mail)"
! grep -q $'\r' fake-mail "$JOB/run.log" || fail "a CR reached the mail or run.log"
sed -i 's/^phase: .*/phase: 1 of 1/' "$JOB/checkpoint.md"

# an address with a newline or a leading dash is refused, not mailed
rm -f fake-mail
BLAST_OFF_NOTIFY_EMAIL=$'a@example.invalid\nBcc: b@example.invalid' "$bo" notify "$JOB" > out6 2>&1 || fail "notify (bad address): $(cat out6)"
[ ! -e fake-mail ] || fail "mailed a bad address"
grep -q ' · mail not sent: BLAST_OFF_NOTIFY_EMAIL is not one plain address$' "$JOB/run.log" || fail "bad-address line: $(tail -1 "$JOB/run.log")"

# msmtp fails (no ~/.msmtprc): one line with its error, exit 0
touch fake-msmtp-fail; n0="$(lines)"
"$bo" notify "$JOB" > out7 2>&1 || fail "notify exited non-zero on msmtp failure: $(cat out7)"
[ "$(lines)" = $((n0 + 1)) ] || fail "msmtp failure: expected one line: $(cat "$JOB/run.log")"
grep -q ' · mail not sent: msmtp exited 78: msmtp: no configuration file available$' "$JOB/run.log" || fail "msmtp failure line: $(tail -1 "$JOB/run.log")"
rm -f fake-msmtp-fail

# msmtp not installed
mkdir nomsmtp; for t in bash date sed tr cut tee head cat grep dirname basename readlink pwd mv; do ln -s "$(command -v "$t")" nomsmtp/; done
PATH="$PWD/nomsmtp" "$bo" notify "$JOB" > out8 2>&1 || fail "notify exited non-zero with no msmtp: $(cat out8)"
grep -q ' · mail not sent: msmtp not installed$' "$JOB/run.log" || fail "no-msmtp line: $(tail -1 "$JOB/run.log")"

# exit hook (D9): started as its own transient unit, never waited on; a temp fake systemd-run records its argv
unset BLAST_OFF_NOTIFY_EMAIL
mkdir fakerun
printf '#!/usr/bin/env bash\n[ ! -e fake-run-fail ] || { echo "Failed to start transient service unit: Unit exists" >&2; exit 1; }\necho "$*" >> systemd-run.args\n' > fakerun/systemd-run
chmod +x fakerun/systemd-run
printf '#!/bin/sh\nexit 0\n' > hook.sh; chmod +x hook.sh
hook="$PWD/hook.sh"
PATH="$PWD/fakerun:$PATH" BLAST_OFF_EXIT_HOOK="$hook" EXIT_CODE=exited EXIT_STATUS=7 "$bo" notify "$JOB" > out9 2>&1 || fail "notify (hook): $(cat out9)"
[ "$(cat systemd-run.args)" = "--user --collect --quiet --unit=blast-off-$name-exit-hook --setenv=PATH $hook $JOB 7" ] || fail "hook launch: $(cat systemd-run.args)"
grep -q " exit hook: started blast-off-$name-exit-hook: $hook $JOB 7$" "$JOB/run.log" || fail "hook line: $(tail -2 "$JOB/run.log")"
# a hook named on PATH resolves to its full path; a killed runner passes 128+n
PATH="$PWD/fakerun:$PWD:$PATH" BLAST_OFF_EXIT_HOOK=hook.sh EXIT_CODE=killed EXIT_STATUS=TERM "$bo" notify "$JOB" > out10 2>&1 || fail "notify (hook on PATH): $(cat out10)"
[ "$(sed -n 2p systemd-run.args)" = "--user --collect --quiet --unit=blast-off-$name-exit-hook --setenv=PATH $hook $JOB 143" ] || fail "hook on PATH: $(cat systemd-run.args)"
# not executable, unknown exit, systemd-run failing: one line each, nothing started, exit 0
chmod -x hook.sh; rm systemd-run.args
PATH="$PWD/fakerun:$PATH" BLAST_OFF_EXIT_HOOK="$hook" EXIT_CODE=exited EXIT_STATUS=0 "$bo" notify "$JOB" > out11 2>&1 || fail "notify (hook not executable): $(cat out11)"
grep -q " exit hook: not started: BLAST_OFF_EXIT_HOOK '$hook' names no executable$" "$JOB/run.log" || fail "not-executable line: $(tail -2 "$JOB/run.log")"
chmod +x hook.sh
PATH="$PWD/fakerun:$PATH" BLAST_OFF_EXIT_HOOK="$hook" "$bo" notify "$JOB" > out12 2>&1 || fail "notify (hook, unknown exit): $(cat out12)"
grep -q ' exit hook: not started: exit code unknown$' "$JOB/run.log" || fail "unknown-exit line: $(tail -2 "$JOB/run.log")"
touch fake-run-fail
PATH="$PWD/fakerun:$PATH" BLAST_OFF_EXIT_HOOK="$hook" EXIT_CODE=exited EXIT_STATUS=1 "$bo" notify "$JOB" > out13 2>&1 || fail "notify (systemd-run fails): $(cat out13)"
grep -q ' exit hook: not started: systemd-run exited 1: Failed to start transient service unit: Unit exists$' "$JOB/run.log" || fail "systemd-run failure line: $(tail -2 "$JOB/run.log")"
[ ! -e systemd-run.args ] || fail "hook started when it should not: $(cat systemd-run.args)"
rm fake-run-fail
# no hook set: no hook line
n0="$(grep -c ' exit hook: ' "$JOB/run.log")"
EXIT_CODE=exited EXIT_STATUS=0 "$bo" notify "$JOB" > out14 2>&1 || fail "notify (no hook): $(cat out14)"
[ "$(grep -c ' exit hook: ' "$JOB/run.log")" = "$n0" ] || fail "hook line with no hook set"

# agent email (owner D5): off by default; BLAST_OFF_NOTIFY_AGENT=1 starts `notify <job-dir> --agent <code>` in its own
# unit after a sent plain mail, never waited on; --agent mails what claude -p (no tools) wrote, or logs why not
rm -f systemd-run.args fake-mail
export BLAST_OFF_NOTIFY_EMAIL=owner@example.invalid CLAUDE_FLAGS="--model fake --effort low"
PATH="$PWD/fakerun:$PATH" EXIT_CODE=exited EXIT_STATUS=7 "$bo" notify "$JOB" > out15 2>&1 || fail "notify (agent off): $(cat out15)"
[ ! -e systemd-run.args ] || fail "agent started while off: $(cat systemd-run.args)"
! grep -q ' agent email: ' "$JOB/run.log" || fail "agent line while off"
rm -f fake-mail
PATH="$PWD/fakerun:$PATH" BLAST_OFF_NOTIFY_AGENT=1 EXIT_CODE=exited EXIT_STATUS=7 "$bo" notify "$JOB" > out16 2>&1 || fail "notify (agent on): $(cat out16)"
[ "$(grep -c '^==== to: ' fake-mail)" = 1 ] || fail "plain mail missing with the agent on: $(cat fake-mail)"
# its unit is named per exit (B-R2-C-2: a name still held by the last exit's agent would refuse the next), with `.`
grep -qxE -- "--user --collect --quiet --unit=blast-off-$name\.notify-agent-[0-9]+ --slice=blast-off.slice --working-directory=$work --setenv=PATH --setenv=CLAUDE_FLAGS --setenv=BLAST_OFF_NOTIFY_EMAIL $REPO/bin/blast-off notify $JOB --agent 7" systemd-run.args ||
  fail "agent launch: $(cat systemd-run.args)"
grep -qE " agent email: started blast-off-$name\.notify-agent-[0-9]+$" "$JOB/run.log" || fail "agent started line: $(tail -2 "$JOB/run.log")"
# a usage-limit exit (8) starts no agent: its window is spent and the resume needs what is left (B-R2-C-4)
rm -f systemd-run.args
PATH="$PWD/fakerun:$PATH" BLAST_OFF_NOTIFY_AGENT=1 EXIT_CODE=exited EXIT_STATUS=8 "$bo" notify "$JOB" > out16b 2>&1 || fail "notify (agent, exit 8): $(cat out16b)"
[ ! -e systemd-run.args ] || fail "agent started on a usage-limit exit: $(cat systemd-run.args)"
grep -q ' agent email: not started: exit 8 is a usage limit$' "$JOB/run.log" || fail "exit-8 line: $(tail -2 "$JOB/run.log")"
# no plain mail sent: the agent is not started
rm -f systemd-run.args
PATH="$PWD/fakerun:$PATH" BLAST_OFF_NOTIFY_EMAIL='' BLAST_OFF_NOTIFY_AGENT=1 EXIT_CODE=exited EXIT_STATUS=7 "$bo" notify "$JOB" > out17 2>&1 || fail "notify (agent, no mail): $(cat out17)"
[ ! -e systemd-run.args ] || fail "agent started with no plain mail: $(cat systemd-run.args)"
grep -q ' agent email: not started: mail not sent: BLAST_OFF_NOTIFY_EMAIL unset$' "$JOB/run.log" || fail "agent no-mail line: $(tail -2 "$JOB/run.log")"
# the agent step itself (what its unit runs): one mail with claude's text; claude -p gets no tools
rm -f fake-mail
"$bo" notify "$JOB" --agent 7 > out18 2>&1 || fail "notify --agent: $(cat out18)"
grep -qx "Subject: blast-off $name exited 7: what happened" fake-mail || fail "agent subject: $(cat fake-mail)"
grep -qx 'fake agent summary' fake-mail || fail "agent body: $(cat fake-mail)"
# a long agent paragraph is wrapped under the 998-character line limit (B-R1-A-1)
rm -f fake-mail; printf '%0.sword ' $(seq 400) > fake-agent-long
"$bo" notify "$JOB" --agent 7 > out18b 2>&1 || fail "notify --agent (long): $(cat out18b)"
[ "$(awk 'length > 998' fake-mail | wc -l)" = 0 ] && [ "$(grep -c '^word word' fake-mail)" -ge 2 ] || fail "long agent text not wrapped: $(awk '{print length}' fake-mail | tr '\n' ' ')"
rm fake-agent-long
grep -q -- '-p --model fake --effort low --tools $' fake-agent-args || fail "claude -p flags: $(cat fake-agent-args)"
grep -q "^$name runner exited 7" fake-agent-in && grep -q '^--- checkpoint.md' fake-agent-in && grep -q '^--- run.log' fake-agent-in || fail "agent input: $(cat fake-agent-in)"
grep -q ' agent email: mailed$' "$JOB/run.log" || fail "agent mailed line: $(tail -2 "$JOB/run.log")"
# claude fails (usage limit, auth, network): one line, no mail, exit 0
rm -f fake-mail; touch fake-agent-fail
"$bo" notify "$JOB" --agent 7 > out19 2>&1 || fail "notify --agent (claude fails): $(cat out19)"
[ ! -e fake-mail ] || fail "agent mail after claude failed"
grep -q ' agent email: not sent: claude exited 1: Error: usage limit reached$' "$JOB/run.log" || fail "agent failure line: $(tail -2 "$JOB/run.log")"
rm fake-agent-fail

# start writes the unit's ExecStopPost= with the real paths, quoted, `-` so a failing notify never marks the unit
# failed; a path with `&` and a space stays whole (bash 5.2 patsub_replacement, D-1); one with `$` gets a warning
# and no ExecStopPost=. Through the temp fake systemd-run: argv only, no unit
odd="$PWD/p&q r/wk/job"; mkdir -p "$odd"; cp "$JOB/brief.md" "$JOB/checkpoint.md" "$odd/"
rm -f systemd-run.args
PATH="$PWD/fakerun:$PATH" GH_TOKEN=dummy-not-a-token "$bo" start "$odd" > out20 2>&1 || fail "start (odd path): $(cat out20)"
grep -qF -- "-p ExecStopPost=-\"$REPO/bin/blast-off\" notify \"$odd\" " systemd-run.args || fail "ExecStopPost property: $(cat systemd-run.args)"
dol="$PWD/d\$x/wk/job"; mkdir -p "$dol"; cp "$JOB/brief.md" "$JOB/checkpoint.md" "$dol/"; rm -f systemd-run.args
PATH="$PWD/fakerun:$PATH" GH_TOKEN=dummy-not-a-token "$bo" start "$dol" > out21 2>&1 || fail "start (\$ path): $(cat out21)"
! grep -q ExecStopPost systemd-run.args || fail "ExecStopPost with a \$ path: $(cat systemd-run.args)"
grep -q 'the unit gets no exit notice' out21 || fail "no warning for a \$ path: $(cat out21)"
echo ok
