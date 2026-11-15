# Maprisma Price Watch: plan

The five steps of [proposal.md](proposal.md) ("Steps"), each usable on its own. What is built is
described in [architecture.md](architecture.md).

| # | Step | State |
|---|---|---|
| 1 | Family shell, settings, SQLite, URL watches with the JSON-LD preview, areas (EUR + destination, America, Japan; ECB rates), unknowns; vendor lists, parameter sets, pin a vendor, three-part window, appearance | **done** (main, 7be710c; two Codex reviews) |
| 2 | Timer, lock, history, drop events, notifications, bar icon | **done on branch `step-2`** (Codex review: [codex-review-step2.md](research/codex-review-step2.md), 9 findings fixed), not installed |
| 3 | Shop notes, evidence panel, lookup links, basic signals (RDAP, Safe Browsing, prepayment, price outlier) | **done on branch `step-3`** (Codex review: [codex-review-step3.md](research/codex-review-step3.md), 10 findings fixed; round 2: 4 more fixed), not installed |
| 4 | Ask AI search sessions with page verification and Define watch (the list stays) | **done on branch `step-4`** (fake helper and fake shops in tests; the real end-to-end run is still to do: web search is off on this PC), not installed |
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

