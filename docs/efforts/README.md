# Efforts index

Design/discussion + build-order docs for Yes Chef features. **The `decisions/` ADRs
record *what we decided*; these efforts hold the *worked design and slice plan*** that
implements a decision (or explores toward one).

**A brief's location is its status** (jon-platform ADR-0005 D10). This folder's root holds
only live briefs, and this index lists only them. Shipped, retired, superseded and parked
briefs live in [`archive/`](archive/), which needs no index: the folder listing and
[`../DONE-LOG.md`](../DONE-LOG.md) cover it. Parked work has a one-line candidate in
[`../open-questions.md`](../open-questions.md). For what's outstanding, run
`jon-platform/scripts/outstanding`.

**Authoring discipline** (jon-platform `docs/agent-workflow.md` § "Working docs stay
discoverable"):
- **Index at creation.** A new effort adds its one-line entry here in the same change.
- **Self-describing header.** Each live effort opens with `Status:` (one of **Designed**,
  **Ready**, **Dispatched**, **Blocked**) and a one-line `Summary:`; the entry below copies
  them.
- **Archive on completion.** The PR that finishes an effort runs
  `jon-platform/scripts/archive-brief` alongside its `DONE-LOG.md` entry and drops the row
  here. Parking or retiring a brief happens in a plan PR.
- **Search before authoring.** Before writing a new effort or an ADR, `grep -ri
  <topic> docs/` and read adjacent efforts, including `archive/`, and cross-link them.

## Live

| Brief | Implements | Status |
| --- | --- | --- |
| [chat-labels-and-images.md](chat-labels-and-images.md) | ADR-0060 Amd 6 | Designed |
| [overwrite-sync-loss.md](overwrite-sync-loss.md) | sync-not-applied-diagnosis readout | Blocked |
| [ingredient-parser-misses.md](ingredient-parser-misses.md) | kitchen-knowledge promotion readout | Designed |
| [atk-gather-your-ingredients.md](atk-gather-your-ingredients.md) | import-text-normalization P1 | Designed |
| [make-ahead-advance-trip.md](make-ahead-advance-trip.md) | ADR-0068 Amd 2 | Designed |

