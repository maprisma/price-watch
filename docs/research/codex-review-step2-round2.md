Read-only inspection of `d81836b`; no files changed or tests run. Paths below are repository-relative; `core/` abbreviates `packages/maprisma_price_watch_core/lib/src/`.

1. **Not fully fixed — relay authentication.** Signal sender checks and payload validation are implemented (`bar/src/relay.rs:105,211,279`). Caller authorization still trusts executable path strings and independently sampled parent information (`:119–153,202–204`), leaving the identity races described below.

2. **Fixed — persistent delivery queue**, with duplicate-delivery limitations below. Pending events survive interrupted batches; delivery uses a shared lock, backoff, eight-attempt limit and 24-hour expiry (`core/cli.dart:208–217`; `core/notify.dart:172–203`).

3. **Fixed — deleted queued watch.** Watches are refreshed before checking, run insertion checks existence transactionally, and individual failures are caught (`core/service.dart:267–277,326–328`).

4. **Fixed — stale mute/configuration.** Queued configuration is refreshed; mute settings are re-read at commit and delivery (`core/service.dart:268,405–410`; `core/notify.dart:188–192`).

5. **Fixed — FX-only drop**, for the reported unchanged-price scenario. The historical shop total is converted using the current check’s rates (`core/service.dart:438–447`).

6. **Fixed for upgrades from schema 2.** Historical samples remain non-alertable (`core/store.dart:196–198`). Already-migrated databases receive no correction; see below.

7. **Not fully fixed — historical timezone ambiguity.** Conversion freezes timestamps using the **upgrade machine’s current timezone**, not their original timezone (`core/store.dart:321–343`). Berlin data first upgraded in Tokyo still shifts; recording the assumed timezone afterward does not recover the original instant.

8. **Fixed — restarted notification-server IDs.** Pending entries carry the replying server’s unique name, signals must match, and owner changes clear entries (`bar/src/relay.rs:218–223,259–279`).

9. **Fixed — stale global pause display.** Polling reloads settings and refreshes timer status (`flutter_app/lib/app.dart:97,163–177`).

New bugs / remaining gaps exposed by the fixes:

- **High — existing schema-3 databases break.** New columns were added inside migration 3 (`core/store.dart:207–209`), but migration exits immediately for version 3 (`:297–302`). Upgrading an existing step-2 installation leaves `gave_up`, `attempts`, and `last_attempt_at` absent; queue queries fail (`:975`). Historical baseline/time corrections also never execute. This needs a subsequent migration.

- **Medium — interrupted delivery can duplicate alerts.** `core/notify.dart:202–203` sends before marking notified. Kill the process after the desktop shows the notification but before acknowledgement: the next delivery sends it again. The flock prevents concurrent CLI deliveries, but cannot close this crash window; interrupted attempts also consume no retry budget.

- **Medium — caller identity is not stable.** `bar/src/relay.rs:190,202–204` obtains a PID, then separately reads executable, PPID and parent executable without checking process start times or pinning identity. Exit/PID reuse can make authorization inspect a replacement process; exec can likewise change the inspected image. This is a timing-dependent authentication gap, not a demonstrated exploit.

- **Medium — oversized queues lose action buttons.** Delivery groups every ready watch (`core/notify.dart:199`), while the relay rejects more than 100 (`bar/src/relay.rs:49`). With 101 pending watches, relay delivery fails and plain fallback marks them delivered without Open/Snooze buttons (`core/notify.dart:164–165,203`).