#!/usr/bin/env bash
# Runs crew in a throwaway repo against a fake herdr.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
. "$here/lib.sh"
export CREW_PROJECTS=/nonexistent/projects.json   # repo mode unless a test maps a home
crew=$here/../bin/crew
CREW_HOME_UNDER_TEST=$(cd "$here/.." && pwd)
export CREW_HERDR=$here/fake-herdr FAKE_HERDR_LOG; FAKE_HERDR_LOG=$(mktemp)
repo=$(new_repo); cd "$repo"
ticket() { mkdir -p ".agents/tasks/$1"; printf '# %s\n\n**What to build:** x\n\n**Blocked by:** None\n' "$1" > ".agents/tasks/$1/ticket.md"; }

# --- init ---
out=$("$crew" init 2>&1); check "init: next hint" contains "$out" "next:"
check "init: gitignore" grep -qx '.agents/' .gitignore
check "init: vision stub" test -f vision.md
check "init: styleguide stub" test -f styleguide.md
check "init: board hook" grep -q board.sh .claude/settings.local.json
"$crew" init >/dev/null 2>&1
check "init: idempotent hook" test "$(grep -c board.sh .claude/settings.local.json)" -eq 1
fakehome=$(mktemp -d); mkdir -p "$fakehome/.claude"
echo '{"permissions":{"ask":["Bash(git commit:*)","Bash(docker:*)"]}}' > "$fakehome/.claude/settings.json"
out=$(HOME=$fakehome "$crew" init 2>&1); check "init: warns about ask rule" contains "$out" "Bash(git commit:*)"
check "init: ignores unrelated ask rule" bash -c '! grep -q docker <<<"$1"' _ "$out"
out=$(HOME=$(mktemp -d) "$crew" init 2>&1); check "init: no warning without rules" bash -c '! grep -q warning <<<"$1"' _ "$out"

# --- spawn ---
out=$("$crew" spawn T01-login --role worker 2>&1); check "spawn: needs ticket" contains "$out" "no ticket"
ticket T01-login
out=$("$crew" spawn T01-login --role nobody 2>&1); check "spawn: unknown role" contains "$out" "no agent crew-nobody"
out=$("$crew" spawn T01-login --role worker 2>&1); check "spawn: started" contains "$out" "started T01-login (worker, sonnet)"
check "spawn: status running" grep -qx running .agents/tasks/T01-login/status
check "spawn: branch created" git show-ref --verify --quiet refs/heads/crew/T01-login
check "spawn: worktree" test -d .agents/worktrees/T01-login
log=$(cat "$FAKE_HERDR_LOG")
check "spawn: agent flag" contains "$log" "--agent crew-worker"
check "spawn: settings flag" contains "$log" "hooks/worker.json"
check "spawn: env role" contains "$log" "--env CREW_ROLE=worker"
check "spawn: next says Monitor" contains "$out" "with the Monitor tool"
check "spawn: prompt names ticket" contains "$log" "agent prompt t01-login"
check "spawn: journaled" grep -q "T01-login spawn role=worker" .agents/journal.log
check "nearby: none when alone" bash -c '! grep -q "Nearby work" "$1"' _ "$FAKE_HERDR_LOG"
check "standards: worker not told" bash -c '! grep -q "project standards" "$1"' _ "$FAKE_HERDR_LOG"
out=$("$crew" spawn T01-login --role worker 2>&1); check "spawn: no double run" contains "$out" "already running"
ticket T02-review
out=$("$crew" spawn T02-review --role reviewer --branch crew/T01-login 2>&1); check "spawn: reviewer" contains "$out" "started T02-review (reviewer, opus)"
check "spawn: reviewer detached" test -z "$(git -C .agents/worktrees/T02-review symbolic-ref -q HEAD)"
ticket T03-a; ticket T04-b
"$crew" spawn T03-a --role scout >/dev/null 2>&1
out=$("$crew" spawn T04-b --role scout 2>&1); check "spawn: parallel limit" contains "$out" "limit of 3"

# --- steer ---
out=$("$crew" steer T01-login "Keep the change small." 2>&1); check "steer: ok" contains "$out" "steered T01-login"
check "steer: file" grep -qx "Keep the change small." .agents/tasks/T01-login/steer.md
out=$("$crew" steer T04-b "x" 2>&1); check "steer: only running" contains "$out" "not running"

# --- jobs ---
out=$("$crew" jobs 2>&1)
check "jobs: header" contains "$out" "TASK"
check "jobs: row" contains "$out" "T01-login"
FAKE_HERDR_DEAD=1 "$crew" jobs >/dev/null 2>&1
check "jobs: dead pane failed" grep -qx failed .agents/tasks/T03-a/status
check "jobs: failure journaled" grep -q "T03-a failed pane closed" .agents/journal.log

# --- stop ---
out=$("$crew" stop T02-review 2>&1); check "stop: ok" contains "$out" "stopped T02-review"
check "stop: pane closed" grep -q "pane close w1:p9" "$FAKE_HERDR_LOG"
check "stop: read-only worktree removed" test ! -d .agents/worktrees/T02-review
check "stop: write worktree kept" test -d .agents/worktrees/T01-login

# --- log ---
"$crew" log T01-login merge abc1234 >/dev/null 2>&1
check "log: merge journaled" grep -q "T01-login merge abc1234" .agents/journal.log

# --- watch ---
echo running > .agents/tasks/T04-b/status
( sleep 2; echo done > .agents/tasks/T04-b/status; echo "ANSWER: here" > .agents/tasks/T04-b/result.md ) &
out=$(CREW_WATCH_INTERVAL=1 timeout 5 "$crew" watch 2>&1 || true)
check "watch: reports change" contains "$out" "T04-b done ANSWER: here"

# --- blocked agents ---
export FAKE_HERDR_STATUS_FILE; FAKE_HERDR_STATUS_FILE=$(mktemp)
echo running > .agents/tasks/T04-b/status; echo w1:p9 > .agents/tasks/T04-b/pane
echo blocked > "$FAKE_HERDR_STATUS_FILE"
out=$("$crew" jobs 2>&1); check "jobs: shows blocked" contains "$out" "blocked"
check "jobs: next says peek" contains "$out" "crew peek"
check "jobs: status file stays running" grep -qx running .agents/tasks/T04-b/status
( sleep 2; echo working > "$FAKE_HERDR_STATUS_FILE" ) &
out=$(CREW_WATCH_INTERVAL=1 timeout 5 "$crew" watch 2>&1 || true)
check "watch: reports blocked" contains "$out" "T04-b blocked"
check "watch: reports unblocked" contains "$out" "T04-b unblocked"
out=$("$crew" peek T04-b 2>&1); check "peek: shows the prompt" contains "$out" "Do you want to proceed?"
out=$("$crew" journal 5 2>&1);   check "journal: shows recent lines" contains "$out" "merge abc1234"
echo working > "$FAKE_HERDR_STATUS_FILE"

# --- asks and answer: the human answers an agent's permission request through crew ---
d=.agents/tasks/T04-b; echo running > $d/status; mkdir -p $d/ask
echo '{}' > $d/ask/1.json; echo "Bash: npm install left-pad" > $d/ask/1.txt
out=$("$crew" asks 2>&1); check "asks: lists the request" contains "$out" "T04-b 1 Bash: npm install left-pad"
out=$(CREW_WATCH_INTERVAL=1 timeout 3 "$crew" watch 2>&1 || true)
check "watch: reports asks" contains "$out" "T04-b asks 1: Bash: npm install left-pad"
check "watch: asks once" test "$(grep -c 'asks 1' <<<"$out")" = 1
# The same prompt shows in the pane, so Herdr says blocked: watch stays quiet about it.
echo blocked > "$FAKE_HERDR_STATUS_FILE"; echo w1:p9 > $d/pane
out=$(CREW_WATCH_INTERVAL=1 timeout 3 "$crew" watch 2>&1 || true)
check "watch: open ask hides blocked" bash -c '! grep -q "T04-b blocked" <<<"$1"' _ "$out"
echo working > "$FAKE_HERDR_STATUS_FILE"
out=$("$crew" answer T04-b maybe 2>&1); check "answer: only yes, always or no" contains "$out" "answer yes, always or no"
out=$("$crew" answer T04-b no "use the lockfile" 2>&1); check "answer: latest request by default" contains "$out" "answered T04-b request 1: no"
check "answer: file written" grep -qx "no use the lockfile" $d/ask/1.answer
out=$("$crew" answer T04-b 1 yes 2>&1); check "answer: not twice" contains "$out" "already answered"
out=$("$crew" asks 2>&1); check "asks: none left" contains "$out" "no agent waits"
echo '{}' > $d/ask/2.json; : > $d/ask/2.expired
out=$("$crew" answer T04-b 2 yes 2>&1); check "answer: expired goes to the pane" contains "$out" "expired"
echo '{}' > $d/ask/3.json; : > $d/ask/3.settled
out=$("$crew" asks 2>&1); check "asks: settled is not open" contains "$out" "no agent waits"
out=$("$crew" answer T04-b 3 yes 2>&1); check "answer: settled was answered in the pane" contains "$out" "answered in the pane"
echo done > $d/status

# --- the other five roles ---
for st in .agents/tasks/*/status; do echo done > "$st"; done
git -C .agents/worktrees/T01-login -c user.email=t@t -c user.name=t commit -q --allow-empty -m "T01-login work"
echo "Use tabs." > .agents/worktrees/T01-login/styleguide.md
git -C .agents/worktrees/T01-login add styleguide.md
git -C .agents/worktrees/T01-login -c user.email=t@t -c user.name=t commit -q -m "T01-login: change the styleguide"
work=$(git rev-parse crew/T01-login)
# re-review: the same review task runs again after a repair, on the branch's new tip.
echo "FAIL abc1234" > .agents/tasks/T02-review/result.md; echo queued > .agents/tasks/T02-review/status
: > "$FAKE_HERDR_LOG"
out=$("$crew" spawn T02-review --role reviewer --branch crew/T01-login 2>&1); check "re-review: started" contains "$out" "started T02-review"
check "re-review: worktree at new tip" test "$(git -C .agents/worktrees/T02-review rev-parse HEAD)" = "$work"
check "re-review: first review kept" grep -qx "FAIL abc1234" .agents/tasks/T02-review/result.prev.md
check "re-review: reviewer told" grep -q "This is a re-review: your previous review is .*result.prev.md" "$FAKE_HERDR_LOG"
check "standards: reviewer told the branch changes them" grep -q "changes the project standards (styleguide.md)" "$FAKE_HERDR_LOG"
echo done > .agents/tasks/T02-review/status
ticket T06-test
out=$("$crew" spawn T06-test --role tester --branch crew/T01-login 2>&1); check "spawn: tester" contains "$out" "started T06-test (tester, sonnet)"
check "spawn: tester own branch" git show-ref --verify --quiet refs/heads/crew/T06-test
check "spawn: tester starts from worker" test "$(git rev-parse crew/T06-test)" = "$work"
check "spawn: worker branch untouched" test "$(git -C .agents/worktrees/T01-login symbolic-ref --short HEAD)" = crew/T01-login
check "spawn: tester branch recorded" grep -qx crew/T06-test .agents/tasks/T06-test/branch
check "spawn: tester told its base" grep -q "starts from crew/T01-login" "$FAKE_HERDR_LOG"
ticket T07-docs
out=$("$crew" spawn T07-docs --role docs 2>&1); check "spawn: docs" contains "$out" "started T07-docs (docs, haiku)"
check "nearby: writer sees the running tester" grep -q "Nearby work now running: T06-test (tester, crew/T06-test: T06-test)" "$FAKE_HERDR_LOG"
check "spawn: docs own branch" git show-ref --verify --quiet refs/heads/crew/T07-docs
for st in .agents/tasks/*/status; do echo done > "$st"; done
ticket T08-research-a; ticket T08-research-b; ticket T08-judge
out=$("$crew" spawn T08-research-a --role researcher 2>&1); check "spawn: researcher" contains "$out" "(researcher, sonnet)"
out=$("$crew" spawn T08-research-b --role researcher --model opus 2>&1); check "spawn: second researcher on opus" contains "$out" "(researcher, opus)"
out=$("$crew" spawn T08-judge --role judge 2>&1); check "spawn: judge" contains "$out" "(judge, opus)"
check "spawn: judge detached" test -z "$(git -C .agents/worktrees/T08-judge symbolic-ref -q HEAD)"
check "spawn: judge no branch" bash -c '! git show-ref --verify --quiet refs/heads/crew/T08-judge'
for st in .agents/tasks/*/status; do echo done > "$st"; done
ticket T09-advise
out=$("$crew" spawn T09-advise --role advisor 2>&1); check "spawn: advisor" contains "$out" "(advisor, opus)"
ticket T10-bad
out=$("$crew" spawn T10-bad --role tester --branch crew/nope 2>&1); check "spawn: bad base explained" contains "$out" "could not start crew/T10-bad from crew/nope"
for st in .agents/tasks/*/status; do echo done > "$st"; done

# --- failed start retry ---
ticket T05-retry
FAKE_HERDR_START_FAIL=1 "$crew" spawn T05-retry --role scout >/dev/null 2>&1
check "retry: failed start keeps pane id" test -f .agents/tasks/T05-retry/pane
check "retry: failed start not running" test ! -f .agents/tasks/T05-retry/status
: > "$FAKE_HERDR_LOG"
"$crew" spawn T05-retry --role scout >/dev/null 2>&1
check "retry: stale pane closed" grep -q "pane close w1:p9" "$FAKE_HERDR_LOG"
check "retry: second start runs" grep -qx running .agents/tasks/T05-retry/status
# A startup dialog answered while crew waits: the same spawn carries on.
echo done > .agents/tasks/T05-retry/status
ticket T05-dialog
out=$(FAKE_HERDR_START_FAIL=1 FAKE_HERDR_DIALOG_ANSWERED=1 "$crew" spawn T05-dialog --role scout 2>&1)
check "dialog: says it waits" contains "$out" "shows a dialog in pane"
check "dialog: answered start runs" grep -qx running .agents/tasks/T05-dialog/status
echo done > .agents/tasks/T05-dialog/status

# --- project home outside the repo ---
repo2=$(new_repo); cd "$repo2"
echo 'keep' > .gitignore; git add .gitignore; git -c user.email=t@t -c user.name=t commit -qm gi
cfgdir=$(mktemp -d); home2=$(mktemp -d)/kb/crew; wt2=$(mktemp -d)/repo2-wt
export CREW_PROJECTS=$cfgdir/projects.json
jq -n --arg r "$repo2" --arg h "$home2" --arg w "$wt2" '{($r): {home: $h, worktrees: $w}}' > "$CREW_PROJECTS"
out=$("$crew" where mode 2>&1); check "home: mode" test "$out" = home
out=$("$crew" where state 2>&1); check "home: state in home" test "$out" = "$home2/state"
out=$("$crew" init 2>&1); check "home: init says nothing written" contains "$out" "nothing written to the repo"
check "home: repo untouched" test -z "$(git status --porcelain --ignored)"
check "home: vision in home" test -f "$home2/vision.md"
check "home: state ignored" grep -qx 'state/' "$home2/.gitignore"
check "home: board hook in home settings" grep -q board.sh "$home2/settings.json"
check "home: worktrees folder" test -d "$wt2"
"$crew" init >/dev/null 2>&1
check "home: idempotent gitignore" test "$(grep -c 'state/' "$home2/.gitignore")" -eq 1
mkdir -p "$home2/state/tasks/T01-a"; printf '# T01-a\n' > "$home2/state/tasks/T01-a/ticket.md"
: > "$FAKE_HERDR_LOG"
out=$("$crew" spawn T01-a --role worker 2>&1); check "home: spawn" contains "$out" "started T01-a"
check "home: worktree outside repo" test -d "$wt2/T01-a"
check "home: still nothing in repo" test -z "$(git status --porcelain --ignored)"
log=$(cat "$FAKE_HERDR_LOG")
check "home: agent can read home" contains "$log" "--add-dir $home2"
check "home: state passed to hooks" contains "$log" "--env CREW_STATE=$home2/state"
check "home: prompt names home vision" contains "$log" "$home2/vision.md"
check "home: journal in home" grep -q "T01-a spawn" "$home2/state/journal.log"
out=$(cd "$wt2/T01-a" && "$crew" where root 2>&1); check "home: root from inside a worktree" test "$out" = "$repo2"
out=$(cd "$wt2/T01-a" && "$crew" jobs 2>&1); check "home: jobs from a worktree" contains "$out" "T01-a"
out=$(CREW_CLAUDE=echo "$crew" claude --model x 2>&1)
check "home: coordinator gets home settings" contains "$out" "--settings $home2/settings.json"
check "home: coordinator passes args" contains "$out" "--model x"
out=$(CREW_HERDR=$here/fake-herdr "$CREW_HOME_UNDER_TEST/hooks/board.sh" <<<'{}' 2>&1)
check "home: board names home tasks" contains "$out" "$home2/state/tasks"
"$crew" stop T01-a >/dev/null 2>&1
echo '{"'"$repo2"'": {"worktrees": "/x"}}' > "$CREW_PROJECTS"
out=$("$crew" where 2>&1); check "home: entry without home explained" contains "$out" 'without a "home"'
echo '{"'"$repo2"'": "'"$home2"'"}' > "$CREW_PROJECTS"
out=$("$crew" where worktrees 2>&1); check "home: string entry, default worktrees" test "$out" = "$(dirname "$repo2")/$(basename "$repo2")-wt"
export CREW_PROJECTS=/nonexistent/projects.json

finish
