# Maprisma Price Watch: architecture (step 1)

Step 1 of [proposal.md](proposal.md): the family shell, settings, SQLite, URL watches with the
schema.org preview, areas with currencies (ECB rates), vendor lists, named parameter sets, and a
manual "Check now". Scheduling, drop events, notifications and the bar icon are step 2.

```
flutter_app/                         the window (Flutter, GTK runner)
packages/maprisma_price_watch_core/  pure Dart: store, fetcher, extractor, FX, checks, CLI
translations/*.json                  8 languages → core/lib/src/translations_generated.dart
tools/                               gen-translations, i18n-keys [--check], install-local, procs.sh
packaging/                           desktop entry, app icon, symbolic icon (currentColor)
```

## Files on disk

| What | Where |
|---|---|
| Settings (JSON, atomic, unknown keys kept, broken values → defaults) | `~/.config/maprisma-price-watch/settings.json` |
| Watches, offers, samples, runs, alert events, areas, vendor lists, parameter sets, FX rates, page cache, robots.txt cache | `~/.local/state/maprisma-price-watch/watch.db` (SQLite, 0600 in a 0700 folder) |
| Runner lock (one checking run at a time; `flock`) | `~/.local/state/maprisma-price-watch/runner.lock` |
| F12 screenshots (+ note) | `~/Pictures/Maprisma Price Watch/` |

Settings keys: `language`, `corners`, `appearance` (desktop · light · dark), `screenshot_key`,
`sidebar_collapsed`, `vendors_collapsed`, `watch_column_width` (260–900), `politeness_seconds` (2–60, default 5),
`background_checks` (placeholder, step 2), `window_size`, `window_position`.

## Core (`packages/maprisma_price_watch_core`)

| File | Does |
|---|---|
| `store.dart` | SQLite through the `sqlite3` package (2.x, FFI to the system `libsqlite3.so`). Migrations by `PRAGMA user_version` (each step one transaction; a newer schema is refused), WAL, `busy_timeout` 5 s, foreign keys, `transaction()` with `BEGIN IMMEDIATE`. CRUD for every table. |
| `models.dart` | `Watch` (identity gtin/model/variant/condition, seed URLs, area, period from–to or N days, interval, max delivery days, payment methods, unknown handling, seller limit, vendor list, drop rule, notify, paused, snoozed), `Offer`, `PriceSample`, `Area`, `VendorList`, `Vendor`, `ParamSet`, `DropRule`, `BestPrice`. |
| `money.dart` | Integer minor units per ISO 4217 exponent (JPY 0, KWD 3, …), lenient but strict-by-default price parsing ("1.299,00", "1,299.00", "1.299,-"), per-language formatting. |
| `fx.dart` | ECB `eurofxref-daily.xml` parsing; conversions in minor units; each conversion keeps the ECB date. |
| `fetcher.dart` | HTTPS on 443 only, no user info; every resolved address must be public (loopback, private, link-local, CGNAT, ULA, multicast, documentation, NAT64/6to4/mapped forms of those are refused) and the TCP connection goes to the checked address (`connectionFactory`, TLS for the host name), so DNS can't swap in a private one afterwards; ≤ 5 redirects, each re-checked; 3 MiB cap (larger pages are cut and flagged `truncated`); timeouts; `User-Agent: MaprismaPriceWatch/0.1 (+desktop)`; robots.txt for automated checks (cached 24 h, unreachable = disallow for 1 h, 404 = allow); one request per host at a time with `politeness_seconds` between them; ETag/Last-Modified revalidation from the page cache. The transport and resolver are injectable (tests use `testing.dart`'s fakes; no network in tests). |
| `robots.dart` | RFC 9309 parsing: our group (`maprismapricewatch`) else `*`, longest match, Allow wins ties, `*` and `$`; rule and path percent-encoding normalised alike; a linear two-pointer wildcard matcher (no regexes); at most 2000 rules of ≤ 1024 characters; a path over 4096 characters counts as disallowed (never cut). |
| `extractor.dart` | `package:html` parsing. JSON-LD first (every `application/ld+json` block, arrays, `@graph`, `@id` references, ProductGroup variants, AggregateOffer `lowPrice` marked "may be another variant", priceSpecification without list prices, OfferShippingDetails → rate, destination countries, handling + transit days, acceptedPaymentMethod on the offer or the seller, seller, gtin*/mpn/sku, brand, name, image), then microdata (`itemscope`/`itemprop`), then OpenGraph `product:price:*`. Nothing is read from free text; unknown stays null. |
| `service.dart` | `PriceWatchCore`: `preview(url)` (as the user asked: robots.txt not consulted; link-only shops never fetched), `check(watchId)` (takes the runner lock; plans the URLs: vendor list "only" filters, "prefer" orders, seller limit cuts; link-only → a link card; each page fetched politely, the product matching the GTIN chosen, the cheapest offer matching the condition, shipping = cheapest option reaching the area's countries, compared price = item + known shipping in the area's currency at the ECB rate; one sample per price with an `eligible` flag from `eligibility()`), `rates()` (ECB once per local day, the newest stored day otherwise), `checkAll()`. `StoreFetchCache` keeps the page and robots caches in SQLite. Amazon domains are always link-only. |
| `permissions.dart` | On every open the state folder must be ours and becomes 0700, the database (and -wal/-shm) ours, not a link, and 0600; chmod errors are errors (`StoreError` not_private / chmod_failed). |
| `runner_lock.dart` | `flock(LOCK_EX|LOCK_NB)` via FFI on `runner.lock`; a second holder (another process or the same one) gets null; the kernel drops it when a process dies. |
| `cli.dart` | `maprisma-price-watch-core` (JSON on stdout, exit 0 / 1 / 2 for usage). |
| `desktop_look.dart`, `i18n.dart`, `screenshot.dart`, `private_files.dart` | The family's shared copies from Maprisma Mail (renamed; `MAPRISMA_PRICE_WATCH_DESKTOP` overrides the desktop). |

### Identity, candidates, delivery (after Codex's review)

- A watch with a GTIN takes only the page's product with that GTIN, and a model or variant the
  watch also names must not contradict it (a product without a GTIN only when the model names it);
  with a model, one whose MPN/SKU/name names it as whole words ("CG-182C" names "CG182C", "C40"
  never "C40II"); with a variant, it must be named too. Otherwise the offer is `mismatch` — never another priced product on the page.
  Without any identity, the page's first product.
- Every offer of the product becomes a candidate with its delivered price (item + the cheapest
  shipping option reaching the area, each option converted to one currency first, the total
  converted to the area's) and its eligibility; the cheapest eligible candidate wins. An
  AggregateOffer's lowPrice is used only when the product has no concrete offer. A shipping rate
  that can't be converted (no exchange rate) leaves the delivered price unknown (`no_rate`),
  never free.
- `doesNotShip` for the area (winning over any general rate), or options only for other countries, mean `ships = false`: shown as
  "does not deliver to this area" and never counted (unlike unknown shipping).
- The fetcher asks the check about every address before requesting it, redirects included: a
  link-only shop or, with a vendor list in "only" mode, a shop not on it ends the fetch
  (`redirect_refused`, shown as not read); the offer records the final page and its shop. A 304
  for a page cached from a redirect checks the cached final address against the policy and
  robots.txt again.
- Migrations read the schema version inside `BEGIN IMMEDIATE`; a would-be deadlock on the first
  open (SQLITE_BUSY) is retried. A watch deleted during its check: nothing more is written, the run
  row ends `deleted`; any other error ends it `failed`.

### Eligibility and best price

An offer counts for the best price when it has a compared price, the shop delivers to the area (or doesn't say), it is not out of stock, meets
`max_delivery_days` and the wanted payment methods (the shop's claims). Unknown shipping,
delivery or payment follow the watch's *unknown handling*: `flag` (counted, shown flagged),
`exclude` (not counted), `accept`. The card's "best price + change" is the lowest eligible
compared price of the last run against the run before (same currency). Drop rules are stored
but evaluated in step 2.

### CLI

```
maprisma-price-watch-core watches list | add [flags] | edit <id> [flags] | remove <id>
maprisma-price-watch-core preview <url>
maprisma-price-watch-core check <watch-id>
maprisma-price-watch-core areas list | add --name N --countries DE,AT --currency EUR | edit <id> … | remove <id>
maprisma-price-watch-core vendors list | add-list --name N [--mode prefer|only] | edit-list <id> … | remove-list <id>
                                 | add <list-id> --name N --domain d [--domain …] [--note T] [--link-only]
                                 | edit <vendor-id> … | remove <vendor-id> | move <vendor-id> <position>
maprisma-price-watch-core params list | add --name N [watch flags] [--default] | edit <id> … | remove <id> | default <id>
```

Watch flags: `--title`, `--url` (repeatable), `--gtin`, `--model`, `--variant`, `--condition`,
`--area`, `--days`, `--from`, `--to`, `--interval 1h|6h|1d|…`, `--max-delivery N|any`,
`--payment paypal,card,…`, `--unknown flag|exclude|accept`, `--sellers N`, `--vendor-list <id>|none`,
`--drop any|below:<amount>|percent:<N>`, `--notify on|off`, `--paused on|off`, `--params <set-id>`,
`--json '<object>'`. `watches add` starts from the default parameter set.

## Window (`flutter_app`)

Copied unchanged (but for names) from Maprisma Mail: `theme.dart`, `app_look.dart`,
`esc_close.dart`, `window.dart`, `window_size.dart`, `window_style.dart`, `settings_widgets.dart`,
the GTK runner (`linux/`, single instance `com.maprisma.PriceWatch`, `--toggle`, `size`,
`geometry`, `busy`: while a check runs the close button hides). `app.dart` is Mail's, adapted.

| File | Part |
|---|---|
| `home.dart` | Three parts like Maprisma Settings: `PriceSidebar` (collapsible to a 56 px rail, remembered; actions New watch / Check all now; pages Watches, Vendor lists with every list under it and "New list…", Areas, Default parameters; at the bottom the sun/moon Appearance button — tap: Light ↔ Dark, long press: follow the desktop — and Settings), then the page. Ctrl+N, F5, Ctrl+,, `]` (vendor column). |
| `watches_page.dart` | Watch cards (title, parameters button, best price + change, period progress, interval, next check, area, badges) · a draggable `ColumnDivider` (width saved) · vendor cards of the selected watch. The whole vendor column hides with the button in its header or `]` (remembered as `vendors_collapsed`); then the watch column takes the room and a thin strip at the right brings it back; selecting a watch doesn't reopen it. Each vendor card collapses too ( shop, pinned lists, compared price, pin menu; picture fetched through the core's fetcher, price + shipping, ECB conversion with its date, delivery, payment claims, availability, flags, "Checked …", the URL as a link → `xdg-open`). |
| `watch_dialog.dart` | `WatchDialog` (Start from a parameter set; product pages + Preview; product identity; `ParamsForm`), `ParamsForm` (area, period days or from–to, interval, delivery, payment chips, unknown handling, seller limit, vendor list, drop rule + value, notify, paused), `ParamSetDialog`. |
| `vendor_lists_page.dart` | Overview, and a list's editor: rename, Prefer/Only, ordered shops (drag), add/edit/remove a shop (name, domains, note, link only), delete with confirmation. |
| `areas_page.dart`, `params_page.dart`, `settings_page.dart` | Areas; Default parameters (sets, default star); Settings: Language, Appearance, Corners, F12; politeness; background checks (disabled, step 2); the default set; AI → `maprisma-settings --page ai`; About. |
| `appearance.dart` | Follow the desktop / Light / Dark: when the desktop's palette has the other brightness, background, text, muted and selection are derived from the desktop's accent; the accent and corners stay, state colours are nudged for contrast. |
| `services.dart` | `PriceServices` (store, core, settings, look, URL opener, AI opener, image cache) and `PriceModel` (the lists, selection, running checks, pin/unpin). The window works on the core in-process; the database is shared with the CLI through WAL + busy timeout + the runner lock. |

## Tests

- Core (`dart test`): extractor on fixture pages (`test/fixtures`: @graph, arrays + broken block +
  AggregateOffer + priceSpecification, microdata, OpenGraph, missing fields, ProductGroup, none),
  money/FX (minor units, ECB XML), robots.txt, fetcher (public-address table, URL rules, DNS to a
  private address, redirects, cap, robots cache, ETag/304, per-host pause) with a fake transport,
  store (migrations, rollback, CRUD, cascades, parameter sets, best price), settings, runner lock
  (also against `flock(1)`), checks and the CLI end to end on the fake shops.
- Window (`flutter test`, run with `env -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u WAYLAND_DISPLAY
  XDG_CURRENT_DESKTOP=COSMIC`): three parts, collapse, resize, dialogs, Esc order, pin, vendor
  lists, parameter sets, areas, appearance, check now, first start, translations (all keys in all
  catalogs, every language draws, German without "Sie"), plus Mail's window size/style/place,
  fonts and runner tests. `MAPRISMA_SHOTS=<dir>` makes `screenshot_test.dart` save pictures.

## Step 2 hooks already in place

`runs`, `alert_events`, the `eligible` flag on samples, `DropRule`, `snoozed_until`, `notify`,
`last_check_at`/`nextCheck()`, the runner lock, `background_checks` in the settings, and the
`busy` close behaviour of the runner.
