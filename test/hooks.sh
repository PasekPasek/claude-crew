#!/usr/bin/env bash
# Feeds recorded hook JSON into each hook and checks its decision.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"
export CREW_PROJECTS=/nonexistent/projects.json   # repo mode unless a test maps a home
export CREW_HOME; CREW_HOME=$(cd "$here/.." && pwd)
export CREW_AUTOSTOP_DELAY=off   # the autostop test below turns it on
export CREW_REFLECT=off          # the reflection tests below turn it on

setup() { # role -> sets CREW_* for a fresh task
  export CREW_ROOT; CREW_ROOT=$(new_repo)
  export CREW_ROLE=$1
  export CREW_TASK_DIR=$CREW_ROOT/.agents/tasks/T01-x
  export CREW_WORKTREE=$CREW_ROOT/.agents/worktrees/T01-x
  mkdir -p "$CREW_TASK_DIR" "$CREW_WORKTREE"; echo running > "$CREW_TASK_DIR/status"
  echo .agents/ >> "$CREW_ROOT/.git/info/exclude"   # as crew init does with .gitignore
}
write_input() { jq -n --arg t "$1" --arg p "$2" '{tool_name:$t,tool_input:{file_path:$p}}'; }
bash_input() { jq -n --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}'; }
guard() { "$CREW_HOME/hooks/guard.sh"; }
denied() { [[ $(jq -r '.hookSpecificOutput.permissionDecision' <<<"$1" 2>/dev/null) == deny ]]; }

# --- guard ---
setup worker
out=$(write_input Write "$CREW_WORKTREE/src/app.ts" | guard); check "guard: worker writes in worktree" test -z "$out"
out=$(write_input Write "$CREW_ROOT/other.txt" | guard);      check "guard: worker outside worktree denied" denied "$out"
out=$(write_input Edit "$CREW_ROOT/.agents/journal.log" | guard); check "guard: journal edit denied" denied "$out"
out=$(write_input Write "$CREW_TASK_DIR/result.md" | guard);  check "guard: report allowed" test -z "$out"
check "guard: denial journaled" grep -q "T01-x blocked" "$CREW_ROOT/.agents/journal.log"
out=$(bash_input "git push origin crew/T01-x" | guard);       check "guard: git push denied" denied "$out"
out=$(bash_input "git reset --hard HEAD~1" | guard);          check "guard: reset --hard denied" denied "$out"
out=$(bash_input "git status && git commit -m x" | guard);    check "guard: safe git allowed" test -z "$out"
out=$(write_input Write "$CREW_WORKTREE/../../escape.txt" | guard); check "guard: dotdot escape denied" denied "$out"
out=$(bash_input "tail -20 .agents/journal.log" | guard);      check "guard: journal read allowed" test -z "$out"
out=$(bash_input "echo x >> .agents/journal.log" | guard);     check "guard: journal append denied" denied "$out"
out=$(bash_input "sed -i 1d .agents/journal.log" | guard);     check "guard: journal sed -i denied" denied "$out"
out=$(bash_input "npm run dev & sleep 5; pkill -f vite" | guard); check "guard: pkill by name denied" denied "$out"
out=$(bash_input "killall node" | guard);                      check "guard: killall denied" denied "$out"
out=$(bash_input "kill 4242" | guard);                         check "guard: kill by pid allowed" test -z "$out"
setup reviewer
out=$(write_input Write "$CREW_WORKTREE/src/app.ts" | guard); check "guard: reviewer write denied" denied "$out"
check "guard: reason names allowed" contains "$out" "Allowed: nothing"
out=$(write_input Write "$CREW_TASK_DIR/result.md" | guard);  check "guard: reviewer report allowed" test -z "$out"
setup tester
out=$(write_input Write "$CREW_WORKTREE/src/a.test.ts" | guard); check "guard: tester test file allowed" test -z "$out"
out=$(write_input Write "$CREW_WORKTREE/src/a.ts" | guard);   check "guard: tester source denied" denied "$out"
setup docs
out=$(write_input Write "$CREW_WORKTREE/README.md" | guard);     check "guard: docs README allowed" test -z "$out"
out=$(write_input Write "$CREW_WORKTREE/docs/a/b.md" | guard);   check "guard: docs nested docs allowed" test -z "$out"
out=$(write_input Write "$CREW_WORKTREE/src/app.ts" | guard);    check "guard: docs source denied" denied "$out"
for r in researcher judge advisor; do
  setup "$r"
  out=$(write_input Write "$CREW_WORKTREE/notes.md" | guard);    check "guard: $r write denied" denied "$out"
  out=$(write_input Write "$CREW_TASK_DIR/result.md" | guard);   check "guard: $r report allowed" test -z "$out"
done

# --- steer ---
steer() { echo '{"tool_name":"Read"}' | "$CREW_HOME/hooks/steer.sh"; }
ctx() { jq -r '.hookSpecificOutput.additionalContext // ""' <<<"$1" 2>/dev/null; }
setup worker
out=$(steer); check "steer: nothing to say" test -z "$out"
echo "Stay on the login test." >> "$CREW_TASK_DIR/steer.md"
out=$(steer); check "steer: new line delivered" contains "$(ctx "$out")" "Stay on the login test."
out=$(steer); check "steer: delivered once" test -z "$out"
echo 24 > "$CREW_TASK_DIR/.calls"
out=$(steer); check "steer: reminder on 25th call" contains "$(ctx "$out")" "report what you ran"

# --- stop-gate ---
gate() { echo '{"stop_hook_active":false}' | "$CREW_HOME/hooks/stop-gate.sh"; }
blocked() { [[ $(jq -r '.decision' <<<"$1" 2>/dev/null) == block ]]; }
setup worker
out=$(gate); check "gate: no report blocks" blocked "$out"
echo "all good" > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: wrong first line blocks" blocked "$out"
check "gate: reason shows contract" contains "$out" "DONE"
printf 'DONE abc1234\n\n## What changed\nx\n' > "$CREW_TASK_DIR/result.md"
rm -f "$CREW_TASK_DIR/.strikes"
out=$(gate); check "gate: worker needs Checks run" blocked "$out"
printf 'DONE abc1234\n\n## Checks run\nnpm test: 12 passed\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: valid report passes" test -z "$out"
check "gate: status done" grep -qx done "$CREW_TASK_DIR/status"
check "gate: done journaled" grep -q "T01-x done DONE abc1234" "$CREW_ROOT/.agents/journal.log"
# autostop: a done agent's pane closes by itself, through `crew stop`, without the coordinator.
setup worker
export CREW_HERDR=$here/fake-herdr FAKE_HERDR_LOG; FAKE_HERDR_LOG=$(mktemp)
echo w1:p7 > "$CREW_TASK_DIR/pane"
printf 'DONE abc1234\n\n## Checks run\nok\n' > "$CREW_TASK_DIR/result.md"
out=$( (cd "$CREW_WORKTREE" && CREW_AUTOSTOP_DELAY=0 gate) ); check "autostop: gate still passes" test -z "$out"
for _ in $(seq 50); do grep -q "pane close w1:p7" "$FAKE_HERDR_LOG" && break; sleep 0.1; done
check "autostop: pane closed" grep -q "pane close w1:p7" "$FAKE_HERDR_LOG"
check "autostop: status stays done" grep -qx done "$CREW_TASK_DIR/status"
check "autostop: report kept" test -s "$CREW_TASK_DIR/result.md"
setup worker
: > "$FAKE_HERDR_LOG"; echo w1:p8 > "$CREW_TASK_DIR/pane"
printf 'DONE abc1234\n\n## Checks run\nok\n' > "$CREW_TASK_DIR/result.md"
gate >/dev/null; sleep 0.5
check "autostop: off leaves the pane" test ! -s "$FAKE_HERDR_LOG"
unset CREW_HERDR
setup worker
printf 'DONE abc1234\n\n## Checks run\nok\n' > "$CREW_TASK_DIR/result.md"
echo "Also update the README." >> "$CREW_TASK_DIR/steer.md"
out=$(gate); check "gate: unread steer blocks stop" blocked "$out"
check "gate: unread steer delivered" contains "$out" "Also update the README."
check "gate: unread steer is not a strike" test ! -f "$CREW_TASK_DIR/.strikes"
out=$(gate); check "gate: after steer read, stop allowed" test -z "$out"
# clean worktree: only commits leave, so a writing role may not stop with uncommitted work.
real_wt() { git -C "$CREW_WORKTREE" init -q; git -C "$CREW_WORKTREE" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init; }
setup worker; real_wt
printf 'DONE abc1234\n\n## Checks run\nok\n' > "$CREW_TASK_DIR/result.md"
echo scratch > "$CREW_WORKTREE/notes.txt"
out=$(gate); check "clean: dirty worktree blocks" blocked "$out"
check "clean: reason names the file" contains "$out" "notes.txt"
check "clean: says to restore generated files" contains "$out" "git restore"
check "clean: still running" grep -qx running "$CREW_TASK_DIR/status"
rm "$CREW_WORKTREE/notes.txt"
out=$(gate); check "clean: clean worktree passes" test -z "$out"
setup worker; real_wt
printf 'BLOCKED: the API key is missing\n\n## Checks run\nnone\n' > "$CREW_TASK_DIR/result.md"
echo half > "$CREW_WORKTREE/half.txt"
out=$(gate); check "clean: BLOCKED may leave work" test -z "$out"
setup scout; real_wt
printf 'ANSWER: x\n' > "$CREW_TASK_DIR/result.md"; echo x > "$CREW_WORKTREE/probe.txt"
out=$(gate); check "clean: read-only role not checked" test -z "$out"
# reflection: one prompt before the end, then the agent may stop; a proposal is journaled.
export CREW_REFLECT=on
setup worker
printf 'DONE abc1234\n\n## Checks run\nok\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "reflect: first valid stop is held" blocked "$out"
check "reflect: asks about future agents" contains "$out" "future agent"
check "reflect: names Proposal" contains "$out" "## Proposal"
check "reflect: not a strike" test ! -f "$CREW_TASK_DIR/.strikes"
check "reflect: still running" grep -qx running "$CREW_TASK_DIR/status"
out=$(gate); check "reflect: asked once" test -z "$out"
check "reflect: then done" grep -qx done "$CREW_TASK_DIR/status"
check "reflect: no proposal, no journal line" bash -c '! grep -q "T01-x proposal" "$1"' _ "$CREW_ROOT/.agents/journal.log"
setup worker
printf 'DONE abc1234\n\n## Checks run\nok\n' > "$CREW_TASK_DIR/result.md"
gate >/dev/null
printf '\n## Proposal\nstyleguide.md: says npm, repo uses pnpm (package.json). none known\n' >> "$CREW_TASK_DIR/result.md"
out=$(gate); check "reflect: proposal accepted" test -z "$out"
check "reflect: proposal journaled" grep -q "T01-x proposal" "$CREW_ROOT/.agents/journal.log"
setup worker
echo "wrong" > "$CREW_TASK_DIR/result.md"
out=$(gate); check "reflect: bad report fixed first" contains "$out" "must match"
setup docs
printf 'DOCS abc1234\n\n## Checks run\nok\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "reflect: docs told not to propose docs work" contains "$out" "this was a docs task"
export CREW_REFLECT=off
setup scout
printf 'ANSWER: auth lives in src/auth\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: scout needs no Checks run" test -z "$out"
setup researcher
printf 'VERDICT: use fetch, not axios\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: researcher verdict passes" test -z "$out"
setup judge
printf 'AGREE: both say fetch\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: judge agree passes" test -z "$out"
setup judge
printf 'VERDICT: fetch\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: judge needs DIVERGENCE or AGREE" blocked "$out"
setup advisor
printf 'RECOMMEND: one JSON file per run\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: advisor recommend passes" test -z "$out"
setup tester
printf 'PASS abc1234\n\n## Tests added\nx\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: tester needs Checks run" blocked "$out"
printf 'FAIL abc1234\n\n## Checks run\nnpm test: 1 failed\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: tester fail report passes" test -z "$out"
setup docs
printf 'DOCS abc1234\n\n## Checks run\nmake demo: ok\n' > "$CREW_TASK_DIR/result.md"
out=$(gate); check "gate: docs report passes" test -z "$out"
setup reviewer
gate >/dev/null; gate >/dev/null; out=$(gate)
check "gate: third strike lets it stop" test -z "$out"
check "gate: third strike marks failed" grep -qx failed "$CREW_TASK_DIR/status"

# --- ask: a permission request goes to the coordinator, the human answers ---
ask() { jq -n --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c},permission_suggestions:[{type:"addRules",rules:[{toolName:"Bash",ruleContent:"npm install:*"}],behavior:"allow",destination:"session"}]}' \
        | CREW_ASK_WAIT=${2:-10} "$CREW_HOME/hooks/ask.sh"; }
decision() { jq -r '.hookSpecificOutput.decision.behavior' <<<"$1" 2>/dev/null; }
setup worker
( sleep 1; echo "yes" > "$CREW_TASK_DIR/ask/1.answer" ) &
out=$(ask "npm install left-pad")
check "ask: request written" grep -q "npm install left-pad" "$CREW_TASK_DIR/ask/1.txt"
check "ask: yes allows" test "$(decision "$out")" = allow
check "ask: yes adds no rule" test "$(jq -r '.hookSpecificOutput.decision.updatedPermissions' <<<"$out")" = null
check "ask: journaled" grep -q "T01-x ask 1 Bash: npm install left-pad" "$CREW_ROOT/.agents/journal.log"
check "ask: answer journaled" grep -q "T01-x answered 1 yes" "$CREW_ROOT/.agents/journal.log"
( sleep 1; echo "always" > "$CREW_TASK_DIR/ask/2.answer" ) &
out=$(ask "npm install zod")
check "ask: always allows" test "$(decision "$out")" = allow
check "ask: always keeps the suggested rule" contains "$out" "npm install:*"
( sleep 1; echo "no use the vendored copy" > "$CREW_TASK_DIR/ask/3.answer" ) &
out=$(ask "docker compose up")
check "ask: no denies" test "$(decision "$out")" = deny
check "ask: reason reaches the agent" contains "$out" "use the vendored copy"
out=$(ask "docker system prune" 2)
check "ask: no answer means no decision" test -z "$out"
check "ask: expiry recorded" test -f "$CREW_TASK_DIR/ask/4.expired"
echo done > "$CREW_TASK_DIR/status"
out=$(ask "npm ci" 10); check "ask: stops waiting when the task ends" test -z "$out"
unset CREW_TASK_DIR
out=$(ask "npm ci"); check "ask: silent outside crew" test -z "$out"
setup worker
out=$(bash_input "crew answer T01-x 1 yes" | guard); check "guard: agent cannot answer itself" denied "$out"
out=$(bash_input "echo yes > ../.agents/tasks/T01-x/ask/1.answer" | guard); check "guard: agent cannot write an answer file" denied "$out"
out=$(bash_input "npm run answers" | guard); check "guard: ordinary command passes" test -z "$out"
out=$(bash_input "cat src/quiz.answer.ts" | guard); check "guard: a .answer source file is fine" test -z "$out"
# answered in the pane: the next tool call (PostToolUse) settles the request and the hook stops waiting.
setup worker
( ask "docker ps" 30 > "$CREW_TASK_DIR/hook.out" ) &
for _ in $(seq 50); do [[ -f $CREW_TASK_DIR/ask/1.json ]] && break; sleep 0.1; done
start=$(date +%s); steer >/dev/null; wait
check "ask: settled by the next tool call" test -f "$CREW_TASK_DIR/ask/1.settled"
check "ask: settled hook gives no decision" test ! -s "$CREW_TASK_DIR/hook.out"
check "ask: settled hook stops at once" test $(( $(date +%s) - start )) -lt 5
check "ask: settled is not expired" test ! -f "$CREW_TASK_DIR/ask/1.expired"

# --- board ---
setup worker
echo "# T01" > "$CREW_TASK_DIR/ticket.md"; echo "w1:p1" > "$CREW_TASK_DIR/pane"
crew_journal T01-x spawn "role=worker" 2>/dev/null || (. "$CREW_HOME/hooks/lib.sh"; crew_journal T01-x spawn "role=worker")
out=$(cd "$CREW_ROOT" && CREW_HERDR=$here/fake-herdr FAKE_HERDR_LOG=/dev/null "$CREW_HOME/hooks/board.sh" <<<'{}')
check "board: context has table" contains "$(jq -r '.hookSpecificOutput.additionalContext' <<<"$out")" "T01-x"
check "board: context has journal" contains "$out" "spawn"
out=$(cd "$(mktemp -d)" && "$CREW_HOME/hooks/board.sh" <<<'{}'); check "board: silent outside crew repos" test -z "$out"

# --- agent files ---
# Every role with a report contract has an agent file and the other way round; frontmatter is sane;
# a role without write globs may not Edit (it still Writes its report, which guard allows).
. "$CREW_HOME/hooks/lib.sh"
for f in "$CREW_HOME"/agents/crew-*.md; do
  r=$(basename "$f" .md); r=${r#crew-}
  fm=$(awk 'NR==1&&/^---$/{on=1;next} on&&/^---$/{exit} on' "$f")
  check "agent $r: name matches file" grep -qx "name: crew-$r" <<<"$fm"
  check "agent $r: model set" grep -Eqx 'model: (haiku|sonnet|opus)' <<<"$fm"
  check "agent $r: effort set" grep -Eqx 'effort: (low|medium|high)' <<<"$fm"
  check "agent $r: has contract" crew_contract "$r"
  check "agent $r: at most 40 lines (README promise)" test "$(wc -l < "$f")" -le 40
  first=$(crew_contract "$r" | sed 's/^\^//; s/^(//; s/[^A-Z].*//')
  check "agent $r: report shape names contract" grep -q "^    $first" "$f"
  if crew_writes "$r"; then
    check "agent $r: writer keeps Edit" bash -c '! grep -q "^disallowedTools:.*Edit" <<<"$1"' _ "$fm"
  else
    check "agent $r: read-only has no Edit" grep -q '^disallowedTools:.*Edit' <<<"$fm"
  fi
done
for r in scout researcher judge advisor worker tester reviewer docs; do
  check "role $r: agent file exists" test -f "$CREW_HOME/agents/crew-$r.md"
done

# --- worker.json ---
check "settings: valid json" jq -e '.hooks.PreToolUse and .hooks.PostToolUse and .hooks.Stop and .hooks.PermissionRequest' "$CREW_HOME/hooks/worker.json"

finish
