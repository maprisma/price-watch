# Maprisma Price Watch: proposal (draft 1, 2026-11-15)

**Decided (Uwe, 2026-11-15):**
- Finding prices: the AI helper's **web search** (free; Maprisma Settings › AI must allow web search),
  the app checks every product page itself. eBay and a paid search API stay optional, later.
- Area: **Germany + EU, EUR**; the destination country is chosen per watch.
- Trust: **evidence + lookup links** (automatic signals, one-click lookups on warning sites, warnings
  you attach); never an AI verdict.
- Repo: **public**, `maprisma/price-watch` (pushed only when Uwe says so).

Sources: [brief.md](brief.md) (Uwe's requests and the web research), Antigravity's design
([round 1](research/antigravity-round1.md)) and Codex's critique ([round 2](research/codex-round2.md)).
Where they differ, the choice and the reason are given.

## Shape

- Flutter window (`flutter_app/`) + pure-Dart core with a CLI (`packages/maprisma_price_watch_core`),
  like Maprisma Mail. Family look, Esc order, remembered size, Settings (Language, Corners, F12), 8 languages.
- **Data:** SQLite for watches, offers, samples, runs and alert events (transactions, one runner lock);
  JSON for settings (`~/.config/maprisma-price-watch/settings.json`). *(Both agree.)*
- **Runs while the window is closed:** a systemd user timer ticks **every minute** and starts
  `maprisma-price-watch-core run --due`; each watch runs at its own interval; after sleep an overdue
  watch is checked **once** (missed intervals are not replayed). Runs only while you are logged in;
  no wake from sleep. *(Codex: Antigravity's 15-min tick made hourly checks approximate.)*
- **Bar icon:** COSMIC applet; KDE/Hyprland SNI tray (a small resident process that also receives the
  notification buttons). States: idle, running, new drops (count), attention (a source blocked).

## Where prices come from

| Source | v1? | Notes |
|---|---|---|
| **Shop product pages** (schema.org JSON-LD → microdata → OpenGraph) | yes | free; robots.txt respected for automated checks; HTTPS only; no private-network URLs; bounded size and rate (one request per shop at a time, a few seconds apart, cached across watches) |
| **AI helper's web search** (only when Settings › AI allows web search) | yes, for *finding* products | the helper returns candidate products with URLs; the app fetches each page itself and only shows prices it found there ("checked" with time) |
| **eBay Browse API** | optional | needs a developer key with production approval; seller feedback, delivery estimate, payment methods |
| **Paid search API** (SerpApi / Google Shopping, your own key) | optional, later | broad multi-shop coverage; costs per request |
| idealo, Geizhals, Amazon, Google Shopping scraping | **no** | no public API; terms; bot walls. Amazon: links and pasted URLs/ASINs only |

Unknown values (shipping, delivery, payment) stay **unknown** and are shown so; payment logos and
JSON-LD are the shop's claims, never "verified at checkout".

## Ask AI: a request becomes watches

1. "Look for a nylon string guitar for around 1000 euro" (mic button as everywhere).
2. The app shows its reading of it (category, budget ≈ €1000 ± 15 %, country, new) to edit.
3. The helper proposes products (model, variant, shop URLs); the app opens each page and fills in
   the checked price, shipping, delivery, payment claims and the shop's trust level.
4. A **list of products**, each with **Define watch** → a dialog pre-filled with the product, seed
   URLs, country, currency and the defaults (30 days, daily, 10 sellers, any drop). Save adds the watch,
   the row shows "Watching", and **the list stays** until Back. No silent re-run of the search.
5. Without web search: the helper can only suggest models and search terms; the list shows them
   unchecked with "search in the browser" links and a field to paste product URLs.

AI only proposes; the app validates every answer against a closed schema; web pages are data.

## Watches and drops

- A watch: product identity (EAN/GTIN, model, variant, condition), seed URLs or query, **destination
  country** (and optionally a postcode; "Europe" can't decide shipping), currency (EUR first), period
  (from–to or N days), interval, max delivery days, payment methods, unknown-handling, seller limit
  (default 10), preferred-vendor mode, drop rule, notify on/off.
- Compared price: item + known shipping to the destination, as the shop quotes it (VAT never guessed).
- **Drop:** compared with the previous successful check's best eligible offer; the first check sets the
  baseline. Rules: any drop / below a target price / at least N %. *(Codex: Antigravity's hidden €0.50
  floor and all-time anchor would miss real drops after a rebound.)* Offers with unknown required values
  are shown flagged but don't trigger constrained alerts. No hidden "too cheap" filter: an unusually low
  price is flagged for review (also a trust signal) instead of being dropped.
- **Notification** after a run with drops, grouped ("3 products dropped"), buttons Open and Snooze
  (Snooze = mute alerts, checks go on; Pause = stop checking).

## Shops: notes and trust

Evidence, never a verdict. Per shop: your own notes, and signals with their source and date:

| Signal | Effect |
|---|---|
| A warning list (Verbraucherzentrale fake-shop list, Watchlist Internet, police) names this exact domain | **Source warning**, shown prominently with the source |
| Google Safe Browsing match (phishing/malware) | separate security warning |
| Domain younger than 90 days (RDAP) | concern |
| No contact/Impressum found where a German/EU shop must have one | concern |
| Only prepayment / bank transfer offered | concern |
| Price far below several matched shops | concern |
| eBay feedback (with count) | concern or reassurance |
| Old domain, valid TLS, payment logos | no credit (prove little) |

Shown as **Insufficient evidence · Few concerns · Review advised · Source warning**, always with the
reasons. Warning lists have no public API: v1 gives one-click lookup links (Fakeshop-Finder, Watchlist
Internet) and lets you attach a warning URL; the AI may summarise what you looked up, but never labels a
shop "criminal" on its own.

## Settings

Language, Corners, F12; **preferred vendors** (ordered list of shops/domains, prefer or only; Amazon etc.
as links and pasted URLs); default country, currency, interval, period, seller limit, drop rule; payment
methods you want; optional keys (eBay, paid search); background checks on/off and timer status;
politeness (requests per shop); the shared AI helper is set in Maprisma Settings › AI (link).

## Steps (each usable)

1. Family shell, settings, SQLite, URL watches with the JSON-LD preview, EUR + destination, unknowns.
2. Timer, lock, history, drop events, notifications, bar icon.
3. Shop notes, evidence panel, lookup links, basic signals (RDAP, Safe Browsing, prepayment, price outlier).
4. Ask AI search sessions with page verification and Define watch (the list stays).
5. Preferred vendors, optional eBay / paid search adapters, recovery states; Maprisma Settings catalog entry.

## Changes by Uwe (2026-11-15, after the decisions)

- **Areas are configurable**: besides Germany and the EU also e.g. **America** or **Japan** (an area =
  name, destination country/countries, currency). So currencies come in v1: prices kept in the shop's
  currency, compared in the area's currency with the day's ECB reference rates (date stored; an
  exchange-rate move is told apart from a shop's price change).
- **Several vendor lists** (named, ordered, prefer/only, Amazon etc. as links and pasted URLs); **a watch
  may name one vendor list** (optional parameter).
- **Window layout like Maprisma Settings, three parts:**
  1. a **sidebar** with settings and actions (collapsible);
  2. a column of **watch cards**: name, a button for the parameter dialog, how much of the period is
     used, the interval, next check, best price and change;
  3. a column of **vendor cards** for the selected watch: shop, a preview (picture, price, delivery,
     payment, trust level) and its URL as a link (collapsible).
  The watch column and the vendor column can be **resized in width** (drag the divider).
- **Pin a vendor** (step 1): every vendor card has a pin button that adds the shop (its domain) to
  a vendor list picked from a small menu (the existing lists + "New list…"); a pinned card shows the
  lists it is in.
- **The sidebar manages the vendor lists**: the lists are listed in the sidebar; selecting one shows
  and edits its vendors in the main area (new, rename, reorder vendors, prefer/only, delete with a
  confirmation).
- **Default parameters as several named sets**: a "Default parameters" page holds one or more named
  sets (area, period, interval, max delivery days, payment methods, unknown handling, seller limit,
  vendor list, drop rule, notify); one is the default. The watch dialog has a "Start from" picker for
  them, and new watches start from the default set.
- **Unknown shipping blocks alerts too** (2026-11-15, step 2 review): an offer whose shipping to
  the area is unknown is shown (flagged) but raises no drop alert, like unknown delivery time or
  payment, unless the watch counts unknowns as fine.
- **Appearance: Follow the desktop / Light / Dark** (step 1): a setting, plus a sun/moon button in
  the sidebar that switches Light ↔ Dark (a long press goes back to Follow the desktop). Light and
  Dark keep the desktop's accent and corners; only the palette changes (the opposite one is derived
  from the accent when the desktop gives just one). Saved in settings.json, applied at once.
- **Quick watch** (2026-11-15, Uwe: "prompt a product and Ask AI is doing all for you"; designs
  by Codex and Antigravity in [research](research/easy-watch-codex.md), merged): **one field**
  "What would you like to watch?" on the Watches page (Ctrl+K, `/`, the sidebar's Ask AI and the
  bar's New watch… lead to it; the Ask AI page stays for its earlier searches). The input is read
  locally first: a **product page's address** or a valid **EAN** is watched **at once** on Enter
  (the user named the product exactly; Undo for a while), more shops are found in the background;
  a **name** gets Find shops and the AI's web search together and one **Ready** card (or 2–5 to
  choose from when several variants turn up) whose Enter/Watch makes the watch; a **vague wish**
  gets ranked cards with Watch each, the list stays. **No questions**: parameters come from the
  default set (copied into the watch), then the prompt's words (delivery within N days, payment,
  period, interval, a single-country area, "notify below N" / "N % off"); "under N" is a target for
  one product and only a budget for a wish ("Set target ≤ N"). Chips show them (the prompt's first,
  × back to the set's value; ⚙ the full dialog). The pages read become the watch's first check (no
  second fetch). Where the two designs differed: an address/EAN needs no confirmation click
  (Antigravity; Codex wanted one), the budget/target rule is Antigravity's, the Undo and the honest
  background-checks note are Codex's. The AI still only proposes; the user's Enter/click makes the
  watch. Details: [architecture.md](architecture.md#quick-watch-one-prompt-becomes-a-watch).
