# ADR-0072 — Guests: a person you pick from a list, recorded on a calendar meal

> **One-line:** A **guest** is a synced row with a name and optional notes. Having guests over is recorded on a
> **calendar meal**, a day plus a meal slot, not on a dish. A guest's page lists every meal they came to, newest first,
> with the dishes served that evening, whether they were calendar items or a placed menu. Two new synced tables, an
> additive Production deploy.

Status: **Accepted** — 2026-12-13, on the merge of its plan PR [#566](https://github.com/jonphillips/yes-chef/pull/566); built in [#568](https://github.com/jonphillips/yes-chef/pull/568) (S1, Core) and [#569](https://github.com/jonphillips/yes-chef/pull/569) (S2, UI). Effort: [`efforts/archive/guests-on-the-calendar.md`](../efforts/archive/guests-on-the-calendar.md).
Origin: Jon, 2026-12-13: *"last night we had Beth and Tony over, and we will have them over again. And so I'd like to
be able to quickly find the meals that we've served them in the past."* He left the choice between a guest type and a
special note to the architect, and added that the names' spellings are easy to remember.
Builds on: [ADR-0063](ADR-0063-menus-absorb-calendar-days.md) (bring-in moves calendar rows into menus; the
`MenuPlacementDay` projection helper) · [ADR-0056](ADR-0056-move-to-production-and-data-carry.md) (Production schema is
additive-only) · [ADR-0065](ADR-0065-one-glyph-per-concept.md) (one glyph per concept) · jon-platform
`persistence-and-sync.md` § sharing laws 3 and 5 (no unique indexes; uniqueness in code).

## Context

The calendar has no row for "a meal". A day's dinner is whatever `MealPlanItem` rows have that `scheduledDate` and
`mealSlot`, plus the rows that placed menus project onto that day (`MealCalendarRequest`). Dishes move: ADR-0063's
bring-in deletes calendar rows and recreates them as menu items. A placed menu's dishes have no calendar row at all.

So "who came to dinner" can't hang off a dish. It belongs to the evening.

The question is lookup: *what have we served Beth and Tony?* That needs the name to be the same every time, and a
fast way to pick it.

## Decisions

### D1 — A guest is a row, not text in a note

`guests`: `id`, `name TEXT NOT NULL`, `notes TEXT` (nullable), `dateCreated`, `dateModified`. Random UUID ids.

A row rather than free text because:

- **Picking is faster than typing.** The second time Beth comes, it's one tap.
- **One rename fixes every meal.** A typo or a surname added later doesn't split the history.
- **There's somewhere to put "Tony doesn't eat shellfish."** That's the next thing a host writes down. The notes field
  ships now because adding a field to Production later is a second deploy. It's plain text, and nothing reads it but
  the guest's page yet.

### D2 — Being a guest is recorded on a calendar meal: a day plus a slot

`mealGuests`: `id`, `guestID` → `guests(id) ON DELETE CASCADE` (its one foreign key), `day` (a `Date` at the start of
the local day, the same convention as `MealPlanItem.scheduledDate`), `mealSlot` (`MealPlanItemSlot`), `dateCreated`.

- **Not on a dish.** A dinner has several dishes, and the guests came to all of them. Bring-in (ADR-0063 D1) deletes
  calendar rows; a placed menu has none. Both would lose the guests.
- **Not on a menu.** A menu is a template placed many times (Thanksgiving, then next year). Guests are one evening.
- **A meal with nothing planned can still have guests.** Recording who came doesn't require recording what was cooked.
- **Consequence: guests stay with the evening.** Moving a dish or a menu placement to another day doesn't move its
  guests. That's the honest reading: the guests came on the 12th, whatever later happened to the plan.

### D3 — Uniqueness lives in code (no unique indexes on synced tables)

- **Attendance has a deterministic id:** `DeterministicID.mealGuest(guestID:day:mealSlot:)`, named from the guest id,
  the local day as `yyyy-MM-dd`, and the slot's raw value. Adding Beth to Saturday's dinner twice, or on two devices,
  writes the same row.
- **A name matches case- and whitespace-insensitively.** Typing "beth " when Beth exists picks Beth. Creating a guest
  with a name another guest already has is refused, and the picker never offers it.
- **Two devices can still each create a "Beth" offline.** Reads group guests by normalized name, without writing. The
  next write that touches guests converges them, per sharing law 3: the survivor is the earliest `dateCreated`, then
  the lowest `id.uuidString`. The losers' attendance is rewritten to the survivor (new deterministic ids), then the
  losers are deleted and the cascade removes their old attendance. A loser's notes are appended to the survivor's if
  they differ.

### D4 — Guests are added from the day, in a sheet

- The calendar's **Add** menu gains **Guests…**. On a day's agenda, each meal section that has guests shows a line,
  "With Beth, Tony", that opens the same sheet for that meal. Tapping a value edits it (jon-platform
  `ui-and-platforms.md` § Controls).
- **The sheet:** a meal picker (defaults to Dinner, or to the day's only occupied slot), the chosen guests, and a search
  field over all guests. The search matches case-insensitive substrings, ordered by most recent visit. When nothing
  matches exactly, the first row is **Add "Beth" as a guest**. Done writes the meal's guests as a set: added rows
  inserted, removed rows deleted.
- **A meal with guests and no dishes shows in the agenda,** with its guest line and no rows.
- **Month and week cells** show the guest glyph on a day that had guests. It's status, so it's a glyph, not a control.
- **One new concept glyph:** `AppSymbol.guest`, `person.2` (ADR-0065).

### D5 — Each guest has a page listing the meals they came to

- **Guests**, a button in the calendar toolbar's trailing group, opens a searchable list. Each row reads
  `Beth · 6 meals · Dec 12`. The list is ordered by most recent visit, then name.
- **A guest's page** has the name (tap to rename), notes, then **Upcoming** and **Past** meals, nearest first and newest
  first. A meal row reads `Sat, Dec 12 · Dinner · with Tony`, then the dishes served: recipe dishes open the recipe, and
  notes and reservations show as text. A placed menu's dishes name the menu.
- **The dishes are read, not stored.** A pure Core request projects each attended meal into the calendar's rows for
  that day and slot, using the same projection as `MealCalendarRequest` (extracted, not copied), so the calendar and the
  guest page can't disagree about what was served.
- **Delete** is in the guest page's toolbar, confirmed with "Removes Beth from 6 meals. The dishes stay on the
  calendar."

### D6 — Two record types reach Production before the build does

Both tables sync. As in ADR-0062 D8 and ADR-0068 D3, the architect imports the record types to Development with
`cktool`, Jon deploys them to Production, and `cloudkit-expected-fields.txt` gains their fields before the first
TestFlight build carrying them. Existing data is unaffected: nothing existing changes, and the migration only creates
tables.

## Not built

- **"Meals with both Beth and Tony."** Searching either name finds the meal, and each meal row names the other guests.
- **Groups or couples** ("the Smiths") as an entity. Adding two people is two taps, and a group is a second hierarchy to
  sync and edit.
- **Fuzzy name matching.** Jon says the spellings are easy to remember. Substring matching is enough.
- **"Served to" on a recipe's page**, guests in the menu or meal-planner chat, and guests over MCP chat access. Each is
  a read of these tables and can be added when wanted. They're candidates in `open-questions.md`.

## Rejected

- **Guest names in a calendar note.** Free text drifts ("Beth & Tony", "Tony and Beth"), there's no picker, a note is
  one dish that bring-in moves into a menu, and a placed menu's days have no calendar row to hold one.
- **A name column on attendance, with no guest table.** Close: lookup works, and suggestions could come from the
  distinct names. But a rename is a bulk string update across history, and there's nowhere for notes. One more record
  type is a small price for both.
- **Guests on `MealPlanItem` or `MenuItem`.** That's the dish grain (D2).
- **Guests on `Menu`.** That's the template grain (D2).

## Consequences

- Two more record types in CloudKit Production, permanently.
- Guests don't follow a dish or a placement to another day (D2).
- A guest deleted on one device while added to a meal on another may come back with only that meal. That's visible,
  not data loss.
