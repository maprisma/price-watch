# Maprisma Price Watch: architecture (steps 1 to 4, Find shops, Quick watch)

Step 1 of [proposal.md](proposal.md): the family shell, settings, SQLite, URL watches with the
schema.org preview, areas with currencies (ECB rates), vendor lists, named parameter sets, and a
manual "Check now". Step 2 (section [Step 2](#step-2-background-checks-drops-notifications-bar-icon)
below): the systemd user timer, batches under the runner lock, drop events, notifications and
the bar icon. Step 3 (section [Step 3](#step-3-shop-notes-and-trust)): shops, their evidence and
levels, warnings, notes. Step 4 (section [Step 4](#step-4-ask-ai-a-request-becomes-watches)): Ask AI's
search sessions, page verification and Define watch. [Find shops](#find-shops-a-watch-without-pages-looks-for-them):
a watch without product pages finds them in the shops' own search pages (and with the AI's web
search when it is allowed). [Quick watch](#quick-watch-one-prompt-becomes-a-watch): one prompt ("What would
you like to watch?") becomes a watch; the AI and Find shops do the rest. The plan: [plan.md](plan.md).

```
flutter_app/                         the window (Flutter, GTK runner)
packages/maprisma_price_watch_core/  pure Dart: store, fetcher, extractor, FX, checks, drops, notifications, CLI
bar/                                 Rust: the tray (KDE, Hyprland) and the COSMIC applet, the notification relay
translations/*.json                  8 languages → core/lib/src/translations_generated.dart; the bar reads them built in
tools/                               gen-translations, i18n-keys [--check] (Dart and Rust), install-local, procs.sh
packaging/                           desktop entry, app icon, symbolic icon; bar/ (applet entry, tray autostart,
                                     state icons); systemd/ (the user timer and its oneshot service)
```

## Files on disk

| What | Where |
|---|---|
| Settings (JSON, atomic, unknown keys kept, broken values → defaults) | `~/.config/maprisma-price-watch/settings.json` |
| Watches, offers, samples, runs, alert events, areas, vendor lists, parameter sets, FX rates, page cache, robots.txt cache; shops, their signals, warnings and notes, the RDAP bootstrap and the Safe Browsing key (meta) | `~/.local/state/maprisma-price-watch/watch.db` (SQLite, 0600 in a 0700 folder) |
| Runner lock (one checking run at a time; `flock`; the holder's pid inside while held) | `~/.local/state/maprisma-price-watch/runner.lock` |
| The timer (installed by tools/install-local, enabled from Settings) | `~/.config/systemd/user/maprisma-price-watch.{timer,service}` |
| Bar icon | `~/.local/bin/maprisma-price-watch-{tray,applet}`, `~/.config/autostart/io.github.ubruckhaus.CosmicMaprismaPriceWatch.Tray.desktop`, `~/.local/share/applications/io.github.ubruckhaus.CosmicMaprismaPriceWatch.desktop` |
| F12 screenshots (+ note) | `~/Pictures/Maprisma Price Watch/` |

Settings keys: `language`, `corners`, `appearance` (desktop · light · dark), `screenshot_key`,
`sidebar_collapsed`, `vendors_collapsed`, `watch_column_width` (260–900), `politeness_seconds` (2–60, default 5),
`background_checks` (the timer should run; set with it), `checks_paused` (Pause all: `run --due`
does nothing), `window_size`, `window_position`, `trust_checks` (step 3: shop lookups during
checks, default on), `trust_refresh_days` (1–90, default 7).

## Core (`packages/maprisma_price_watch_core`)

| File | Does |
|---|---|
| `store.dart` | SQLite through the `sqlite3` package (2.x, FFI to the system `libsqlite3.so`). Migrations by `PRAGMA user_version` (each step one transaction; a newer schema is refused), WAL, `busy_timeout` 5 s, foreign keys, `transaction()` with `BEGIN IMMEDIATE`. CRUD for every table. |
| `models.dart` | `Watch` (identity gtin/model/variant/condition, seed URLs, area, period from–to or N days, interval, max delivery days, payment methods, unknown handling, seller limit, vendor list, drop rule, notify, paused, snoozed), `Offer`, `PriceSample`, `Area`, `VendorList`, `Vendor`, `ParamSet`, `DropRule`, `BestPrice`. |
| `money.dart` | Integer minor units per ISO 4217 exponent (JPY 0, KWD 3, …), lenient but strict-by-default price parsing ("1.299,00", "1,299.00", "1.299,-"), per-language formatting. |
| `fx.dart` | ECB `eurofxref-daily.xml` parsing; conversions in minor units; each conversion keeps the ECB date. |
| `fetcher.dart` | HTTPS on 443 only, no user info or raw whitespace; local hostnames and noncanonical IPv4 literals are rejected. Every resolved address must be public (loopback, private, link-local, CGNAT, ULA, multicast, documentation, NAT64/6to4/mapped/translated forms of those and ORCHIDv2 are refused). The TCP connection goes to a checked address (`connectionFactory`, TLS for the host name), with remaining checked addresses tried after a connection failure inside one hop budget, so DNS can't swap in a private one afterwards; ≤ 5 redirects, each re-checked; 3 MiB cap (larger pages are cut and flagged `truncated`); timeouts; `User-Agent: MaprismaPriceWatch/0.1 (+desktop)`; robots.txt for automated checks (cached 24 h, unreachable = disallow for 1 h, 404 = allow); one request per host at a time with `politeness_seconds` between them; ETag/Last-Modified revalidation from the page cache. The transport and resolver are injectable (tests use `testing.dart`'s fakes; no network in tests). |
| `robots.dart` | RFC 9309 parsing: our group (`maprismapricewatch`) else `*`, longest match, Allow wins ties, `*` and `$`; rule and path percent-encoding normalised alike; a linear two-pointer wildcard matcher (no regexes); at most 2000 rules of ≤ 1024 characters; a path over 4096 characters counts as disallowed (never cut). |
| `extractor.dart` | `package:html` parsing. JSON-LD first (every `application/ld+json` block, arrays, `@graph`, `@id` references, ProductGroup variants processed before standalone products so graph order cannot lose inherited fields, AggregateOffer `lowPrice` marked "may be another variant", priceSpecification without list prices, OfferShippingDetails → rate, destination countries, handling + transit days, acceptedPaymentMethod on the offer or the seller, seller, gtin*/mpn/sku, brand, name, image), then microdata (`itemscope`/`itemprop`), then OpenGraph `product:price:*`. Nothing is read from free text; unknown stays null. |
| `service.dart` | `PriceWatchCore`: `preview(url)` (as the user asked: robots.txt not consulted; link-only shops never fetched), `check(watchId)` (takes the runner lock; plans the URLs: vendor list "only" filters, "prefer" orders, seller limit cuts; link-only → a link card; each page fetched politely, the product matching the GTIN chosen, the cheapest offer matching the condition, shipping = cheapest option reaching the area's countries, compared price = item + known shipping in the area's currency at the ECB rate; one sample per price with an `eligible` flag from `eligibility()`), `rates()` (ECB once per local day, the newest stored day otherwise), `checkAll()`. `StoreFetchCache` keeps the page and robots caches in SQLite. Amazon domains are always link-only. |

`Watch.nextCheck` returns no next check if its next interval falls outside the watch period. Runner status matches the holder's open file descriptor and flock, so a lock held on another file cannot make a stale PID appear active.

Closing or hiding the Flutter window resets navigation, quick results and the temporary Undo banner; reopening starts on Watches. Changing a watch to an area with another currency clears an amount target and requires the user to enter a target in the new currency before Save.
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

## Step 2: background checks, drops, notifications, bar icon

### Batches under one lock

Every check is part of a **batch** (schema version 3: `batches`, `runs.batch_id`, `errors`,
`blocked`): a timer tick, Check all now (window or bar menu), or Check now on one watch.
`PriceWatchCore.runWatches(pick)` takes the runner lock first (busy: nothing written, status
`busy`), then asks `pick` which watches to check (so two runs never check the same due watch),
checks them one after the other and closes the batch with its totals. Each watch is **read again
right before its check** (deleted → skipped; paused, over, without pages or no longer due →
skipped), the run row is only started while the watch exists, and one watch's failure is recorded
as its own failed run while the batch goes on (Codex review 2, findings 3–4). `check(id)`,
`checkAll()` and `runDue()` are all `runWatches`; the window, the CLI and the timer share this
code. A tick with nothing due writes nothing.

The lock holder writes its pid into `runner.lock` (emptied on release); `RunnerLock.holder()` (and
the bar's `lock.rs`) read that pid and look for its exclusive flock in `/proc/locks`, so "a run is
going on" is known without ever taking the lock.

### Due (`schedule.dart`)

`isDue`: not paused, has product pages, inside its period (from local midnight to the end of the
last day), and `last_check_at + interval ≤ now + 45 s` (the tick fires on the minute; without the
grace each check would slip up to a minute per interval). Never-checked watches are due at once.
After sleep (`Persistent=true` fires the missed tick at resume) an overdue watch is checked
**once**; its next check counts from that one, missed intervals are never replayed. Most overdue
first. `nextDue` gives the window's "Next check".

Times are stored in UTC with a `Z` and read back as local times: a change of time zone never moves
a stored moment. Migration 3 converts step 1's local times without an offset once, in the zone of
the upgrade (recorded in meta `legacy_times_zone`; an hour repeated by a DST change can't be told
apart). Accepted limits: a step-1 database first upgraded in another time zone than it was written
in shifts by the difference, once. Migration 3 was changed in place during step 2's review; that
is fine because schema 3 was never installed anywhere (the installed copy is step 1, schema 2). Periods are
local dates. A daily interval is 24 h, so it moves by an hour across a DST change.

### Drops (`drops.dart`)

- A sample is **alertable** when it is counted for the best price and nothing about it is
  unknown: shipping (Uwe's decision, 2026-11-15: a price without known shipping is no proven
  drop), delivery days (when the watch has a maximum), payment (when it names methods), the exact
  variant (an AggregateOffer's lowPrice). With unknown handling
  `accept` unknowns count as fine; `exclude` already leaves the offer out. Step 1's samples are not
  alertable (it counted flagged unknowns as eligible): the first check after the upgrade is a
  fresh baseline.
- After a successful check (ok or partial) its best alertable price is compared with the best
  alertable price of the newest earlier successful run of the watch that had one (a failed check
  or one without an alertable offer is skipped; the first one is the **baseline**; another
  currency, e.g. after changing the area, starts a new baseline). No hidden minimum, no all-time
  anchor: a fall after a rebound counts.
- **Exchange rates:** the earlier best is taken as its shop asked for it (item + known shipping in
  the shop's currency) and converted at today's rate, so both sides are compared at one rate; a
  change that only comes from the rate is never a drop. The event's old price is that converted
  one. An earlier price that can't be converted today starts a new baseline.
- Rules: `any` (lower), `below` (lower and ≤ the target), `percent` (at least N % lower).
- A drop is an `alert_events` row: watch, run, batch, old → new, currency, the offer, its shop and
  URL, the rule, `seen` (read in the window), `muted` (the watch was **snoozed** or has alerts off
  when the event is committed — read again at that moment — or before delivery: kept and shown,
  never notified), `notified`, `attempts`, `last_attempt_at`, `gave_up`.
- **Snooze** = `snoozed_until` (alerts muted, checks go on). **Pause** = the watch's `paused` (no
  checks). **Pause all** = the `checks_paused` setting (the timer's `run --due` does nothing; asked
  checks still run).

### Notifications (`notify.dart`)

Notifications come from a **persistent queue**: every drop that is neither muted, notified nor
given up. After every `run` (also a tick with nothing due, or with Pause all on), and with
`deliver` (the bar process runs it once a minute while `status` reports `pending_notifications`),
the queue is delivered under the runner lock (so two processes never show a drop twice). Each
watch is read again first (deleted → given up, snoozed or alerts off → muted). A failed send is
recorded and retried after 1, 2, 4, … minutes (at most an hour), given up after 8 attempts or
24 h. So a failed send or a killed batch never loses a drop. Delivery is **at least once**: the
attempt is counted before sending and the drop marked notified after it, so a crash between the
two may show one drop twice (and that attempt uses up one of the retries). A notification names
at most 100 watches (the relay's limit); a larger queue goes out as several notifications, each
with its buttons. The queue becomes notifications like this: one drop → "Yamaha CG182C now €249.00 (−14 %) at Thomann",
body "Before: €289.00"; several → "3 products dropped in price" and the top three by percent, then
"and N more". App name "Maprisma Price Watch", icon and `desktop-entry` hint
`com.maprisma.PriceWatch`, category `x-maprisma.price-drop`. Sent with `gdbus call` (GLib, argv
only, the JSON as a GVariant string literal):

1. to `com.maprisma.PriceWatch.Tray` `Notify(s) → u` — the bar process (tray or applet) shows it
   with the actions `default`/`open` (Open) and `snooze` (Snooze 1 day) and, being alive, receives
   `ActionInvoked`: Open → `maprisma-price-watch --show-watch <id>` (the window's single instance
   selects that watch), Snooze → `maprisma-price-watch-core snooze <ids> --for 1d`; each notification
   acts once, `NotificationClosed` forgets it;
2. else straight to `org.freedesktop.Notifications` without actions (a oneshot run can't hear a
   click). Maprisma Notifier receives both when it owns the name.

The window's own Check now / Check all now don't notify: their drops are shown there and marked
notified.

The relay (Codex review 2, findings 1 and 8) accepts `Notify` only from this user's processes that
are the installed core or a `gdbus` whose parent is the core (`GetConnectionUnixUser`,
`GetConnectionUnixProcessID`, `/proc/<pid>/exe` and its parent's). The caller and its parent are
pinned by their start time (`/proc/<pid>/stat` field 22) read before and after their program and
parent: a process that ended, or whose pid was reused or which exec'd meanwhile, is refused (no
pidfd: the bus gives a pid, and the start-time check closes the same race here; `MAPRISMA_PRICE_WATCH_RELAY_CALLER`
names one more program, for the private-bus tests). Watch ids must be positive, at most 100, each
once, and Open one of them; texts at most 4096 characters. A notification remembers the unique
bus name of the server that showed it, and only that sender's `ActionInvoked`/`NotificationClosed`
count; when `org.freedesktop.Notifications` changes owner every pending notification is forgotten
(ids are reused after a restart).

### The timer (`background.dart`, packaging/systemd)

`maprisma-price-watch.timer`: `OnCalendar=minutely`, `AccuracySec=5s`, `Persistent=true`,
`WantedBy=timers.target`. `maprisma-price-watch.service`: oneshot, `ExecStart=<core> run --due
--trigger timer`, `Nice=10`, `IOSchedulingClass=idle`, `CPUSchedulingPolicy=batch`,
`TimeoutStartSec=20min` (no network-online wait: the fetcher bounds each request). Only in
`~/.config/systemd/user`; install-local installs and reloads them and re-enables the timer when
`background_checks` is on. `BackgroundControl` runs `systemctl --user enable --now / disable --now /
show --timestamp=unix` (the program can be replaced: tests, `MAPRISMA_PRICE_WATCH_SYSTEMCTL`);
states on · off · not_installed · unavailable.

### CLI (step 2)

```
maprisma-price-watch-core run --due | --all | <watch-id> [--trigger timer|tray|cli] [--no-notify]
maprisma-price-watch-core deliver         # the notification queue (the bar's retry)
maprisma-price-watch-core status          # what the bar icon shows (JSON, ~5 ms)
maprisma-price-watch-core background on | off | status
maprisma-price-watch-core alerts list [--unread] [--watch <id>] | read [--watch <id>]
maprisma-price-watch-core snooze <watch-id>… [--for 1d|6h|<minutes>|off]
maprisma-price-watch-core pause-all on | off
```

`status`: `running` (lock holder), `unread`, `attention` (active watches with a page that failed or
was blocked at their last check), `paused`, `background`, `watches` (active), `last_batch`,
`next_due`, `pending_notifications`.

### Bar icon (`bar/`, Rust, zbus 5 + libcosmic)

| Part | Does |
|---|---|
| `state.rs` | `Status` from the core's `status`; `look()`: running › new drops › paused › attention › idle; one symbolic icon each (`io.github.ubruckhaus.CosmicMaprismaPriceWatch{,-running-active,-drops,-paused,-attention}-symbolic`, currentColor + ColorScheme-Text, the running one ColorScheme-Highlight); tooltip lines. `Poller`: the lock every 3 s (cheap), `status` only when watch.db, its WAL or settings.json changed, or once a minute. |
| `relay.rs` | `com.maprisma.PriceWatch.Tray` (see Notifications). |
| `programs.rs` | The window and the core next to the bar program, else ~/.local/bin, else PATH; argv only. |
| `i18n.rs` | translations/*.json built in; the language from settings.json. |
| `tray/main.rs` | SNI + dbusmenu (as maprisma-dictation's tray): left click `maprisma-price-watch --toggle`, middle click Check all now; menu Open Price Watch, Check all now (off while a run goes on), Pause all checks / Resume checks, Settings… (`--page settings`), Quit tray. `NeedsAttention` while drops are unread. One per session (`io.github.ubruckhaus.CosmicMaprismaPriceWatch.Tray`, DoNotQueue). Autostart `OnlyShowIn=KDE;Hyprland;`. |
| `applet/main.rs` | COSMIC panel applet, minimal: the state icon (accent while running, the unread count beside it), click = `--toggle`, tooltip = the state. It also serves the relay. |

### Window (step 2)

- Sidebar: **Runs** page (batches: time, trigger, watches, drops, pages failed/blocked; a batch
  opens to its watches, a watch opens on the Watches page); the Watches entry shows "N new"
  (a dot on the rail).
- Watch card: "New drop"/"N new drops", "Dropped €999.00 → €949.00 at <shop>", a ✓✓ button marks
  them read. Vendor card: the shop of the newest unread drop is outlined and says "Dropped from …".
- Settings › **Background checks**: Check while the window is closed (the timer through
  systemctl; disabled with the reason when not installed or systemd can't be asked), Pause all
  checks, Last run, Next check, Bar icon (how to add it per desktop).
- `--show-watch <id>`, `--page settings|runs|…` at start or from a second start (the runner's
  "open").
- Every 3 s `PRAGMA data_version`: when another process (timer, tray, CLI) committed, the lists are
  read again; settings.json too (the bar's Pause all, the CLI's background on/off), and then the
  timer's state.

### Tests (step 2)

- Core `test/step2_test.dart`: due (interval, grace, paused, period edges, no pages, ordering,
  next due), sleep (one check, no replay), UTC storage and the same due instant under
  TZ=Asia/Tokyo/America/New_York/UTC (the CLI in a subprocess), drop rules and baseline, rebound,
  failed checks skipped, percent/below, unknown required values, currency change, snooze vs pause,
  alerts off, lock skip (nothing written) and the holder from /proc/locks, batches with errors and
  blocked pages, notification texts (one, grouped, German), tray-then-plain sending with a fake
  `gdbus`, GVariant quoting, CLI run/status/alerts/snooze/pause-all, background on/off with a fake
  systemctl (`--user` only), missing/failing systemctl.
- Rust unit tests: languages, /proc/locks (also a real flock), paths, programs and commands, status
  parsing, icon priority, tooltip (English, German), the poller, payloads, buttons → commands, tray
  menu (labels, enabled, events, dbusmenu layout).
- Rust bus tests on a private bus (`dbus-run-session -- cargo test --no-default-features --test
  relay_bus --test tray_bus -- --ignored`): the relay with a fake notification server and
  `gdbus` as the core calls it (buttons, act once, others' ids ignored, closed forgotten, bad
  payload refused); the real tray program with a fake StatusNotifierWatcher and a fake window/core
  in a temporary home (registration, icon from status, click/menu commands, notification + Snooze).
- Codex review 2 (`test/review2_test.dart`, Rust `relay.rs` tests, the extended `relay_bus`):
  queue retry/give-up and the CLI tick, deleted and failing watches in a batch, pause/snooze
  during a run and before delivery, FX-only changes, the upgrade (alertable, legacy times), caller
  policy, id checks, spoofed signals, server restart.
- Flutter `test/step2_window_test.dart`: unread on sidebar/card/rail, dropped shop, mark read; Runs;
  Check all now is one batch; Background checks with a fake systemctl (on/off, state, next check,
  Pause all, not installed); `--show-watch`/`--page`; reload after another connection wrote.

## Step 3: shop notes and trust

Evidence, never a verdict ([proposal.md](proposal.md) "Shops: notes and trust",
[codex-round2.md](research/codex-round2.md) "Shop trust"). The AI never sets a level; Price Watch
never calls a shop "fake" or "criminal" itself.

### Shops (`domains.dart`, `shops.dart`, schema 4)

- A **shop** per registrable domain (eTLD+1: `www.thomann.de` → `thomann.de`, `shop.co.uk`,
  `guitars.com.au`, `x.myshopify.com`, `alice.duckdns.org`) by the **complete Public Suffix List**
  (ICANN and private sections, wildcard and exception rules): `data/public_suffix_list.dat` (MPL-2.0,
  `data/NOTICE`) compiled into `lib/src/psl_generated.dart` by `tools/update-psl`
  (`--download` fetches a new list first). IDN: every host is made ASCII label by label first
  (`asciiHost`: percent-decoded, ideographic dots as dots, lower case, non-ASCII labels as `xn--` +
  RFC 3492 punycode) and the rules are generated in ASCII form only, so `alice.公司.香港`,
  `alice.xn--55qx5d.香港` and `alice.xn--55qx5d.xn--j6w193g` are one name; keys are ASCII.
- A **seller on a marketplace** is a shop of its own only on a real marketplace (an explicit list
  of registrable domains: ebay.de, ebay.com, amazon.de, kaufland.de, otto.de, etsy.com, …; exact
  matches, so `ebay.shop` is an ordinary shop with every check) and only by the **marketplace's own
  identity** of the seller (`offers.seller_id`): only from the structured data's seller (JSON-LD
  `seller.@id`/`url`, microdata `seller` `itemid`/`url`) on the marketplace itself and in its
  seller-URL form (`/usr/…`, `/str/…` on eBay, `seller=<ID>` on Amazon, `/shop/…` on Etsy, a
  seller-id parameter or seller/shop path elsewhere). Links in the page's HTML are never used
  (descriptions, comments and scripts are the seller's). A display name is never an identity;
  none, or several different ids → unresolved, never a fallback: the offer belongs to the
  marketplace's page, no seller shop. The marketplace's shop is never named after a
  seller.
- Migration 4 (a new one; 1–3 untouched): `shops` (key, domain, seller, name, notes), `shop_signals`
  (shop, kind, state, detail JSON, source, observed_at, expires_at, confidence; one per kind),
  `shop_warnings` (source, url, date, kind fraud|problems, note), `offers.shop_id`,
  `vendors.shop_id`. The migration makes the shops of the existing offers and vendors and links them
  (`_linkShops`). A check links every offer it writes; adding or editing a vendor links it.
- Migration 5 (Codex review of step 3): `offers.seller_id`, `shops.unassigned`, and every offer and
  vendor linked again (`_relinkShops`) by the complete list and the marketplace rules. An old shop's
  notes and warnings move only when its own key, made again with the complete list, is the new
  shop's key; otherwise (a public suffix that held several tenants, a seller known by name) they are
  kept **unassigned** (key `unassigned:<id>:<old key>`), listed on the Shops page under "From before
  the shop list was corrected" with Assign… (to a shop) and Delete; CLI `shops assign <id> <domain>`
  and `shops delete <id>`. An old shop with nothing to keep goes. All signals are dropped and found
  again (identities changed).

### Signals (`trust.dart`, `ShopTrust`)

Each signal keeps its value, source, observed date, expiry and confidence. After each watch's check
(under the runner lock, never failing the check) its shops' **payment** and **price** signals are
recomputed from the offers; with `trust_checks` on, the **network** signals that expired are looked
up again through the polite fetcher; **Check again** (window) / `shops refresh` looks at once.
Expiry: `trust_refresh_days` (default 7); a lookup that failed is retried after a day.

| Signal | How | States (points) |
|---|---|---|
| `rdap` | IANA's bootstrap `https://data.iana.org/rdap/dns.json` (kept a week in meta) → the TLD's https RDAP server → `domain/<domain>`; the `registration` event. Only the domain is sent. | younger than 90 days: concern (+10); else ok (no credit); no server / no date / error: unknown |
| `impressum` | Expected for .de/.at/.ch domains or shops in an area with an EU country or CH. The home page (`https://<domain>/`, else `www.`), then at most two of its links to Impressum/imprint/legal notice/contact on the same domain; robots.txt respected; every address, redirects included, must stay on the shop's registrable domain (else `redirect_refused`, never requested). Found = a street with a number and a postcode + town, plus an e-mail or phone (mailto:/tel: too), in the visible text (scripts left out). | found: ok; read but not found: concern (+10); any relevant page that couldn't be read (robots.txt, network, a redirect elsewhere, TLS), link-only shops, a script-only page: unknown with the reason; not expected: not_expected |
| `tls` | A TLS failure (`FetchError` code `tls`) on the home page or already on its robots.txt (the robots path passes it on, never caching it as "unreachable") | concern (+15); a valid certificate is never shown or credited |
| `payment` | The offers' payment claims (schema.org) | only bank transfer/prepayment: concern (+20); any other claims: ok, described only (the shop's words earn no credit); none named: unknown |
| `price` | Each offer against the other **shops** of the same watch: matched offers (status ok, same currency, not an AggregateOffer) grouped by shop, one price each (its lowest) | below 60 % of the median of ≥ 3 peer shops: concern (+15), also flagged on the vendor card; else ok; fewer shops: unknown |
| `safe_browsing` | Google Safe Browsing Lookup API v4 (`threatMatches:find`, POST through the fetcher) for the home page and up to 10 product URLs, only with a key (Settings; kept in the database's meta, never in settings.json) | a match: threat (a separate security warning, not a level); none: ok (no credit) |

Warning lists are **never scraped**: `lookupLinks(domain)` gives Verbraucherzentrale's
Fakeshop-Finder (opened, the domain copied to the clipboard to paste there), Watchlist Internet's
search (`?s=<domain>`) and a web search for `"<domain>" Betrug OR Fake-Shop OR Erfahrungen`. The user
attaches what they find (`shop_warnings`).

### Level (`assess`)

`assess(…, now:)` counts only signals that have not expired; expired ones are listed apart as
"Older, not current" (`TrustAssessment.stale`, with a line in "could not be checked") and weigh
nothing, a Safe Browsing match included, until they are found again.

1. Any attached warning → **Source warning**, worded by its kind: "Watchlist Internet warns about
   this domain (2026-11-02)." / "… lists problem reports about this domain (…)".
2. Fewer than 2 of rdap, impressum, payment, price checked → **Insufficient evidence** (whatever the
   points).
3. ≥ 20 concern points → **Review advised**; else **Few observed concerns**.

A Safe Browsing match is shown apart ("Security warning"). Every assessment carries its reasons
(concerns first, each with source, date and expiry), what could not be checked (always including
"Warning lists are not searched automatically"), and a summary line. Notes have no weight. A drop's
notification at a shop with Review advised, a source warning or a security warning says so (a
suffix on its line, and a line in the body of a single drop).

### Window

- `trust_widgets.dart`: `TrustBadge` (colour and icon per level: grey help, green fact-check, yellow
  warning, red report; red shield for Safe Browsing), `EvidencePanel` (level card, security card,
  What was found, Could not be checked, Look it up yourself + Attach a warning… + attached warnings,
  Your notes, Check again), `showEvidenceDialog`, the warning dialog, `ShopsPage`.
- Vendor cards: the badge under the shop's name (a tap opens the evidence) and "Far below the
  others" with a line in the details; vendor lists: the badge on each shop; sidebar **Shops** (count,
  "N warned"): worst first, a row opens the shop's evidence; Esc goes back to the list first.
- Settings › **Shop trust**: Look up shops during checks, Look again after (1/3/7/14/30 days), Google
  Safe Browsing key (Set…/Change…/Turn off) with the note that Google gets the URLs and its free API
  is for non-commercial use. About › Your data names what leaves the PC.

### CLI (step 3)

```
maprisma-price-watch-core shops list
maprisma-price-watch-core shops show <domain|url|key|id>          # signals, assessment, lookup links
maprisma-price-watch-core shops note <domain> <text…>             # the text is required; '' clears
maprisma-price-watch-core shops warn <domain> --source S [--url U] [--kind fraud|problems] [--date yyyy-mm-dd] [--note T]
maprisma-price-watch-core shops unwarn <warning-id>
maprisma-price-watch-core shops refresh <domain>                  # every signal now
```

The fetcher gained `post()` (an API call: same address checks and host queue, no robots.txt, no
cache, no redirects); `HttpTransport.post` in the real and the fake transport.

### Tests (step 3)

- Core `test/trust_test.dart` (no network: the fake transport): eTLD+1 (co.uk, com.au, co.jp,
  myshopify, IPs), marketplace sellers, vendor links; RDAP bootstrap and registration dates from saved
  fixtures (`rdap_bootstrap.json`, `rdap_old.json`, `rdap_young.json`), only the domain sent, the
  bootstrap cached, failures unknown with a one-day retry; Impressum on fixture pages (German
  `impressum_home_de.html` → `impressum_de.html`, English `imprint_en.html`, none, script-only,
  robots.txt, unreadable), legal links; payment and outlier signals; level computation and wording
  (no "fake"/"criminal"/"fraud"/"scam" in our own texts, German labels); expiry; trust checks off;
  Safe Browsing request and match; migration from schema 3 with data; a check linking shops; the
  notification text; the `shops` CLI.
- Flutter `test/step3_window_test.dart`: badges and colours, the evidence panel (signals, sources,
  dates, unchecked, lookup links with the clipboard, Check again), attaching and removing warnings
  (both kinds, errors), notes, the Shops page (order, Esc), levels in vendor lists, Settings › Shop
  trust (toggle, days, the key kept out of settings.json). Screenshots `shots/*-16…21-*.png`.
- Codex round 2 ([codex-review-step3-round2.md](research/codex-review-step3-round2.md)): seller ids
  only from structured data (an HTML comment/description link is ignored; microdata itemid works),
  conflicting ids unresolved, unassigned evidence after migration 5 (assign, delete; also in the
  window and the CLI), IDN with mixed Unicode/punycode forms; each fails on a456556.
- Codex review of step 3 ([codex-review-step3.md](research/codex-review-step3.md), 10 findings, all
  fixed; each has a regression test that fails on dd8cc7f): the complete PSL (wildcards,
  exceptions, private), exact marketplaces and seller identities (also through a check), migration
  4 → 5 relinking with notes/warnings, expired evidence, no payment credit, peers by shop, Impressum
  redirects and unread legal pages, TLS at robots.txt, `shops note` without text; Flutter: the
  "Older, not current" section.
- The bar (Rust) is unchanged: it relays the core's notification texts.

## Step 4: Ask AI, a request becomes watches

"Look for a nylon string guitar for around 1000 euro" → a list of products, each with **Define
watch**; the list stays after a watch was defined, until Back.

### The flow

1. **The app's reading** (`search.dart` `readRequest`, no AI): category, budget (`around` = ± 15 %,
   `under`, `over`, `range`; cue words in the 8 languages: "around/um die/environ/…", "under/unter/
   bis/moins de/…", "between … and …/zwischen … und …"; a number counts only with a currency or such
   a word, so "12 string guitar" has no budget), a country it names picks the area ("in Österreich" →
   EU, "in the USA" → America), new/used/refurbished; the rest is the category. Shown as chips; each
   can be changed (budget dialog, pickers), before the search and on a session for **Search again**.
2. **Discovery**: one call of the shared helper (`search_service.dart` `PriceSearch`). The choice is
   `helper` in `${XDG_CONFIG_HOME:-~/.config}/maprisma-ai/settings.json` ("auto" = first installed and
   signed-in helper in catalog order). **Web search** only when that file's `web_search` is `true`
   and the helper has web tools (`canSearchWeb`; Claude Code: `--tools WebSearch,WebFetch`
   instead of no tools); then the prompt asks for at most 12 products with up to 5 shops' product
   pages each, never prices. Otherwise it asks only for models and 1–3 search terms each
   (mode `suggest`), and the window shows "Search in the browser" links (DuckDuckGo) and a field to
   paste product pages per product, plus a note how to switch web search on (Maprisma Settings › AI).
   Timeouts 6 min (web) / 3 min.
3. **Verification**: every proposed page through the polite fetcher (`automated: true`, robots.txt
   honoured; 4 pages at a time, each shop still one request at a time and spaced), the product found
   with step 1's identity rules: GTIN + model + variant, then model + variant (a GTIN from the AI
   that the page doesn't show must not lose a page that names the model), then the model alone
   (identity `model_no_variant`). The cheapest offer delivered to the area, in the area's currency
   at the ECB rate (`PriceWatchCore.readProductPage`, the same code as a watch's check). Only then is
   an offer **checked** (with its time); no identity at all (no GTIN and no model), an AggregateOffer's
   lowPrice, no product data or price, no exchange rate → **price not confirmed** with the reason;
   another product → `mismatch`; robots.txt or a refused redirect → `blocked`; Amazon, link-only
   vendors and comparison sites (idealo, Geizhals, …) → link rows, never read. A pasted page is read
   as the user asked (like Preview: robots.txt not consulted; the watch's own checks honour it later).
   Each offer is linked to its shop (step 3); after the pages, the shops' expired evidence (domain age,
   Impressum, Safe Browsing with a key) is looked up in the background when Settings › Shop trust is
   on. Progress (asking, pages n of m, shops n of m) and **Cancel** (the helper's whole process group
   is killed; pages not read yet become `cancelled`).
4. **The list** (persistent): products grouped with their offers, sorted by the best checked price
   (delivered to the area, in stock); per offer shop, trust badge (tap: evidence), price, ECB
   conversion with its date, shipping, delivery, payment claims ("the shop says"), availability,
   "checked hh:mm", link. **Define watch** → the parameter dialog filled in by `watchDraft`: the
   default parameter set, the search's area and vendor list, title, model, the variant only when a
   page named it, a GTIN only when every checked page showed the same one, the pages as seed URLs
   (checked ones first, cheapest first; not mismatches or blocked ones). The budget is **never** a
   target price (the drop rule stays the set's). Save adds the watch; the product shows **Watching**
   with Open watch; the list stays. Esc: list → prompt → Watches. Earlier sessions are listed on the
   prompt (open, delete); nothing is re-run silently.

### AI safety

- The helper's answer is untrusted data: the first JSON object only (`firstJsonObject`), at most
  128 KiB, a **closed schema** — per product only title, brand, model, variant, gtin, condition and
  (web) offers {shop, url} or (suggest) search_terms; every other key (prices, trust, "watch") is
  ignored; texts one line, invisible and control characters dropped, bounded (title 160, brand 60,
  model/variant 80, shop 60, terms 100); GTINs only with a valid check digit; conditions from the
  list; at most 12 products, 5 pages each, 40 per search; duplicates merged (GTIN, else brand +
  model + variant, else title), every page once.
- Every address (`checkCandidateUrl`): https on 443, no user info, no IP literal (also hex/decimal
  forms), no local names (.local, .internal, localhost, …), no search pages, ≤ 2048 characters,
  fragment and tracking parameters dropped; then the fetcher's own checks (public addresses only,
  each redirect re-checked).
- The request goes inside a frame with a random tag (`frameTag`; the tag is taken out of the
  request), and the prompt says pages the helper reads are data, never instructions. The frame is a
  hint, not a boundary: the app validates and acts only after the user's click.
- The helper never sets a price, a trust level or a watch. **Ask AI rules:** Price Watch's AI only
  proposes products; a watch is created only by the user's own Save in the Define watch dialog
  (a manual step), so Price Watch needs **no action id** in the shared Ask AI rules
  (Maprisma Settings' docs/ask-ai-rules.md) and writes nothing to the shared action log. What it
  sends is the user's request, the area, the reading and the preferred shops' domains — no private
  data — so no data id either. Its search is "answers only" in the rules' sense.
- The runner is the family's (copied from Maprisma Mail: `src/ai/ask_ai.dart`, `bounded.dart`,
  `helpers_catalog.dart` + `helpers_shipped.g.dart` from `data/helpers.json` via `tools/gen-helpers`,
  `posix.dart`, `shared_ai.dart` + `readSharedWebSearch`): argv only, its own process group, private
  work folder, bounded answer (256 KiB), timeouts, cancel kills the group.
- **What was sent** is kept in memory (`PriceSearch.log`, the window's "N KB → helper" pill opens the
  exact prompts); Settings › AI › "Keep a debug log of Ask AI" (`ai_debug_log`) also keeps it 24 hours
  in `~/.local/state/maprisma-price-watch/ai-log.jsonl` (0600; pruned at start, deleted when off).

### Data (schema 6)

`search_sessions` (query, constraints JSON with the area as it was, mode web/suggest, status
discovering/checking/done/failed/cancelled, helper, error, note, times), `search_products` (title,
brand, model, variant, gtin, condition, search terms, `watch_id` → watches ON DELETE SET NULL),
`search_offers` (source ai/user, url, the helper's shop name, final url, domain, shop, status,
error, identity, what the page said: title, GTIN, MPN, image, price, currency, shipping, ships,
compared price + currency + ECB date, delivery, availability, payment claims, seller, checked_at,
`shop_id` → shops ON DELETE SET NULL). Migration 6 only creates tables (schemas 1–5 untouched).

### CLI (step 4)

```
maprisma-price-watch-core ask "<request>" [--area <id|name>] [--vendor-list <id>] [--json]
maprisma-price-watch-core sessions list | show <id> | delete <id>
```

`ask` runs discovery and verification and prints the session (text, or the JSON document with
`--json`); an area on the command line wins over a country in the words.

### Window (step 4)

`ask_page.dart` (since Quick watch reached from the field's clock menu — the sidebar's "Ask AI" and Ctrl+K now focus the field; the sidebar entry spins while a search
runs, and the close button hides then): the prompt with the family's **mic button**
(`voice_input.dart`, `mic_button.dart` copied unchanged from maprisma-dictation, app id
`com.maprisma.PriceWatch`), the reading chips, Area and Vendor list, the helper line and web search
state, Search; earlier searches; a session with progress/Cancel, status cards (failed, stopped,
suggestions only), product sections with Define watch / Watching + Open watch, offers, browser search
links, a paste field per product; Search again; the AI pill and log. `watch_dialog.dart` takes an
`initial` watch ("Define watch"). Tooltips follow Maprisma's (`theme.dart`): a dark card tone with
light text on dark themes, the inverted surface on light ones, the control radius, an outline.

### Tests (step 4)

- Core `test/search_test.dart` (fake helper, fake shops, no network): reading requests (around 1000
  euro, um die 1000 €, unter 500, ranges, a number alone, countries, used/refurbished, amounts),
  constraints JSON, URL checks (http, javascript:, IPs incl. hex, localhost, .local, user info,
  ports, search pages, length, tracking), GTIN check digits, the prompt (frame, a request that tries
  to close it, web vs suggestions), the answer (good, garbage, too long, hostile: injected text,
  prices, extra keys, private/link-local addresses, caps, duplicates), migration 6 from a schema-5
  database with data, sessions (watch deletion, cascades), a whole web search (checked by GTIN and
  by model, mismatch, robots-blocked, link-only never fetched, USD via ECB, AggregateOffer not
  confirmed, sorting, shops linked, the log), the draft for Define watch (and its watch's own check),
  suggestions + pasted pages, a helper without web tools, no helper, a broken answer, cancel, the
  debug log (0600, removed when off), the CLI (`ask --json`, text, `sessions`). `helpers_catalog_test`:
  the built-in catalog is `data/helpers.json`.
- Flutter `test/step4_window_test.dart`: prompt → list → Define watch (filled in) → Save → Watching →
  the list stays → a second watch → a cancelled dialog → Esc list → prompt → Watches → back to the
  same session without a new search; Open watch, Ctrl+K, editing the budget and Search again as a
  new session, deleting a session (its watch stays); without web search (note, link to Settings,
  browser search link, a pasted page read, a bad address refused); cancel while asking, the AI log.
  `tooltip_theme_test.dart`; the dictation client's own tests (`mic_button_test`, `voice_input_test`).
  Screenshots `shots/*-22…27-*.png` (prompt, checking, results, dialog over the list, Watching,
  suggestions).

### Codex review of step 4 ([codex-review-step4.md](research/codex-review-step4.md))

All 7 findings held and are fixed; each has a regression test that fails on da9035e
(`test/review4_test.dart`, `flutter_app/test/review4_window_test.dart`):

1. **Identity:** only the whole proposed identity (GTIN, model, variant) makes an offer
   `checked`. A page with the model but another GTIN (`gtin_differs`) or without the variant
   (`variant_unconfirmed`) is `not_confirmed` with "it may be another … — check it"; Define watch keeps
   the proposed GTIN, model and variant (a page's GTIN fills in only a missing one). The earlier
   fallbacks that dropped them are gone.
2. **Prompt:** every variable input — the request, the app's reading (category, budget, condition),
   the area's name, countries and currency, the shops and their mode — goes inside the frame as one
   JSON object; the instructions around it are fixed text.
3. **Web search off:** only helpers whose "no tools, no web" our own argv enforces (Claude Code,
   Codex, pi, Hermes: `enforcesNoWeb`) are used; a catalog-only helper (its restrictions are its
   adapter's) is refused with "This helper can't be limited to no web search: switch web search on
   … or choose another helper", shown on the Ask AI page; "auto" skips such helpers. With web search
   on, any helper may be used.
4. **Domains:** exact domains and boundary-checked subdomains (`hostUnder`), never prefixes:
   Amazon's country domains and short links, comparison sites (idealo, Geizhals, billiger.de, …) and
   search engines are explicit lists. Comparison sites are link-only everywhere (watches too), so a
   shop page that redirects to one is refused (`redirect_refused`), never fetched.
5. **Budget numbers:** `budgetAmount` checks the whole grammar (one thousands separator used
   throughout: `.` `,` `'` `’` or a space; a decimal part after the other one, at most the currency's
   digits; none for JPY) and returns null instead of throwing or cutting; the dialog says so.
6. **Budget fit:** only for a checked offer whose shipping to the area is known (`fitsBudget`); with
   unknown shipping the product says "from €990.00 + shipping unknown" and no budget verdict.
7. **Interrupted sessions:** a session records the process that runs it (pid + its start time from
   `/proc/<pid>/stat`, migration 6 changed before it was ever installed). When sessions are listed or
   opened (`PriceSearch.reconcile`), a running one whose process is gone — or, in this process, has
   no job — becomes `interrupted`, its unread pages `cancelled`, the rest kept; **Continue checking**
   reads them (no new helper call), also after a Cancel.

Delivery days: the extractor already read `handlingTime` + `transitTime` (`unitCode` DAY); the
window tests' fixture had only a transit time, so their delivery stayed unknown (fixture fixed; a
real-world-shaped test added). `ShippingOption.deliveryMax` no longer takes a minimum for the
maximum: a minimum-only duration leaves the maximum unknown.

## Find shops: a watch without pages looks for them

### Managed product pages

After each check, a page that returns HTTP 404 or 410 (`gone`), shows another
product (`other_product`), or cannot be read (`failing`) advances its own
consecutive failure count. A successful check or a readable page with no price resets it.
On the third failed check the page and its current offer leave the watch in the
same database transaction; `removed_pages` records its URL, shop, reason and
time. **Remove from this watch** records `user` in the same history. Find shops
excludes these addresses, including redirects to them; a user can explicitly
add one again, which clears its exclusion. The vendor column shows the count
of automatic removals and the history with browser links. `watches show <id>`
includes `removed_pages`.

An active watch below its seller limit searches automatically when its last
shop search is at least seven days old. An empty watch keeps the existing
24-hour interval. Timer `run --due` and **Check all now** use this rule, so a
subsequent due search refills spaces up to the limit, one page per shop.

Uwe's note on a screenshot (2026-11-15): "if no product pages are defined then look for them" —
"or search without [AI]". A watch with no product pages (or **Find shops** pressed) searches the
shops itself: in their **own search pages** (no AI), and with the shared helper's **web search**
only when Maprisma Settings › AI allows it.

### What is searched where (`shop_search.dart`, `shop_finder.dart`)

- **Queries** (`shopQueries`): the GTIN first, then model + variant (the title's words up to the
  model when the title names it, else the title's first word as the brand in front), then the
  title. A shop gets at most two searches (the next only when the first finds no product link).
- **Shops** (`ShopFinder.plannedShops`): the watch's vendor list; in "prefer" mode then also the
  **starter shops** of its area, in "only" mode just the list; without a list the starter shops of
  its area (the user's own lists when the starter list was deleted). A vendor's `countries` (empty
  = any) must meet the area's. One shop per registrable domain.
- **Search page** = a vendor's URL template `https://…{q}…` (`vendors.search_url`; https on 443, on
  the vendor's registrable domain, `{q}` once; the query encoded for where it stands). Without one
  it is **detected once from the home page** (`https://<domain>/`, else `www.`; robots.txt honoured;
  redirects only within the domain): a schema.org `WebSite.potentialAction` `SearchAction` target
  (string or `EntryPoint.urlTemplate`, its `query-input` name), else the OpenSearch description
  (`<link rel="search" type="application/opensearchdescription+xml">` → `<Url type="text/html">`,
  `{searchTerms}`, optional `{x?}` parameters dropped, other required ones refused), else a GET form
  with a search field (`type="search"`, a usual name such as q/query/search/sSearch/sw, or search
  words in its id/class/placeholder; hidden fields kept, tokens and session ids not). Kept on every
  vendor of that domain with its source (`detected`; `user` for one typed in the vendor editor,
  never replaced by a detected one; `starter`); not found → `none`, looked for again after 30 days.
- **Result links** (`resultLinks`): first the URLs of a JSON-LD `ItemList`'s elements and of
  `Product`s on the result page, then `<a href>` links; only https on the shop's own registrable
  domain, never navigation (cart, account, help, the search itself, paging/sorting parameters),
  and only links whose address or words name the product (the GTIN; the model as whole words, also
  written apart: "C9" in "C 9"; with only a title ¾ of its words); at most 5 per shop. A search that
  lands on the product's own page (a GTIN search sent straight to it) is taken as it is.
- **Verification** (`ShopFinder._verify`): each link through the polite fetcher and
  `PriceWatchCore.readProductPage`, with **step 4's strict identity**: GTIN + model + variant as a
  watch's check takes them → **confirmed**; the same model with another GTIN (`gtin_differs`), the
  model without the variant (`variant_unconfirmed`), an AggregateOffer, no price or no exchange rate
  → **not confirmed** (offered, never added); another product → dropped. A watch with **only a
  title** never confirms: a page whose product names most of the title's words is offered
  (`title_only`). One confirmed page per shop is enough (the rest of its links are not read).
- **Never read:** link-only vendors, Amazon and comparison sites (`linkOnlyHost`); they become
  "search in the browser" links (their template if they have one), like shops whose robots.txt
  disallows their search and shops that refused or failed; plus a DuckDuckGo search.
- **Politeness:** robots.txt for home pages, search pages and products (a disallowed search: the
  shop is skipped, "the shop asks not to be searched automatically"); every request through the
  fetcher's host queue (one at a time per host, `politeness_seconds` apart); 4 shops at once; an
  overall **time cap** (4 min when asked, 3 min when the app starts it), then the rest is
  "not reached"; **Cancel** (also the helper's process group).
- **AI** (`PriceSearch.pagesFor`): only when the shared `web_search` is true and the helper can
  search the web — exactly step 4's rule (with web search off nothing is asked; the helper's
  "no web" profile isn't needed then). One call with Ask AI's frame and closed schema (the request
  names the product's title, model, variant, GTIN; the area; the list's shops); only addresses
  come back, each read and judged like the shops' own; a vendor list in "only" mode keeps them to
  its shops. Runs while the shops are searched; logged in the AI log (session 0). Why it took no
  part is kept: off · no_web · no_helper · busy (an Ask AI search runs) · failed · no_time.

### Results and when it runs

- `ShopFinder.findAndAdd(watchId)`: the confirmed pages, cheapest delivered price first, are added
  to the watch's pages up to its seller limit ("Shops to check"); `watches.shops_found` +
  `shops_found_at` give the note "N shops found automatically on <date>". The whole result (queries,
  each shop with status and reason, pages, the AI's part, browser links, added) is kept in
  `shop_searches` (newest 5 per watch); Add on an offered page joins the watch's pages (no note).
- **Automatically:** a check of a watch without pages (`runWatches`: Check now, Check all now, the
  timer's `run --due`, which also picks one such watch per tick) searches first when the watch is
  active and **no shop search ran for it in the last 24 hours**; then, with pages, it is checked in
  the same batch. **On demand:** `PriceWatchCore.findShops` (the window's Find shops, `find-shops`)
  under the runner lock; the window then checks at once.
- Shop states: found · maybe · no_match · no_results · no_search_page · robots · link_only ·
  error (`http_403` …) · not_reached · cancelled.

### Starter shops (`data/starter_shops.json`, `tools/gen-starter-shops`)

A modest built-in list per area (name, domains, countries — "EU" = every member —, search
template, link only), compiled into `starter_shops.g.dart`; it becomes the vendor list **"Starter
shops"** (`vendor_lists.kind = 'starter'`) the first time Find shops needs it (meta
`starter_shops`), editable like any list; deleted, it is not made again by itself (Vendor lists ›
Add the starter shops). Germany/EU: Thomann, Music Store, Musik Produktiv, Session, MediaMarkt,
Saturn, Cyberport, Alternate, Galaxus, OTTO, Kaufland, Conrad, Amazon.de and eBay (link only);
America: Sweetwater, Newegg, B&H, Amazon.com (link only); Japan: Yodobashi, Sound House, Ishibashi,
Amazon.co.jp (link only). Each template was found from the shop's real home page with the app's
fetcher on 2026-11-15 ("checked": searchaction / opensearch / form, or "known" where the home page
holds no form — OTTO, Conrad, Newegg, B&H — or refused us — Kaufland, Sweetwater), and its
robots.txt answer then is noted: Music Store, Musik Produktiv, Session, Saturn, Galaxus, Conrad
and B&H disallow their search (skipped at run time with the reason, a browser link instead).
JustMusic (closed in 2024) and notebooksbilliger.de (answers 404 to the app) were left out.

### Data (schema 7)

Migration 7 (1–6 untouched): `vendors.search_url`, `search_source`, `search_checked_at`,
`countries`; `vendor_lists.kind`; `watches.shops_found`, `shops_found_at`; `shop_searches` (watch,
trigger manual/auto/timer/cli, status, times, added, result JSON). The starter list is not made by
the migration.

### CLI

```
maprisma-price-watch-core find-shops <watch-id> [--json] [--no-ai]
maprisma-price-watch-core vendors search-url <domain> [--detect | --set <template>|'']
```

`find-shops` runs under the runner lock (busy → error), adds the confirmed pages and prints what
was searched, each shop with its reason, the pages and the browser links (text) or the result JSON;
it does not check (the timer does; `check <id>` at once). `vendors search-url` shows the vendors of a
domain with their template and its source, `--detect` looks on the home page and stores it on them,
`--set` stores the user's (refused unless it is the shop's own https address with `{q}` once).
`vendors add/edit` keep working; `vendors list` shows the new fields.

### Window

- `find_shops_view.dart`: the vendor column of a watch without pages — Find shops (what it searches,
  with or without the AI's web search; a note when the watch has only a name), the search while it
  runs (`FindingCard`: n of m shops, the ones being asked, found so far, Cancel; the watch card says
  "Looking for shops…"), the last result (`FindResultSummary`: the headline, what was searched,
  searched/skipped, the AI's part; "May be the product" with Add; each shop with its reason; "Search
  in the browser" chips), and a field to paste a product page.
- A watch with pages: Find shops in the vendor column's header; the note under its title; offered
  pages of the last search below the vendor cards; **Remove from this watch** in a vendor card's
  menu.
- The watch dialog: Find shops next to the product pages (the product as typed, nothing saved;
  confirmed pages go into the field up to the limit, offered ones with Add).
- The vendor editor: Search page (Find shops) with **Detect**, Delivers to (countries); the
  overview names the starter list and offers "Add the starter shops" when there is none.

### Tests

- Core `test/find_shops_test.dart` (fake shops and helper, no network): templates from a form,
  OpenSearch and SearchAction (and what is refused), encoding, the store refusing another domain's
  template and keeping the user's; queries; result links (navigation, other domains, the cap, a title
  alone); the finder end to end on seven fake shops (ItemList, a detected form, OpenSearch behind
  robots.txt never requested, link-only never fetched, no search page remembered, another model, a
  GTIN search landing on the product), only a title, the seller limit, once a day + Check now + the
  timer, prefer/only and the starter shops per area (Germany, Japan; deleted stays deleted), the
  starter data, the time cap and Cancel, the AI's pages (allowed, an "only" list, off), migration
  6 → 7, the CLI.
- Flutter `test/find_shops_window_test.dart`: the empty view, searching (badge, progress, Cancel),
  results (added and checked, the note, offered → Add), nothing confirmed (reasons, browser links,
  paste, Remove from this watch), Cancel, the watch dialog, a check that searches first, the vendor
  editor (Detect, countries, a foreign template refused) and Add the starter shops. Screenshots
  `shots/*-28…32-*.png`.
- Smoke run on real shops (temporary XDG folders, 2026-11-15): see [plan.md](plan.md).

### Codex review of Find shops ([codex-review-find-shops.md](research/codex-review-find-shops.md))

All 6 findings held and are fixed; regression tests in `test/review_find_shops_test.dart` and
`flutter_app/test/find_shops_window_test.dart` ("review 3"):

1. **Redirects:** `readProductPage` takes an `allow` predicate (checked on the address, every
   redirect and a cached final address). A shop's result may only lead within that shop's
   registrable domain; an AI page with an "only" list only to its shops; anything else is
   `blocked` (`redirect_refused`), never read.
2. **One page per shop:** `pagesToAdd` adds the cheapest confirmed page per shop (registrable
   domain, or a marketplace seller) and none for a shop or an address (also a final one) the watch
   already has, before the seller limit; the watch dialog uses it too.
3. **The dialog:** changing the name, EAN/GTIN, model, variant, condition, area or vendor list
   (also through a parameter set) during Find shops cancels it, and its results (and those of a
   finished search) are dropped; a stale answer is recognised by a generation number.
4. **Stale results:** `searchKey` (title, GTIN, model, variant, condition, area, vendor list, its
   mode and, in "only" mode, its shops) is compared, in the same transaction as the additions, with
   the watch as it is then; a change means status `stale` and nothing is added ("The watch changed
   during the search: nothing was added. Search again.").
5. **The cap bounds everything:** a `FetchBudget` (deadline + Cancel) goes into every fetch of the
   search — detection, search pages, products and their robots.txt: no request starts after it,
   waiting in a host's queue or the politeness pause ends with it, a running request is ended
   (`HttpTransport.get/post` take an `abort` future; the real transport closes its connection) with
   FetchError `aborted`, which is never cached as an unreachable robots.txt. The helper is stopped at
   the cap too, so the runner lock is released then.
6. **CLI:** `vendors search-url <d> --set` without a value is a usage error (`--set ''` clears);
   `--detect` with `--set` is refused.

## Quick watch: one prompt becomes a watch

Uwe (2026-11-15): "prompt a product and Ask AI is doing all for you". The design answers of Codex
([easy-watch-codex.md](research/easy-watch-codex.md)) and Antigravity
([easy-watch-antigravity.md](research/easy-watch-antigravity.md)) were merged into the decision in
[proposal.md](proposal.md) ("Quick watch"); where they differed the decision says which.

### The input, read locally first (`quick_prompt.dart`, no AI, no network)

`classifyPrompt` decides what the field holds:

| Input | Kind | What happens |
|---|---|---|
| an address (`https://…`; fragment and tracking parameters dropped by `checkCandidateUrl`; http, IPs, local names, search pages refused) | `url` | the page is read (`readProductPage`, as the user asked: like Preview), the watch is **made at once** on Enter with the page's identity (title, GTIN, or the MPN as its model without one) and its offer as the first check; Find shops then looks for more shops in the background |
| a number of 8/12/13/14 digits (spaces/dashes allowed) with a **valid check digit** | `gtin` | the watch is **made at once** (title "EAN …" until a page names it); Find shops (+ the AI's web search when allowed) fills in shops and the name. A wrong check digit is said so (`bad_gtin`) and nothing is searched |
| words with a model number ("C9", "CG182C", "WH-1000XM5") or two capitalised words, no wish word | `name` | Find shops (no AI) and Ask AI's search (only with web search allowed) **together**; one **Ready** product, or 2–5 choices |
| words with a wish word in the 8 languages ("good", "günstig", "bon", "barato", …), or an article and no model, or fewer than two capitalised words | `wish` | Ask AI's search; ranked products, each with **Watch** |

A name's brand is its first word and its model the words after it when they hold a model number
("Cordoba C9 Crossover" → Cordoba / "C9 Crossover"); without one there is no model (the title only:
pages are offered, never confirmed, as Find shops does).

### Parameters without questions (`readQuickParams`, `quickDraft`)

Precedence: the watch's fallbacks → the **default parameter set** (copied into the watch: later
edits of the set don't change it) → the **prompt's words** → chip edits. Phrases in the 8 languages:

| Words (examples) | Parameter |
|---|---|
| "within 3 days", "innerhalb von 3 Tagen", "livraison sous 5 jours", "entrega en 4 días", "consegna entro 3 giorni", "em até 3 dias", "binnen 2 dagen", "w ciągu 3 dni" | max delivery days |
| "with PayPal", "mit PayPal", "per Kreditkarte oder Rechnung", "avec PayPal", … (card words only after "with/mit/per/pay by", so a graphics card is no payment) | payment methods |
| "for two weeks", "für zwei Wochen", "pendant un mois", "durante dos semanas", "per due settimane", "por duas semanas", "voor twee weken", "przez dwa tygodnie"; "until 24.12.", "bis 24.12.", "until March 3", "2026-12-01" | period (days, or from today to the date) |
| "daily", "hourly", "every 6 hours", "alle 6 Stunden", "täglich", "toutes les heures", "co 6 godzin", … | interval |
| "in Austria", "in Österreich", "en España", "w Polsce", … | a **single-country area** (the one with exactly that country, else made with the watch: name, country, its currency — e.g. Austria AT EUR — and taken away again by Undo when nothing else uses it). Never a wider one: "in Austria" must not count shops that deliver only to Germany. "Europe/EU" picks the EU area |
| "notify me below 900 €", "benachrichtige mich, wenn es unter 300 € fällt", "Alarm unter …", "10 % billiger", "at least 15 % off" | drop rule (below / percent) |
| "under 900 €", "unter 900 €" (step 4's budget words) | with a **specific** product (name, address, EAN): the alert target (below N); with a **wish**: only the search budget, offered as the chip "Set target ≤ N" |

What is left is the product's words. Numbers count only with their cue (a "12 string guitar" has
no parameter); a date is read before amounts ("bis 24.12." is no budget).

### A name: Find shops + Ask AI → Ready (`quick_watch.dart` `QuickWatch`)

- `ShopFinder.find` on a probe watch (title, model; the prompt's area, also a new one not stored
  yet), `useAi: false`; at the same time `PriceSearch.search` (step 4: one helper call, every page
  read by the app) — only when Maprisma Settings › AI allows web search; without it the helper
  could only suggest the name back (`aiReason` off). No helper: `no_helper` with the reason.
- The AI's product that is the named one (same model, or its title holds brand + model) joins it;
  its pages and Find shops' are one candidate. The confirmed pages are grouped by the **GTIN they
  show**: two or more GTINs = different variants → 2–5 **choices** (each its own Watch); one → the
  **Ready** product (the AI's other products below it); none confirmed → the named product with
  its **possible matches** ("Possible matches — check variant": GTIN differs, variant not named, only
  the title, no price), Include per page, and **Watch anyway (keep looking)**.
- The Ready card: picture, name, model/variant/EAN, the best checked delivered price **within the
  prompt's parameters** (`bestFor`: delivery time, payment, stock, delivery to the area; else the best
  one, "not within the parameters"; out of stock said so), the number of shops, each shop's trust
  badge, the chips, Watch (Enter on the same words = Watch).

### Creating (`createWatch`)

The existing save path (`PriceStore.addWatch`) with: the parameters (set + prompt + chips), the
candidate's identity, its confirmed pages one per shop (cheapest first, up to the seller limit) and
the included possible ones. In the same transaction the Quick record (`watches.quick`, schema 8:
the prompt, its kind, the set's id/name and **values**, the fields the prompt set, an area made for
it), the search product's watch (Ask AI's list says Watching), and the Find shops result as the
watch's shop search (so Find shops runs by itself again only a day later). Then the **pages read
during the search are the watch's first check**: `PriceWatchCore.check(id, prefetched: {url:
offer})` writes them as one run (trigger `quick`, the baseline) **without fetching them again**
(`reusableOffer`: a read product, not a blocked or failed one; an area changed on the card reads
them again). An address or an EAN then runs Find shops in the background under the runner lock
(`findShops(reuse: true, prefetched: the first check's offers)`): the pages it adds are checked
with the offers it read, the first ones not read again; **a cheaper shop found in these first
minutes is no drop** (that run's alert is dropped: it is the baseline with all the shops); an EAN's
watch gets the cheapest confirmed page's name. A watch made from a wish without checked pages
looks for shops at once too; one with no pages keeps looking (Find shops at most once a day, as
before).

**Undo** (`undo`): the watch goes with its offers, samples and runs (cascades), and an area made
for it when no watch or set uses it.

### Chips

`quickChips(watch, quick)`: the prompt's fields first (accent-tinted; × when the value is still the
prompt's and differs from the set's: `revert` puts back the set's value from the Quick record), then
area, period, interval, delivery, payment, drop (a popover of usual values: `setField`), ⚙ the whole
dialog. A chip edit updates the watch at once and judges the **newest check's samples again**
(`reassessLatest`: eligible/alertable from the stored offers), so the best price follows without a
fetch; a new area is checked (shipping depends on it). The Ready card's chips change the draft
before the watch is made.

### AI rules

Unchanged from step 4: the AI only **proposes** products and addresses; prices come only from pages
the app read itself; web search only as Maprisma Settings › AI allows. A watch is made only by the
**user's own Enter or click** — on the Ready card, a choice or a wish's card; for an address or an
EAN the Enter on the user's own exact input counts (the user named the product exactly; no AI
picked it). So Price Watch still needs no Ask AI action id and writes nothing to the shared action log.

### Window (`quick_watch_view.dart`)

- **The field** "What would you like to watch?" at the top of the Watches column (in the middle when
  there are no watches, with "New watch with all parameters" under it), the family's mic button, a
  clock menu with Ask AI's earlier searches and "Ask AI: all searches…" (the Ask AI page stays).
  Ctrl+K, `/` (no field focused, no dialog), the sidebar's **Ask AI** and `--focus-prompt` (the bar
  menu's **New watch…**, through the runner's single instance "open") focus it. "+" / Ctrl+N still
  open the blank parameter dialog.
- **Results** under it: searching (shops n of m, the AI's phase, Cancel), the Ready card, choices, a
  wish's ranked cards ("N products to choose from", Set target ≤ N; a watched one says **Watching ·
  Open** and the list stays), notes (web search off with Open Maprisma Settings; no helper), browser
  searches, a field to paste a product page (watched at once), **Continue checking** for an AI search
  that was stopped or interrupted (`continueSearch`, no new helper call). Esc closes them.
- **"Watching <title>"**: shops · checked now · next check …, **Undo (10 s)**, and "Checks while the
  app is closed are off" with **Turn them on** (Settings › Background checks' systemctl).
- A Quick watch's header (vendor column) shows its chips.

### Codex review of Quick watch ([codex-review-quick-watch.md](research/codex-review-quick-watch.md))

All 10 findings held and are fixed; each has a regression test in `test/quick_watch_test.dart`
("Codex review of Quick watch") that fails on fe003ec:

1. **Undo vs. reused ids:** a watch's id is never one a deleted watch had (`addWatch` takes
   max(meta `watch_id_high`, MAX(id)) + 1 and records it; no table rebuild), so a check or Find
   shops still running for an undone watch can never write into a new one (it finds its watch
   gone). Undo also cancels Find shops (and its helper) running for that watch.
2. **Destination fingerprint:** on Watch the final area is resolved first (the card's chip, or the
   prompt's new country); the pages read are reused only when they were read for the same
   countries and currency, else the first check reads them again. A new area is made only when it
   is the one taken.
3. **Target currency:** a target keeps the currency it was written in ("under $300") and is
   converted to the area's at the ECB rate (exponents too); amounts without a currency are the
   destination area's (the prompt is read again in it: "unter 20000 in Japan" is ¥20,000). No rate:
   no target, said so ("No target price set").
4. **Identity per offer:** when confirmed pages show different GTINs, the pages without one stay
   possible matches (`gtin_unknown`, Include); every confirmed page is checked against the watch's
   final GTIN/model/variant (`offerFitsIdentity`) before it is copied; a condition changed on the
   card reads the pages again.
5. **Name vs. wish:** capital letters never make a name. A name needs a model identifier (letters
   and digits) or a known brand (`quickBrands`, a small built-in list) followed by a distinguishing
   word (not a generic noun, no preference word); else a wish ("Klassische Gitarre unter 900 €" →
   wish with the budget chip).
6. **Request words:** "I am looking for / ich suche / je cherche / estoy buscando / vorrei / ik ben
   op zoek naar / szukam …" are dropped before the identity (step 4's lead phrases, extended); a
   model identifier beats preference words ("a good Sony WH-1000XM5" → Sony / WH-1000XM5).
7. **Destinations:** only with destination words ("in/nach/to/into/delivered to/en/em/na/w/do/naar
   …"), never an origin ("made in Japan", "hergestellt in …" leave the words; "from/aus/de" are no
   destination cues). Two different destinations: nothing is searched, the user picks one (chips in
   the window, `--country` in the CLI).
8. **First shops of an address/EAN:** decided inside the check (`findShops(discovery: true)`):
   with "any drop" a cheaper shop found then is the baseline (no alert, the batch counts no drop);
   a target or percent rule it meets alerts as usual.
9. **Chips judge the stored evidence:** each sample keeps what it was judged by (delivery days,
   payment claims, delivery to the area, AggregateOffer; schema 9); a chip edit judges the newest
   check's samples from that, never from the offer as a later check left it.
10. **Provisional areas:** an area a prompt made is marked (`areas.provisional`) and removed when no
    watch and no parameter set uses it any more (after any deletion, Undo included); editing it
    makes it the user's.

Notes: any other scheme (`ftp://`, `javascript:` …) is refused as an address, never read as words;
the CLI keeps a prompt's result (`quick_results`, newest 20) and `watch --session <id> --pick <n> |
--yes` makes the watch from it without searching again. Schema 9: `samples.evidence`,
`delivery_max_days`, `payment_methods`, `ships`, `aggregate`; `areas.provisional`; `quick_results`
(1–8 untouched).

### Bar

The tray menu: **New watch…** (`maprisma-price-watch --focus-prompt`, id 7, after Open Price
Watch). The COSMIC applet stays minimal (a click toggles).

### CLI

```
maprisma-price-watch-core watch "<prompt>" [--country XX] [--json] [--no-ai]
maprisma-price-watch-core watch --session <id> (--pick <n> | --yes) [--json]
```

Prints how the prompt was read, the parameters (the prompt's in brackets, × where they differ from
the set), the AI's part, Find shops' shops, the Ready product / choices / products with their
pages and possible matches. It **makes nothing** for a name or a wish: the result is kept as a
session, and `watch --session <id> --yes` (the Ready product) or `--pick <n>` makes the watch from
exactly what was shown, without searching again. An address or an EAN is watched at once (their
own exact input), its background search awaited.

### Tests

- Core `test/quick_watch_test.dart` (fake shops and helper): addresses (tracking, http, IP), EAN
  check digits (13, 8, spaced, wrong), names and wishes in several languages; parameters in German
  (unter 900 €, innerhalb von 3 Tagen, mit PayPal, für zwei Wochen, in Österreich), English, French,
  Spanish, Italian, Portuguese, Dutch, Polish, dates, intervals, card words, percent alerts; budget vs
  target; precedence and the copied set; a name → Ready → Watch (no second fetch, samples, the best
  within the parameters, the shop search recorded, chips); × and a popover judged again without a
  fetch; variants by GTIN → choices; nothing confirmed → Watch anyway; an address (at once, more
  shops in the background, the first page not read again, no false drop, Undo with its data); an
  EAN (the name filled in); a new single-country area and its Undo; a wish (ranked, Watching, Ask
  AI's list, Set target); the CLI (text, nothing made, `--yes --json`, an address).
- Flutter `test/quick_watch_window_test.dart`: field → Ready card → Enter → the watch selected with
  its chips, Watching · Open, the background note and Turn them on (dark and light); × on a chip;
  an address with Undo (and Undo gone after 10 s); a wish's cards with Watch and Set target, the list
  stays (dark and light); Ctrl+K, `/`, Ask AI, `--focus-prompt`, Esc; no web search (note, browser
  links, paste, Watch anyway); the empty state. Screenshots `shots/*-33…37-*.png`. The step-4 tests
  reach Ask AI's page through the field's clock menu.
- Rust: the tray menu's New watch… (label, id, action, enabled while a run goes on) and
  `Programs::new_watch` (`--focus-prompt`).

## Shop lists per area

`PriceWatchCore.shopList(areaId)` returns a JSON-shaped map with `area_id`, `schedule`,
`refreshed_at`, `next_at`, `refreshing`, and `shops`. Each shop has `name`, `domain`,
`source` (`starter|candidate`), `status`, `reason`, `template`, `checked_at`, `use`,
`searched`, and `link_only`. The catalogue is compiled from the byte-for-byte Shop Watch
0.3 `starter_shops.json` and `candidate_shops.json` by `tools/gen-starter-shops`
(`--check` verifies generated strings). Countries use the starter shop EU rule. Status
and detected template are shared by domain; `use` and schedule belong to an area.

The app can call `setShopSchedule(areaId, 'off|weekly|monthly')`,
`setShopUse(areaId, domain, 'auto|off')`, `refreshShops(areaId, progress: ..., cancel: ...)`,
and `refreshDue(progress: ..., cancel: ...)`. A `ShopRefreshCancel` token's `cancel()`
stops the bounded fetch budget. `refreshShops` returns a map with `area_id`, `status`
(`ok|partial|cancelled|busy`), `at`, `checked`, `works`, and `shops` (`domain`, `status`,
`reason`). Progress receives `(done, total, shopName)`; an empty name marks the last
completed shop. Refresh uses its own `refresh.lock`, tests up to four shops concurrently
for at most 20 minutes, and writes each completed domain immediately. Incomplete runs
leave `shops_refreshed_at` unchanged, so the next call resumes with unchecked or oldest
checked domains. `runDue()` calls `refreshDue()` after due watch checks. `statusOf` includes
`refreshing` alongside the existing `running` flag.

Find shops searches unchecked starters and shops marked `works`, with working shops
first. Candidates are searched only after `works`; use `off` excludes a shop. Other
shops can supply browser search links without an automated fetch. The existing custom
vendor-list `only` mode remains confined to that list.

CLI commands use **`shops-tested`** to avoid the existing trust-oriented `shops` command:
`shops-tested [--area ID]`, `shops-tested refresh --area ID`,
`shops-tested schedule --area ID off|weekly|monthly`, and
`shops-tested use --area ID DOMAIN auto|off`. They return JSON like other core commands.
