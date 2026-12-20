#!/usr/bin/env bash
# Stop: an agent may finish only with a report whose first line follows its role's contract.
# Write roles also list what they ran and leave a clean worktree. Every agent gets one reflection
# prompt before the end. Accepting the report is what marks the task done.
set -uo pipefail
[[ -n ${CREW_TASK_DIR:-} ]] || exit 0
. "$CREW_HOME/hooks/lib.sh"
cat >/dev/null
crew_settle_asks
dir=$CREW_TASK_DIR; id=$(basename "$dir")
[[ $(cat "$dir/status" 2>/dev/null) == running ]] || exit 0
# A steer that lands while the agent is wrapping up would never be read: deliver it now and
# keep the agent going. This is not a strike.
if [[ -f $dir/steer.md ]]; then
  seen=$(cat "$dir/.steer-seen" 2>/dev/null || echo 0); total=$(wc -l < "$dir/steer.md")
  if (( total > seen )); then
    echo "$total" > "$dir/.steer-seen"
    jq -n --arg r "Coordinator update arrived before you stopped (it outranks the ticket): $(tail -n +"$((seen + 1))" "$dir/steer.md") -- act on it, update your commits and report, then stop." '{decision:"block",reason:$r}'
    exit 0
  fi
fi
# A finished agent's pane is closed by crew itself, a few seconds after this hook returns, so it never waits on
# the coordinator to remember `crew stop`. Detached: closing the pane ends this agent and its children.
# The report, branch and journal stay. CREW_AUTOSTOP_DELAY=off disables it.
autostop() {
  local delay=${CREW_AUTOSTOP_DELAY:-5}
  [[ $delay == off ]] && return 0
  setsid -f bash -c 'sleep "$1"; cd "$4" && "$2/bin/crew" stop "$3" >/dev/null 2>&1' _ "$delay" "$CREW_HOME" "$id" "${CREW_ROOT:-$PWD}" </dev/null >/dev/null 2>&1 || true
}
report=$dir/result.md
re=$(crew_contract "$CREW_ROLE")
problem=""
if [[ ! -s $report ]]; then
  problem="Write your report to $report before you stop. First line must match: $re"
elif ! head -n1 "$report" | grep -Eq "$re"; then
  problem="The first line of $report must match: $re"
elif crew_writes "$CREW_ROLE" && ! grep -qi '^## Checks run' "$report"; then
  problem="Add a '## Checks run' section to $report: what you ran and what it showed."
elif crew_writes "$CREW_ROLE" && ! head -n1 "$report" | grep -q '^BLOCKED:' \
     && git -C "${CREW_WORKTREE:-.}" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  # Only commits leave the worktree: what is not committed is not reviewed and not merged.
  dirty=$(git -C "$CREW_WORKTREE" status --porcelain 2>/dev/null | head -n 10)
  [[ -n $dirty ]] && problem="Your worktree is not clean; only commits reach the reviewer and the merge. Commit what belongs to the ticket. Restore tracked files you did not mean to change, such as regenerated lockfiles or generated code (git restore <file>), and delete new files that do not belong (scratch files, logs). Then stop again. git status shows:
$dirty"
fi
# One reflection before the end (after Limen's reflection step): what should a future agent know?
# Not a strike. CREW_REFLECT=off disables it.
if [[ -z $problem && ${CREW_REFLECT:-on} != off && ! -f $dir/.reflected ]]; then
  : > "$dir/.reflected"
  extra=""; [[ $CREW_ROLE == docs ]] && extra=" Do not propose more documentation work: this was a docs task."
  jq -n --arg r "Before you stop: did this work reveal something that would change a future agent's decision? Think of product direction, principles, architecture and its reasons, conventions, rejected approaches, non-obvious discoveries, and stale or contradicting docs (vision.md, styleguide.md, README). Usually the answer is no: then just stop again, with no edits and no more research. If one gap matters, append to $report a section '## Proposal' with: area, the claim or gap, why it matters, evidence (a file, test or commit), uncertainty (or \"none known\"). It is a suggestion for the human, not a rule; no secrets, logs or chat.$extra" '{decision:"block",reason:$r}'
  exit 0
fi
if [[ -z $problem ]]; then
  grep -q '^## Proposal' "$report" && crew_journal "$id" proposal "see $report"
  date -Iseconds > "$dir/ended"; echo done > "$dir/status"
  crew_journal "$id" done "$(head -n1 "$report")"
  autostop
  exit 0
fi
strikes=$(( $(cat "$dir/.strikes" 2>/dev/null || echo 0) + 1 ))
echo "$strikes" > "$dir/.strikes"
if (( strikes >= 3 )); then
  date -Iseconds > "$dir/ended"; echo failed > "$dir/status"
  crew_journal "$id" failed "no valid report after 3 tries"
  autostop
  exit 0
fi
jq -n --arg r "$problem" '{decision:"block",reason:$r}'
