/// Price Watch's work, shared by the CLI and the window: preview a page, check a watch now
/// (one sample per offer found; scheduling, drops and notifications come in step 2), exchange
/// rates once a day.
library;

import 'dart:async';
import 'dart:typed_data';

import 'extractor.dart';
import 'fetcher.dart';
import 'fx.dart';
import 'models.dart';
import 'runner_lock.dart';
import 'store.dart';

/// Domains that don't want automated price checks: always link-only (shown, never fetched).
const builtinLinkOnly = <String>['amazon.'];

bool linkOnlyHost(String host, VendorList? list, List<VendorList> all) {
  final h = host.toLowerCase();
  if (builtinLinkOnly.any((d) => h.startsWith(d) || h.contains('.$d'))) return true;
  for (final l in [?list, ...all]) {
    final v = l.vendorFor(h);
    if (v != null && v.linkOnly) return true;
  }
  return false;
}

/// The page cache and robots.txt answers in the store.
final class StoreFetchCache implements FetchCache {
  StoreFetchCache(this.store);
  final PriceStore store;

  @override
  CachedPage? page(String url) {
    final r = store.cachedPageRow(url);
    if (r == null) return null;
    final body = r['body'];
    return CachedPage(
      etag: r['etag'] as String?,
      lastModified: r['last_modified'] as String?,
      contentType: r['content_type'] as String? ?? '',
      finalUrl: r['final_url'] as String? ?? url,
      body: body is Uint8List ? body : Uint8List.fromList(body as List<int>),
      fetchedAt: DateTime.tryParse(r['fetched_at'] as String) ?? DateTime(2000),
    );
  }

  @override
  void putPage(String url, CachedPage page) =>
      store.putCachedPage(url, etag: page.etag, lastModified: page.lastModified, contentType: page.contentType, finalUrl: page.finalUrl, body: page.body, at: page.fetchedAt);

  @override
  CachedRobots? robots(String host) {
    final r = store.robotsRow(host);
    if (r == null) return null;
    return CachedRobots(status: r['status'] as int, body: r['body'] as String, fetchedAt: DateTime.tryParse(r['fetched_at'] as String) ?? DateTime(2000));
  }

  @override
  void putRobots(String host, CachedRobots robots) => store.putRobots(host, robots.status, robots.body, robots.fetchedAt);
}

/// What a preview found on one page.
final class Preview {
  Preview({required this.url, this.finalUrl, this.extraction, this.error, this.errorMessage = '', this.linkOnly = false, this.truncated = false});
  final String url;
  final String? finalUrl;
  final Extraction? extraction;

  /// A [FetchError] code, or 'no_product' when the page has no product data.
  final String? error;
  final String errorMessage;
  final bool linkOnly, truncated;

  Map<String, Object?> toJson() => {
    'url': url,
    'final_url': finalUrl,
    'link_only': linkOnly,
    'truncated': truncated,
    if (error != null) 'error': error,
    if (errorMessage.isNotEmpty) 'message': errorMessage,
    if (extraction != null) ...extraction!.toJson(),
  };
}

/// A check's result.
final class CheckReport {
  CheckReport({required this.watchId, required this.status, this.runId, this.offers = const [], this.samples = 0, this.best});
  final int watchId;

  /// ok · partial (some pages failed) · failed · busy (another run holds the lock) · not_found
  final String status;
  final int? runId;
  final List<Offer> offers;
  final int samples;
  final BestPrice? best;

  Map<String, Object?> toJson() => {
    'watch_id': watchId,
    'status': status,
    'run_id': runId,
    'samples': samples,
    'best': best == null ? null : {'minor': best!.minor, 'currency': best!.currency, 'previous_minor': best!.previousMinor},
    'offers': [for (final o in offers) o.toJson()],
  };
}

/// Why an offer is (not) counted: unmet constraints and unknown required values.
final class Eligibility {
  Eligibility(this.violations, this.unknowns, this.counted);
  final List<String> violations, unknowns;
  final bool counted;
}

/// Whether [o] meets [w]'s constraints. Unknown shipping, delivery or payment follow the
/// watch's unknown handling: flag (counted, shown flagged), exclude, accept.
Eligibility eligibility(Offer o, Watch w) {
  final violations = <String>[], unknowns = <String>[];
  if (o.status != 'ok' || o.comparedMinor == null) return Eligibility(['no_price'], unknowns, false);
  if (o.availability == 'out_of_stock' || o.availability == 'discontinued') violations.add('out_of_stock');
  if (o.shippingMinor == null) unknowns.add('shipping');
  if (w.maxDeliveryDays != null) {
    final days = o.deliveryMaxDays;
    if (days == null) {
      unknowns.add('delivery');
    } else if (days > w.maxDeliveryDays!) {
      violations.add('delivery');
    }
  }
  if (w.paymentMethods.isNotEmpty) {
    final claimed = o.paymentMethods;
    if (claimed == null || claimed.isEmpty) {
      unknowns.add('payment');
    } else if (!claimed.any(w.paymentMethods.contains)) {
      violations.add('payment');
    }
  }
  if (o.aggregate) unknowns.add('variant');
  final counted = violations.isEmpty && !(w.unknownHandling == 'exclude' && unknowns.isNotEmpty);
  return Eligibility(violations, unknowns, counted);
}

final class PriceWatchCore {
  PriceWatchCore({required this.store, required this.fetcher, this.lockPath, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final PriceStore store;
  final Fetcher fetcher;

  /// The runner lock's file (null: no lock, tests).
  final String? lockPath;
  final DateTime Function() _clock;

  // --- exchange rates -------------------------------------------------------------------

  /// Today's ECB rates: fetched at most once per local day; the stored newest day when the ECB
  /// can't be reached (its date says how old it is).
  Future<FxRates?> rates() async {
    final now = _clock();
    final today = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    if (store.meta('fx_fetched_on') != today) {
      try {
        final r = await fetcher.fetch(ecbDailyUrl, automated: false, maxBytes: 256 * 1024, accept: 'application/xml,text/xml;q=0.9', useCache: false);
        final parsed = parseEcbDaily(r.text);
        if (parsed != null) {
          store.putRates(parsed.date, parsed.rates);
          store.setMeta('fx_fetched_on', today);
        }
      } on FetchError {
        // the stored rates stay
      }
    }
    final latest = store.latestRates();
    return latest == null ? null : FxRates(latest.$1, latest.$2);
  }

  // --- preview --------------------------------------------------------------------------

  /// Fetches [url] (as the user asked: robots.txt is not consulted) and reads its product data.
  Future<Preview> preview(String url) async {
    Uri uri;
    try {
      uri = checkUrl(url);
    } on FetchError catch (e) {
      return Preview(url: url, error: e.code, errorMessage: e.message);
    }
    if (linkOnlyHost(uri.host, null, store.vendorLists())) return Preview(url: '$uri', linkOnly: true);
    try {
      final r = await fetcher.fetch('$uri', automated: false);
      final x = extractProducts(r.text, base: r.url);
      return Preview(url: '$uri', finalUrl: '${r.url}', extraction: x, error: x.products.isEmpty ? 'no_product' : null, truncated: r.truncated);
    } on FetchError catch (e) {
      return Preview(url: '$uri', error: e.code, errorMessage: e.message);
    }
  }

  // --- checks ---------------------------------------------------------------------------

  /// The URLs a check of [w] visits, in order: with a vendor list in "only" mode just its
  /// shops'; with "prefer" its shops first (in the list's order); at most the seller limit.
  List<String> plannedUrls(Watch w) {
    final list = w.vendorListId == null ? null : store.vendorList(w.vendorListId!);
    final urls = <String>[];
    for (final u in w.seedUrls) {
      if (!urls.contains(u)) urls.add(u);
    }
    int rank(String u) {
      final host = Uri.tryParse(u)?.host ?? '';
      final v = list?.vendorFor(host);
      return v == null ? 1 << 20 : list!.vendors.indexOf(v);
    }

    var ordered = urls;
    if (list != null) {
      if (list.mode == 'only') ordered = [for (final u in urls) if (list.vendorFor(Uri.tryParse(u)?.host ?? '') != null) u];
      final indexed = [for (var i = 0; i < ordered.length; i++) (i, ordered[i])];
      indexed.sort((a, b) {
        final r = rank(a.$2).compareTo(rank(b.$2));
        return r != 0 ? r : a.$1.compareTo(b.$1);
      });
      ordered = [for (final e in indexed) e.$2];
    }
    return ordered.take(w.sellerLimit).toList();
  }

  /// Checks [watchId] now: every planned page fetched (robots.txt honoured), the offer kept,
  /// one sample per price found. Another run holding the lock: status busy, nothing done.
  Future<CheckReport> check(int watchId, {String trigger = 'manual'}) async {
    final w = store.watch(watchId);
    if (w == null) return CheckReport(watchId: watchId, status: 'not_found');
    final lock = lockPath == null ? null : RunnerLock.tryAcquire(lockPath!);
    if (lockPath != null && lock == null) return CheckReport(watchId: watchId, status: 'busy');
    try {
      return await _check(w, trigger);
    } finally {
      lock?.release();
    }
  }

  Future<CheckReport> _check(Watch w, String trigger) async {
    final area = store.area(w.areaId)!;
    final list = w.vendorListId == null ? null : store.vendorList(w.vendorListId!);
    final allLists = store.vendorLists();
    final runId = store.startRun(w.id, trigger: trigger, at: _clock());
    final fx = await rates();
    final urls = plannedUrls(w);
    var samples = 0, failed = 0;
    final offers = <Offer>[];
    for (final url in urls) {
      final uri = Uri.parse(url);
      final host = uri.host.toLowerCase();
      final shopName = list?.vendorFor(host)?.name ?? allLists.map((l) => l.vendorFor(host)?.name).nonNulls.firstOrNull ?? host.replaceFirst(RegExp(r'^www\.'), '');
      final at = _clock();
      if (linkOnlyHost(host, list, allLists)) {
        final o = Offer(watchId: w.id, url: url, domain: host, shopName: shopName, status: 'link_only', linkOnly: true, lastCheckedAt: at);
        store.upsertOffer(o);
        offers.add(o);
        continue;
      }
      Offer offer;
      try {
        final page = await fetcher.fetch(url, automated: true);
        final x = extractProducts(page.text, base: page.url);
        offer = _offerFrom(w, area, x, url: url, host: host, shopName: x.siteName.isNotEmpty && shopName == host.replaceFirst(RegExp(r'^www\.'), '') ? x.siteName : shopName, fx: fx, at: at);
      } on FetchError catch (e) {
        failed++;
        offer = Offer(watchId: w.id, url: url, domain: host, shopName: shopName, status: e.code == 'robots_disallowed' ? 'blocked' : 'error', error: e.code, lastCheckedAt: at);
      }
      store.transaction(() {
        final id = store.upsertOffer(offer);
        if (offer.priceMinor != null && offer.currency != null) {
          store.addSample(PriceSample(
            offerId: id,
            watchId: w.id,
            runId: runId,
            at: at,
            priceMinor: offer.priceMinor!,
            currency: offer.currency!,
            shippingMinor: offer.shippingMinor,
            comparedMinor: offer.comparedMinor,
            comparedCurrency: offer.comparedCurrency,
            fxRate: offer.currency == area.currency ? 1 : fx?.rate(offer.currency!, area.currency),
            fxDate: offer.currency == area.currency ? null : offer.fxDate,
            availability: offer.availability,
            eligible: eligibility(offer, w).counted,
          ));
          samples++;
        }
      });
      offers.add(offer);
    }
    store.pruneOffers(w.id, w.seedUrls);
    final status = urls.isEmpty ? 'failed' : (failed == 0 ? 'ok' : (failed == urls.length ? 'failed' : 'partial'));
    store.finishRun(runId, status, note: '$samples samples, $failed failed', at: _clock());
    store.setLastCheck(w.id, _clock(), status);
    return CheckReport(watchId: w.id, status: status, runId: runId, offers: store.offers(w.id), samples: samples, best: store.bestPrice(w.id));
  }

  Offer _offerFrom(Watch w, Area area, Extraction x, {required String url, required String host, required String shopName, required FxRates? fx, required DateTime at}) {
    final product = x.product(gtin: w.gtin);
    if (product == null) return Offer(watchId: w.id, url: url, domain: host, shopName: shopName, status: 'no_price', error: 'no_product', lastCheckedAt: at);
    final priced = [
      for (final o in product.offers)
        if (o.priceMinor != null && (w.condition == 'any' || o.condition == null || o.condition == w.condition)) o,
    ];
    // the cheapest real offer; an AggregateOffer's lowPrice only when there is nothing else
    priced.sort((a, b) {
      if (a.aggregate != b.aggregate) return a.aggregate ? 1 : -1;
      return a.priceMinor!.compareTo(b.priceMinor!);
    });
    final best = priced.firstOrNull;
    if (best == null) {
      return Offer(watchId: w.id, url: url, domain: host, shopName: shopName, title: product.name, image: product.image, gtin: product.gtin, mpn: product.mpn, sku: product.sku, brand: product.brand, status: 'no_price', error: 'no_price', lastCheckedAt: at);
    }
    // shipping to the area: the cheapest option that reaches one of its countries
    final reaching = [for (final s in best.shipping) if (s.reaches(area.countries)) s];
    ShippingOption? ship;
    for (final s in reaching) {
      if (s.rateMinor == null) continue;
      if (ship == null || s.rateMinor! < ship.rateMinor!) ship = s;
    }
    final delivery = ship ?? reaching.firstOrNull;
    int? shipping;
    if (ship != null) {
      shipping = ship.currency == best.currency ? ship.rateMinor : fx?.convert(ship.rateMinor!, ship.currency!, best.currency!);
    }
    final total = best.priceMinor! + (shipping ?? 0);
    final compared = fx == null && best.currency != area.currency ? null : (best.currency == area.currency ? total : fx!.convert(total, best.currency!, area.currency));
    return Offer(
      watchId: w.id,
      url: url,
      domain: host,
      shopName: best.seller.isNotEmpty && shopName == host.replaceFirst(RegExp(r'^www\.'), '') ? best.seller : shopName,
      title: product.name,
      image: product.image,
      priceMinor: best.priceMinor,
      currency: best.currency,
      shippingMinor: shipping,
      deliveryMinDays: delivery?.deliveryMin,
      deliveryMaxDays: delivery?.deliveryMax,
      availability: best.availability,
      paymentMethods: best.paymentMethods,
      seller: best.seller,
      gtin: product.gtin,
      mpn: product.mpn,
      sku: product.sku,
      brand: product.brand,
      aggregate: best.aggregate,
      comparedMinor: compared,
      comparedCurrency: compared == null ? null : area.currency,
      fxDate: best.currency == area.currency ? null : fx?.date,
      lastCheckedAt: at,
      status: compared == null ? 'error' : 'ok',
      error: compared == null ? 'no_rate' : '',
    );
  }

  /// Checks every watch that is neither paused nor over, one after the other.
  Future<List<CheckReport>> checkAll({String trigger = 'manual'}) async {
    final out = <CheckReport>[];
    final now = _clock();
    for (final w in store.watches()) {
      if (w.paused || w.ended(now) || !w.started(now)) continue;
      out.add(await check(w.id, trigger: trigger));
    }
    return out;
  }
}
