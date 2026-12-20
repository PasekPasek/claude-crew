#!/usr/bin/env bash
# PermissionRequest: an agent's permission prompt goes to the coordinator instead of its pane.
# The hook writes the request to <task>/ask/<n>.json, `crew watch` prints "<id> asks <n>: ...",
# the coordinator asks the human, and `crew answer <id> yes|always|no` writes <n>.answer.
# No answer within CREW_ASK_WAIT seconds (default 540): no decision, so the usual prompt shows
# in the pane, as before. Only the human decides; the agent cannot write the answer (guard.sh).
set -uo pipefail
[[ -n ${CREW_TASK_DIR:-} ]] || exit 0
. "$CREW_HOME/hooks/lib.sh"
input=$(cat)
dir=$CREW_TASK_DIR; id=$(basename "$dir"); q=$dir/ask
mkdir -p "$q"
n=$(( $(find "$q" -maxdepth 1 -name '*.json' | wc -l) + 1 ))
summary=$(jq -r '
  .tool_name + ": " + ((.tool_input.command // .tool_input.file_path // .tool_input.url // (.tool_input | tostring)) | tostring)
  ' <<<"$input" | tr '\n' ' ' | cut -c1-300)
printf '%s\n' "$input" > "$q/$n.json"
printf '%s\n' "$summary" > "$q/$n.txt"
crew_journal "$id" ask "$n $summary"

wait=${CREW_ASK_WAIT:-540}; start=$(date +%s)
while [[ ! -f $q/$n.answer ]]; do
  [[ -f $q/$n.settled ]] && exit 0   # answered in the pane; the agent already moved on
  if (( $(date +%s) - start >= wait )) || [[ $(cat "$dir/status" 2>/dev/null) != running ]]; then
    : > "$q/$n.expired"; crew_journal "$id" ask-expired "$n (answer it in the pane)"
    exit 0
  fi
  sleep 1
done

read -r verdict reason < "$q/$n.answer"
case $verdict in
  yes)
    jq -n '{hookSpecificOutput:{hookEventName:"PermissionRequest",decision:{behavior:"allow"}}}' ;;
  always)
    # Claude Code's own suggestion for this request, such as an allow rule for the session.
    jq '{hookSpecificOutput:{hookEventName:"PermissionRequest",decision:({behavior:"allow"}
        + (if (.permission_suggestions // []) | length > 0 then {updatedPermissions:.permission_suggestions} else {} end))}}' <<<"$input" ;;
  *)
    jq -n --arg m "The human said no${reason:+: $reason}. Do not retry it another way; continue inside your ticket without it, or report BLOCKED." \
      '{hookSpecificOutput:{hookEventName:"PermissionRequest",decision:{behavior:"deny",message:$m}}}' ;;
esac
crew_journal "$id" answered "$n $verdict${reason:+ $reason}"
