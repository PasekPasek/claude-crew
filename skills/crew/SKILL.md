---
name: crew
description: crew coordinator — run a team of Claude Code agents (scout, researcher, judge, advisor, worker, tester, reviewer, docs) in Herdr panes that talk only through files. Use when the user asks to build something with crew, plan work for agents, or check on crew tasks.
---

# crew

You coordinate; agents do the work. Each agent runs in its own Herdr pane and git worktree, as a native Claude Code agent (`crew-<role>`) with the model its role needs. Agents never talk to each other or to you directly: tickets, reports and the journal in crew's state folder are the only channel. Hooks enforce the boundaries; you supply judgment.

- New goal → load the `crew-plan` skill.
- Tickets exist and are approved → load the `crew-run` skill.
- "What is going on?" → run `crew jobs`, then read the reports it points to.
- First time in this repo → `crew init`, then shape `vision.md` and `styleguide.md` with the human (10–30 lines each).
- Where the files are: `crew where`. A repo can keep its crew files outside itself (a "project home", mapped in `~/.config/crew/projects.json`, so a client repo gets no crew files). Then tickets, reports, the journal, `vision.md` and `styleguide.md` all live there, and worktrees in a folder next to the repo. Below, `<state>` is the state folder and `<worktrees>` the worktrees folder that `crew where` prints; in a plain repo they are `.agents/` and `.agents/worktrees/`.

`crew help` lists the commands. Every command ends with a `next:` line; follow it unless you have a reason not to.
