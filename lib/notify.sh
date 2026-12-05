# shellcheck shell=bash
# notify.sh: the exit notice (issue 56). The runner unit's ExecStopPost= runs `blast-off notify <job-dir>` after every
# runner exit, success or not (owner D4). It writes one run.log line and, with BLAST_OFF_NOTIFY_EMAIL set, mails the
# same text through msmtp (the owner's ~/.msmtprc; README "Exit email"). No address, no msmtp, or a failed send: the
# line says why, the exit hook still runs, and the agent email does not. notify never fails: ExecStopPost= runs
# inside TimeoutStopSec=60, so the send is bounded at 25 s and each unit start at 10 s. It works by hand too, with no
# systemd environment.

# notify_code: NOTIFY_CODE, the runner's exit as text, and NOTIFY_NUM, its number (empty when unknown). systemd
# passes EXIT_CODE (exited, killed or dumped) and EXIT_STATUS (the status, or the signal's name) to ExecStopPost=
# (systemd.exec(5), "Environment Variables in Spawned Processes"); a signal reads as 128+n, as a shell reports it.
# By hand: the end the runner accepted (runner-end: done 0, blocked 3), else unknown.
notify_code() {
  local n s="${EXIT_STATUS:-}"
  NOTIFY_NUM=''
  case "${EXIT_CODE:-}" in
    exited) [[ ! $s =~ ^[0-9]{1,3}$ ]] || NOTIFY_NUM="$s" ;;
    killed|dumped)
      s="${s#SIG}"
      if [[ $s =~ ^[A-Z0-9+-]{1,12}$ ]] && n="$(kill -l "$s" 2>/dev/null)" && [[ $n =~ ^[0-9]+$ ]]; then
        NOTIFY_NUM=$((128 + n)); NOTIFY_CODE="$NOTIFY_NUM (SIG$s)"; return
      fi ;;
    '') case "$(cut -d' ' -f1 "$JOB/runner-end" 2>/dev/null)" in done) NOTIFY_NUM=0 ;; blocked) NOTIFY_NUM=3 ;; esac ;;
  esac
  NOTIFY_CODE="${NOTIFY_NUM:-unknown}"
}

# notify_clean <text>: child-written text made safe for a mail header and a run.log line: control characters to
# spaces, at most 200 characters.
notify_clean() { local s="${1//[[:cntrl:]]/ }"; printf '%s' "${s:0:200}"; }
# notify_first <output>: `: <its first line, cleaned>`, or nothing for no output; the tail of a "<tool> exited <rc>" line.
notify_first() { [ -z "$1" ] || printf ': %s' "$(notify_clean "${1%%$'\n'*}")"; }

# notify_text: NOTIFY_SUBJECT and NOTIFY_BODY (one line) from the exit and checkpoint.md's status, phase and step lines.
notify_text() {
  local k l last=''
  notify_code
  for k in status phase step; do
    l="$(sed -n "/^$k:/{p;q}" "$JOB/checkpoint.md" 2>/dev/null)" || l=''
    [ -z "$l" ] || last="${last:+$last; }$(notify_clean "$l")"
  done
  NOTIFY_SUBJECT="blast-off $NAME exited $NOTIFY_CODE"
  NOTIFY_BODY="$NAME runner exited $NOTIFY_CODE at $(date -u +%FT%TZ). Last checkpoint: ${last:-none read}."
}

# notify_mail <subject> <body>: one mail to BLAST_OFF_NOTIFY_EMAIL; NOTIFY_WHY says what happened.
notify_mail() {
  local a="${BLAST_OFF_NOTIFY_EMAIL:-}" err rc=0
  if [ -z "$a" ]; then NOTIFY_WHY="mail not sent: BLAST_OFF_NOTIFY_EMAIL unset"; return 1; fi
  # one address, no space or control character (a newline would add a header), not an option
  if [[ ! $a =~ ^[^[:space:][:cntrl:]-][^[:space:][:cntrl:]]*@[^[:space:][:cntrl:]]+$ ]]; then
    NOTIFY_WHY="mail not sent: BLAST_OFF_NOTIFY_EMAIL is not one plain address"; return 1
  fi
  command -v msmtp >/dev/null || { NOTIFY_WHY="mail not sent: msmtp not installed"; return 1; }
  # UTF-8 text declared (checkpoint and agent text hold dashes and quotes); lines folded under the 998-character limit
  err="$({ printf 'To: %s\nSubject: %s\nDate: %s\nMIME-Version: 1.0\nContent-Type: text/plain; charset=UTF-8\nContent-Transfer-Encoding: 8bit\n\n' \
             "$a" "$1" "$(date -R)"; printf '%s\n' "$2" | fold -s -w 900; } |
    timeout 25 msmtp -- "$a" 2>&1 >/dev/null)" || rc=$?
  if [ "$rc" != 0 ]; then
    NOTIFY_WHY="mail not sent: msmtp exited $rc$(notify_first "$err")"; return 1
  fi
  NOTIFY_WHY=mailed
}

# notify_hook: the exit hook for other tools (owner D9, a contract the watcher codes against). With BLAST_OFF_EXIT_HOOK
# naming an executable (a path, or a name on PATH), start it as `<hook> <job-dir> <exit-code>` in its own transient
# unit, so the runner unit's stop does not kill it; never wait on it. The code is a number (128+n for a signal), so
# an unknown exit starts nothing. One line either way; never fails.
notify_hook() {
  local h="${BLAST_OFF_EXIT_HOOK:-}" p err rc=0
  [ -n "$h" ] || return 0
  p="$(command -v -- "$h" 2>/dev/null)" || p=''
  if [[ $p != /* ]] || [ -d "$p" ] || [ ! -x "$p" ]; then
    log "exit hook: not started: BLAST_OFF_EXIT_HOOK '$(notify_clean "$h")' names no executable"; return 0
  fi
  [ -n "$NOTIFY_NUM" ] || { log "exit hook: not started: exit code unknown"; return 0; }
  err="$(timeout 10 systemd-run --user --collect --quiet --unit="$UNIT-exit-hook" --setenv=PATH "$p" "$JOB" "$NOTIFY_NUM" 2>&1)" || rc=$?
  if [ "$rc" = 0 ]; then
    log "exit hook: started $UNIT-exit-hook: $(notify_clean "$p") $JOB $NOTIFY_NUM"
  else
    log "exit hook: not started: systemd-run exited $rc$(notify_first "$err")"
  fi
}

# notify_agent: the second, agent-written email (issue 56): off unless BLAST_OFF_NOTIFY_AGENT=1, and only after the
# plain mail went out, and never after a usage-limit exit (8: the window is spent, and the resume needs what is left).
# It starts `notify <job-dir> --agent <code>` in its own transient unit, so the runner unit's stop does not kill it and
# the plain mail never waits on it; the unit is named per exit, <unit>.notify-agent-<epoch>, so an agent still running
# from the last exit never refuses this one, and with `.` so it never takes another job's runner name. A failed start
# is one line, and that is all.
notify_agent() {
  local err rc=0 u
  [ "${BLAST_OFF_NOTIFY_AGENT:-}" = 1 ] || return 0
  [ "$NOTIFY_WHY" = mailed ] || { log "agent email: not started: $NOTIFY_WHY"; return 0; }
  [ "$NOTIFY_NUM" != 8 ] || { log "agent email: not started: exit 8 is a usage limit"; return 0; }
  u="$UNIT.notify-agent-$(date +%s)"
  err="$(timeout 10 systemd-run --user --collect --quiet --unit="$u" --slice=blast-off.slice \
    --working-directory="$WORKDIR" --setenv=PATH --setenv=CLAUDE_FLAGS --setenv=BLAST_OFF_NOTIFY_EMAIL \
    "$BLAST_OFF_HOME/bin/blast-off" notify "$JOB" --agent "$NOTIFY_CODE" 2>&1)" || rc=$?
  if [ "$rc" = 0 ]; then log "agent email: started $u"
  else log "agent email: not started: systemd-run exited $rc$(notify_first "$err")"; fi
}

# notify_agent_run <code>: `notify <job-dir> --agent <code>`, in the agent's unit. A headless claude with no tools
# reads the exit, run.log's last 80 lines and checkpoint.md on stdin and writes what happened and the next step;
# that text is mailed. Bounded at 300 s; a failure (usage limit, auth, network) is one line.
notify_agent_run() {
  local code out rc=0
  code="$(notify_clean "${1:-unknown}")"
  # shellcheck disable=SC2086  # CLAUDE_FLAGS is split on purpose, as for every child
  out="$({ echo "$NAME runner exited $code. Below are the last 80 lines of its run.log and its checkpoint.md."
           echo "In plain English, under 200 words, for the job's owner: what happened (what failed, or that it finished) and the next step. Text only."
           echo "--- run.log"; tail -n 80 "$LOG" 2>/dev/null; echo "--- checkpoint.md"; head -c 20000 "$JOB/checkpoint.md" 2>/dev/null
         } | timeout 300 claude -p ${CLAUDE_FLAGS:-} --tools "" 2>&1)" || rc=$?
  if [ "$rc" != 0 ] || [ -z "$out" ]; then
    log "agent email: not sent: claude exited $rc$(notify_first "$out")"; return 0
  fi
  notify_mail "blast-off $NAME exited $code: what happened" "${out:0:8000}" || true
  log "agent email: $NOTIFY_WHY"
}

# notify_run: the `notify` command. Every step's failure is a line, never an exit.
notify_run() {
  notify_text
  notify_mail "$NOTIFY_SUBJECT" "$NOTIFY_BODY" || true
  log "notify: $NOTIFY_BODY · $NOTIFY_WHY"
  notify_hook || true
  notify_agent || true
}
