I'll start by reading [brief.md](file:///mnt/Data/Projects/maprisma-price-watch/docs/brief.md) and inspecting the workspace structure to understand the requirements, family constraints, and research context.
# Maprisma Price Watch — System Architecture

Based on [brief.md](file:///mnt/Data/Projects/maprisma-price-watch/docs/brief.md), **Maprisma Price Watch** splits into a pure-Dart core library and CLI (`packages/maprisma_price_watch_core`) plus a single-instance Flutter Linux app. Configuration lives in `~/.config/maprisma-price-watch/` and SQLite WAL state/logs in `~/.local/state/maprisma-price-watch/`. (See [implementation_plan.md](file:///home/uwe/.gemini/antigravity-cli/brain/297a8881-18cf-41fa-9989-8923f24554b1/implementation_plan.md) for the package layout and build/test plan.)

---

## (A) Data Sources (Ranked by Reliability, Legality, Cost)

| Rank & Stage | Source | Reliability / Legality / Cost | Price & Shipping | Delivery Time | Payment Methods | Seller |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **1 · v1** | **eBay Browse API** (`item_summary/search`, `getItem`) | **Very high** · Official ToS-compliant OAuth2 app token (`EBAY_DE`, `EBAY_FR`, …) · **€0** (BYO free dev key) | `price` + `shippingOptions[0].shippingCost` filtered by `deliveryCountry` | `maxEstimatedDeliveryDate − now` (days) | `paymentMethods` on `getItem` (`PAYPAL`, `CREDIT_CARD`, `KLARNA`, …) | `seller.username` + feedback %/score |
| **2 · v1** | **Direct Shop URLs — Structured Data** (`schema.org` JSON-LD → Microdata → OpenGraph) | **High** · Legal plain-HTTP fetch of user-supplied public URLs obeying `robots.txt` · **€0** | `Offer.price` / `lowPrice` + `OfferShippingDetails.shippingRate` | `ShippingDeliveryTime` (`handling + transit` max days) + `availability` | `Offer.acceptedPaymentMethod` URI/enum when present; checkout-badge lexicon scan | `Offer.seller.name`, fallback to canonical eTLD+1 |
| **3 · v1** | **Direct URLs — User CSS/JSONPath Rule** (HTTP-only) | **Medium** (fragile on site redesigns) · Legal with `robots.txt` · **€0** | Extracted via user/preset selector; shipping optional selector | Optional regex/selector (`1–3 Werktage` → `3d`) | Rarely exposed; defaults to `unknown` | Canonical domain |
| **4 · v1.1** | **BYO-Key Aggregator APIs** (SerpApi Google Shopping `gl=de`, PriceAPI) | **High** · Commercially licensed API · **Paid** (~$0.60–$25 / 1k calls) | Multi-seller item + shipping totals per GTIN/query | Structured delivery annotations when indexed | Usually absent (`unknown`) | Merchant name & target URL |
| **5 · v1.2** | **Merchant Affiliate Feeds / Optional Headless Fallback** | **Medium** · Legal on public/feed endpoints · **€0** (high RAM for browser) | Full feed columns or hydrated DOM | Feed `delivery_time` column | Feed `payment_methods` if provided | Feed merchant |

**When a source has no payment-method data:**
Every offer stores `paymentConfidence: verified | domainKnown | unknown`:
1. **`verified`**: Parsed directly from API or `acceptedPaymentMethod`.
2. **`domainKnown`**: Matched against a shipped, user-editable local dictionary (`sellers_eu.json`) of common EU shops (`alternate.de`, `galaxus.de`, `thomann.de`, …) with known checkout options.
3. **`unknown`**: Controlled per watch via `unverifiedPaymentPolicy` — default **`includeFlagged`** (retains the offer in charts/alerts with a *"Payment unverified — confirm PayPal at checkout"* badge so good deals aren't silently lost) vs **`strictExclude`** (drops offers lacking confirmed match). Users can one-click save a seller's payment methods locally.

---

## (B) Data Model (SQLite in `watch.db`)

- **`Watch`**:
  - *Identity*: `id` (UUID), `title`, `gtin` (EAN-13/GTIN-14, optional), `seedUrls` (`List<Uri>`), `searchQuery` (`String?` + `brand`, `requiredTokens`, `excludedTokens`).
  - *Scope & Schedule*: `area` (`DE`, `AT`, `EU_EUROZONE`, …), `currency` (`EUR`), `activeFrom`, `activeUntil` (explicit date or `createdAt + days`), `intervalMinutes` (`60`, `360`, `1440`), `nextRunAt`, `snoozedUntil`, `enabled`.
  - *Constraints*: `maxDeliveryDays` (`int?`), `requiredPaymentMethods` (`Set<PaymentMethod>`), `unverifiedPaymentPolicy` (`includeFlagged | strictExclude`), `sellerLimit` (`int`, default `10`).
  - *Drop Rule & Alerting*: `dropRule` (`anyDrop | belowTarget | percentDrop`), `targetTotalMinor` (`int?`, cents), `dropPercent` (`double?`), `baselineTotalMinor` (`int?`), `lastNotifiedTotalMinor` (`int?`), `notify` (`bool`).
- **`Offer`** (one seller's tracked listing for a `Watch`):
  - `id`, `watchId`, `source`, `sellerKey` (`domain` or `ebay:<user>`), `sellerName`, `url`, `matchedGtin`, `matchConfidence` (`exactGtin | pinnedUrl | tokenVerified | rejected`), `availability` (`inStock | outOfStock | preOrder`), `deliveryDays` (`int?`), `paymentMethods`, `paymentConfidence`, `eligible` (`bool`), `healthState` (`ok | robotsBlocked | rateLimited | challengeBlocked`).
- **`PriceSample`** (immutable time-series row per `Offer` × `Run`):
  - `id`, `runId`, `watchId`, `offerId`, `sampledAtUtc`, raw `(itemOrig, shippingOrig, origCurrency)`, normalised minor units `(itemMinor, shippingMinor, totalMinor, unitPriceMinor)`, `shippingKnown` (`bool`), `deliveryDays`, `inStock`.
- **`Run`** (audit & notification batch):
  - `id`, `startedAt`, `finishedAt`, `trigger` (`timer | manual | cli`), `watchesChecked`, `httpRequests`, `cacheHits`, `status` (`ok | partial | offline | error`), `domainErrorsJson`, `alertsJson` (`[{watchId, offerId, prevMinor, newMinor, deltaPct}]`).

---

## (C) The Run Engine

1. **Scheduling while closed (`systemd --user` timer vs daemon)**:
   - Use a **`systemd --user` timer** (`OnCalendar=*:0/15`, `RandomizedDelaySec=2m`, `Persistent=true`) invoking `maprisma-price-watch-cli run --due`. Unlike a resident Flutter background daemon (~150 MB RSS), a oneshot Dart CLI uses **0 MB idle RAM**, survives crashes cleanly, and `Persistent=true` automatically catches up missed runs after laptop suspend.
   - Concurrency between timer runs and UI *"Run Now"* is serialised via `flock` (`run.lock`) + SQLite WAL. A tiny (~5 MB) D-Bus/tray helper handles the bar icon and notification callbacks without keeping Flutter's GPU surface loaded; fallback internal ticker runs only on non-`systemd` setups.
2. **Politeness**:
   - **`robots.txt`**: Cached 24 h per origin; honours `Disallow` and `Crawl-delay` for honest `User-Agent: MaprismaPriceWatch/1.0 (+local-desktop)`. Disallowed URLs mark `robotsBlocked` immediately.
   - **Rate limits & caching**: Per-eTLD+1 token bucket (≤1 req / 5 s, concurrency 1 per domain, 4 global) + ±10% schedule jitter. Conditional GET (`ETag` / `If-Modified-Since`) turns `304 Not Modified` into zero-parse sample carry-overs.
   - **Backoff & challenges**: Honour `Retry-After` on `429`/`503`, else exponential backoff (`15m → 1h → 6h → 24h`). On `403` or CAPTCHA/Turnstile pages, trip `challengeBlocked` and pause auto-fetching that URL — never attempt bypass.
3. **Price Normalisation**:
   - **Primary comparison metric**: `totalMinor` = **VAT-inclusive item price + cheapest shipping to `Watch.area`**, converted to `Watch.currency` in integer cents using cached daily ECB FX rates (`eurofxref-daily.xml`).
   - **VAT & Shipping**: EU B2C prices include VAT; `valueAddedTaxIncluded: false` adds destination standard VAT. Non-EU origins flag potential import VAT. Offers missing shipping cost set `shippingKnown = false` and cannot undercut known landed totals unless shipping estimate is configured.
   - **Per-unit**: Parse JSON-LD `referenceQuantity` / EU PAngV text (`€/kg`, `€/l`, per piece) into `unitPriceMinor` to prevent smaller pack sizes from faking price drops.
4. **Cross-Seller Product Matching & Seller Limit**:
   - **Priority**: (1) Exact normalised **EAN/GTIN** match (`Product.gtin13`), (2) user-pinned `seedUrls`, (3) query match requiring brand + model tokens, default negative keywords (`hülle`, `case`, `defekt`, `ersatzteil`, `b-ware`), `New` condition filter, and a **median-floor guard** rejecting listings `< 40%` of median offer price (catches cables/accessories).
   - Deduplicate to best offer per `sellerKey`, rank eligible offers by `(totalMinor ASC, deliveryDays ASC, paymentConfidence DESC)`, and retain top `sellerLimit` (default 10).
5. **Deciding "Price Drops" Without False Alarms**:
   - Compute `effectiveBest` = `min(totalMinor)` across offers that are **in stock**, match product identity, satisfy `deliveryDays <= maxDeliveryDays` and payment policy, and pass sanity bounds (`itemMinor > 0`, no single-sample >75% parser-glitch cliff on unverified selectors).
   - **Hysteresis against yo-yo & FX jitter**: Compare against `anchor = lastNotifiedTotalMinor ?? baselineTotalMinor` with a noise floor `ε = max(€0.50, 1.0%)`:
     - `anyDrop`: `effectiveBest <= anchor - ε`
     - `belowTarget`: `effectiveBest <= targetTotalMinor` and (`lastNotifiedTotalMinor == null` or `effectiveBest <= lastNotifiedTotalMinor - ε`)
     - `percentDrop`: `effectiveBest <= baselineTotalMinor * (1 - dropPercent/100)` and `<= anchor - ε`
   - Out-of-stock dips never trigger alerts and disappearing low offers do not reset `lastNotifiedTotalMinor` upward (optional manual *"Reset baseline"* button in UI). Respect `[activeFrom, activeUntil]` and `snoozedUntil`.

---

## (D) Notifications (`org.freedesktop.Notifications`)

- Emitted **once per `Run`** to **Maprisma Notifier** (with `desktop-entry: "maprisma-price-watch"` and `replaces_id` updating unread run alerts):
  - **Single drop**: Title `"Sony WH-1000XM5 dropped to €249.00 (−14%)"`, body `"€249.00 incl. shipping · Alternate.de · ≤2d · PayPal"`.
  - **Multiple drops**: Grouped summary `"3 watched products dropped in price"` with bulleted top deltas.
- **Actions**: `Open` (`default` + button) activates `org.maprisma.PriceWatch1` over D-Bus to open/focus the Watch detail (or `"Last Run Drops"` filter); `Snooze 24h` and `Snooze 7d` update `snoozedUntil` in SQLite directly without opening the window.

---

## (E) Ask AI & Strict Security Rules

Uses the shared **Maprisma Settings › AI** provider (one-shot, no tools by default; web search only when globally permitted):
1. **Wish → Draft Watch**: Turns free text (*"2TB NVMe SSD in DE ≤3d delivery with PayPal under €130 for 30 days"*) into a structured Watch Editor draft + candidate EANs and negative keywords.
2. **Variant Disambiguation**: Flags storage/colour/regional/OEM mismatches across candidate offer titles and proposes `requiredTokens`/`excludedTokens`.
3. **Price History Explanation**: Summarises numeric `PriceSample` series (*"Pre-sale bump before fake discount; €249 equals 60-day low; €6 shipping offsets item cut"*).
4. **Seller Sanity Check**: Flags statistical anomalies (*"31% below 9 peers + unknown payment methods + low feedback count"*).

**Hard Guardrails**:
- **AI proposes, app acts**: Responses validate against a strict local JSON schema and render as reviewable diff cards (`[Apply]`, `[Ignore]`); AI never mutates SQLite, triggers fetches, or opens URLs.
- **Untrusted web data**: Strip all HTML/scripts/hidden DOM; pass only truncated scalar fields wrapped in randomised XML tags (`<untrusted_data_...>`), with system instructions treating tag contents strictly as inert data.

---

## (F) UI & Desktop Integration

Follows Maprisma conventions: desktop palette & corner radius, remembered window size, single-instance toggle on second launch, `F12` screenshot, and layered `Esc` dismissal (`Popup → AI Proposal → Watch Editor → Detail Pane → Search`).

- **Main Window Pages**:
  - *Watches (2-pane split)*: Filter bar (`All`, `Drops`, `Snoozed`, `Attention`, `Expired`); list with 30d sparkline, best landed total, delta badge, seller count (`7/10`), and `[Run Now]`; right pane shows Watch Detail + ranked Sellers table + `[Ask AI ✦]`.
  - *Runs*: Audit timeline of timer/manual runs, cache hit rate, and `robots.txt`/HTTP backoff diagnostics.
- **Watch Editor**: URL/EAN/query inputs with `[Ask AI]` drafter and live `[Test Fetch]` preview; Area, Period (`30d` / `From–To`), Interval, Max delivery days, Payment chips + unverified toggle, Seller limit (default 10), Drop rule (`Any` / `Target €` / `%`), Notify switch.
- **History Chart**: Step-line of **best eligible landed total**, shaded min–max band across tracked sellers, dashed target/baseline line, hollow gaps for out-of-stock periods, markers on sent alerts, hover breakdown (`item + shipping`, seller, FX).
- **Settings Page**: **Language** (8 languages), **Corners**, `F12` screenshot info, `systemd` timer status toggle, eBay/aggregator API keys, Seller Payment Overrides, and deep link to **Maprisma Settings › AI**.
- **Bar Icon States** (COSMIC applet + KDE/Hyprland SNI; click toggles window): `idle` (monochrome), `running` (sync pulse), `drop_unread` (accent badge with drop count), `attention` (amber dot on blocked/expired source), `paused` (dimmed).

---

## (G) Key Risks & What to Leave Out of v1

- **Risks**: Shop layout churn & bot walls (mitigated via JSON-LD + eBay API priority and clean `challengeBlocked` halting); accessory/variant pollution causing false alerts (mitigated via GTIN matching, negative keywords, 40%-median floor, and hysteresis); hidden shipping/payment methods (explicitly badged, never silently undercutting known landed totals).
- **Leave Out of v1**:
  1. Direct scraping of **idealo, Geizhals, Amazon, or Google Shopping** (ToS/legal/CAPTCHA risk; defer aggregator coverage to v1.1 licensed APIs).
  2. **Bundled headless Chromium/Playwright** (~300 MB bloat; plain HTTP + JSON-LD covers v1 cleanly).
  3. **Automated checkout / shop login sessions** (security & financial liability).
  4. **Cloud sync, accounts, or proxy rotation** (breaks local-first & politeness rules).
  5. **Speculative coupon/cashback calculations** (high false-drop rate).
