I'll start by reading the existing design and architecture docs ([proposal.md](file:///mnt/Data/Projects/maprisma-price-watch/docs/proposal.md), [architecture.md](file:///mnt/Data/Projects/maprisma-price-watch/docs/architecture.md), and [plan.md](file:///mnt/Data/Projects/maprisma-price-watch/docs/plan.md)) to understand the current codebase and conventions.
### 1. One-Step Flow: Single Prompt to Active Watch

One **Quick Watch omnibox** handles all four inputs without opening [watch_dialog.dart](file:///mnt/Data/Projects/maprisma-price-watch/flutter_app/lib/watch_dialog.dart). A deterministic classifier inspects the prompt first so URLs and EANs don't wait on AI or ask unnecessary confirmations:

| User types | Automatic app actions | What user confirms & why | Clicks |
|---|---|---|---|
| **Pasted URL** (`https://…` + optional cues) | `checkCandidateUrl` → `core.preview(url)` extracts title, GTIN, MPN, condition, and first offer; saves watch immediately; runs `ShopFinder` in the background using the extracted GTIN/model to add confirmed peer shops + `ShopTrust`. | **Nothing.** The user supplied the exact page; no AI proposed identity. | **1 click** (or `Enter`) |
| **EAN / GTIN** (`0614252304771`) | `cleanGtin` validates check digit; saves watch immediately (`gtin` pinned); runs `ShopFinder` (shop searches + `pagesFor`), auto-adding only GTIN-matching pages, filling canonical title/model, and recording the baseline check. | **Nothing.** Check-digit GTIN is exact user-supplied identity; AI only suggests URLs verified against that GTIN. | **1 click** (or `Enter`) |
| **Precise product** (`"Cordoba C9 Crossover"`) | Parses parameter cues; runs `ShopFinder` (non-AI shop search) + `PriceSearch` (1-shot AI) concurrently; verifies pages via `readProductPage`; shows **one inline Ready Card** (photo, model/variant/GTIN, best checked delivered price, shop count, `TrustBadge`, chips). | **1 click on `Watch` (`Enter`).** AI/search resolved identity and variant (e.g., Cedar vs. Luthier, pickup vs. acoustic); this click upholds *"the user's own click creates a watch"* (no shared Ask AI action ID) and prevents wrong-variant watches. | **1 click** after `Enter` |
| **Vague wish** (`"a good nylon guitar around 1000 €"`) | Parses `around €1,000` (±15% discovery filter only—never a drop target); AI proposes ≤12 models + URLs; app verifies pages + trust; renders ranked inline cards, each with a direct **`Watch`** button (no dialog). | **1 click on `Watch` per chosen product.** Row flips to **`Watching · Open`**; **the list stays** so 2–3 contenders can be watched together. | **1 click** per watch |

**What the user sees at the end:** For URL, EAN, and precise product, the new watch opens selected in [watches_page.dart](file:///mnt/Data/Projects/maprisma-price-watch/flutter_app/lib/watches_page.dart) with already-verified offers copied straight into `offers` + baseline `samples` (zero duplicate HTTP re-fetch), shop trust badges, a subtle *"Checking more shops…"* indicator while background discovery finishes, and editable parameter chips under the title.

---

### 2. Choosing Parameters Without Asking & Editable Chips

Parameters resolve deterministically (no AI) in three layers:
1. **Fallback defaults** (`Watch`: 30 d, daily, any delivery/payment, `flag` unknowns, 10 shops, `Any drop`, notify on).
2. **Starred default `ParamSet`** (`model.defaultSet.applyTo(...)`).
3. **Deterministic prompt parser** (`readWatchPrompt`, extending `readRequest` in [search.dart](file:///mnt/Data/Projects/maprisma-price-watch/packages/maprisma_price_watch_core/lib/src/search.dart) across all 8 languages):
   - **`"under 900"` (budget vs. target rule):** On a **vague wish** (`"nylon guitar under 900 €"` / `"around 1000 €"`), it stays a **discovery budget** (`DropRule` remains `defaultSet`'s `Any drop`, with a `Set target ≤ €900` chip). On a **specific product / URL / EAN** (`"Cordoba C9 under 900"`) or explicit alert cue (`"alert/drop below 900"`, `"at least 10% off"`), there is no category shopping budget—it sets `DropRule.below(900_00)` / `DropRule.percent(10)`.
   - **`"within 3 days"`** → `maxDeliveryDays = 3` (unknown delivery automatically blocked from alerting under `unknownHandling: flag`).
   - **`"PayPal"`** → `paymentMethods = ['paypal']` (mapped onto `paymentMethodIds`).
   - **`"for two weeks"`** → `periodDays = 14` (word and digit numerals; `"until Dec 24"` → `periodTo`).
   - **`"in Austria"`** → selects/creates a single-country `Austria (AT, EUR)` area rather than broad `EU`, so DE-only shipping isn't counted as delivering to Austria.

**Editable chips afterwards:** Shown on the Ready Card and in the Watch header. Prompt-inferred overrides appear first, accent-tinted with `×` to revert to `defaultSet` (`[AT Austria ×]` `[≤ 3 d ×]` `[PayPal ×]` `[14 d ×]` `[Drop ≤ €900 ×]`), followed by compact popover chips for set defaults (`[Daily ▾]` `[10 shops ▾]`) and `⚙` for the full `WatchDialog`. Chip edits update SQLite and recompute `eligibility()` / `BestPrice` immediately without re-fetching.

---

### 3. Prompt Placement, Keyboard, and Voice

- **Watches page omnibox:** Placed permanently at the top of the watch column in [watches_page.dart](file:///mnt/Data/Projects/maprisma-price-watch/flutter_app/lib/watches_page.dart) (and centered inside `EmptyState`), unifying *New watch* and *Ask AI* (`+` / `Shift+Ctrl+N` still opens blank `WatchDialog`; recent sessions sit in a small history popover).
- **Sidebar & Bar icon:** No text input in the 56 px-collapsible sidebar or Rust SNI tray ([main.rs](file:///mnt/Data/Projects/maprisma-price-watch/bar/src/tray/main.rs)); tray adds **`New watch…`** → `maprisma-price-watch --focus-prompt`.
- **Keyboard & Voice:** `Ctrl+K` (or `/` when unfocused) focuses the omnibox; `Enter` submits, `Enter` again confirms the Ready Card, `↑`/`↓` navigates multi-product results, `Esc` cancels the active job/process group or closes results. Trailing `MicButton` ([mic_button.dart](file:///mnt/Data/Projects/maprisma-price-watch/flutter_app/lib/mic_button.dart)) feeds `maprisma-dictation` voice input straight into `readWatchPrompt`.

---

### 4. Failure Modes & Graceful Degradation

- **Ambiguous product** (`"Cordoba C9"` → Crossover, Parlor, 3/4): Automatically expands from 1 Ready Card to a 2–5 card disambiguation list highlighting variant/MPN differences.
- **Wrong/unconfirmed variant** (`variant_unconfirmed`, `gtin_differs`, `AggregateOffer.lowPrice`): Never silently relaxed; held in a collapsed *"Possible matches — check variant"* section with manual `+ Include`, excluded from baseline/alerts.
- **No web search / no AI helper:** [shop_finder.dart](file:///mnt/Data/Projects/maprisma-price-watch/packages/maprisma_price_watch_core/lib/src/shop_finder.dart) still searches starter/preferred shops' own search pages without AI. For vague wishes, `enforcesNoWeb` helpers suggest model names whose **`Watch`** button runs non-AI `ShopFinder` + DuckDuckGo links; without any helper, links to `Maprisma Settings › AI` + runs direct shop search + URL paste.
- **Nothing verified** (`robots.txt`, JS-only pages, Amazon link-only): Shows *"No verified price yet"* (never invents prices) + **`Watch anyway (keep looking)`**, keeping link-only cards, a URL paste field, and 24 h `ShopFinder.autoDue` retries.

---

### 5. Minimal Implementation Plan (Existing Code to Reuse)

Zero schema migrations needed (reuses schema 6 `search_sessions`):
1. **[search.dart](file:///mnt/Data/Projects/maprisma-price-watch/packages/maprisma_price_watch_core/lib/src/search.dart):** Extend `readRequest` → `readWatchPrompt` (URL/GTIN/query classifier via `checkCandidateUrl`/`cleanGtin` + 8-language delivery, payment, period, interval, and target-vs-budget cues + `overriddenFields`).
2. **New `quick_watch.dart` (~180 LOC in `core`):** Combine `core.preview` ([service.dart](file:///mnt/Data/Projects/maprisma-price-watch/packages/maprisma_price_watch_core/lib/src/service.dart)), `ShopFinder.find`, `PriceSearch` ([search_service.dart](file:///mnt/Data/Projects/maprisma-price-watch/packages/maprisma_price_watch_core/lib/src/search_service.dart)), and `watchDraft` ([search_store.dart](file:///mnt/Data/Projects/maprisma-price-watch/packages/maprisma_price_watch_core/lib/src/search_store.dart)), seeding verified `search_offers`/`FoundPage`s directly into `offers` + baseline `samples`.
3. **Flutter (~250 LOC):** Add `QuickWatchBar` and `WatchParamChips` in [watches_page.dart](file:///mnt/Data/Projects/maprisma-price-watch/flutter_app/lib/watches_page.dart), reusing `MicButton`, `TrustBadge` ([trust_widgets.dart](file:///mnt/Data/Projects/maprisma-price-watch/flutter_app/lib/trust_widgets.dart)), and offer rows from [ask_page.dart](file:///mnt/Data/Projects/maprisma-price-watch/flutter_app/lib/ask_page.dart).
4. **CLI & Tray:** Add `watch "<prompt>"` in [cli.dart](file:///mnt/Data/Projects/maprisma-price-watch/packages/maprisma_price_watch_core/lib/src/cli.dart), `--focus-prompt` in [home.dart](file:///mnt/Data/Projects/maprisma-price-watch/flutter_app/lib/home.dart), and `"New watch…"` in [main.rs](file:///mnt/Data/Projects/maprisma-price-watch/bar/src/tray/main.rs).

*(A full technical implementation plan artifact is also saved at [implementation_plan.md](file:///home/uwe/.gemini/antigravity-cli/brain/4f3548ff-a399-48c6-b490-d88ede744708/implementation_plan.md).)*
