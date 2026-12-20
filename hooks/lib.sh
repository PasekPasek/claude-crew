#!/usr/bin/env bash
# Shared by bin/crew and the hooks. Needs CREW_HOME; crew_journal also needs CREW_STATE (or CREW_ROOT).

# crew_paths — find the repo and its project home, and export:
#   CREW_ROOT     the repo (its main checkout, also when called from inside a worktree)
#   CREW_PROJECT  the project home: vision.md, styleguide.md, CODING_STANDARDS.md, settings.json
#   CREW_STATE    tasks, journal, last-pane (never committed)
#   CREW_WT       the folder that holds the agents' worktrees
#   CREW_MODE     repo | home
# The home is the repo itself unless the projects file (CREW_PROJECTS, default
# ~/.config/crew/projects.json) maps the repo to another folder, so a client repo stays untouched:
#   { "/path/to/repo": { "home": "~/kb/crew", "worktrees": "~/projects/repo-wt" } }
# "worktrees" is optional (default: <repo>-wt next to the repo); a plain string is the home.
crew_paths() {
  local top common entry home wts
  top=$(git rev-parse --show-toplevel 2>/dev/null) || return 1
  common=$(git -C "$top" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  CREW_ROOT=$top
  [[ $(basename "$common") == .git ]] && CREW_ROOT=$(dirname "$common")
  CREW_PROJECTS=${CREW_PROJECTS:-${XDG_CONFIG_HOME:-$HOME/.config}/crew/projects.json}
  entry=""
  [[ -f $CREW_PROJECTS ]] && entry=$(jq -c --arg r "$CREW_ROOT" '.[$r] // empty' "$CREW_PROJECTS" 2>/dev/null)
  if [[ -n $entry ]]; then
    home=$(jq -r 'if type == "string" then . else .home // empty end' <<<"$entry")
    wts=$(jq -r 'if type == "object" then .worktrees // empty else empty end' <<<"$entry")
    [[ -n $home ]] || return 2
    CREW_MODE=home
    CREW_PROJECT=$(realpath -m -- "${home/#\~/$HOME}")
    CREW_STATE=$CREW_PROJECT/state
    if [[ -n $wts ]]; then CREW_WT=$(realpath -m -- "${wts/#\~/$HOME}")
    else CREW_WT=$(dirname "$CREW_ROOT")/$(basename "$CREW_ROOT")-wt; fi
  else
    CREW_MODE=repo
    CREW_PROJECT=$CREW_ROOT
    CREW_STATE=$CREW_ROOT/.agents
    CREW_WT=$CREW_STATE/worktrees
  fi
  export CREW_ROOT CREW_PROJECT CREW_STATE CREW_WT CREW_MODE
}

# crew_journal <task-id> <event> [detail...] — append one line; the journal is never edited.
crew_journal() {
  local id=$1 event=$2; shift 2
  local state=${CREW_STATE:-$CREW_ROOT/.agents}
  mkdir -p "$state"
  printf '%s %s %s %s\n' "$(date -Iseconds)" "$id" "$event" "$*" >> "$state/journal.log"
}

# crew_contract <role> — ERE the first line of result.md must match.
crew_contract() {
  case $1 in
    scout) echo '^ANSWER: .+' ;;
    researcher) echo '^VERDICT: .+' ;;
    judge) echo '^(DIVERGENCE|AGREE): .+' ;;
    advisor) echo '^RECOMMEND: .+' ;;
    worker) echo '^(DONE [0-9a-f]{7,40}|BLOCKED: .+)' ;;
    tester|reviewer) echo '^(PASS|FAIL) [0-9a-f]{7,40}' ;;
    docs) echo '^DOCS [0-9a-f]{7,40}' ;;
    *) return 1 ;;
  esac
}

# crew_writes <role> — success if crew.json gives the role any write globs.
crew_writes() {
  jq -e --arg r "$1" '(.write[$r] // []) | length > 0' "$CREW_HOME/crew.json" >/dev/null
}

# crew_settle_asks — the agent moved on (a tool ran, it wants to stop), so any permission request
# still open was answered in the pane: close it, and hooks/ask.sh stops waiting without a decision.
crew_settle_asks() {
  local f n q=$CREW_TASK_DIR/ask
  for f in "$q"/*.json; do
    [[ -f $f ]] || continue
    n=${f%.json}
    [[ -f $n.answer || -f $n.expired || -f $n.settled ]] || : > "$n.settled"
  done
}
