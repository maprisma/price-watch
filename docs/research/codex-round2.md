The Dart core/CLI split is sound. The draft’s main weakness is promising reliable discovery, eligibility and trust from sources that are incomplete or access-restricted. It also misses the required Ask AI product-list workflow.

## 1. What I would change

- **SQLite versus JSON:** SQLite is justified for transactional history, concurrent UI/runner access and notification deduplication. Use JSON for small settings; avoid duplicating watch records across both. WAL is optional tuning, not a concurrency design: use transactions, migrations, a busy timeout and one runner lock.
- **Scheduling:** Keep one systemd user timer invoking `run --due`; a one-minute tick is sufficient. The proposed 15-minute tick plus two-minute jitter makes hourly schedules approximate. After resume, check each overdue watch once—never replay missed intervals. `Persistent=true` catches inactive periods; it does not make checks run while asleep. User-manager lifetime and desktop-session availability need explicit handling. [systemd documentation](https://www.freedesktop.org/software/systemd/man/259/systemd.timer.html)
- **Desktop plumbing:** The asserted 5 MB helper is speculative. Reuse family infrastructure where available; otherwise accept a small resident process for tray and notification actions. Separate COSMIC integration from SNI work.
- **eBay:** “Free key, therefore compliant” is wrong. Production access requires approval; consumer monitoring, retained history and cross-market comparisons need checking against the approved use and licence. Neither blanket permission nor a blanket consumer-watch prohibition is established. Make eBay optional until access and retention/display rights are confirmed. [Production requirements](https://developer.ebay.com/api-docs/buy/static/buy-requirements.html), [licence](https://developer.ebay.com/join/api-license-agreement)
- **Politeness:** One request per five seconds is a conservative starting policy, not a universal permission or requirement. Share cached fetches across watches, bound requests per run, honour provider limits and backoff. `Crawl-delay` is an extension. Robots rules are not access authorization; a user-pasted URL does not settle terms or legality. Default to respecting robots for automated checks and explain blocked sources. [RFC 9309](https://www.rfc-editor.org/rfc/rfc9309.html)
- **Prices:** Require destination country and optionally postcode; “Europe” cannot determine shipping. Never automatically add standard VAT: product rates, seller status and checkout rules vary. Preserve quoted tax status and mark unknown landed costs. Start with EUR; later retain original amounts and FX date, and separate FX movement from merchant price changes.
- **Extraction:** `AggregateOffer.lowPrice` may describe another variant. Payment logos and JSON-LD are merchant claims, not checkout verification. Delivery requires business-day, cutoff and handling-time semantics. Unknown constraints must remain unknown.
- **Matching:** Delete the 40% median rejection floor: it hides genuine bargains and depends on an already-correct sample. Flag unusual prices for confirmation. Match model, variant, condition and pack quantity first.
- **Alerts:** The draft’s all-time notification anchor suppresses later falls after rebounds; its €0.50/1% floor contradicts literal “any drop.” Define these behaviours explicitly.
- **Scope:** Defer generic CSS editors, unit-price parsing, elaborate charts, AI history commentary and headless browsers.
- **Security:** Random XML tags do not prevent prompt injection. Enforce schema validation and capabilities outside the model; reject private-network URLs, unsafe redirects and oversized responses.

## 2. Missing designs

### Ask AI: request → products → watches

1. **Search click authorizes discovery**, without creating watches. Parse the request into category, approximate budget, currency, attributes and destination. Treat “around €1,000” as a visible, editable interpretation.
2. **Without helper web search:** the one-shot helper can propose models and search terms, but cannot establish current availability or prices. The app uses separately configured discovery adapters—permitted vendor search/feed or a paid search API. With none available, show unverified model suggestions and browser-search links; accept pasted product URLs. Never invent URLs or prices.
3. **With shared web search enabled:** request bounded structured candidates with source URLs. The helper supplies candidates, never authoritative prices. No conversational tool loop is assumed.
4. **App verification:** fetch each candidate product page through the controlled fetcher. Confirm product identity, variant, condition, currency, availability and offer price. Only page-matched prices appear as “checked,” with timestamp and provenance; shipping remains separately known/unknown. Blocked or ambiguous pages show “Price unavailable.” Conflicting prices require review.
5. **Persistent results:** keep a `SearchSession` with query, interpreted constraints, candidates and scroll position. **Define watch** opens a dialog; saving returns to the same list with a “Watching” marker. Back leaves the list. Do not silently rerun discovery.

Minimal schema:

```text
SearchSession {
  id, query, constraints, discoveryMode, createdAt, products[]
}
ProductCandidate {
  id, title, brand?, model?, gtin?, variant?, condition,
  discoverySources[], offers[], verificationStatus, warnings[]
}
Offer {
  sellerKey, productUrl, finalUrl, checkedAt,
  itemAmount?, currency?, shippingAmount?, taxStatus,
  availability, deliveryEstimate?, paymentClaims[],
  identityEvidence, priceEvidence, verificationStatus
}
```

Use decimal strings or currency-aware minor units. Store evidence source/time, not large page dumps.

**Define watch** pre-fills confirmed identity and seed URLs, destination, currency, interpreted constraints, preferred-vendor mode and verified baseline. Default to 30 days, daily checks, ten sellers and a visible drop rule. Budget is not automatically an alert threshold. Creating a watch requires Save.

### Shop trust: evidence, not a verdict

Keep merchant identity separate from marketplace identity. Store each signal’s value, source, observation date, expiry and confidence.

Suggested **heuristic concern weights**, not fraud probabilities:

| Signal | Weight |
|---|---:|
| Exact-domain current authority/consumer warning | Override: prominent sourced warning |
| Safe Browsing match | Separate prominent security warning |
| RDAP age under 90 days | +10 |
| Invalid TLS | +15; stop normal fetch |
| Contact/Impressum not found where expected | +10 |
| Confirmed inconsistencies in contact details | +20 |
| Only irreversible prepayment observed | +20 |
| Credibly offered protected payment | −5 |
| Price substantially below several matched peers | +15 |
| Strong eBay feedback with substantial count | −10 |
| Poor eBay feedback with substantial count | +15 |
| User notes | 0 automatic weight |

Valid TLS and old domains prove little; give them no positive credit. RDAP unavailable means unknown. Privacy masking and cheap TLDs receive zero weight. Feedback requires count and context; payment badges alone earn no credit.

Show **“Insufficient evidence,” “Few observed concerns,” “Review advised,” or “Source warning.”** Internally, use 20 points for review, while inadequate coverage always stays insufficient. Display reasons and coverage rather than a public numeric trust score.

For Verbraucherzentrale/Watchlist Internet, start with manual lookup links and user-attached warning URLs. Automate only through permitted feeds/access; no invented public API or silent scraping dependency. Record exact-domain matches and dates, distinguish problematic-shop reports from fraud warnings, and never turn missing results into reassurance. [Fakeshop-Finder](https://www.verbraucherzentrale.de/fakeshopfinder-71560)

Use attributed wording: “Source X warns about this domain,” never an AI-generated “criminal shop.” Separate private notes from sourced reports. Safe Browsing detects security threats, not general merchant honesty; its free API is noncommercial and has usage/display conditions. [Google guidance](https://developers.google.com/safe-browsing/reference/Appropriate.Usage)

### Preferred vendors and notifications

Settings should hold ordered vendor identities/domains, enabled status, **prefer/only** mode and discovery capability. Apply preference before the seller cap; show incomplete coverage. Marketplace merchant identity still matters.

Amazon preference can provide browser-search links and accept ASINs/URLs, but cannot promise automatic prices. Affiliate API access is conditional, not a free consumer-price service. Offer a licensed paid connector later. [Amazon requirements](https://partnernet.amazon.de/creatorsapi/docs/en-us/onboarding/register-for-creators-api)

Persist alert events and delivery attempts. Notify through the active freedesktop server; Maprisma Notifier receives them when it owns that service. Keep history in-app. Actions require a live receiver; a departed oneshot cannot handle Snooze. [Notification specification](https://specifications.freedesktop.org/notification/latest-single/)

Define Snooze as **mute alerts while checking continues**, separate from Pause. Group drops per run; Open shows details, and Snooze identifies its affected watches. Unsupported actions fall back to in-app controls.

## 3. Smallest useful v1

1. Family shell, settings, SQLite, URL watches, JSON-LD preview, EUR/destination and explicit unknowns.
2. Timer, locking, history, drop events, notifications and tray lifecycle.
3. Shop notes, evidence panel, manual warning links and basic signals.
4. Ask AI sessions, verification and Define watch; use one working discovery adapter.
5. Preferred-vendor ordering/filtering, failure states and recovery.

## 4. Decisions required

- **Discovery cost:** recommend optional BYO paid search; otherwise model suggestions plus pasted URLs.
- **Initial coverage:** recommend Germany, EUR, new products and explicitly supported sources.
- **Unknown constraints:** recommend display flagged offers, but exclude them from constrained alerts.
- **Drop semantics:** recommend comparison with the previous successful eligible best; first check establishes baseline, with no hidden minimum.
- **Trust automation:** recommend explainable evidence and manual warning lookup first.
- **Background operation:** recommend checks during the logged-in session, no wake-from-sleep promise; Snooze mutes only.
- **Storage:** recommend SQLite state/history plus JSON preferences.