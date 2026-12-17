import Foundation

public struct AppHelpPage: Equatable, Sendable {
  public struct Section: Equatable, Sendable {
    public var heading: String
    public var bullets: [String]

    public init(heading: String, bullets: [String]) {
      self.heading = heading
      self.bullets = bullets
    }
  }

  public var title: String
  public var sections: [Section]

  public init(title: String, sections: [Section]) {
    self.title = title
    self.sections = sections
  }

  public var plainText: String {
    ([title] + sections.flatMap { section in
      [section.heading] + section.bullets.map { "- \($0)" }
    }).joined(separator: "\n")
  }

  public func appending(to prompt: String) -> String {
    prompt + "\n\nHow this screen works. Answer questions about using the app from this. If it doesn't cover something, say so instead of guessing.\n\n\(plainText)"
  }

  public static let menus = AppHelpPage(
    title: "How Menus Work",
    sections: [
      Section(heading: "A menu", bullets: [
        "A menu plans an event: one dinner or a whole week. Dishes sit on Day 1, Day 2 and so on, not on dates.",
        "Tap **+** on a day to add a dish. Long-press a dish to edit it, move it to another day, or make a note into a recipe."
      ]),
      Section(heading: "Dates", bullets: [
        "To give a menu real dates, tap **Edit** (the pencil), then **Place on Calendar…**. Its dishes then show on the Calendar.",
        "A menu can be placed more than once, such as the same dinner party twice."
      ]),
      Section(heading: "Combining menus", bullets: [
        "**⋯ › Add Menu…** copies another menu's dishes and prep steps into this one, starting on the day you pick. The other menu doesn't change.",
        "**Edit › Bring In Calendar Items…** moves what's already on the calendar during this menu's dates into it, including any menu placed wholly inside them. It shows only when this menu is on the calendar once and there's something to bring in."
      ]),
      Section(heading: "Prep plan", bullets: [
        "The **Prep Plan** column lists work to do ahead. Build it from the **AI** menu: **Ask now** to work with the in-app chat, or **Hand off** to ChatGPT and **Paste** the reply. Tap a step to edit it.",
        "On a menu longer than one day, steps are grouped by the day you do the work. The Prep Plan's **⋯ › Show Times** adds each step's approximate time.",
        "**Prep** opens a checklist of steps due now, with their times. Tap a step to read its recipe; checks sync to your other devices. Swipe a step to move it to tomorrow."
      ]),
      Section(heading: "Cooking", bullets: [
        "**Cook these** opens the menu's recipes together for cooking."
      ])
    ]
  )

  public static let groceries = AppHelpPage(
    title: "How Groceries Work",
    sections: [
      Section(heading: "Adding ingredients", bullets: [
        "**Add Ingredients** adds a day or menu to this list. Pick which lines to add. **Add Day to Groceries** on a menu or Calendar day adds one day.",
        "**Add Days to Groceries** takes every recipe in a range of days, including menu dishes. Dishes already on a list start unchecked under **Already on a list**, and show a cart on the calendar. Clearing purchased items clears the cart.",
        "Chat can add items to the default list without review. They appear when Yes Chef opens; long-press one to see **From Chat**.",
        "Lines matching a pantry item set to **Always have it** start unchecked under **Skipped Pantry Staples**. Check one to buy it anyway.",
        "Turn on **Split into two trips** to send lines to **Advance** or **Fresh**. Tap a line's tag to switch it; the app remembers. Lines a dish needs before the Fresh trip go on Advance."
      ]),
      Section(heading: "Merging", bullets: [
        "Matching ingredients become one item with amounts added when units allow. Notes and areas don't keep items apart.",
        "Use **Same As…** when two names mean one ingredient; fixes are in **List Actions › Name Fixes**.",
        "**List Actions › Consolidate List** merges again after a fix. **Select Items** moves lines to another list and merges there.",
        "Long-press an item to see where it came from, or remove one recipe's share."
      ]),
      Section(heading: "Pantry", bullets: [
        "Set pantry items in **Pantry**: **Always have it** hides them, **Remind me** hides small amounts and shows big ones under **You may need more**, and **Always confirm** always shows them.",
        "Hidden items sit under **Assumed in pantry**. **Add Back** puts one on the list for now.",
        "Swipe an item right and tap **Add to Pantry** to stop buying it."
      ]),
      Section(heading: "Store areas", bullets: [
        "Items are grouped by store area. Change one with **Edit Item › Aisle**; the app remembers it for that ingredient."
      ]),
      Section(heading: "Teaching everyone", bullets: [
        "Share your **Same As…**, **Aisle** and trip fixes: tap **Settings › Export What I've Taught**, then **Share Export File** on the other device.",
        "Then run scripts/promote-knowledge on the Mac before TestFlight. Shipped fixes leave **Name Fixes** but still work."
      ])
    ]
  )
}

public extension RecipeChatContext {
  var helpPage: AppHelpPage? {
    switch self {
    case .menu: .menus
    case .mealPlan, .recipe, .workbench: nil
    }
  }
}
