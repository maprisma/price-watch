Read-only review; no files modified. Findings from code inspection:

1. **High — Spoofed notification actions execute commands.**  
   `bar/src/relay.rs:149` subscribes to `ActionInvoked` and `NotificationClosed` without restricting the sender. Any client on the session bus can emit matching signals with guessed notification IDs, causing the relay to open windows, snooze watches, or discard pending actions. `Notify` at line 107 also accepts any caller, enabling fabricated Price Watch notifications with attacker-selected watch IDs.  
   **Fix:** Filter signals to the current owner of `org.freedesktop.Notifications`, handling owner changes. Define and enforce the relay’s caller policy using bus credentials. Require positive, bounded, deduplicated watch IDs and `open ∈ watches`. Numeric argv construction prevents shell injection, but does not authenticate requests.

2. **High — Failed or interrupted notification delivery permanently loses alerts.**  
   `packages/maprisma_price_watch_core/lib/src/cli.dart:272` sends only drops returned by the current batch. If notification delivery fails, the process crashes, or systemd terminates a long batch, committed events remain `notified = 0` but are never retried. On the next check, the lower price is already the baseline, so no replacement event is generated.  
   **Fix:** Deliver from a persistent queue of unmuted, unnotified events, with recorded attempts and retry policy. Make interruption recovery explicit.

3. **High — Deleting a queued watch aborts the remaining batch.**  
   `packages/maprisma_price_watch_core/lib/src/service.dart:256` snapshots all watches before checking them. If the window deletes watch B while watch A loads, `_check(B)` later inserts a run referencing the deleted watch at line 306, violating its foreign key. The exception aborts all remaining checks and bypasses notification delivery for earlier drops.  
   **Fix:** Re-read each watch immediately before starting its run; skip deleted watches and re-evaluate scheduling eligibility. Isolate per-watch failures so unrelated watches continue.

4. **Medium — Snooze and notification changes during a run are ignored.**  
   `packages/maprisma_price_watch_core/lib/src/service.dart:430` evaluates `w.snoozed(at)` and `w.notify` using the watch captured before network work. Snoozing a watch or disabling its alerts while a slow batch runs can still produce a notification afterward. Queued watches also retain stale pause, URL, and constraint values.  
   **Fix:** Read current mute settings when committing the event and again before delivery. Refresh queued watch configuration before checking it.

5. **Medium — FX movements generate merchant price-drop alerts.**  
   `packages/maprisma_price_watch_core/lib/src/service.dart:414` compares converted totals without checking original prices or FX dates. A USD offer unchanged at $100 can trigger an “any drop” alert solely because today’s EUR conversion is lower. The notification presents this as the product dropping in price, contrary to the proposal’s distinction between FX and shop changes.  
   **Fix:** Compare both observations at a common exchange rate, or classify and label FX-only movements separately.

6. **Medium — Step-1 migration invents alert eligibility.**  
   `packages/maprisma_price_watch_core/lib/src/store.dart:197` sets every historical sample’s `alertable` flag equal to `eligible`. Step 1 counted flagged unknown delivery/payment values as eligible; step 2 correctly excludes those from constrained alerts. Those historical samples now become invalid baselines. For example, an unknown-delivery €80 offer can suppress a subsequent genuine €100→€90 drop among offers satisfying the delivery constraint.  
   **Fix:** Reconstruct alertability only where historical evidence supports it; otherwise leave old samples non-alertable and establish a fresh baseline.

7. **Medium — Existing timestamps still shift when the timezone changes.**  
   `packages/maprisma_price_watch_core/lib/src/store.dart:959` parses step-1 timestamps without offsets in the *current* local timezone. Opening a Berlin database in Tokyo reinterprets its historical `last_check_at`, changing the next due instant by eight hours. New UTC writes do not repair existing rows.  
   **Fix:** Migrate legacy timestamps using the original timezone, recording that timezone or explicitly handling the unavoidable ambiguity.

8. **Medium — Notification-server restart can apply old actions to unrelated notifications.**  
   `bar/src/relay.rs:118` keys pending actions solely by notification ID and never clears them when the notification server changes owner. After a server restart, reused IDs can make an unrelated notification’s action open or snooze an old Price Watch watch. Sender authentication alone does not fix this.  
   **Fix:** Clear pending actions on notification-server owner changes and associate IDs with the server’s unique bus owner.

9. **Medium — The window displays stale global pause state.**  
   `flutter_app/lib/app.dart:97` polls database changes, while its settings map is loaded at line 46 and refreshed only by local setting changes. Tray “Pause all” writes `settings.json`, so an already-open Settings page can continue showing “Pause all” off and a next-check time even though the timer checks nothing.  
   **Fix:** Watch or poll settings changes alongside database changes, reload the app settings map, and refresh timer status when appropriate.