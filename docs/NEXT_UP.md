# Next Up — A recipe from chat stays in From Chat until it's saved · Dispatch 1

**Slices:** chat-recipe-claim-on-save Dispatch 1 (one Yes Chef PR)
**Briefs:** docs/efforts/chat-recipe-claim-on-save.md; docs/decisions/ADR-0060-chat-access-over-mcp.md Amendment 7
**Done when:** per the brief. Opening a recipe row (or a `.ycreturn` `.recipeNew`) stages it without claiming it; the first successful Save claims it; the row reads "In Create Recipe" while linked, and Open returns to it without restaging. `openAndClaim` is gone. Clean through `scripts/check-drift.sh`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.

**Owed:** see [device-passes.md](device-passes.md)
