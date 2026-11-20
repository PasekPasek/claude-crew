#!/usr/bin/env bash
# SessionStart (coordinator): show the board and where crew keeps its files, so a new session
# knows what crew is doing. Works for a repo-mode project and for one with an outside home.
set -uo pipefail
cat >/dev/null
crew_bin="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)/bin/crew"
state=$("$crew_bin" where state 2>/dev/null) || exit 0
[[ -d $state/tasks ]] || exit 0
summary="crew files (the truth; use these paths, not .agents/, unless they say so):
$("$crew_bin" where 2>&1)
crew board:
$("$crew_bin" jobs 2>&1 | head -n 20)
Last journal lines:
$(tail -n 5 "$state/journal.log" 2>/dev/null)"
jq -n --arg c "$summary" '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$c}}'
