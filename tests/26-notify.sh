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
echo ok
