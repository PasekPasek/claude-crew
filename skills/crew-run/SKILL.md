---
name: crew-run
description: Run approved crew tickets — spawn the frontier, watch status, steer, review, and merge only with the human's yes. Use after crew-plan, or when the user asks crew to continue.
---

# crew-run

Keep your own context small: refer to tasks by path, read reports when they arrive, never paste files into prompts.

1. Start the watcher once: run `crew watch` with the Monitor tool, never in a Bash background or a pipe: it never exits, so a pipe like `| tail` reports nothing. Each line it prints is a wake-up: `<id> <status> <first line of the report>`, or `<id> blocked` / `<id> unblocked`. A Monitor expires; re-arm it while any task is queued or running.
   - `<id> blocked` means the agent waits on a prompt (a permission, a dialog). Run `crew peek <id>`, then tell the human at once: which pane, what it asks, and whether you recommend yes. Warn when the command would touch anything outside the agent's worktree (kill by name, rm outside, network writes).
2. Spawn the frontier: every `queued` ticket whose blockers are all `done` and merged, with `crew spawn <id> --role <role>`. `crew` refuses past the parallel limit; the rest waits.
3. While agents work, stay available to the human. To correct an agent, `crew steer <id> "<one clear instruction>"`.
4. On a worker's `done`: read its `result.md`. `BLOCKED:` → tell the human. `DONE <sha>` → write a review ticket `<state>/tasks/<id>-review/ticket.md` that points to the worker's ticket and names what to prove with a script (numbers, formats, contracts, a fresh-clone run), then `crew spawn <id>-review --role reviewer --branch crew/<id>`. The reviewer's model follows risk: `--model sonnet` for routine slices, the default (opus) for the core logic and the final integration.
5. On the reviewer's report: `PASS` → show the human the reviewer's summary and `git diff --stat main...crew/<id>`, and ask to merge. Merge only on a clear yes, with `git merge --no-ff crew/<id>`, then `crew log <id> merge <sha>`. `FAIL` → one repair: `crew steer` is not enough once a worker is done, so write the reviewer's "For the coordinator" list into the worker's ticket under `## Repair 1`, run `echo queued > <state>/tasks/<id>/status`, then `crew spawn <id> --role worker` again. When the repair is `DONE`, re-review with the same review task, not a new one: `echo queued > <state>/tasks/<id>-review/status`, then `crew spawn <id>-review --role reviewer --branch crew/<id>`. crew keeps the first review as `result.prev.md`, tells the reviewer it is a re-review and moves its worktree to the new tip; the reviewer checks the old blockers first, then only the new commits. A second `FAIL` goes to the human, with the reviewer's convergence note (shared cause, simpler fix, or split) as the first thing you show. A `PASS` with findings that block a later ticket (an ambiguous contract, a missing budget) is not clean: say so to the human and propose a repair before the merge.
   - Optional tester: when a slice's risk is in edge cases the worker may not have tried, `crew spawn <id>-test --role tester --branch crew/<id>` after the worker is done. The tester commits on `crew/<id>-test`, which already holds the worker's commits; review and merge that branch instead of `crew/<id>`. A tester `FAIL` feeds the worker's repair like a reviewer's.
   - Docs after merges: a `docs` ticket (haiku) brings README and docs/ in line once the code tickets are merged; review it with `--model sonnet`.
   - Proposals: before it stops, every agent is asked once whether its work revealed something a future agent should know; a yes ends its report with `## Proposal` (the journal logs `proposal`). Show each one to the human with the exact edit you suggest to vision.md, styleguide.md or the docs, and make it only on a yes. A proposal is a suggestion, never a rule.
   - Copy the reviewer's notes that matter for a later ticket into that ticket under `## Notes from the <id> review` before it starts, so the next worker does not rediscover them.
6. A pane closes itself a few seconds after its task turns done or failed (the stop hook runs `crew stop`). If `crew jobs` still shows one open, `crew stop <id>` it. After a merge, `git worktree remove <worktrees>/<id>` (`crew where` prints both folders).
7. A `failed` task: read its report and the journal tail, tell the human what happened and propose one next step. Never switch a model silently.

You are done when every ticket is merged, or waiting on a decision only the human can make.
