# shellcheck shell=bash
# child.sh: one child = one window on the job's own tmux server, running claude inside its own
# systemd scope. Ported from big-next-job's run-job lines 43 to 86.

# A private server per job (spec §4): its global environment is the runner's, so PATH, GH_TOKEN and
# JOB_* reach every child with no value on any command line (D14). The default server is the owner's
# and would hand children the owner's PATH and no GH_TOKEN. CLAUDE* names are scrubbed so a child does
# not inherit a parent session's state; CLAUDE_FLAGS is expanded by the runner, not read by the child.
# OPENROUTER_API_KEY is dropped too: only the runner calls Jev (owner, issue 27 review Q2).
# What an earlier run of this job left (its server holds a stale environment; its scopes hold the
# names child_launch reuses) is stopped first. Both the socket and the scopes belong to this job.
child_server() {
  local scrub
  scrub=$(env | command grep -o '^CLAUDE[A-Z_]*=' | sed 's/=$//; s/^/-u /' || true)
  child_stop_all
  # -f /dev/null: the owner's tmux.conf (hooks such as pane-died kill-pane, renumber-windows) never
  # reaches the job's server, so a dead child's pane and screen stay where child_wait looks (D2-2).
  # This checkout's bin/ (only blast-off) goes first on the server's PATH (P5Q6). Claude Code's Bash
  # tool rebuilds PATH from the owner's profile and drops it (phase 8 smoke), while other variables
  # pass through, so BLAST_OFF names this checkout's blast-off and the brief calls "$BLAST_OFF".
  # shellcheck disable=SC2086
  env $scrub -u OPENROUTER_API_KEY PATH="$BLAST_OFF_HOME/bin:$PATH" BLAST_OFF="$BLAST_OFF_HOME/bin/blast-off" \
    tmux -f /dev/null -L "$UNIT" new-session -d -s "$SESSION" -c "$WORKDIR"
  # A child's pane outlives its claude (tmux(1) remain-on-exit), so child_wait sees the death as
  # #{pane_dead} and the last screen, the only record of why it died, is still there to log.
  tmux -L "$UNIT" set-option -g remain-on-exit on
}

# Every child scope of this job, the job's tmux server and its child dirs (one a SIGKILLed runner left too).
child_stop_all() {
  systemctl --user stop "$UNIT-child-*.scope" 2>/dev/null || true
  tmux -L "$UNIT" kill-server 2>/dev/null || true
  rm -rf "${XDG_RUNTIME_DIR:-/tmp}/$UNIT-child."*
}

# child_launch <n>: CHILD_DIR (settings + done.json; named for the job, removed by child_clean), CHILD_WIN, CHILD_SCOPE. tmux 3.4 moves each pane
# into a tmux-spawn scope outside the runner's unit; systemd-run --scope moves claude again, into
# blast-off.slice under a name the runner and `blast-off stop` can stop (spec §4). tmux moves only the
# pane's own pid, after fork and without waiting, so the commands after claude make the shell fork
# systemd-run rather than exec it: a late tmux move lands on the shell, never on claude (else claude
# ends in a tmux-spawn
# scope the runner cannot name). CHILD_WIN is the pane id (%N): an index target (session:1.0) of a
# closed window resolves to another window on tmux 3.4 and would hide the death (D2-1).
# JOB_CHILD_DEADLINE, the kill time (launch + TIMEOUT, UTC; child_wait's clock starts after it, so the
# kill never comes earlier), and JOB_CHILD_MARGIN go to the child, whose brief hands back before a step
# once fewer than JOB_CHILD_MARGIN seconds are left (issue #57).
child_launch() {
  local n="$1" q dl
  CHILD_DIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/$UNIT-child.XXXXXX")"
  sed "s|@DIR@|$CHILD_DIR|g" "$BLAST_OFF_HOME/templates/settings.child.json" > "$CHILD_DIR/settings.json"
  q="'$(printf '%s' "$PROMPT" | sed "s/'/'\\\\''/g")'"
  CHILD_SCOPE="$UNIT-child-$n.scope"
  dl="$(date -u -d "@$(($(date +%s) + TIMEOUT))" +%FT%TZ)"
  CHILD_WIN=$(tmux -L "$UNIT" new-window -dP -F '#{pane_id}' -t "$SESSION" -c "$WORKDIR" -e JOB_DIR="$JOB" -e JOB_CHILD="$n" \
    -e JOB_CHILD_DEADLINE="$dl" -e JOB_CHILD_MARGIN="${JOB_CHILD_MARGIN:-$CHILD_MARGIN_DEFAULT}" \
    "systemd-run --user --scope --quiet --collect --slice=blast-off.slice --unit=$CHILD_SCOPE claude $CHILD_FLAGS --settings $CHILD_DIR/settings.json $q; rc=\$?; echo \$rc > $CHILD_DIR/exit; exit \$rc")
  log "child $n launched  window=$CHILD_WIN  deadline=$dl  (watch: tmux -L $UNIT attach -t $SESSION)"
}

# Wait for the child: 0 when its Stop hook wrote done.json, 1 past TIMEOUT seconds, 2 when it exited
# first (CHILD_AGE = seconds it lived, CHILD_RC = its exit status), 3 when its
# StopFailure hook wrote failed.json: an API error (a rate limit among them) ended its turn, and an
# interactive claude then idles at its prompt, so waiting longer would only run out the timeout. Polled once a second: a dead pane (`1`) is seen in about 1 s; a
# failed read (window or server gone, or a transient tmux error) counts only on the second in a row, so
# one bad read never stops a working child. done.json is read again after a death: the hook's mv ends
# before claude exits.
# CHILD_RC is the pane shell's exit file, else #{pane_dead_status}: on CI runners tmux sometimes never
# reaps a fast-dying pane, leaving its shell a zombie and that format empty (issue #29).
# Time is $SECONDS, not loop turns: capture-pane and the trust keys' sleep stretch a turn (P1R2-4).
# A folder Claude has not seen shows a trust dialog; the job's worktrees are owner-created, so every
# trust dialog is answered (owner decision 2026-10-28). The dialog appears only as claude starts, so the
# scrape runs only for the first BLAST_OFF_TRUST_SECONDS (default 60): later the same text can be on
# screen in a working child (this repo's own files hold it), and keys typed then would reach its session.
# ponytail: screen scrape (capture-pane is the only view of the dialog); replace if claude grows a --trust flag.
child_wait() {
  local start=$SECONDS el d miss=0
  while :; do
    el=$((SECONDS-start))
    [ -s "$CHILD_DIR/done.json" ] && return 0
    [ -s "$CHILD_DIR/failed.json" ] && return 3
    d=$(tmux -L "$UNIT" display -p -t "$CHILD_WIN" '#{pane_dead}' 2>/dev/null) || d=
    case "$d" in 0) miss=0 ;; 1) miss=2 ;; *) miss=$((miss+1)) ;; esac
    if [ "$miss" -ge 2 ]; then
      [ -s "$CHILD_DIR/done.json" ] && return 0
      [ -s "$CHILD_DIR/failed.json" ] && return 3
      # shellcheck disable=SC2034  # CHILD_AGE, CHILD_RC, CHILD_NOSTATUS: read by chain_run
      CHILD_AGE=$el CHILD_RC=$(if [ -s "$CHILD_DIR/exit" ]; then cat "$CHILD_DIR/exit"; else tmux -L "$UNIT" display -p -t "$CHILD_WIN" '#{pane_dead_status}'; fi 2>/dev/null) || CHILD_RC=
      # CHILD_NOSTATUS: the pane is dead and neither its shell nor tmux gave a status (issue #29); chain_run logs it
      CHILD_NOSTATUS=
      # shellcheck disable=SC2034
      if [ -z "$CHILD_RC" ] && [ "$d" = 1 ]; then CHILD_NOSTATUS=1; fi
      return 2
    fi
    [ "$el" -le "$TIMEOUT" ] || return 1
    if [ "$el" -lt "${BLAST_OFF_TRUST_SECONDS:-60}" ] &&
       [[ $(tmux -L "$UNIT" capture-pane -p -t "$CHILD_WIN" 2>/dev/null) == *"Yes, I trust this folder"* ]]; then
      tmux -L "$UNIT" send-keys -t "$CHILD_WIN" Down Enter; sleep 2
    fi
    sleep 1
  done
}

# child_screen: the child's last 40 lines on screen, blank lines dropped, into run.log.
child_screen() {
  { echo "--- child's last screen ---"
    tmux -L "$UNIT" capture-pane -p -t "$CHILD_WIN" -S -40 2>/dev/null | sed '/^[[:space:]]*$/d' || echo "(window gone)"
    echo "---"; } >> "$LOG"
}

# child_report <n> [file]: the Stop payload (or failed.json's StopFailure one) into run.log, and its tail
# to stdout (the journal).
child_report() {
  python3 - "$CHILD_DIR/${2:-done.json}" "$1" >> "$LOG" <<'PY'
import json, sys
raw = open(sys.argv[1], errors="replace").read()
try:
    ev = json.loads(raw)
except ValueError:
    ev = None
if not isinstance(ev, dict):  # a bad payload is the child's fault; log it, never abort the runner (Q3)
    print(f"child {sys.argv[2]} Stop payload is not a JSON object: {raw[:200].strip()}")
    sys.exit(0)
print(f"child {sys.argv[2]} session={ev.get('session_id')} transcript={ev.get('transcript_path')}")
if ev.get("error"):
    print(f"child {sys.argv[2]} StopFailure error={ev.get('error')}")
print("--- child's last message ---")
print(ev.get("last_assistant_message") or "(none)")
print("---")
PY
  sed -n "/^child $1 session=/,/^---$/p" "$LOG" | tail -n 40
}

# child_field <name>: a top-level string of the child's payload (done.json, else failed.json), reduced
# to the characters a session id or an error name holds; empty when there is none.
child_field() {
  local f="$CHILD_DIR/done.json"; [ -s "$f" ] || f="$CHILD_DIR/failed.json"
  jq -r --arg k "$1" '.[$k] // empty | strings' "$f" 2>/dev/null | tr -cd 'A-Za-z0-9_-' || true
}

# child_clean: remove the child's dir from the /run/user tmpfs (P2-L1: every child left one). A kept
# window's claude still reads its settings there, so JOB_KEEP_WINDOWS keeps it.
child_clean() {
  [ -z "${JOB_KEEP_WINDOWS:-}" ] && [ -n "${CHILD_DIR:-}" ] || return 0
  rm -rf "$CHILD_DIR"; CHILD_DIR=
}

# Stop the child's scope (claude and anything it started) and close its window. JOB_KEEP_WINDOWS
# keeps a finished child open; a timed-out child is always stopped (child_stop force).
child_stop() {
  [ -z "${JOB_KEEP_WINDOWS:-}" ] || [ "${1:-}" = force ] || return 0
  systemctl --user stop "$CHILD_SCOPE" 2>/dev/null || true
  tmux -L "$UNIT" kill-window -t "$CHILD_WIN" 2>/dev/null || true
}
