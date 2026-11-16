# Review brief for Antigravity: simple first (branch `simple-first`)

Paste into Antigravity (plan mode), working directory `/mnt/Data/Projects/maprisma-price-watch-simple`:

---

Review (plan mode, do not change files) the branch `simple-first` of Maprisma Price Watch against
`shopwatch-backport`: `git diff shopwatch-backport..simple-first`. The intended design is
`docs/concept-simple-first.md` and the section "Simple first: the field's search" in
`docs/architecture.md` (Uwe's decisions: nothing pre-ticked, hints only; 90 days default; the
shop lists, Find shops and template detection deleted).

New: `packages/maprisma_price_watch_core/lib/src/web_search.dart`, `offer_search.dart`,
`test/offer_search_test.dart`; `flutter_app/lib/offers_view.dart`, `test/offers_window_test.dart`.
Changed: `fetcher.dart` (extraHeaders, the 1 s pause after robots.txt), `service.dart` (no
automatic searches, `readProductPage(useCache:)`), `quick_watch.dart` (`draftFor`, `createWatch(everyPage:)`,
no finder), `store.dart` (no starter list; the standard set's area from the user's country),
`cli.dart` (`search`), `services.dart` (`OffersState`, `searchOffers`, `_pumpOffers`, `watchPicked`,
Brave key, `setDefaultArea`), `watches_page.dart`, `quick_watch_view.dart`, `settings_page.dart`,
`home.dart`, `vendor_lists_page.dart`, `watch_dialog.dart`, translations.
Deleted: shop_lists, shop_finder, starter/candidate shops and their generator, find_shops_view,
shop_tests_page and their tests.

Check:
1. Security and privacy: every URL from a search result goes through `checkCandidateUrl`; robots.txt
   is honoured for DuckDuckGo and every preview; the Brave key (meta `brave_search_key`) is sent
   only to `api.search.brave.com`, never with a redirect, never cached or logged; no search page or
   preview is written to the page cache or anywhere else.
2. No background or automatic search remains (runWatches, runDue, checkAll, createWatch, the app's
   timers); nothing is added to a watch without the user's pick.
3. The first check from previews: the previews must be read with the same area, condition and
   parameters as the watch made from them (a chip changed → read again); Find more uses the watch's
   own fields; no false drop on the first check.
4. Concurrency in the app: one request per shop, at most 4 previews, the 90 s budget, Esc/Back/
   Close/hide cancel, a new search while an old one still answers (generation via `identical`),
   `FetchBudget` timers ended.
5. Leftovers: anything still referring to Find shops, starter shops, shop tests, `shops_found`,
   `search_url` detection; dead code; texts that promise what the code no longer does.
6. Migration of an existing database (schema unchanged): watches with Find shops results, the
   starter list as a vendor list, seller limits.

Write findings as High/Medium/Low with file:line and a concrete failure scenario. End with the
single word CLEAN on its own line if nothing Medium or higher remains.
