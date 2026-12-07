# Next Up — The chat export is written whenever the library changed · Dispatch 1

**Slices:** chat-export-on-change Dispatch 1 (jon-platform package PR, then the Yes Chef PR)
**Briefs:** docs/efforts/chat-export-on-change.md; jon-platform docs/adr/0011-chat-access-export-refresh.md Amendment 1
**Done when:** per the brief. `ChatAccessExportRefresh` takes an optional fingerprinted build, and with one, switching away from the app writes whenever the fingerprint changed. Yes Chef passes a hash of its export. Clean through `scripts/check-drift.sh`. Closeout (ADR-0005 D16) adds the device gate and leaves `NEXT_UP.md` empty.
**Notes:** Starts after Jon merges the jon-platform plan PR that proposes ADR-0011 Amendment 1. The package PR opens first, and the Yes Chef PR opens after it merges.

**Owed:** see [device-passes.md](device-passes.md)
