# Kickoff prompt

Copy this kit into the OMS repository next to the first kit, normally as
`verification/quint-replay/`. Start Claude Code at the repository root and
paste:

---

Read `verification/quint-replay/CLAUDE.md`, then its `docs/00-context.md` and
`docs/01-plan.md`. The kit's `example/` folder is an invented illustration,
not a description of this codebase.

Before any phase: find our current verification setup (the real spec and its
configs, the matrix, the CI job, the harness 1 test and its abstraction
function) and tell me where each is and whether it runs. Don't modify any
code.

Then ask me which part to start with: A (Quint) or B (the replay harness).
Do phase A0 or B0 as described in the plan, with a `path:line` reference for
every claim about the code. Update `verification/quint-replay/STATUS.md`, then
stop and give me a summary and your questions.

---

For later sessions: "Continue with the next phase in
verification/quint-replay/STATUS.md", or `/oms-quint-replay` (optionally with a
phase, e.g. `/oms-quint-replay B3`). If the slash command isn't offered, copy
`.claude/skills/oms-quint-replay/` into the repository's `.claude/skills/`.
