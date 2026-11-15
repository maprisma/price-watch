Read-only review of `18c665e`. Static analysis only: Dart is unavailable. Core paths below are relative to `packages/maprisma_price_watch_core/lib/src/`.

1. **Not fixed fully — identity.** `extractor.dart:122` returns immediately on matching GTIN, ignoring conflicting model/variant constraints. At `:142`, model substring matching also accepts “C40” within “C40II”. The first-priced-product fallback is removed.

2. **Fixed — offer selection.** `service.dart:365–383` constructs candidates, evaluates eligibility, and compares delivered prices in the area currency before selecting.

3. **Not fixed fully — prohibited shipping.** `service.dart:393–396` ignores a matching `doesNotShip` exclusion whenever another positive option reaches the area. A generic worldwide rate plus an explicit Germany exclusion still counts for Germany. Other-country-only options are correctly excluded.

4. **Fixed — exponential robots matching.** `robots.dart:57`, `:143` replace regex matching with bounded wildcard matching. It is quadratic worst-case, despite documentation calling it linear, but removes exponential backtracking.

5. **Fixed — percent encoding.** `robots.dart:59`, `:84`, `:116` normalize both rules and paths, decoding unreserved escapes while preserving reserved ones.

6. **Fixed — partial amounts.** `money.dart:64` anchors validation to the complete amount, rejecting the reported exponents, ranges and trailing words.

7. **Not fixed fully — shipping currencies.** `service.dart:405` converts before comparing, but `:406` silently drops unconvertible rates. If none convert, `:413` substitutes zero shipping; default `flag` handling can count this incomplete total. Missing-rate handling remains inadequate.

8. **Not fixed fully — redirect policy.** `fetcher.dart:236` checks live redirects, but `:240–241` returns a cached final URL without checking its current policy. Cache an allowed A→B response, remove B from the vendor list, then receive A’s 304: B’s cached price still counts.

9. **Fixed — migration race.** `store.dart:243–250` reads the version inside the immediate transaction; `:220–234` retries busy opens.

10. **Fixed — deletion during fetch.** `service.dart:302–327` rechecks existence transactionally before persistence; `:338–340` closes runs on exceptions.

11. **Not fixed fully — target validation.** Save disabling works, but `flutter_app/lib/watch_dialog.dart:527` synchronizes only when the rule value differs. Enter invalid text, then apply a parameter set containing the previous valid rule: `:195` enables Save while the invalid text remains displayed.

12. **Fixed — existing-file permissions.** `store.dart:200–209` enforces ownership/type/private modes on each open, including existing sidecars; `permissions.dart:70–74` checks chmod results.

**New regressions introduced:**

- **High — aggregate prices displace concrete offers.** `service.dart:379–381`: aggregate status now breaks only equal-price ties. A product containing a standalone €50 AggregateOffer and a concrete €90 offer selects €50, potentially recording another variant’s minimum. Previously concrete offers took precedence.

- **Medium — long-path robots bypass.** `robots.dart:86` truncates paths before matching. With `Disallow: /*private$`, a URL longer than 4096 characters ending in `private` is now allowed because its prohibited suffix is discarded. Previously the complete path was matched.