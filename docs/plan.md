# Maprisma Price Watch: plan

The five steps of [proposal.md](proposal.md) ("Steps"), each usable on its own. What is built is
described in [architecture.md](architecture.md).

| # | Step | State |
|---|---|---|
| 1 | Family shell, settings, SQLite, URL watches with the JSON-LD preview, areas (EUR + destination, America, Japan; ECB rates), unknowns; vendor lists, parameter sets, pin a vendor, three-part window, appearance | **done** (main, 7be710c; two Codex reviews) |
| 2 | Timer, lock, history, drop events, notifications, bar icon | **done on branch `step-2`** (Codex review: [codex-review-step2.md](research/codex-review-step2.md), 9 findings fixed), not installed |
| 3 | Shop notes, evidence panel, lookup links, basic signals (RDAP, Safe Browsing, prepayment, price outlier) | **done on branch `step-3`** (Codex review: [codex-review-step3.md](research/codex-review-step3.md), 10 findings fixed; round 2: 4 more fixed), not installed |
| 4 | Ask AI search sessions with page verification and Define watch (the list stays) | **done on branch `step-4`** (fake helper and fake shops in tests; the real end-to-end run is still to do: web search is off on this PC), not installed |
| 4b | **Find shops**: a watch without product pages finds them in the shops' own search pages (no AI) and with the AI's web search when allowed | **done on branch `find-shops`** (fake shops in tests; one real smoke run), not installed |
| 4c | **Quick watch**: one prompt ("What would you like to watch?") becomes a watch; Find shops and Ask AI do the rest | **done on branch `quick-watch`** (fake shops and helper in tests; one real smoke run without AI), not installed |
| 4d | **Simple first** (Shop Watch 0.6's concept): the field searches the web, prices card by card, the user picks the pages; Find shops, starter shops and shop lists removed | **done on branch `simple-first`** (worktree maprisma-price-watch-simple; agy review brief docs/review-simple-first-brief.md), not merged |
| 5 | Preferred vendors, optional eBay / paid search adapters, recovery states; Maprisma Settings catalog entry | open |

## Step 2 in detail

- [x] systemd user timer (every minute, `Persistent=true`) + oneshot service (`run --due`, idle
      priority, timeout); installed by `tools/install-local`, enabled only from Settings ›
      Background checks (`systemctl --user enable --now` / `disable --now`), its state shown
- [x] `run --due`: runner lock (skip when busy), due selection (interval from the last finished
      check, inside the period, not paused), overdue once after sleep, batches
- [x] the window's Check now / Check all now through the same lock and code
- [x] drops: best alertable price against the previous successful check's, baseline, any / below /
      percent, unknown required values never alert, alert events with the shop; Snooze vs Pause;
      Pause all
- [x] one grouped notification per run, through the bar process with Open / Snooze 1 day, else plain
- [x] bar icon: SNI tray (KDE, Hyprland) and COSMIC applet; idle, running, new drops, attention, paused
- [x] window: Runs page, unread drops (sidebar, cards, mark read, the dropped shop), Settings ›
      Background checks, `--show-watch`
- [x] 8 languages, tests (core, Rust unit + private-bus, Flutter)
- [ ] on the real desktops: install, the applet in the COSMIC panel, the tray on KDE and in
      Maprisma Shell, a real notification through each desktop's server and Maprisma Notifier
- [x] Codex review of step 2: relay caller policy and sender check, notification queue with
      retries, per-watch re-read and isolation, mute read at commit and delivery, FX-only changes,
      upgrade (alertable, legacy times), server restart, settings reload in the window

## Step 3 in detail

- [x] shops by registrable domain (built-in Public Suffix List part), marketplace sellers apart;
      offers and vendors linked (schema 4, a data migration from schema 3)
- [x] signals with value, source, observed date, expiry, confidence: RDAP domain age (IANA
      bootstrap), Impressum/contact where expected, invalid TLS, payment claims, price outlier,
      Google Safe Browsing (only with a key)
- [x] levels Insufficient evidence · Few observed concerns · Review advised · Source warning, plus
      the security warning; reasons, what could not be checked, attributed wording
- [x] lookup links (Fakeshop-Finder with the domain copied, Watchlist Internet, web search), Attach
      a warning, private notes
- [x] window: badge on vendor cards and in vendor lists, evidence panel, Shops page, Settings › Shop
      trust; the drop notification names a shop with Review advised or a warning
- [x] CLI `shops list|show|note|warn|unwarn|refresh`
- [x] 8 languages, tests (core with saved fixtures, Flutter), screenshots
- [x] Codex review of step 3: complete Public Suffix List (migration 5 relinks), exact marketplaces
      and marketplace-issued seller identities, expired evidence apart, no payment credit, peers by
      shop, Impressum only from the shop's own domain and unknown when a legal page can't be read,
      TLS failures at robots.txt, `shops note` needs its text
- [x] Codex round 2: seller ids only from structured data, conflicting ids unresolved, unassigned
      evidence after migration 5 (assign or delete), IDN names in ASCII form
- [ ] on the real desktop: install (schema 3 → 4 on the user's database), a few real shops
- [ ] later: eBay feedback (step 5, with the eBay adapter); refresh the suffix list now and then
      (`tools/update-psl --download`)

## Step 4 in detail

- [x] the app's reading of a request (category, budget around/under/over/range in 8 languages,
      area from a country, condition) as editable chips, before and after the search
- [x] one shared-helper call: web search only with `web_search` on and a helper that can (else
      models and search terms, browser search links, pasted pages); closed-schema answer, URL
      checks, dedupe, caps; the request framed with a random tag
- [x] every proposed page read by the polite fetcher (robots.txt), identity by GTIN/model/variant,
      price in the area's currency (ECB), shipping, delivery, payment claims, availability; only
      page-confirmed prices "checked"; shops linked, their evidence looked up in the background;
      progress, Cancel (the helper's process group)
- [x] sessions in the database (schema 6), earlier searches (open, delete), Search again as a new one
- [x] Define watch → the parameter dialog filled in (budget is no target), Watching + Open watch,
      the list stays until Back (Esc: list → prompt → watches)
- [x] AI log in memory ("N KB → helper") + optional 24 h debug log; no Ask AI action id needed
      (the user's Save makes a watch)
- [x] CLI `ask`, `sessions`; 8 languages; tests (core, Flutter), screenshots; tooltips like Maprisma's
- [ ] a real end-to-end run with the real helper and web search (`web_search` is not set on this PC:
      no `~/.config/maprisma-ai/settings.json`), then real shops' pages
- [x] Codex review of step 4 ([codex-review-step4.md](research/codex-review-step4.md), 7 findings fixed + delivery days)
- [ ] install


## Find shops in detail (Uwe, 2026-11-15: "if no product pages are defined then look for them", "or search without")

- [x] search URL templates per vendor (`{q}`), detected once from the home page (SearchAction,
      OpenSearch, a GET form), kept and editable (vendor editor: Detect; CLI `vendors search-url`)
- [x] built-in starter shops per area (data/starter_shops.json; templates checked against the real
      home pages on 2026-11-15) as the vendor list "Starter shops"; a watch's list in "only" mode
      restricts the search, "prefer" adds the starter shops
- [x] GTIN → model + variant → title; result links (JSON-LD ItemList/Product, links naming the
      product), at most 5 per shop; step 4's strict identity; robots.txt (skip with the reason);
      link-only and comparison sites never read (browser links); politeness, time cap, Cancel
- [x] the AI helper's web search only when allowed, the same verification
- [x] confirmed pages added up to the seller limit with "N shops found automatically on …"; offered
      ones with Add; nothing found: what was searched, per shop the reason, browser links, paste
- [x] on a watch's first check without pages (Check now, Check all now, the timer: one per tick),
      at most once a day; Find shops in the empty view, the vendor header and the watch dialog
- [x] CLI `find-shops`, `vendors search-url`; schema 7; 8 languages; tests (core, Flutter), shots 28–32
- [x] smoke run on real shops (temporary XDG folders, no AI): "Cordoba C9 Crossover", Germany, no
      pages. Searched: Thomann, MediaMarkt, Cyberport, Alternate (each one search); skipped by
      robots.txt: Music Store, Musik Produktiv, Session, Saturn, Galaxus, Conrad; refused or failed:
      OTTO (400), Kaufland (403), notebooksbilliger.de (404, since dropped from the list); link only:
      Amazon.de, eBay. Found: Thomann's "Cordoba C 9 Crossover Cedar" (€999.00) — with only the title
      it was offered, not added; with the model "C9 Crossover" it was confirmed, added and checked
      (€999.00 delivered). MediaMarkt, Cyberport and Alternate don't carry it (their results named
      other products). About 12 s.
- [x] Codex review ([codex-review-find-shops.md](research/codex-review-find-shops.md), 6 findings fixed: redirects within the shop, one page per shop, the dialog's changes, stale results, the cap bounding every request, `--set` without a value)
- [ ] install
- [ ] later: more starter shops per area as they are checked; shops whose result pages are built
      by scripts find nothing here (the AI's web search or a pasted page then)


## Quick watch in detail (Uwe, 2026-11-15: "prompt a product and Ask AI is doing all for you")

- [x] one field at the top of the Watches column (centred without watches), mic, earlier searches;
      Ctrl+K, `/`, the sidebar's Ask AI, the tray's New watch… (`--focus-prompt`); "+" / Ctrl+N stay
- [x] the input read locally: an address (watched at once, Undo), an EAN with its check digit
      (watched at once, Undo), a name (Find shops + Ask AI's web search when allowed → Ready or 2–5
      choices), a wish (ranked cards with Watch; the list stays)
- [x] parameters from the words in 8 languages over the default set (copied): delivery, payment,
      period / until, interval, a single-country area (made when missing), alert below / percent;
      "under N" a target for one product, a budget ("Set target ≤ N") for a wish
- [x] the pages read become the watch's first check (no second fetch); the address/EAN's background
      Find shops (no false drop); chips (× back to the set, popovers, ⚙) judged again at once
- [x] degrading: possible matches with Include, No verified price yet + Watch anyway (keep looking),
      web search off note + browser links + paste field, Continue checking
- [x] schema 8 (`watches.quick`); CLI `watch "<prompt>" [--yes|--pick n] [--json]`; 8 languages;
      tests (core, Flutter, Rust); screenshots 33–37
- [x] smoke run on real shops (temporary XDG folders, no AI, 2026-11-15):
      `watch "Cordoba C9 Crossover unter 1100 € mit PayPal in Deutschland"` → read as a name (brand
      Cordoba, model "C9 Crossover"); chips [Germany] (the prompt's, same as the set's: no ×),
      [PayPal ×], [alert below €1,100.00 ×], then 30 days · daily · any delivery time; AI not used
      (web search off); Find shops: 14 starter shops, 1 found (Thomann), 6 skipped by robots.txt, 2
      link only; **Ready: Cordoba C9 Crossover** — Thomann's "Cordoba C 9 Crossover Cedar" checked at
      €999.00 but **out of stock** (and no payment methods on the page: PayPal unknown, flagged), so
      the card says so and offers the shops' browser searches; nothing made (kept as session 1;
      after the review `watch --session 1 --yes` makes it); with `--yes` the watch was made with the page copied in as its first check (run trigger quick, one
      sample, no second fetch). About 14 s.
- [x] Codex review ([codex-review-quick-watch.md](research/codex-review-quick-watch.md), 10 findings +
      2 notes, all fixed with regression tests that fail on fe003ec): ids never reused + Undo cancels,
      destination fingerprint, target currency, identity per offer, name vs. wish, request words,
      destinations vs. origins (+ pick one), discovery baseline in the check, chips from the samples'
      evidence (schema 9), provisional areas; other schemes refused, `watch --session <id> --pick`
- [ ] install; a real run with web search on (the AI's part of a name and a wish)
- [ ] later: the Ready card's ⚙ dialog and the chips' popovers for a target price (now ⚙ only)
