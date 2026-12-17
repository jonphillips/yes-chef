# Effort — One planning hand-off, a calendar prep plan, and Prep across the calendar

Status: Designed
Summary: After Christmas. The calendar's and the menu's two hand-offs each become one planning hand-off for a range of
days or a menu, returning new recipes, dishes, prep steps and learnings picked at finalize. Calendar prep steps get a
synced table keyed by work day, and a calendar **Prep** view shows today's work from the calendar and from placed menus
together. One new synced table, which needs a Production deploy.

Implements: [ADR-0073](../decisions/ADR-0073-the-calendar-plans-by-range.md) D6–D8. **Not dispatchable yet.** A later
plan PR details this brief against how [`calendar-reorder-and-range-groceries`](archive/calendar-reorder-and-range-groceries.md)
reads on device, and sets it **Ready**. **Persistent model change** (D7), authorized by ADR-0073 once the detailing plan
PR merges.

## Slices (sketch)

- **S1 — Calendar prep table (Core).** The D7 table and repository: replace within a range, column-targeted update,
  create, reorder, `completedAt` carried as ADR-0067 D5's writer table does. Bring-in moves the steps whose
  `sourceDish` moves. `cloudkit-expected-fields.txt` and a Held Production-deploy line.
- **S2 — The calendar plan UI.** ADR-0034 Amd 1-A2: the Prep Plan section shared with Menu, shown for a range or a day.
  Size the separation of `MenuPrepPlanSection` from `PrepPlanStepRecord` and `MenuItemRowData` first.
- **S3 — The planning hand-off (Core + App).** D6's prompt for a range or a menu, the label splitter, the review items
  (new recipe → Create Recipe; dishes → the calendar or menu days; prep → the owning plan), repeat returns. The four
  old buttons stop minting their task types; in-flight tokens still import.
- **S4 — Prep across the calendar.** D8's view, reusing `TodayPrepView`'s sections and done rule over both sources.

## Questions for the detailing plan PR

- **Range-replace scope.** Which calendar steps does a range prep return replace: those serving the range's loose
  dishes, plus unattached steps whose `workDate` is in the range? Check ADR-0034 Amd 1's two-device conflict question
  against Menu's `replace` first.
- **Dishes returned for menu days.** Does `YC-DISHES:` on a menu scope write `MenuItem`s, and on a range that covers a
  placed menu, does a dish for a menu day go to the menu or stay loose? Lean: loose, unless the scope is the menu.
- **MCP shapes.** Whether `YC-DISHES:` and `YC-PREP:` get their own `stage_*` tools or ride `stage_handoff_return`;
  `stage_menu_day` and `stage_prep_plan` exist for menus.
- **Where the calendar Prep button sits,** next to Cook these on the day header, or in the calendar toolbar.
- **The make-ahead note verb** (`addMakeAheadStrategyNote`) retires with S3 (ADR-0034 Amd 1-A3).
