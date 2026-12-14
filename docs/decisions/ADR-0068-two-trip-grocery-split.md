# ADR-0068 — Groceries split into two trips, your switches stick, and the Groceries screen gets a help page

> **One-line:** When you add a menu's or a calendar day's ingredients, you can split them into an **Advance** list
> and a **Fresh** list. A fixed rule picks each ingredient's trip: a short list of produce that keeps, then the store
> area, then Fresh. No model is involved. When you switch an ingredient to the other trip, the app remembers it in a
> small synced table. Separately, the add sheet now skips only pantry items set to **Always have it**, and the
> Groceries screen gets a **How Groceries Work** page.

Status: **Accepted** — 2026-11-11. Effort: [`efforts/archive/grocery-two-trips.md`](../efforts/archive/grocery-two-trips.md). **[Amendment 2](#amendment-2--a-make-ahead-dishs-groceries-come-on-the-advance-trip-2026-12-12) — Proposed 2026-12-12:** a make-ahead dish's groceries come on the Advance trip.
Origin: Jon, 2026-11-11: *"Stores get crowded at Thanksgiving, so I like to do two waves of shopping. The first is a
week before for staples, canned/jarred goods, and long keeping produce like onions/garlic."* He also said he
*"barely understand[s] how the corrective nature of grocery list items/pantry/etc. work."* The same day he decided
that switches stick, that Add Back stays unsaved, that the add sheet should respect each pantry setting, and that
the help page should be included.
Builds on: [ADR-0035](ADR-0035-grocery-store-area-grouping.md) and
[ADR-0052](ADR-0052-grocery-learned-area-table.md) (store areas and the learned-table pattern) ·
[ADR-0022](ADR-0022-llm-aligned-compare-matrix.md) (grocery merging stays deterministic) ·
[ADR-0066](ADR-0066-in-app-help-pages.md) (help pages) · the Phase E pantry design
([archived milestone](../milestones/archive/grocery-consolidation-and-pantry.md)).

## Context

Today, adding ingredients puts everything on one list. Jon shops twice for a big event: a week ahead for staples,
cans and jars, and produce that keeps, then close to the day for everything perishable. Grocery lists are already
first-class (you can have several, and each one shares and exports on its own), so two trips can simply be two lists.
The open questions were how each ingredient gets its trip, and whether Jon has to teach the app.

Reading the grocery code turned up a second problem. Pantry rules apply in two places, and the two disagree:

1. **The add sheet** starts every line that matches *any* pantry item unchecked, under **Skipped Pantry Staples**.
2. **The list** applies each pantry item's setting. **Always have it** hides the item, **Remind me** hides small
   amounts and shows big ones under **You may need more**, and **Always confirm** always shows it.

Because the first step ignores the setting, a **Remind me** or **Always confirm** item from a menu never reaches the
list unless Jon re-checks it by hand. So the list-side rule never gets a chance to run.

## Decisions

### D1 — Split happens on the add sheet, into two lists

- The Add Ingredients sheet gets a **Split into two trips** toggle for **menu** and **calendar day** sources. A single
  recipe doesn't get it. The toggle is off by default.
- When it's on, the sheet shows an **Advance** section and a **Fresh** section in place of **Ingredients**.
  **Skipped Pantry Staples** stays as it is. Each line shows its trip as a tag, and tapping the tag moves the line.
  **All lines with the same ingredient (canonical name) move together.**
- **Add** writes the Advance lines to a list titled "*<source title>* — Advance" and the Fresh lines to
  "*<source title>* — Fresh". If a list with exactly that title already exists, it's reused, so adding a forgotten
  dish later lands on the same lists. A side with no lines doesn't create a list. The list selected on screen is
  ignored when splitting.
- Trips are assigned **per ingredient, not per line**, so each ingredient lands on exactly one list. That keeps
  merging working, and pantry thresholds are still checked against the full amount.

### D2 — A fixed rule picks the default trip; no model

For each ingredient, the first match wins:

1. **Your switch** (D3).
2. **Produce that keeps → Advance.** A short built-in list: onion, garlic, shallot, potato, sweet potato, yam, carrot,
   celery, beet, parsnip, turnip, rutabaga, cabbage, ginger, lemon, lime, orange, apple, cranberry, and the named
   winter squashes (butternut, acorn, kabocha, delicata, spaghetti squash, pumpkin). The match is on the canonical
   name or its first or last word, except green onion and spring onion, which wilt. The first word is there because
   recipes name the part: *garlic clove*, *lemon juice* and *celery stalk* are the usual forms.
3. **Store area.** Advance: Canned & Dry, Condiments & Oils, Spices, Baking, Beverages, Dairy, Frozen, Household.
   Fresh: Produce, Bakery, Deli, Meat & Seafood, Other, any custom area. The area comes from the existing
   deterministic resolver (your area fix, then the built-in area list, then a model area already saved in the table).
   This step never makes a new model call.
4. **Otherwise Fresh.**

When the rule is unsure, it picks Fresh, because the two mistakes don't cost the same. Something wrongly put on Fresh
is just bought on the second trip, which is what you'd do without this feature. Something wrongly put on Advance, like
herbs, sits for a week. So Jon doesn't have to teach the app anything up front. He switches the few it gets wrong.

### D3 — Your switches stick, in a small synced table

- New table `groceryTripAssignments`: `id`, `canonicalName`, `trip` (a real enum: `advance` | `fresh`),
  `dateModified`. It only holds your switches. The built-in keeper list and the area rule stay in code, the same split
  ADR-0052 made (design B).
- The `id` is a fixed UUIDv5 made from the canonical name (`DeterministicID.groceryTrip(canonicalName:)`), so both
  devices produce the same row for the same ingredient, and an upsert replaces it. That avoids the duplicate-row
  handling ADR-0052's table needs.
- Rows are written when you tap **Add**, one for each ingredient you switched on the sheet. **Cancel** writes
  nothing. To change a remembered trip, switch it again. There's no screen for managing these rows.
- **Persistent model change** (AGENTS.md rule): it's one new table with an append-only migration, and no existing
  data changes. It syncs, so it needs a Production schema deploy. The simpler option was not remembering switches,
  and Jon turned that down: switches should stick.

### D4 — The add sheet respects each pantry setting

- Only pantry items set to **Always have it** start unchecked under **Skipped Pantry Staples**. Items set to
  **Remind me** or **Always confirm** start checked. Once on the list, the list-side rule handles them, so a big
  butter amount shows under **You may need more**.
- The built-in "salt and pepper" match still skips as before.
- No schema change.

### D5 — Add Back stays unsaved

**Add Back** keeps an item on the list only until the app relaunches. Jon decided it doesn't need saving. If he wants
an item for good, he can change its pantry setting.

### D6 — How Groceries Work

- A help page per ADR-0066. It goes last in the Groceries list's existing `⋯` (**List Actions**) menu, after a
  divider, and explains adding, splitting, merging, pantry settings, and store-area fixes.
- There's no grocery chat, so ADR-0066 D4 (the chat reads the page) doesn't apply. The standing guard (ADR-0066 D5)
  does apply: this page's labels are now covered by it.

## Later, not decided here

- **Make-ahead dishes.** A dish whose prep starts before the Fresh trip needs its perishables on the Advance trip
  (pie, stock). The prep plan already knows each dish's work days, so a rule could move those dishes' lines to
  Advance. That rule needs a date for the Fresh trip.
- **Scheduling trips.** Jon asked whether to schedule the trips. Not for this ADR: with no make-ahead rule, a trip
  date changes nothing. When the make-ahead rule comes, the date should come from the menu's calendar placement,
  with a "Fresh trip: N days before" setting on the split, following the date-over-toggle rule in
  [ADR-0039 Amd 1](ADR-0039-playbook-column-thinking-vs-doing.md). Trips don't become calendar entries.

## Rejected

- **A model deciding what keeps.** The rule above covers the common cases, the safe default absorbs the rest, and
  switches stick. If misses pile up, the ADR-0052 pattern (a model fills misses and loses to you) can be added
  without changing this design.
- **One list with trip sections.** Two trips are two outings, and lists already share, export and get checked off
  one at a time. Sections would need new grouping and share logic for the same result.
- **A trip column on `groceryItems`.** That would apply to one item on one list only, and the next menu would forget
  it. Where the item sits is the trip; the table remembers your switches.
- **Splitting by line instead of by ingredient.** That puts the same ingredient on both lists and breaks the threshold
  total.

## Consequences

- One new synced table, which needs a Production deploy before any TestFlight build that includes it.
- The keeper list in code is Jon's to tune. A missing keeper costs one switch, once.
- The add sheet gains a toggle and a per-line tag, shown only for menu and calendar-day sources.
- A **Remind me** or **Always confirm** pantry item now reaches the list, where its rule applies. That's the
  intended behavior, but Jon will see items he used to have to re-check by hand.

## Amendment 1 — A menu day and the Calendar's day button open the same sheet (2026-11-11)

Accepted 2026-11-11 by Jon. Brief: [`prep-times-and-day-groceries`](../efforts/archive/prep-times-and-day-groceries.md).
Extends D1 to two more ways in.

**The problem.** The sheet with **Split into two trips** only opens from **Groceries › Add Ingredients**. A menu adds
all of its days at once, so Thanksgiving Week's eight days can't go in one day at a time. The Calendar day's
**⋯ › Add Day to Groceries** skips the sheet and adds everything straight to the current list, so it gets no split
and no D4 pantry skip. Jon assumed the Calendar button already offered the split.

### F1 — Each menu day gets an Add Day to Groceries button

The button row on each day of a menu's **Dishes** list (next to **Add Recipe** and **Hand off**) gains **Add Day to
Groceries**, using the same cart glyph as the Calendar's. It opens the Add Ingredients sheet with only that day's
recipe dishes, and **Split into two trips** is offered, as it is for a whole menu.

When split, a menu day fills **the menu's two lists**, "*<menu title>* — Advance" and "— Fresh", not a pair per day.
Adding several days, or the whole menu, builds up the same two lists, which D1's exact-title reuse already supports.
The sheet's title names the day, so you can see which day you're adding. Without the split, the add goes to the
selected list, as every other add does.

### F2 — The Calendar's Add Day to Groceries opens the sheet

The Calendar day's **⋯ › Add Day to Groceries** opens the same sheet that **Groceries › Add Ingredients › *date***
opens, instead of adding straight to the list. It costs one more tap, and the day gets line picking, the split and
the pantry skip. The immediate add has no other caller, so it's deleted.

No schema change.

## Amendment 2 — A make-ahead dish's groceries come on the Advance trip (2026-12-12)

Status: **Proposed** — 2026-12-12, accepted on the merge of its plan PR. Brief:
[`make-ahead-advance-trip`](../efforts/archive/make-ahead-advance-trip.md). Settles the first two items under "Later, not
decided here". Decided by Jon on 2026-12-12, after the Thanksgiving 2026 shop showed it's needed.

**What Thanksgiving Week 2026 showed.** The menu ran eight days from Sunday Nov 22, with dinner on Day 5, and its prep
plan put work on menu days (`workDayOffset`): cranberry sauce and the relish on Day 1, the gravy on Day 2, the pie
and the turkey on Day 3, the salad and vegetables on Day 4. Earlier dinners (bulgogi on Day 2, the souvlaki spread on
Day 3) were dishes too. So the Fresh trip falls on a day inside the menu, and anything a dish needs before that day
has to be bought on the Advance trip. "N days before the menu", the sketch under Later, can't say that.

### G1 — A dish is needed by its first work day

Each recipe dish on a menu is **needed by** the earliest `workDayOffset` among its prep steps (`sourceDish`), or its
own `dayOffset` if it has no dated step. A one-day menu has no dated steps (its sessions are labels), so every dish is
needed on Day 1 and this amendment changes nothing for it. Nor for a single recipe or a Calendar day.

### G2 — The sheet asks when the Fresh trip is, and doesn't save it

When **Split into two trips** is on for a menu with more than one day, the sheet shows **Fresh trip on**, a picker of
the menu's days. If the menu is on the calendar, each day reads with its weekday and date ("Day 4 · Wed Nov 25").
It defaults to the day before the last day that has a recipe dish, and to Day 1 when that's the first day. The
choice isn't saved: Jon picked that over a synced column on menus (2026-12-12). Adding a forgotten dish later starts
from the default again. No schema change.

### G3 — Lines needed before the Fresh trip go on Advance, even when the rest of the ingredient goes Fresh

A line whose dish is needed **before** the Fresh trip day goes on the Advance list. This takes precedence over D2's
rule and over D3's remembered switch, because the ingredient can't be bought after it's needed. Every other line
follows D1–D3 as now.

This changes D1's "each ingredient lands on exactly one list" for these lines only (Jon, 2026-12-12). The pie's
cream goes on Advance and the potatoes' cream on Fresh, so nothing perishable sits for a week. Merging still
happens within each list, and pantry thresholds are still checked against the ingredient's full amount before
the split. On the sheet, such a line reads "Needed Day 3" beside its trip tag. Tapping the tag still moves it for
this add, but that tap doesn't write a D3 switch, because the trip came from the day, not from the ingredient.

### Rejected

- **A "Fresh trip: N days before" setting from the calendar placement** (the Later sketch). The fresh trip falls
  inside a multi-day menu, not before it.
- **Moving the whole ingredient to Advance** when any dish needs it early. It keeps D1's rule, but herbs and cream
  bought for a later dish would sit for days, which is the mistake D2 was built to avoid.
- **Saving the Fresh day on the menu.** A synced column and a Production deploy for a choice made a few times a year.
