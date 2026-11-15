# Maprisma Price Watch: brief (Uwe, 2026-11-15)

A Flutter app of the Maprisma family (COSMIC, KDE, Hyprland; Arch/CachyOS Linux desktop) that
watches prices of products.

## What Uwe asked for

- Watch prices for products **in an area** (Europe, Germany, …) for a **definable period** (from/to,
  or "for 30 days") and **interval** (every hour, every 6 h, daily …).
- **After each run, a notification if the price dropped** (desktop notification; the family has
  Maprisma Notifier, a freedesktop notification centre).
- Extra parameters per watch: **delivery time** (e.g. at most 3 days), **payment methods** (e.g.
  PayPal), and a **limit of watched sellers/places per product** (default 10).
- **Ask AI** (the shared helper of every Maprisma app, chosen in Maprisma Settings › AI: Claude Code,
  Codex, local models …; one-shot, no tools by default, web search only when the shared setting
  allows it) and a **Settings page**.
- A **bar icon** (COSMIC applet, KDE/Hyprland SNI tray) that toggles the window.

## Family constraints (must)

- Flutter window app + a pure-Dart core package with a CLI (`packages/maprisma_price_watch_core`), like
  Maprisma Mail/Settings/Theme. Desktop colours/corners, Esc closes innermost first, window size
  remembered, Settings: Language (8 languages), Corners, F12 screenshot. Single instance; second
  start toggles.
- Background work keeps running when the window closes (a watch must run while the window is closed:
  a systemd user timer or a small daemon).
- AI only proposes; the app acts after a click. Untrusted web content is data, never instructions.
- Local first: data in `~/.config/maprisma-price-watch`, `~/.local/state/…`; no cloud account of our own.

## Research so far (2026-11-15, web)

- **No official public price-comparison API** for idealo or Geizhals (idealo's Partner Web Service is
  for merchants uploading their own offers). Third-party scrapers (Apify actors, PriceAPI) exist, paid.
  idealo's pages carry total price incl. shipping, delivery time, carrier; payment methods not exposed.
- **eBay Browse API** (`item_summary/search`): free developer key (application token), filters such as
  `deliveryCountry`, `price:[a..b],priceCurrency`, conditions; marketplaces EBAY_DE, EBAY_FR, … Delivery
  estimates and shipping costs are in item summaries/details.
- **Google Shopping**: no official consumer API (Merchant API is for merchants). Paid SERP APIs
  (SerpApi `gl=de` etc., ~$0.6–25 / 1000 requests).
- **Shop product pages**: most carry schema.org `Product`/`Offer` JSON-LD (price, priceCurrency,
  availability, shippingDetails with deliveryTime, acceptedPaymentMethod sometimes);
  changedetection.io's design: HTTP fetch first, headless browser fallback, JSON-LD → microdata →
  OpenGraph → CSS/text, then diff and notify.
- Keepa/camelcamelcamel: alerts on threshold price, % drop, or "lowest ever"; channels email/Telegram/app.
- Legal/etiquette: respect robots.txt and terms, low request rates, identify honestly, cache.

## Added by Uwe (2026-11-15, later)

- **Shops: notes, trust level, scam and criminal warnings.** Analyse and show per shop/seller: notes
  (the user's own and found ones), a trust level, and look for fraud/scam reports and warnings
  (e.g. fake-shop warnings by consumer centres, police/authority warnings, review sites).
- **Ask AI sets up a watch.** Prompt example: "Look for a nylon string guitar for around 1000 euro".
  The answer is a **list of products**, each with a **Define watch** button that opens a dialog for
  the extra parameters (area, period, interval, delivery time, payment methods, seller limit, drop rule).
- **The list stays** after a watch was defined, until the user goes back, so more watches can be
  defined for other products of the same list.
- **Preferred vendors in Settings** (e.g. Amazon, Thomann, MediaMarkt …): the user sets up shops to
  prefer (searched first, shown first, maybe "only these").

## Research on trust (2026-11-15)

- Verbraucherzentrale **Fakeshop-Finder** (traffic light; database of reported fake shops + whitelist;
  ~200,000 addresses/month); no public API found. Verbraucherzentrale Hamburg keeps a fake-shop list;
  **Watchlist Internet** (AT) publishes fake shops. Lists go stale quickly.
- Signals used by detectors: **domain age (RDAP, which replaced WHOIS for gTLDs in 2025)**, privacy-masked
  registrant, cheap TLDs (.shop/.store/.online), missing/odd contact data and Impressum, prices 70–90 %
  below market, only prepayment/bank transfer, no buyer protection; a labelled dataset (Mendeley,
  1140 shops) uses WHOIS, TLS certificate, Trustpilot/SiteJabber reviews, Tranco rank.
- Google Safe Browsing (free API key) flags phishing/malware URLs. Trustpilot's API needs a paid business
  plan; eBay gives seller feedback score and percentage.
