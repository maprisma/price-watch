# Shop Watch review backport

## Managed pages: test fixes

- **Core trust, CLI shops list** — Code fix: a check of an existing page no longer starts an unrequested shop search, which had created extra shops before `list.single`.
- **Core Quick watch, address watched at once** — Code fix: the first check keeps only the address page; its explicit background task adds more shops afterward.
- **Core Quick watch, address drop baseline** — Code fix: the background check again runs separately, so the target alert and batch row exist when asserted.
- **Flutter Find shops, nothing confirmed** — Test fix: moved the new removed-page assertions to after the test actually removes its pasted page; the earlier empty watch had no removed page.
- **Flutter Find shops, vendor editor** — Code fix: demo setup no longer searches shops while checking existing pages, so it does not pre-create the starter list and hide Restore.
- **Flutter Quick watch, wish cards (dark)** — Code fix: demo setup no longer makes an extra AI request before the wish; `asked.single` is meaningful again.
- **Flutter Quick watch, wish cards (light)** — Same code fix as dark mode; the fixture request count is restored.
- **Flutter review 4, interrupted session** — Code fix: demo setup no longer makes an unrelated AI request, so continuing the session leaves `asked` empty.
- **Flutter step 3, Shops page** — Code fix: demo setup no longer adds discovered shops, so the expected unassigned shop action is reachable.
- **Flutter step 4, prompt to list** — Code fix: demo setup no longer creates a shop-search session, so the Ask AI session is the only one.
- **Flutter step 4, Search again** — Code fix: the two intended Ask AI sessions are the only sessions; the extra shop-search session is gone.
- **Flutter step 4, cancel while asking** — Code fix: demo setup no longer starts a search that waits on the held AI response before the test can release it.

`ShopFinder.autoDue` now starts a search for a partially filled watch only after an earlier shop search or a recorded page removal. A new watch with existing pages still checks those pages first. A focused core regression test covers this boundary. The three affected core test files pass locally; Flutter cases remain unrun in this sandbox.

Each line records the finding's applicability to Price Watch. Paths and line numbers refer to this branch. `deferred` means the matching behavior still needs work. Python-only API shapes are mapped to the corresponding Dart feature, where one exists.

## Antigravity core round 1

- **r1 H1** affected → fixed (`test/fetcher_test.dart:11`); translated IPv4 and reserved IPv6 were accepted by `fetcher.dart:124`.
- **r1 H2** not affected — each Dart transport operation is bounded and the enclosing request has a timeout (`fetcher.dart:357`, `fetcher.dart:478`).
- **r1 H3** not affected — status reads the lock without acquiring it (`runner_lock.dart:69`); file-specific holder detection was hardened under r2 H2.
- **r1 H4** not affected — a removed chip restores the set's value before creation (`quick_watch.dart:148`, `quick_watch_view.dart:693`).
- **r1 H5** not affected — URL and GTIN extraction precede parameter parsing (`quick_prompt.dart:610`, `quick_prompt.dart:625`).
- **r1 H6** not affected — notifications use `gdbus` with typed strings, not `notify-send` positional arguments (`notify.dart:1`, `notify.dart:136`).
- **r1 M1** not affected — robots redirects use the ordinary validated fetch path; 4xx allows and budget aborts are not cached (`fetcher.dart:425`, `fetcher.dart:438`).
- **r1 M2** not affected — all outbound requests enter the host queue and gap; UI and CLI initialize the gap from settings (`fetcher.dart:331`, `flutter_app/lib/services.dart:61`, `cli.dart:207`).
- **r1 M3** affected → fixed (`test/fetcher_test.dart:29`, `test/store_test.dart:100`); local trailing-dot names and shorthand IPv4 could pass `checkUrl`/save (`fetcher.dart:181`, `store.dart:989`).
- **r1 M4** affected → fixed (`test/extractor_test.dart:112`); a graph variant before its group lost inherited fields (`extractor.dart:227`); reference stubs and standalone groups were already handled (`extractor.dart:219`, `extractor.dart:244`).
- **r1 M5** not affected — payment `@id` and common cards, shipping `value` and day/week units are handled (`extractor.dart:389`, `extractor.dart:429`).
- **r1 M6** not affected — unconvertible shipping leaves compared price unknown and condition is normalized before equality matching (`service.dart:718`, `extractor.dart:418`, `service.dart:659`).
- **r1 M7** not affected — one representative offer is selected per URL; zero URLs fail (`service.dart:666`, `service.dart:566`).
- **r1 M8** not affected — alert events carry the old amount, currency changes start a baseline, disabled notifications are muted, and below values must be positive (`service.dart:618`, `service.dart:625`, `models.dart:29`).
- **r1 M9** affected → fixed (`test/store_test.dart:100`, `test/store_test.dart:176`); an end date before creation and a next interval after the end were accepted (`store.dart:989`, `models.dart:263`). Flutter switches date/day mode explicitly (`watch_dialog.dart:473`); `checkAll` checks the start (`service.dart:755`).
- **r1 M10** not affected — SQLite busy timeout precedes WAL with retries; invalid lowercase countries are rejected (`store.dart:445`, `store.dart:665`).
- **r1 M11** not affected — background unit installation is outside this Dart core; it only controls an installed timer (`background.dart:1`).
- **r1 M12** not affected — the Dart parser handles multilingual origin, payment and amount cues before making the draft (`quick_prompt.dart:411`, `quick_prompt.dart:475`).
- **r1 M13** not affected — CLI parses watch flags and `--trigger` and catches errors in its command boundary (`cli.dart:125`, `cli.dart:348`).
- **r1 L1** not affected — truncated pages are not cached; cache writes happen only on a new response (`fetcher.dart:312`).
- **r1 L2** affected → fixed (`test/fetcher_test.dart:77`); connection failures now try the remaining verified public addresses within one hop budget (`fetcher.dart:349`, `fetcher.dart:411`).
- **r1 L3** not affected — JSON-LD controls are retried after replacement; microdata and OpenGraph go through normal product extraction (`extractor.dart:207`, `extractor.dart:465`, `extractor.dart:555`).
- **r1 L4** not affected — both XDG homes are used when absolute, with home fallback (`paths.dart:13`).
- **r1 L5** not affected — Python test coverage finding; Dart has temp-directory lock and fetcher tests (`test/settings_lock_test.dart:8`, `test/fetcher_test.dart:1`).

## Antigravity core round 2

- **r2 H1** affected → fixed (`test/fetcher_test.dart:11`); reserved `2001::/23` and scoped IPv6 are now rejected (`fetcher.dart:124`).
- **r2 H2** affected → fixed (`test/settings_lock_test.dart:45`); holder detection now checks the same open file's `fdinfo` flock, rather than any flock by the PID (`runner_lock.dart:69`).
- **r2 M1** affected → fixed (`test/fetcher_test.dart:29`); whitespace and empty userinfo were accepted (`fetcher.dart:181`); `HttpException` was already mapped (`fetcher.dart:385`).
- **r2 M2** not affected — offer refs, uppercase destination countries, price specifications and condition/availability are handled (`extractor.dart:223`, `extractor.dart:376`, `extractor.dart:343`, `extractor.dart:574`).
- **r2 M3** not affected — target amounts must be positive and are converted to the selected area's currency before drafting (`quick_watch.dart:369`, `quick_watch.dart:377`, `models.dart:29`).
- **r2 M4** not affected — GTIN extraction and multilingual amount, destination and origin parsing precede product classification (`quick_prompt.dart:475`, `quick_prompt.dart:610`, `quick_prompt.dart:625`).
- **r2 M5** not affected — aggregate estimates are not selected beside concrete offers; robots parser handles empty agent groups (`service.dart:669`, `robots.dart:24`).
- **r2 L1** not affected — status is derived from the store when requested, not a written JSON snapshot (`status.dart:1`).
- **r2 L2** not affected — rates are obtained once for a check and planned URLs are deduplicated (`service.dart:488`, `service.dart:298`).
- **r2 L3** not affected — this SQLite wrapper does not expose Python `Store.one/all` calls; SQLite errors are handled at the CLI boundary (`store.dart:409`, `cli.dart:181`).
- **r2 L4** not affected — the Dart background feature reads actual timer status (`background.dart:15`).

## Antigravity core round 3

- **r3 L1** not affected — Dart stores only the rule's minor units (in the area currency); candidate creation does not call rates, which are resolved during prompt processing (`models.dart:18`, `quick_watch.dart:369`, `quick_watch.dart:780`).
- **r3 L2** not affected — empty XDG homes fall back to paths below `HOME` (`paths.dart:17`).

## Codex popup reviews

- **popup r1-1** not affected — Flutter uses an ordinary desktop window, without GTK layer-shell keyboard exclusivity (`flutter_app/lib/window.dart:1`).
- **popup r1-2** not affected — a Ready chip's removal rewrites the draft before creation (`quick_watch.dart:148`, `quick_watch_view.dart:693`).
- **popup r1-3** not affected — unread events require an explicit Read action; selecting the detail does not auto-mark them (`flutter_app/lib/watches_page.dart:391`).
- **popup r1-4** affected → fixed (`flutter_app/test/main_window_test.dart:277`); a hidden window could retain its current page, quick result and Undo; close now resets them (`flutter_app/lib/app.dart:60`, `flutter_app/lib/home.dart:62`).
- **popup r1-5** not affected — Flutter's responsive layout has no saved GTK return-page stack (`flutter_app/lib/home.dart:77`).
- **popup r1-6** not affected — immediate checking is conditional on product pages; an EAN without pages starts shop discovery (`quick_watch.dart:827`).
- **popup r2-1** not affected — no automatic read on a hidden or newly presented detail pane (`flutter_app/lib/watches_page.dart:391`).
- **popup r2-2** not affected — current interval and delivery values are added to the choice lists (`flutter_app/lib/watch_dialog.dart:521`, `flutter_app/lib/watch_dialog.dart:534`).
- **popup r2-3** not affected — date range and day count are separate modes; switching to days clears the dates (`flutter_app/lib/watch_dialog.dart:473`, `flutter_app/lib/watch_dialog.dart:485`).
- **popup r2-4** not affected — `parseAmount` rejects non-finite and zero target amounts; Save is disabled on invalid input (`money.dart:45`, `flutter_app/lib/watch_dialog.dart:685`).
- **popup r3-1** not affected — detail refresh does not auto-mark an unseen event (`flutter_app/lib/watches_page.dart:391`).
- **popup r3-2** not affected — date ranges are rendered by the date row rather than the day selector (`flutter_app/lib/watch_dialog.dart:493`).
- **popup r3-3** not affected — a below rule is held as area-currency minor units and an unrelated edit preserves it (`models.dart:18`, `flutter_app/lib/watch_dialog.dart:608`).
- **popup r3-4** not affected — area descriptions cap the displayed country list (`flutter_app/lib/watch_dialog.dart:467`).
- **popup r4-1** not affected — closing does not change the detail selection or mark events read (`flutter_app/lib/window.dart:27`, `flutter_app/lib/watches_page.dart:391`).
- **popup r4-2** affected → fixed (`flutter_app/test/main_window_test.dart:208`); changing an area's currency now clears the old amount and requires a new target before Save (`flutter_app/lib/watch_dialog.dart:470`, `flutter_app/lib/watch_dialog.dart:662`).
- **popup r5-1** not affected — the Flutter amount field has no warning that is subsequently cleared; it shows the selected area's currency and invalid-input state (`flutter_app/lib/watch_dialog.dart:701`).
