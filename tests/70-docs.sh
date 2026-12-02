#!/usr/bin/env bash
# 70-docs: the skill, README and deviations table stay in step with the CLI and the guide (phase 7).
# shellcheck source=tests/lib.sh
source "$REPO/tests/lib.sh"

# --- SKILL.md: frontmatter, description under the 1024-char ceiling, the hand-over commands ---
skill="$REPO/skills/blast-off/SKILL.md"
[[ -f $skill ]] || fail "missing skills/blast-off/SKILL.md"
front="$(awk 'NR==1 && /^---$/ {f=1; next} f && /^---$/ {c=1; exit} f {print} END {exit !c}' "$skill")" \
  || fail "SKILL.md frontmatter does not open and close with ---"
grep -qx 'name: blast-off' <<<"$front" || fail "SKILL.md frontmatter name is not blast-off"
desc="$(sed -n 's/^description: //p' <<<"$front")"
[[ $desc =~ ^[A-Za-z] ]] || fail "SKILL.md description is not one plain line: $desc"
(( ${#desc} <= 1024 )) || fail "SKILL.md description is ${#desc} chars, over 1024"
# Line-anchored: the mode bullets, step 3, and the hand-over blocks (3-space indent) under step 7.
for s in '^- \*\*Prompt-only\*\*' '^- \*\*Run\*\*' '^3\. \*\*Confirm the Target set\*\* .*own question' \
  '^   export GH_TOKEN CLAUDE_FLAGS=' '^   blast-off start <job-dir>( |$)' '^   blast-off wait <job-dir>( |$)' '^   blast-off status <job-dir>( |$)' \
  '^   tmux -L blast-off-<name> attach -t job-<name>( |$)' '^   blast-off stop <job-dir>( |$)' \
  '^   Tell the owner too: .*BLAST_OFF_NOTIFY_EMAIL'; do
  grep -qE "$s" "$skill" || fail "SKILL.md has no line matching '$s'"
done
for s in "blast-off preflight <job-dir>" "\`CLAUDE_FLAGS\` is the owner's string, verbatim" "Type it bare, \`blast-off start <job-dir>\`" \
  "! CLAUDE_FLAGS='<owner flags>' blast-off start <job-dir>" "step 7's export and start lines in a terminal"; do
  grep -qF "$s" "$skill" || fail "SKILL.md does not say '$s'"
done
# The fenced block holding the start line holds no stop line: pasted whole, it would stop the job it started.
startblock="$(awk '/^ *```/ {if (f && b ~ /blast-off start <job-dir>/) print b; f = !f; b = ""; next} f {b = b $0 "\n"}' "$skill")"
[[ -n $startblock ]] || fail "SKILL.md has no fenced block holding 'blast-off start <job-dir>'"
! grep -q 'blast-off stop' <<<"$startblock" || fail "SKILL.md's start block also runs blast-off stop: $startblock"
! grep -qE '^ +systemctl --user start' "$skill" || fail "SKILL.md hands over a systemctl line, not blast-off start"

# --- README: every subcommand, every exit code the CLI prints, the big-next-job note ---
readme="$REPO/README.md"
[[ -f $readme ]] || fail "missing README.md"
for c in run start status stop logs resume wait install preflight receipt ci-wait notify; do
  grep -qE "blast-off $c( |\`|$)" "$readme" || fail "README does not show 'blast-off $c'"
done
# Phase 10: a Technical details section, and an options guide row (first cell) for every verb the CLI's case dispatches
grep -qx '## Technical details' "$readme" || fail "README has no '## Technical details' heading"
verbs="$(sed -n '/^case "\${1:-}" in$/,/^esac$/p' "$REPO/bin/blast-off" | sed -nE 's/^  ([^ )]+)\).*/\1/p' | tr '|' '\n' | grep -vxE '\*|""')"
[[ $(wc -w <<<"$verbs") -ge 12 ]] || fail "read $(wc -w <<<"$verbs") verbs from bin/blast-off's case, expected at least 12: $verbs"
guide="$(sed -n '/^## Options guide$/,/^## /p' "$readme" | sed -n 's/^| *\([^|]*\)|.*/\1/p')"
for v in $verbs; do
  grep -qE -- "(^|[ ,])\`$v( |\`)" <<<"$guide" || fail "README options guide has no row for '$v'"
done
codes="$(sed -n '/^# Exit:/,/^set -/p' "$REPO/bin/blast-off" | grep -oE '(^#|Exit:|·) +[0-9]+ ' | grep -oE '[0-9]+')"
[[ $(wc -w <<<"$codes") -eq 10 ]] || fail "bin/blast-off header lists $(wc -w <<<"$codes") exit codes, expected 10: $codes"
for e in $codes; do
  grep -qE "^\| *$e *\|" "$readme" || fail "README exit-code table has no row for $e"
done
grep -q 'big-next-job' "$readme" || fail "README does not say how big-next-job can call blast-off"
for s in "types the bare line" "! CLAUDE_FLAGS='<flags>' blast-off start <job-dir>"; do
  grep -qF "$s" "$readme" || fail "README does not say '$s'"
done
# P3R3-7: the done rules as the owner and the skill read them (flat: however the lines wrap)
R="$(tr '\n' ' ' < "$readme" | tr -s ' ')" K="$(tr '\n' ' ' < "$skill" | tr -s ' ')"
for s in "refuses \`status: done\` (exit 10) while a done row's Status cell says neither \`PR #<pr>\` nor \`no PR\`" \
  'or the file has a second Phase plan heading' 'PRs are read only from those cells, never from prose' \
  '`done (<sha>) · PR #<pr>`' '`done (<sha>) · no PR`' 'row keys (0, 1, 2a)'; do  # P3R5-32, P3R5-22
  [[ $R == *"$s"* ]] || fail "README does not say '$s'"
done
# owner ruling 3 of phase 3: the done gate's threat model, in the spec and beside the README's exit 10
P="$(tr '\n' ' ' < "$REPO/docs/spec.md" | tr -s ' ')"
for s in 'The done gate defends against a child that is lazy or confused, not one that crafts Markdown or HTML to hide a PR from it' \
  "children run as the owner's user with bypass permissions" 'is never refused for its format and never slips the gate'; do
  [[ $R == *"$s"* ]] || fail "README does not say '$s'"
  [[ $P == *"$s"* ]] || fail "docs/spec.md does not say '$s'"
done
for s in 'a phase that opens no PR says `no PR` in brief §5 and closes its row with `no PR`' "logged \"absent, not a pass\", only where that PR's head commit has no file under" \
  'refused at `done` with no override and that `no PR` is no way out'; do
  [[ $K == *"$s"* ]] || fail "SKILL.md does not say '$s'"
done
# A '!' start line without CLAUDE_FLAGS exits 1 (lib/units.sh unit_check).
! grep -qF '! blast-off start' "$skill" "$readme" || fail "SKILL.md or README hands over '! blast-off start' with no CLAUDE_FLAGS"
# #21: the launching session starts in the target repo; the original launcher prompt is kept in docs/
s='inside the target repo (the repo the job changes)'
[[ $R == *"$s"* ]] || fail "README does not say '$s'"
[[ $K == *"$s"* ]] || fail "SKILL.md does not say '$s'"
grep -qx '# Prompt: build the standalone unattended job launcher' "$REPO/docs/2026-11-04-large-job-launcher-prompt.md" || fail "docs/2026-11-04-large-job-launcher-prompt.md does not hold the launcher prompt"
grep -qF '(docs/2026-11-04-large-job-launcher-prompt.md)' "$readme" || fail "README does not link docs/2026-11-04-large-job-launcher-prompt.md"

# --- deviations: one row per guide §5 directive, a disposition and a filled verified cell ---
# Every directive of the systemd guide's §5 template .
GUIDE_DIRECTIVES=(Description Documentation After Wants Type User Group NoNewPrivileges WorkingDirectory
  EnvironmentFile ExecStart Restart RestartSec StartLimitIntervalSec StartLimitBurst
  TimeoutStartSec TimeoutStopSec CPUQuota CPUSchedulingPolicy Nice MemoryHigh MemoryMax
  MemorySwapMax TasksMax LimitNOFILE PrivateTmp ProtectSystem ProtectHome ReadWritePaths
  StandardOutput StandardError SyslogIdentifier KillMode KillSignal FinalKillSignal WantedBy)
dev="$REPO/docs/systemd-guide-deviations.md"
[[ -f $dev ]] || fail "missing docs/systemd-guide-deviations.md"
cell='[^|]*[^ |][^|]*\|'
for d in "${GUIDE_DIRECTIVES[@]}"; do
  line="$(grep -E "^\| *\`$d=\` *\|" "$dev")" || fail "deviations table has no row for $d="
  [[ $line =~ ^\|[^|]+\|\ *(adopted|changed|dropped)\ *\|$cell$cell$ ]] \
    || fail "deviations row for $d= lacks disposition, why or verified: $line"
  verified="${line%|}"; verified="${verified##*|}"
  [[ ${verified,,} =~ ^\ *(yes|partly|n/a|not\ verified)(:|\ *$) ]] \
    || fail "deviations row for $d= verified cell is not yes, partly, n/a or not verified: $line"
done
# #59, owner decision D6: README and SKILL.md give one start rule; "run unattended" starts nothing
for s in 'only when the owner asks' 'has added an allow rule' 'With no matching rule' \
  'is neither an allow rule nor a request to start'; do
  [[ $R == *"$s"* ]] || fail "README does not say '$s'"
  [[ $K == *"$s"* ]] || fail "SKILL.md does not say '$s'"
done
[[ $R != *'with no rule the classifier decides'* ]] || fail "README still lets a session try start with no allow rule"
# #58: run mode under "don't ask me" decides as prompt-only mode does, and still starts nothing
run="$(sed -n '/^- \*\*Run\*\*/,/^$/p' "$skill" | tr '\n' ' ' | tr -s ' ')"
for s in 'When the owner says not to ask' 'go in brief §2 marked as your recommendations' 'the hand-over (step 7) lists each' \
  'Steps 3 and 4 are then done' 'the owner still runs `start`'; do
  [[ $run == *"$s"* ]] || fail "SKILL.md's Run mode bullet does not say '$s'"
done
grep -qE '^3\. \*\*Confirm the Target set\*\* .*' "$skill" && [[ $K == *'or, when the owner said not to ask, once it is in brief §2 marked as your recommendation'* ]] ||
  fail "SKILL.md step 3 has no end for a no-questions instruction"
[[ $R == *"when the owner said not to ask, it stays in §4 with that sentence saying it is a recommendation, not confirmed"* ]] ||
  fail "README's Write a job still has the owner confirm the Target set under a no-questions instruction"
# #60: two jobs in one repo: a README section, preflight's line, the skill's step 1
two="$(sed -n '/^## Two jobs in one repo$/,/^## /p' "$readme" | tr '\n' ' ' | tr -s ' ')"
[[ -n $two ]] || fail "README has no '## Two jobs in one repo' section"
for s in 'sibling jobs in this repo' 'names the other job' 'split by hunk' 'flock -o'; do
  [[ $two == *"$s"* ]] || fail "README's Two jobs in one repo does not say '$s'"
done
[[ $K == *'Other jobs in this repo'*'Two jobs in one repo'* ]] || fail "SKILL.md step 1 does not point at other jobs in the repo"
# #61: every time in brief.md or checkpoint.md comes from the clock, read in the same turn
s='Every time you write into `brief.md` or `checkpoint.md` comes from `date -u +%FT%TZ` run in the same turn'
[[ $K == *"$s"* ]] || fail "SKILL.md step 5 does not say '$s'"
grep -qx 'updated: <UTC time: run `date -u +%FT%TZ` in the same turn, never guess> by child <n>' "$REPO/templates/checkpoint.md" ||
  fail "templates/checkpoint.md's updated: line does not name date -u +%FT%TZ"
# review C-R2: under "don't ask" the Target set still goes in §4, said to be unconfirmed; a running job's
# brief is never edited; the wrong-repo stop holds under "don't ask" too
for s in 'not confirmed by the owner' "Never edit a running job's brief" 'This holds when the owner said not to ask'; do
  [[ $K == *"$s"* ]] || fail "SKILL.md does not say '$s'"
done
[[ $two == *"A running job's brief is left as it is"* ]] || fail "README's Two jobs in one repo lets a launcher edit a running job's brief"
