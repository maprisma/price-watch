Found **10 actionable issues**. Paths below are relative to `packages/maprisma_price_watch_core/lib/src/` unless stated otherwise.

1. **High — Incomplete suffix list merges unrelated shops.**  
   `domains.dart:45–53`: suffixes absent from the subset collapse independent tenants into one shop. For example, `alice.duckdns.org` and `bob.duckdns.org` both become `duckdns.org`, sharing notes, warnings and signals. Wildcard/exception PSL rules are also unsupported. Migration 4 permanently creates these incorrect links. **Fix:** use a complete, versioned PSL implementation supporting private suffixes, wildcards and exceptions; provide identity relinking for existing records.

2. **High — Marketplace display names are treated as seller identities.**  
   `domains.dart:73–85`: two sellers using the same display name receive the same key, while a seller changing its name loses its accumulated evidence. Additionally, names beginning with the marketplace name—such as `eBay Deals Independent`—collapse into the marketplace itself through `startsWith(first)`. This permits evidence contamination and mistaken identity. **Fix:** use marketplace-issued seller IDs or validated canonical seller-profile URLs; treat unavailable identity as unresolved. Recognize the marketplace operator by exact, explicit identity.

3. **High — Lookalike marketplace domains bypass network checks.**  
   `domains.dart:68`, `trust.dart:598`: any registrable domain beginning with `ebay.`, `amazon.`, etc. is considered that marketplace. An independently registered `ebay.shop` naming a seller therefore skips RDAP, Impressum **and Safe Browsing**. **Fix:** enumerate actual marketplace domains and validate seller identity against those platforms.

4. **High — Expired evidence remains authoritative indefinitely.**  
   `trust.dart:156–195`: `assess()` never checks `expiresAt`. With automatic lookups disabled or watches inactive, expired concerns, reassurance, coverage and Safe Browsing matches continue determining badges and notifications. A formerly young domain can remain concerning forever; stale reassuring evidence can keep a shop green. **Fix:** pass an assessment clock, exclude expired signals from current weights/coverage, and display them separately as stale evidence.

5. **Medium — Claimed protected payments lower concerns without credibility.**  
   `trust.dart:475–495`: any extracted `paypal`, `card` or `invoice` claim earns −5, despite low confidence. A shop with a young domain and missing Impressum falls from 20 to 15 points merely by adding a PayPal claim to JSON-LD. The research requires *credibly offered* protection. **Fix:** retain ordinary merchant claims as descriptive evidence with zero credit; require stronger provenance before applying reassurance.

6. **Medium — Three offers are mistaken for three independent peers.**  
   `trust.dart:509–515`: the peer count measures offer rows, without deduplicating their shops/domains. Three URLs from one expensive competitor satisfy the “several matched shops” threshold and can unfairly flag another merchant. **Fix:** group matched offers by independent shop identity and use one representative comparable price per peer.

7. **Medium — Impressum redirects can borrow another site’s contact details.**  
   `trust.dart:666,687–688`: initial links are checked for domain membership, but fetching supplies no `allow` callback. A home or legal page redirecting to an unrelated public site can yield its address and mark the original shop’s Impressum `ok`. Private-address checks still apply, so this is an evidence-attribution flaw rather than a demonstrated private-network SSRF bypass. **Fix:** enforce permitted shop origins on every redirect and validate the final evidence origin.

8. **Medium — An unread legal page can still produce a concern.**  
   `trust.dart:689–696`: uncertainty is preserved only when **all** legal links fail. If `/impressum` is robots-blocked but `/contact` loads without a postal address, the shop receives +10 although the actual Impressum was never read. **Fix:** return unknown when an unread relevant page could contain the missing evidence; preserve the specific robots/network reason.

9. **Medium — Invalid TLS is usually hidden by the robots lookup.**  
   `fetcher.dart:355–362`, `trust.dart:670–677`: a certificate failure fetching `/robots.txt` becomes cached status `0`, then `robots_disallowed`. `_impressum()` consequently never sees the TLS error needed to create its +15 signal. An invalid-certificate shop is shown better than its evidence warrants. **Fix:** propagate typed TLS failures through robots handling and record the TLS concern independently.

10. **Medium — Missing CLI note text silently deletes existing notes.**  
    `cli.dart:374–376`: `shops note example.de` joins an empty argument list into `''` and clears the note successfully. This makes an incomplete command destructive, despite documenting explicit `''` as the clearing operation. **Fix:** require a text argument, preserving explicitly supplied empty strings; reject omission with a usage error.

Read-only source review; no files modified or tests run. I found no additional concrete migration-4 SQL/data-preservation defect, RDAP disclosure defect, API-key leak, or unattributed fraud verdict in the inspected paths.