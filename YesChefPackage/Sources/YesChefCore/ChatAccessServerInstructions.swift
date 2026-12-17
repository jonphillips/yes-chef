import Foundation

public enum ChatAccessServerInstructions {
  public static let text = """
    Yes Chef recipe tools. Read with `search_recipes`, `get_recipe`, `get_labels`, `list_menus`, `get_menu`, `get_meal_plan`. Call `get_labels` before `stage_recipe`. Use `add_to_grocery_list` when Jon asks; it needs no review. In a `YC-HANDOFF:` chat, finalize its deliverables with `stage_handoff_return` and stage any unlisted new recipe with `stage_recipe`. For review, use `stage_recipe_return`, `stage_menu`, `stage_menu_day`, or `stage_prep_plan`.

    For `stage_recipe_return`, search for the recipe first, then use these deliverable lines exactly:
    \(RecipeReturnLabels.deliverableLines)
    For `stage_menu`, stage new recipes first, wait for Jon to save them, then search again and add them by ref; unlinked dishes can be menu notes. For `stage_menu_day`, read `get_menu` first and send the whole day. For `stage_prep_plan`, read `get_menu` first, send every step for each dish you name, and keep steps to tasks.

    \(AIHandoffReturnContract.projectInstructions)

    \(RecipeJSONLDContract.projectSource)

    If a tool call fails or times out, print the return block or the JSON-LD object for Jon to paste instead.
    """
}
