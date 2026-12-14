---
description: Continue the OMS Quint / replay-harness work in the quint-replay verification kit. Reads the kit's STATUS.md and carries out the next phase (or the phase given, e.g. A2 or B3), then stops for review.
---

# Continue the Quint / replay-harness work

1. Find the kit root: the nearest directory above this skill that contains
   `STATUS.md`, `CLAUDE.md` and `docs/20-replay-harness.md` (normally
   `verification/quint-replay/` in the OMS repository).
2. Read the kit's `CLAUDE.md`, `STATUS.md` and `docs/01-plan.md`. Follow the
   ground rules in `CLAUDE.md`, in particular: `example/` is invented,
   everything about the code cites `path:line`, the hot path is not touched
   without approval, and no comparison is loosened to make a harness pass.
3. Phase to work on: $ARGUMENTS. If that is empty, take the first phase in
   `STATUS.md` that is not done in the part the engineer chose (ask if
   neither part has started). If the previous phase is waiting for review, ask
   whether it was approved before starting the next one.
4. Do that phase as described in `docs/01-plan.md`, reading the documents the
   `CLAUDE.md` table lists for it. Use the kit's tools rather than writing new
   ones; extend a tool only if the engineer agrees.
5. Before stopping: update `STATUS.md` (phase state, open findings, one line in
   the session log) and give the engineer a short summary: what was done, what
   was found, what needs their decision.
