# Simple first — concept (from Shop Watch 0.6, applied to Price Watch 2026-11-16)

> Copied from Shop Watch (omarchy-shop-watch/docs/concept-simple-v2.md, with Uwe's decisions and
> the round-1 review fixes). In Price Watch: offer_search.dart + web_search.dart (core),
> offers_view.dart (app), "Simple first" in architecture.md. Differences: the area for searches is
> the default parameter set's (Settings › Web search sets it); the Quick record keeps the chips and
> Undo; Ask AI stays as its own page.
>
> **Uwe, 2026-11-16 (both apps): no reuse of previews.** The first check reads the picked pages
> again; the cards' prices are only shown. "Stop reading" stops the price reading only.

Draft v1: docs/concept-simple.md. Reviews: docs/concept-review-codex.md, docs/concept-review-agy.md.
This version keeps what all three agree on and lists the few points that need Uwe's decision.

## The flow (agreed)

1. **One field**: type a product ("Cordoba C9", "Cordoba C9 below 700 €") or paste a product page.
   Recognised words (price limit, delivery, payment, area, interval) stay removable chips and only
   pre-set Options. A pasted page is previewed and watched in one click, no web search.
2. **Results at once, prices as they come**: the web search's links appear immediately as cards
   (title, address, short description). Prices are read in the background, card by card, with a
   state per card: reading… / price (delivered, or "+ shipping unknown") / no price readable / blocked.
   Non-product pages (search and category pages, Wikipedia, classifieds lists, manufacturer pages
   without price) fold into "Other results". Cancel stops the reading; a firm time budget ends it.
3. **The user picks**: each card has **Open** and **Select**. **Watch selected** creates the watch from
   the chosen pages; its first check reads them (Uwe's decision: the cards' prices are only shown).
4. **The watch page**: title, best comparable price and shop, change, sparkline, the offers (one row
   per page: shop, price, delivered price, delivery, stock, Open, Remove), **Find more offers** (the
   same search view, watched and removed pages marked), paste field. One summary line
   ("daily · any drop · Germany") with **Options** for the rest.
5. **No silent changes**: later searches only *propose* pages; nothing is added to a watch without
   the user's click. Dead or wrong pages are still removed automatically (as today).

## Decisions taken from the reviews

- **No background web searches.** Searching runs only on the user's click (Search, Find more). The
  24 h / 7 d automatic refills (`_auto_find`, `_auto_due`) and the timer's shop-list refresh stop.
  Both reviewers: unattended searches invite DuckDuckGo's bot checks and wrong automatic additions.
- **Shop lists leave the normal flow.** No shop list, "N shops asked", browser chips or shop
  statuses on the watch page or in the header. Final goal (both reviewers): delete the shop-list
  subsystem (shop_lists.py, starter/candidate JSON, template detection, Shops page, `shops` CLI,
  ~1,100 lines). Order: switch it off first, delete once the new flow works (Codex), in the same release
  line (Antigravity wants it gone; no hidden half-feature stays).
- **Sources**: DuckDuckGo HTML first, Brave Search API with the user's key as fallback, and always a
  **Search in the browser** button plus the paste field when neither answers. No Google, Bing, Idealo,
  Geizhals scraping. Never work around a bot check. Brave's terms forbid keeping results beyond
  transient use → web results are not stored in the search history (today they are: fix).
  Optional later: a SearXNG URL for self-hosters.
- **Speed**: links first (< 2 s); price reading in parallel across different shops (one request at a
  time per shop, politeness kept), so ~10 cards fill in seconds, not minutes. Fix: robots.txt and the
  page on the same shop currently wait the full 5 s between them (fetcher.py `_robots_allow` sets
  `last_host`), acceptable as politeness but it doubles the wait per card.
- **Fair prices**: the preview uses the watch's area (delivery, currency) and condition, not the
  first area / `any` (`api.preview` today). "Delivered" only when shipping is known.
- **Area**: one global default in Settings, seeded from the system locale (today: hardcoded EU);
  per-watch override stays in Options (delivery eligibility and currency depend on it).
- **Parameters cut from the normal UI**: "Shops at most" (sellers), the name/wish classifier, the
  search confirmation card; the rest moves behind Options.
- **Migration**: existing watches keep pages, fields, history, alerts and baselines; old tables stay
  dormant; empty old watches get a visible "Find offers" button.

## Uwe's decisions (2026-11-16)

- Pre-ticking: **no** — hints only (likely matches first; accessory / B-stock / used marked).
- Default watch period: **90 days** (changeable in Options).
- Shop lists: **delete in this release** (switch off first, delete once the new search works).

## Points the reviewers disagreed on (decided above)

1. **Pre-ticking results** — Antigravity: pre-tick strict matches (all model words in the product
   name, price ≥ 45 % of the median, no accessory/B-stock words like case, gigbag, b-stock, used,
   gebraucht). Codex: never pre-tick; a guitar and its case look alike; badge uncertainty instead.
   Claude: no pre-tick, but sort likely matches first and mark "probably an accessory / B-stock / used"
   on cards → the user's click stays the decision.
2. **Watch period** — today 30 days. Options: keep 30, 90 days, or no end (needs model, schedule and
   list changes: "Day X of Y" goes).
3. **Shop lists** — delete in this release line (Antigravity, Claude) or keep switched-off code for a
   while (Codex).

## Build order (small, each tested)

1. Core: `search_offers(query, area)` → links at once (source, blocked/empty states, cancel); web results
   not stored. Tests: success, empty, 202 blocked → Brave → browser fallback.
2. Core: bounded parallel price preview per card with the right area/condition/shipping, accessory /
   B-stock / used hints, progress callback. Tests with fixture pages (product, gigbag, B-stock, category).
3. Core: create a watch from the selected pages (its first check reads them); global default area
   from the locale. Tests incl. an upgraded 0.5 database.
4. Popup: search view (cards, Select, Watch selected, Cancel), paste-URL path; Find more offers reuses it.
5. Popup: simplified watch page + Options; header without the Shops button.
6. Switch off background searches and shop-list refresh; then delete the shop-list subsystem, its CLI,
   page and data; update docs/core-api.md, README, manual.
7. Reviews: Codex on the popup, Antigravity on the core, until CLEAN (as before).
