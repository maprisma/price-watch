Reviewed `a456556` read-only. No files changed or tests run. Paths below are relative to `packages/maprisma_price_watch_core/lib/src/`, unless stated otherwise.

1. **Fixed:** Complete, versioned PSL replaces the subset; wildcard and exception matching is implemented, and migration 5 relinks records (`domains.dart:11–36`, `store.dart:422–442`). IDN limitation below.
2. **Not fully fixed:** Display names no longer determine identity, but arbitrary page links still count as marketplace-issued seller identity (`domains.dart:100–108`, `service.dart:533`). Spoofing remains possible.
3. **Fixed:** Marketplace recognition uses an explicit domain set; `ebay.shop` receives ordinary shop checks (`domains.dart:43–54`).
4. **Fixed:** Expired scored signals and Safe Browsing matches are excluded from current assessment and displayed separately (`trust.dart:194–202`; `flutter_app/lib/trust_widgets.dart:205–211`).
5. **Fixed:** Payment claims receive no negative points; protected-payment claims are descriptive (`trust.dart:36–42,503–507`).
6. **Fixed:** Peer offers are grouped by shop, with one lowest price per shop (`trust.dart:527–545`).
7. **Fixed:** Home/legal fetches enforce domain membership through redirects and check final origins (`trust.dart:696–728`).
8. **Fixed:** An unread legal page yields unknown when no complete contact evidence was found (`trust.dart:730–736`).
9. **Fixed:** Transport TLS errors receive a typed code and propagate through robots handling (`fetcher.dart:299–301,362`); home/robots failures produce TLS concerns (`trust.dart:708–715`).
10. **Fixed:** Missing note text raises a usage error; an explicit empty argument still clears (`cli.dart:374–378`).

**New defects / remaining gaps in the fixes**

- **High — Seller identity can be spoofed through page content.** `domains.dart:102–107` scans raw HTML, including comments, script strings and seller-controlled descriptions. With no structured seller reference, `<!-- href="/usr/victim" -->` becomes the offer’s seller identity through `service.dart:533`. Checking that the URL belongs to eBay proves the link’s destination, not the listing’s seller. This can attach an attacker’s offers/payment evidence to another seller’s shop. Use platform-owned seller metadata or a validated seller component.

- **Medium — Ambiguous structured sellers incorrectly fall back to HTML.** `service.dart:533`: `sellerIdFrom()` returns null both for absent identity and multiple conflicting identities (`domains.dart:95`). Two structured seller IDs plus one unrelated profile link therefore resolve to that link rather than remaining unresolved.

- **Medium — Migration can misattribute historical notes/warnings.** `store.dart:452–458` infers ownership solely from surviving links. If legacy `duckdns.org` previously represented Alice and Bob, Bob’s offer was removed, and Bob’s warning remains, migration moves that warning to Alice because only Alice remains linked. One surviving destination does not establish historical evidence ownership. Preserve ambiguous legacy evidence for manual reassignment.

- **Medium — Mixed Unicode/punycode suffixes still merge tenants.** `domains.dart:26–33` does no IDNA normalization; `tools/update-psl:25–28` generates only wholly Unicode and wholly ASCII rule forms. For example, `alice.公司.xn--j6w193g` misses `公司.香港` and collapses to `公司.xn--j6w193g`, merging Alice and Bob. Normalize every label before matching and key creation. Ordinary wildcard/exception logic looks correct.

Migration 5 runs transactionally, retains ambiguous/orphan notes and warnings, and blocks seller-to-marketplace evidence transfer. I found no additional concrete deletion defect; deleting cached signals is explicit (`store.dart:444`).