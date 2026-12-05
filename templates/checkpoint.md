# Checkpoint: <job title>

status: running
phase: 0 of N — <phase name>
step: <what is happening right now, one line>
updated: <UTC time: run `date -u +%FT%TZ` in the same turn, never guess> by child <n>
worktree: <path> · branch <name> · HEAD <sha> · base <branch or sha>
other worktrees: <path · branch · HEAD, or none>

## Next action
<one exact action the next session takes first>

## Phase plan
| # | Phase | Done when | Status |
|---|---|---|---|
| 0 | <name> | <acceptance> | pending |
| 1 | <name> | <acceptance> | pending |
| 2 | <name> | <acceptance> | pending |

<!-- Rules the runner enforces on this file (blast-off; keep this comment):
- The first status line above is the one the runner reads. Children write only running, done or
  blocked there. paused-cap and paused-limit are the runner's: on a usage limit, checkpoint and end
  the turn; the runner pauses the job itself.
- One `## Phase plan` heading, and no other heading anywhere in this file whose text starts "Phase plan".
  Under it, first, one table: the header (its last cell Status, and no other cell Status), the
  separator, then one row per phase, each from the left margin like the ones above, between pipes,
  with the header's cells; its first cell is the phase's key (0, 1, 2a), its Status cell last. No cell
  holds a pipe, written `|` or `\|`. Notes go under the table after a blank line, as plain text with no `|` and no code fence.
  At done the runner refuses (exit 10) a Phase plan that is not written this way, naming the line.
- A closed row's Status cell starts `done (<sha>)`, <sha> = the commit `blast-off receipt` recorded
  for the phase (gate-logs/phase-<n>.json head_sha). The runner reads the first 7 to 40 character
  hex word in the cell, so replace an older sha, never append a second. After it comes `PR #<n>` or
  `no PR` (the PR rule below).
- ` · usage ...` at the end of a done cell is written by the runner at the child's end. Never edit it.
- Every closed row's Status cell names every PR the phase opened, each as `PR #<n>` (that form, not a
  link or URL), or says `no PR`. Write `no PR` only for a phase the brief says opens no PR; a PR that could
  not be opened is a blocked part (Open or blocked), not `no PR`. The runner refuses done (exit 10)
  for a closed row with neither, and wants a CI record (`blast-off ci-wait`) for each PR named there.
  Past `done (<sha>)` a done row's Status cell holds those PRs or `no PR` and no other number, '#' or
  PR. A PR that is not this job's goes in prose, outside the table.
- An uncommitted path at a child's end must be named here, whole: each file `git status --porcelain
  -uall` lists, from the repo root or the workdir, never absolute, no leading ./ (a directory does not
  name the files in it). A name with no '/' and no '.' (`<bare-name>`) counts only in backticks. An
  unnamed one stops the chain (exit 7).
- Over 150 lines the runner warns before each child: keep counts and pointers here, detail in phases/. -->

## Current phase: <n> — <name>
**Will happen** (written when the phase starts; skill picked per slice)
1. <step> → verify: <check>
2. <step> → verify: <check>

**Progress** (one line per step as it lands, newest last)
- <UTC time> step 1 done: <result, with the command run>

## Completed phases (summary each, newest last)
- **Phase 0, <name>** (done <UTC>, children <a>-<b>). <what now works; gate verdict and receipt;
  review rounds, closed clean or at cap, open finding IDs; PR #<n> or no PR; CI conclusion read>. Hand-backs:
  <child at which step boundary, and the reason, or none>. Ledger `phases/phase-<n>.md`.

## Open or blocked (append only)
- <item needing the owner, with the question and your recommendation; or a blocked part and its patch in phases/>

## Pointers (in the job dir, beside this file)
- Phase reports and review ledgers: `phases/phase-<n>.md`
- Gate logs and receipts: `gate-logs/phase-<n>.log`, `gate-logs/phase-<n>.json`; CI reads `gate-logs/ci-pr-<n>.json`
- Decision log: `<job-dir>/decisions.tsv`
