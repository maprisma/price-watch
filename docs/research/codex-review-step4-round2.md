All seven original findings are fixed in `3a9f39a`, with one compatibility regression.

Paths below are relative to `packages/maprisma_price_watch_core/lib/src/`, except where stated.

1. **Fixed — identity fallback.** Weaker identity matches become `not_confirmed`, rather than checked (`search_service.dart:351–356,378–387`). Define watch retains the proposed GTIN and variant (`search_store.dart:547–549`).

2. **Fixed — prompt framing.** Request, interpreted constraints, area, shops and shop mode are JSON-encoded inside the data frame; surrounding instructions contain no such interpolated inputs (`search.dart:444–464`).

3. **Fixed — web-search restriction.** With web search disabled, helper selection excludes catalog adapters whose restrictions are not enforced by the application. Explicit selection of an excluded helper fails; auto selection uses the eligible subset (`search_service.dart:155–165,541–544`).

4. **Fixed — domain boundaries and comparison redirects.** Matching uses exact domains or boundary-checked subdomains (`service.dart:44–50`). Comparison sites participate in the shared link-only policy (`service.dart:54`), which is checked before fetching and on redirects (`service.dart:261–265`).

5. **Fixed — malformed budgets.** The parser validates the complete grouping and decimal grammar before conversion and rejects excess precision (`search.dart:162–185`). The dialog displays a validation error for null results (`flutter_app/lib/ask_page.dart:1092–1099`).

6. **Fixed — unsupported budget claims.** Budget fit requires known shipping (`search_store.dart:560–565`). The headline explicitly labels unknown shipping and suppresses the budget verdict (`flutter_app/lib/ask_page.dart:611–625`).

7. **Fixed — orphaned running sessions.** Reconciliation checks process ownership, marks orphaned sessions interrupted and cancels pending offers (`search_service.dart:171–177`). Continue checking reopens unread offers without rediscovery (`search_service.dart:183–199`).

**Delivery note: fixed.** Minimum-only handling/transit durations no longer supply a maximum (`extractor.dart:32`). The revised fixture includes both handling and transit.

**New bug — Medium: existing schema-6 databases cannot upgrade.** `store.dart:281–282` adds ownership columns by modifying migration 6, while `store.dart:426` skips migrations when the database already reports version 6. Scenario: run the pre-fix step-4 build against a persistent database, then open it with this commit. Reconciliation queries nonexistent `owner_pid`/`owner_start` columns (`search_store.dart:319`), causing SQLite errors; creating searches also fails. The “never installed” assumption limits exposure but does not provide upgrade compatibility. Add a new migration.

Read-only review; Dart/Flutter tests were not run because neither executable is on PATH.