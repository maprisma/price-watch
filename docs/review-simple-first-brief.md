# Review brief for Antigravity: simple first (branch `simple-first`), round 7

Paste into Antigravity (plan mode), working directory `/mnt/Data/Projects/maprisma-price-watch-simple`:

---

Round 7: the round 6 findings (2 Medium, 1 Low) are fixed in commits 16c604d (core) and 2149f67
(app); check those first (`git diff 31419cb..simple-first`), then anything new.

Round 6 → what was done:
- M1 `saveEngineFields` (web_search.dart): every field of the engine must end up valid — an empty
  secret field keeps the saved key only when there is one — or nothing is written; the result names
  the missing/invalid field (`missing:<field>`, `invalid:<field>`), the dialog says it.
- M2 `publicServer`: a SearXNG address with a private, loopback or link-local IP, a single-label
  host or a home-network name (.lan, .home, .home.arpa, .fritz.box, …) is refused at Save with "The
  server must be reachable on the internet; Price Watch reads only public addresses." The fetcher is
  unchanged (as strict as before).
- L3 the empty results: "No search engine is ready …" pointing to Settings › Web search when none
  is, else a general hint (more engines with your own free keys); the Brave-only text is gone.

Report only findings a user can hit in normal use; edge cases needing exact timing or editing the same watch in two places at once are Low.

Tests: core 232, Flutter 128 (exit 0); i18n 726 keys, 0 problems.

Round 6: new since round 5 (`git diff 616fa7c..simple-first`):

1. **Search engines (Uwe, both apps; Shop Watch has the same):** commits 3b52acf (core) and c38d4b4
   (app). Settings › Web search has a switch per engine — DuckDuckGo, Brave Search, Google
   (Programmable Search JSON API: key + search engine ID), SearXNG (a server address) — with its
   state, Set… (secret fields hidden, empty keeps the saved key, Remove) and "How to get a free key"
   (numbered steps, link buttons). `searchWeb` asks every engine switched on and set up, one after
   the other, merges taking turns without duplicates (max 20), source "duckduckgo+google"; a failing
   engine is skipped, a cancel still ends it. Keys: private database meta (`brave_search_key`,
   `google_search_key`, `google_search_cx`, `searxng_url`, switches in `search_engines`); each only to
   its own host (Brave `X-Subscription-Token`, Google `X-Goog-Api-Key` — never in the address), never
   cached, never on a redirect (the fetcher refuses a redirect with key headers); no key bundled.
   English manual: settings chapter + "Getting free search keys"; texts in 8 languages.
2. **Round 5 fixes**, commit 7ae0f2a: M1 the field's search reads the product words as typed
   (`classifyPrompt(asTyped: true)` via `draftFor`: no wish classifier, no brand/model cut, every
   "below N" a target; a wrong-check-digit number is `badGtin` only when it is all that was typed);
   L2 a target lost for want of a rate is not in `made`; L3 the CLI's "Set target" hint.

Check the search engines with the same care as the Brave key (checklist item 1), then the round 5
fixes, then anything new.

Tests: core 231, Flutter 127 (exit 0); i18n 723 keys, 0 problems.

Round 5: the round 4 findings (3 Medium, 2 Low) are fixed in commits 53d537b (core) and 1677919
(app); check those first (`git diff a1b6ab4..simple-first`), then anything new. Prefer the simplest
robust fix (removing state over adding flags).

Round 4 → what was done:
- M1 × on the target (results and created watches) goes back to the set's target converted from the
  set's area's currency to the draft's/watch's (stored rates; none: no target); a prompt target that
  can't be converted is no target (any drop, "No target price set"), never the set's; a new target or
  area clears that note; a popover value takes the field out of `made` (no prompt chip).
- M2 `OffersState.rates`: one rates future per search, carried to a chip's reading again
  (`_readPrices` waits for it, the stored rates when the 90 s end); `fx` is never copied as null.
- M3 first checks are a counter (`_firstChecks`, in `busy`), so two at once keep busy; `reload()`
  closes Find more results whose watch is gone (remove, Undo, CLI) — `removeWatch`'s own close is gone.
- L4 the empty watch's paste field refuses shops outside its "only" list; `onlyList` reads the watch
  as it is now for Find more.
- L5 the 50 pages error is translated; a prompt of only parameter words says "Type what you are
  looking for."; duplicate comment.

Tests: core 228, Flutter 127 (exit 0, no crash dump this time); i18n 700 keys, 0 problems.

Round 4: the round 3 findings (5 Medium, 2 Low) are fixed in commits 8009ce2 (core) and 88e1698
(app); check those first (`git diff 4aef82b..simple-first`), then anything new. Prefer the simplest
robust fix in findings (one rates fetch per search, busy tied to the running check) over new state.

Round 3 → what was done:
- M1 Find more searches the watch's EAN plus its words; a placeholder name (a page's address, "EAN …")
  with no EAN/model searches nothing (`no_words`, said so); words typed with a pasted page name the watch.
- M2 `OfferSearch.mayPick` (an "only" list): outside pages are never ticked, pickable, watched or added —
  independent of whether a preview arrived.
- M3 previews never fetch exchange rates; the search fetches them once (stored ones when that ends).
- M4 `targetIn`: a below-target moved to another currency (default area, the prompt's country, area chips
  on results and on created watches) is converted at the stored rates or becomes any drop (said so on
  the results); the prompt's chip only where it differs from the set; a condition chip re-reads.
- M5 busy = `checking` holds `PriceModel.firstCheckId` for the whole first check; chips locked while the
  watch is made; deleting a watch closes its Find more results.
- L6 a budget that runs out ends a preview as `aborted`/`time` → "not read in time".
- L7 `dart analyze` exits 0 (core), unused test import gone; dead `title_pending`, the unused `country`
  parameter; "busy" said after Watch selected without a first check; stale comments/docs/manual lines.

Note: `flutter test` passes (123) and exits 0 here; one flutter_tester SIGSEGV core dump in libc
`exit()` during engine teardown was seen once (after the tests, not reproducible in later runs) — an
engine teardown crash, not a test failure.

Round 3: the round 2 findings (5 Medium, 3 Low) are fixed in commits d6a6f39 (core), a2c4c78 (app)
and 7d80392 (Uwe's decision below); check those first (`git diff 8ddbe57..simple-first`), then
anything new.

**Uwe's decision (2026-11-16, both apps): no reuse of previews.** After Watch selected / Add selected
pages the first check reads the picked pages again; the cards' prices are only shown. The
prefetched/previews plumbing of the offers search, `QuickResult.searched` and the app's `stale` flag
are gone (Ask AI's own Ready-card pages keep their existing reuse in `createWatch` when not
`everyPage`). The web search and the price reading have separate budgets (`OffersState.budget` /
`read`): **Stop reading** ends only the reading. Findings that were only about the reuse are moot
(round 1 M5.1/M5.3 validation, round 2 none).

Round 2 → what was done:
- M1 × on a prompt's area goes back to the set's area through the same path as any area change
  (prices read again, a cross-currency target converted); the chips show the target in the draft
  area's currency.
- M2 a pasted page's or a bare EAN's watch is named after the product the first check reads; Find
  more searches the EAN of an "EAN …" placeholder and never a URL.
- M3 a vendor list in "only" mode: previews never read other shops (`not_in_list`, not pickable).
- M4 the field's Ask AI menu (openSession) stops the search.
- M5 CLI `search --watch <id>` needs no prompt.
- L6 drops shown after Find more are marked notified; L7 cards still reading at the 90 s end say
  "not read in time"; L8 dead vendor search fields, `Watch.shopsFound`, `addFoundPages` (now
  `addPages`), vendor dialog leftovers, 102 unused texts per language, English manual leftovers.

(Earlier) round 2: the round 1 findings (3 High, 6 Medium, 3 Low) are fixed in commits 72b6cc7 (core),
494950a (app) and d63373e (English manual); check those fixes first (`git diff 4a7bab6..simple-first`),
then anything new.

Round 1 → what was done:
- H1 every picked page goes in (createWatch everyPage takes all pages; unread ones are read by the check).
- H2 one-time migration `_simpleFirst` (store.dart): starter list deleted or made the user's, vendor search
  templates cleared and never an error, Standard set at 30/10 → 90/50.
- H3 the search stops on window hide/close/paused/detached, on leaving the Watches page and on model dispose;
  `busy` no longer includes the search (the close button may quit); budget timer always ended.
- M4 Find more searches the watch's title + model + variant / EAN without reading the title as a prompt.
- M5 previews reused only with the same area, condition, identity, delivery, payment, unknowns (createWatch
  via `QuickResult.searched`, addSelected against the watch now); an area chip re-reads and converts the target.
- M6 addSelected checks with `discovery: true` (no 'any drop' from new shops), busy said so.
- M7 Watch.fromJson defaults 90/50, the watch dialog raises the limit (max 50), addSelected refuses > 50.
- M8 one request per registrable domain; links shown before the exchange rates (rates no longer block).
- M9 About › Your data names DuckDuckGo, Brave, Ask AI; no ⚙ on the results' chips; "Delivers to" field
  gone; English manual rewritten (screenshots + PDF rebuilt). The 7 translated manuals are NOT updated yet.
- L10 an aborted robots.txt no longer rewinds the pause; L11 EU area → wt-wt; L12 dead CLI/store/JSON/texts.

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
