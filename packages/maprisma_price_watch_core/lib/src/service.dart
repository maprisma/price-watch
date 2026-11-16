/// Price Watch's work, shared by the CLI, the timer's `run --due` and the window: preview a
/// page, check watches (one sample per offer found, drops into alert events), exchange rates
/// once a day. Every check runs under the one runner lock, in a batch.
library;

import 'dart:async';
import 'dart:typed_data';

import 'domains.dart';
import 'drops.dart';
import 'extractor.dart';
import 'fetcher.dart';
import 'fx.dart';
import 'models.dart';
import 'runner_lock.dart';
import 'schedule.dart';
import 'shop_finder.dart';
import 'shop_lists.dart';
import 'store.dart';
import 'trust.dart';

/// Domains that don't want automated price checks: always link-only (shown, never fetched).
/// Exact domains; a host is one of them when it is the domain or a subdomain of it
/// ([hostUnder]), never by a prefix ("amazon.attacker.example" is not Amazon).
const builtinLinkOnly = <String>{
  'amazon.de',
  'amazon.com',
  'amazon.co.uk',
  'amazon.fr',
  'amazon.it',
  'amazon.es',
  'amazon.nl',
  'amazon.pl',
  'amazon.se',
  'amazon.com.be',
  'amazon.ca',
  'amazon.co.jp',
  'amazon.com.au',
  'amazon.at',
  'amazon.ie',
  'amazon.com.tr',
  'amazon.in',
  'amazon.com.mx',
  'amazon.com.br',
  'amazon.sg',
  'amazon.ae',
  'amazon.sa',
  'amazon.eg',
  'amzn.to',
  'amzn.eu',
  'amzn.com',
  'a.co',
};

/// Price comparison sites (their terms; not a shop's own page): link-only too, also when a
/// shop's page sends on to one.
const comparisonSites = <String>{
  'idealo.de',
  'idealo.at',
  'idealo.fr',
  'idealo.it',
  'idealo.es',
  'idealo.co.uk',
  'geizhals.de',
  'geizhals.at',
  'geizhals.eu',
  'skinflint.co.uk',
  'cenowarka.pl',
  'billiger.de',
  'guenstiger.de',
  'preisvergleich.de',
  'pricerunner.com',
  'pricerunner.se',
  'pricerunner.dk',
  'kelkoo.de',
  'kelkoo.fr',
  'kelkoo.co.uk',
  'kelkoo.it',
  'kelkoo.es',
  'kelkoo.nl',
  'ceneo.pl',
  'tweakers.net',
  'kieskeurig.nl',
  'beslist.nl',
  'ledenicheur.fr',
  'shopping.google.com',
  'shopping.google.de',
};

/// Whether [host] is [domain] or a subdomain of it (boundary-checked).
bool hostUnder(String host, String domain) {
  final h = host.toLowerCase().replaceAll(RegExp(r'\.$'), '');
  return h == domain || h.endsWith('.$domain');
}

bool hostInAny(String host, Iterable<String> domains) =>
    domains.any((d) => hostUnder(host, d));

bool linkOnlyHost(String host, VendorList? list, List<VendorList> all) {
  final h = host.toLowerCase();
  if (hostInAny(h, builtinLinkOnly) || hostInAny(h, comparisonSites))
    return true;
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
  void putPage(String url, CachedPage page) => store.putCachedPage(
    url,
    etag: page.etag,
    lastModified: page.lastModified,
    contentType: page.contentType,
    finalUrl: page.finalUrl,
    body: page.body,
    at: page.fetchedAt,
  );

  @override
  CachedRobots? robots(String host) {
    final r = store.robotsRow(host);
    if (r == null) return null;
    return CachedRobots(
      status: r['status'] as int,
      body: r['body'] as String,
      fetchedAt: DateTime.tryParse(r['fetched_at'] as String) ?? DateTime(2000),
    );
  }

  @override
  void putRobots(String host, CachedRobots robots) =>
      store.putRobots(host, robots.status, robots.body, robots.fetchedAt);
}

/// What a preview found on one page.
final class Preview {
  Preview({
    required this.url,
    this.finalUrl,
    this.extraction,
    this.error,
    this.errorMessage = '',
    this.linkOnly = false,
    this.truncated = false,
  });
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
  CheckReport({
    required this.watchId,
    required this.status,
    this.runId,
    this.offers = const [],
    this.samples = 0,
    this.best,
    this.drop,
    this.errors = 0,
    this.blocked = 0,
    this.error = '',
  });
  final int watchId;

  /// What went wrong when the check itself failed (not a page).
  final String error;

  /// The drop this check found (null: none, or the baseline).
  final AlertEvent? drop;

  /// Pages that failed, and pages robots.txt or a refused redirect kept us from.
  final int errors, blocked;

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
    'errors': errors,
    'blocked': blocked,
    'drop': drop?.toJson(),
    'best': best == null
        ? null
        : {
            'minor': best!.minor,
            'currency': best!.currency,
            'previous_minor': best!.previousMinor,
          },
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
  if (o.status != 'ok' || o.comparedMinor == null)
    return Eligibility(['no_price'], unknowns, false);
  // the shop says it doesn't deliver to the area: never counted, whatever the unknown handling
  if (o.ships == false) return Eligibility(['no_delivery'], unknowns, false);
  if (o.availability == 'out_of_stock' || o.availability == 'discontinued')
    violations.add('out_of_stock');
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
  final counted =
      violations.isEmpty &&
      !(w.unknownHandling == 'exclude' && unknowns.isNotEmpty);
  return Eligibility(violations, unknowns, counted);
}

final class PriceWatchCore {
  PriceWatchCore({
    required this.store,
    required this.fetcher,
    this.lockPath,
    DateTime Function()? clock,
    this.trust,
  }) : _clock = clock ?? DateTime.now;

  final PriceStore store;
  final Fetcher fetcher;

  /// Shop trust (step 3): after each watch's check its shops' signals are recomputed (null:
  /// not at all; tests of other parts).
  final ShopTrust? trust;

  /// The runner lock's file (null: no lock, tests).
  final String? lockPath;

  /// Find shops (null: a watch without pages is never searched for; tests of other parts). Set
  /// after construction: it reads pages through this core.
  ShopFinder? finder;
  final DateTime Function() _clock;

  /// Shop-list API for the app and CLI. Refresh uses refresh.lock, independently of checks.
  ShopListService get shopLists => ShopListService(this, clock: _clock);
  Map<String, Object?> shopList(int areaId, {Area? draft}) =>
      shopLists.shopList(areaId, draft: draft);
  void setShopSchedule(int areaId, String schedule) =>
      shopLists.setShopSchedule(areaId, schedule);
  void setShopUse(int areaId, String domain, String use) =>
      shopLists.setShopUse(areaId, domain, use);
  Future<Map<String, Object?>> refreshShops(
    int areaId, {
    void Function(int done, int total, String name)? progress,
    ShopRefreshCancel? cancel,
  }) => shopLists.refreshShops(areaId, progress: progress, cancel: cancel);
  Future<List<Map<String, Object?>>> refreshDue({
    void Function(int done, int total, String name)? progress,
    ShopRefreshCancel? cancel,
  }) => shopLists.refreshDue(progress: progress, cancel: cancel);

  // --- exchange rates -------------------------------------------------------------------

  /// Today's ECB rates: fetched at most once per local day; the stored newest day when the ECB
  /// can't be reached (its date says how old it is).
  Future<FxRates?> rates() async {
    final now = _clock();
    final today =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    if (store.meta('fx_fetched_on') != today) {
      try {
        final r = await fetcher.fetch(
          ecbDailyUrl,
          automated: false,
          maxBytes: 256 * 1024,
          accept: 'application/xml,text/xml;q=0.9',
          useCache: false,
        );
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
    if (linkOnlyHost(uri.host, null, store.vendorLists()))
      return Preview(url: '$uri', linkOnly: true);
    try {
      final r = await fetcher.fetch('$uri', automated: false);
      final x = extractProducts(r.text, base: r.url);
      return Preview(
        url: '$uri',
        finalUrl: '${r.url}',
        extraction: x,
        error: x.products.isEmpty ? 'no_product' : null,
        truncated: r.truncated,
      );
    } on FetchError catch (e) {
      return Preview(url: '$uri', error: e.code, errorMessage: e.message);
    }
  }

  // --- Ask AI's page reads (step 4) ---------------------------------------------------------

  /// Reads one product page for a search (search_service.dart): fetched politely ([automated]:
  /// robots.txt honoured; a pasted address is read as the user asked, like [preview]), the
  /// product found by the first of [identities] that the page confirms (GTIN, model, variant, as
  /// a watch's check does), its cheapest offer delivered to [area] in the area's currency. The
  /// offer's `watchId` is 0. [matched]: the index of the identity that matched, -1 for none.
  ///
  /// [allow] narrows which addresses may be read (also every redirect and a cached final
  /// address; a refused one is `blocked`, `redirect_refused`); [budget] bounds the fetch.
  Future<({Offer offer, int matched})> readProductPage(
    String url, {
    required List<Watch> identities,
    required Area area,
    required FxRates? fx,
    bool automated = true,
    bool Function(Uri uri)? allow,
    FetchBudget? budget,
    bool useCache = true,
  }) async {
    final at = _clock();
    final all = store.vendorLists();
    Uri uri;
    try {
      uri = checkUrl(url);
    } on FetchError catch (e) {
      return (
        offer: Offer(
          watchId: 0,
          url: url,
          domain: '',
          status: 'error',
          error: e.code,
          lastCheckedAt: at,
        ),
        matched: -1,
      );
    }
    final host = uri.host.toLowerCase();
    if (linkOnlyHost(host, null, all)) {
      return (
        offer: Offer(
          watchId: 0,
          url: url,
          domain: host,
          shopName: _shopName(host, null, all),
          status: 'link_only',
          linkOnly: true,
          lastCheckedAt: at,
        ),
        matched: -1,
      );
    }
    try {
      if (allow != null && !allow(uri))
        throw FetchError('redirect_refused', uri.host);
      final page = await fetcher.fetch(
        '$uri',
        automated: automated,
        budget: budget,
        useCache: useCache,
        allow: (u) =>
            !linkOnlyHost(u.host.toLowerCase(), null, all) &&
            (allow == null || allow(u)),
      );
      final finalHost = page.url.host.toLowerCase();
      var name = _shopName(finalHost, null, all);
      final x = extractProducts(page.text, base: page.url);
      if (x.siteName.isNotEmpty &&
          name == finalHost.replaceFirst(RegExp(r'^www\.'), ''))
        name = x.siteName;
      Offer? first;
      for (var i = 0; i < identities.length; i++) {
        final o = _offerFrom(
          identities[i],
          area,
          x,
          url: url,
          finalUrl: '${page.url}',
          host: finalHost,
          shopName: name,
          fx: fx,
          at: at,
        );
        first ??= o;
        if (o.status != 'mismatch') return (offer: o, matched: i);
      }
      return (
        offer:
            first ??
            Offer(
              watchId: 0,
              url: url,
              domain: finalHost,
              status: 'no_price',
              error: 'no_product',
              lastCheckedAt: at,
            ),
        matched: -1,
      );
    } on FetchError catch (e) {
      final blocked =
          e.code == 'robots_disallowed' || e.code == 'redirect_refused';
      return (
        offer: Offer(
          watchId: 0,
          url: url,
          domain: host,
          shopName: _shopName(host, null, all),
          status: blocked ? 'blocked' : 'error',
          error: e.code,
          lastCheckedAt: at,
        ),
        matched: -1,
      );
    }
  }

  // --- checks ---------------------------------------------------------------------------

  /// The URLs a check of [w] visits, in order: with a vendor list in "only" mode just its
  /// shops'; with "prefer" its shops first (in the list's order); at most the seller limit.
  List<String> plannedUrls(Watch w) {
    final list = w.vendorListId == null
        ? null
        : store.vendorList(w.vendorListId!);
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
      if (list.mode == 'only')
        ordered = [
          for (final u in urls)
            if (list.vendorFor(Uri.tryParse(u)?.host ?? '') != null) u,
        ];
      final indexed = [
        for (var i = 0; i < ordered.length; i++) (i, ordered[i]),
      ];
      indexed.sort((a, b) {
        final r = rank(a.$2).compareTo(rank(b.$2));
        return r != 0 ? r : a.$1.compareTo(b.$1);
      });
      ordered = [for (final e in indexed) e.$2];
    }
    return ordered.take(w.sellerLimit).toList();
  }

  /// Checks [watchId] now (Check now): one batch of one watch under the runner lock. Another run
  /// holding the lock: status busy, nothing done.
  ///
  /// [prefetched]: pages read moments ago (a Quick watch's search, Find shops) by URL; their
  /// offers are taken as this check's instead of fetching the pages again.
  Future<CheckReport> check(
    int watchId, {
    String trigger = 'manual',
    Map<String, Offer> prefetched = const {},
  }) async {
    final w = store.watch(watchId);
    if (w == null) return CheckReport(watchId: watchId, status: 'not_found');
    final r = await runWatches(
      () => [watchId],
      trigger: trigger,
      still: (_, _) => true,
      prefetched: prefetched,
    );
    if (r.status == 'busy')
      return CheckReport(watchId: watchId, status: 'busy');
    return r.reports.firstOrNull ??
        CheckReport(watchId: watchId, status: 'not_found');
  }

  /// Checks the watches [pick] names (asked for once the lock is held, so two runs never check
  /// the same due watch), one after the other, as one batch. Each watch is read again right
  /// before its check: deleted ones are skipped, and [still] decides again whether it is to be
  /// checked (pause, period, pages, due), so a change made in the window during a long batch
  /// counts. One watch's failure never stops the others. [onWatch]: a watch's check starts (the
  /// window shows it busy). Another run holding the lock: status busy, nothing written.
  Future<RunSummary> runWatches(
    List<int> Function() pick, {
    String trigger = 'manual',
    void Function(int watchId)? onWatch,
    required bool Function(Watch w, DateTime now) still,
    Map<String, Offer> prefetched = const {},
  }) async {
    final lock = lockPath == null ? null : RunnerLock.tryAcquire(lockPath!);
    if (lockPath != null && lock == null) return RunSummary.busy();
    try {
      return await _runLocked(
        pick,
        trigger: trigger,
        onWatch: onWatch,
        still: still,
        prefetched: prefetched,
      );
    } finally {
      lock?.release();
    }
  }

  /// [runWatches] with the runner lock already held.
  Future<RunSummary> _runLocked(
    List<int> Function() pick, {
    String trigger = 'manual',
    void Function(int watchId)? onWatch,
    required bool Function(Watch w, DateTime now) still,
    Map<String, Offer> prefetched = const {},
    bool discovery = false,
  }) async {
    {
      final ids = pick();
      if (ids.isEmpty) return RunSummary(status: 'empty');
      final batchId = store.startBatch(trigger: trigger, at: _clock());
      final reports = <CheckReport>[];
      try {
        for (final id in ids) {
          var w = store.watch(id);
          if (w == null) continue;
          // a watch without product pages looks for shops first (at most once a day)
          final f = finder;
          if (f != null && f.job == null && f.autoDue(w, _clock())) {
            onWatch?.call(id);
            try {
              await f.findAndAdd(
                id,
                trigger: trigger == 'timer' ? 'timer' : 'auto',
              );
            } on Object {
              // the check goes on without pages (and says so)
            }
            w = store.watch(id);
            if (w == null) continue;
          }
          if (!still(w, _clock())) continue;
          onWatch?.call(id);
          try {
            reports.add(
              await _check(
                w,
                trigger,
                batchId,
                prefetched: prefetched,
                discovery: discovery,
              ),
            );
          } on Object catch (e) {
            // the run row is closed as failed by _check; the batch goes on
            reports.add(
              CheckReport(watchId: id, status: 'failed', error: '$e'),
            );
          }
        }
      } finally {
        if (reports.isEmpty) {
          // every picked watch went away or stopped being due meanwhile: no batch to show
          store.removeBatch(batchId);
        } else {
          final checked = reports.where((r) => r.status != 'deleted').toList();
          final failed = checked.where((r) => r.status == 'failed').length;
          final status = checked.isEmpty || failed == checked.length
              ? 'failed'
              : (failed == 0 && checked.every((r) => r.status == 'ok')
                    ? 'ok'
                    : 'partial');
          store.finishBatch(
            batchId,
            status,
            watches: checked.length,
            drops: reports.where((r) => r.drop != null).length,
            errors: reports.fold<int>(0, (n, r) => n + r.errors),
            blocked: reports.fold<int>(0, (n, r) => n + r.blocked),
            at: _clock(),
          );
        }
      }
      if (reports.isEmpty) return RunSummary(status: 'empty');
      return RunSummary(
        status: store.batch(batchId)!.status,
        batchId: batchId,
        reports: reports,
      );
    }
  }

  /// Find shops now (the window's button, the CLI's `find-shops`): under the runner lock, the
  /// watch's shops searched and the confirmed pages added; with [thenCheck] and pages added the
  /// watch is checked at once in the same lock. Another run holding the lock: null (busy).
  ///
  /// [reuse]: the check takes the offers Find shops just read on the pages it added instead of
  /// fetching them again (a Quick watch).
  ///
  /// [discovery]: the watch was made moments ago (a Quick watch) and the shops found now are part
  /// of its start: with "any drop" a cheaper new shop is no drop (this check is the baseline with
  /// all the shops); a target or percent rule it meets still alerts.
  Future<({ShopFindResult result, CheckReport? check})?> findShops(
    int watchId, {
    String trigger = 'manual',
    bool thenCheck = true,
    bool reuse = false,
    Map<String, Offer> prefetched = const {},
    bool discovery = false,
  }) async {
    final f = finder;
    if (f == null) throw StateError('no shop finder');
    if (store.watch(watchId) == null)
      throw StoreError('not_found', 'watch $watchId');
    final lock = lockPath == null ? null : RunnerLock.tryAcquire(lockPath!);
    if (lockPath != null && lock == null) return null;
    try {
      final r = await f.findAndAdd(watchId, trigger: trigger);
      CheckReport? report;
      if (thenCheck && r.added > 0 && store.watch(watchId) != null) {
        final pre = {
          ...prefetched,
          if (reuse)
            for (final p in r.pages)
              if (p.added && p.offer != null) p.url: p.offer!,
        };
        final s = await _runLocked(
          () => [watchId],
          trigger: trigger,
          still: (_, _) => true,
          prefetched: pre,
          discovery: discovery,
        );
        report = s.reports.firstOrNull;
      }
      return (result: r, check: report);
    } finally {
      lock?.release();
    }
  }

  /// The timer's tick: every watch that is due now (schedule.dart), each checked once.
  /// A watch without pages that is due to look for shops ([ShopFinder.autoDue]) comes along,
  /// one per tick (Find shops is bounded by its own time cap).
  Future<RunSummary> runDue({String trigger = 'timer'}) async {
    final result = await runWatches(
      () {
        final all = store.watches();
        final now = _clock();
        final f = finder;
        final searching = f == null
            ? null
            : all.where((w) => f.autoDue(w, now)).firstOrNull;
        return [for (final w in dueWatches(all, now)) w.id, ?searching?.id];
      },
      trigger: trigger,
      still: isDue,
    );
    if (result.status != 'busy') await refreshDue();
    return result;
  }

  String _shopName(String host, VendorList? list, List<VendorList> all) =>
      list?.vendorFor(host)?.name ??
      all.map((l) => l.vendorFor(host)?.name).nonNulls.firstOrNull ??
      host.replaceFirst(RegExp(r'^www\.'), '');

  /// Whether a check of a watch with [list] may read [uri] (also every redirect target): never
  /// a link-only shop, and with a list in "only" mode only its shops.
  bool _mayRead(Uri uri, VendorList? list, List<VendorList> all) {
    final host = uri.host.toLowerCase();
    if (linkOnlyHost(host, list, all)) return false;
    if (list != null && list.mode == 'only' && list.vendorFor(host) == null)
      return false;
    return true;
  }

  Future<CheckReport> _check(
    Watch w,
    String trigger,
    int? batchId, {
    Map<String, Offer> prefetched = const {},
    bool discovery = false,
  }) async {
    final area = store.area(w.areaId)!;
    final list = w.vendorListId == null
        ? null
        : store.vendorList(w.vendorListId!);
    final allLists = store.vendorLists();
    // the watch may have gone since it was read: then no run row (its foreign key would fail)
    final started = store.transaction(
      () => store.watch(w.id) == null
          ? null
          : store.startRun(
              w.id,
              trigger: trigger,
              at: _clock(),
              batchId: batchId,
            ),
    );
    if (started == null) return CheckReport(watchId: w.id, status: 'deleted');
    final runId = started;
    var finished = false;
    var samples = 0, failed = 0, blocked = 0;
    // The run row is closed on every way out: done, the watch deleted meanwhile, or an error.
    void finish(String status, String note) {
      if (finished) return;
      finished = true;
      store.finishRun(
        runId,
        status,
        note: note,
        at: _clock(),
        errors: failed - blocked,
        blocked: blocked,
      );
    }

    try {
      final fx = await rates();
      final urls = plannedUrls(w);
      for (final url in urls) {
        final uri = Uri.parse(url);
        final host = uri.host.toLowerCase();
        final shopName = _shopName(host, list, allLists);
        final at = _clock();
        Offer offer;
        final pre = prefetched[url];
        if (pre != null &&
            reusableOffer(pre) &&
            _mayRead(
              Uri.parse(pre.finalUrl.isEmpty ? pre.url : pre.finalUrl),
              list,
              allLists,
            )) {
          // read moments ago (the same identity and area): taken as it is, not fetched again
          offer = offerForWatch(pre, w.id, url);
        } else if (linkOnlyHost(host, list, allLists)) {
          offer = Offer(
            watchId: w.id,
            url: url,
            domain: host,
            shopName: shopName,
            status: 'link_only',
            linkOnly: true,
            lastCheckedAt: at,
          );
        } else {
          try {
            final page = await fetcher.fetch(
              url,
              automated: true,
              allow: (u) => _mayRead(u, list, allLists),
            );
            // the offer belongs to the shop the page came from, after redirects
            final finalHost = page.url.host.toLowerCase();
            var name = _shopName(finalHost, list, allLists);
            final x = extractProducts(page.text, base: page.url);
            if (x.siteName.isNotEmpty &&
                name == finalHost.replaceFirst(RegExp(r'^www\.'), ''))
              name = x.siteName;
            offer = _offerFrom(
              w,
              area,
              x,
              url: url,
              finalUrl: '${page.url}',
              host: finalHost,
              shopName: name,
              fx: fx,
              at: at,
            );
          } on FetchError catch (e) {
            failed++;
            if (e.code == 'robots_disallowed' || e.code == 'redirect_refused')
              blocked++;
            offer = Offer(
              watchId: w.id,
              url: url,
              domain: host,
              shopName: shopName,
              status:
                  e.code == 'robots_disallowed' || e.code == 'redirect_refused'
                  ? 'blocked'
                  : (e.code == 'http_status' &&
                            (e.status == 404 || e.status == 410)
                        ? 'gone'
                        : 'error'),
              error: e.code,
              lastCheckedAt: at,
            );
          }
        }
        // the watch may have been deleted while the page loaded: then nothing is written
        final kept = store.transaction(() {
          if (store.watch(w.id) == null) return false;
          final id = store.upsertOffer(offer);
          // the offer's shop: its registrable domain, or a seller of its own on a marketplace
          final (domain, sellerId) = shopIdentity(offer.domain, offer.sellerId);
          if (domain.isNotEmpty) {
            final name = sellerId.isNotEmpty
                ? offer.seller
                : PriceStore.offerShopName(offer.shopName, offer.domain, '');
            store.linkOffer(
              id,
              store
                  .ensureShop(domain, seller: sellerId, name: name, now: at)
                  .id,
            );
          }
          final why = switch (offer.status) {
            'gone' => 'gone',
            'mismatch' => 'other_product',
            'no_price' when offer.error == 'no_product' => 'failing',
            'error' => 'failing',
            'blocked' => 'failing',
            _ => null,
          };
          if (store.recordPageCheck(w.id, url, why))
            store.removeSeedUrl(w.id, url, why: why!, at: at);
          if (offer.priceMinor != null && offer.currency != null) {
            store.addSample(
              PriceSample(
                offerId: id,
                watchId: w.id,
                runId: runId,
                at: at,
                priceMinor: offer.priceMinor!,
                currency: offer.currency!,
                shippingMinor: offer.shippingMinor,
                comparedMinor: offer.comparedMinor,
                comparedCurrency: offer.comparedCurrency,
                fxRate: offer.currency == area.currency
                    ? 1
                    : fx?.rate(offer.currency!, area.currency),
                fxDate: offer.currency == area.currency ? null : offer.fxDate,
                availability: offer.availability,
                eligible: eligibility(offer, w).counted,
                alertable: alertable(offer, w),
                evidence: true,
                deliveryMaxDays: offer.deliveryMaxDays,
                paymentMethods: offer.paymentMethods,
                ships: offer.ships,
                aggregate: offer.aggregate,
              ),
            );
            samples++;
          }
          return true;
        });
        if (!kept) {
          finish('deleted', 'the watch was deleted during the check');
          return CheckReport(watchId: w.id, status: 'deleted', runId: runId);
        }
      }
      final status = urls.isEmpty
          ? 'failed'
          : (failed == 0
                ? 'ok'
                : (failed == urls.length ? 'failed' : 'partial'));
      final drop = store.transaction(() {
        final current = store.watch(w.id);
        if (current == null) return null;
        store.pruneOffers(w.id, current.seedUrls);
        store.setLastCheck(w.id, _clock(), status);
        finish(status, '$samples samples, $failed failed');
        // a Quick watch's first shops with "any drop": the baseline, decided here so the run,
        // the batch and the alerts agree
        if (status == 'failed' || discovery && current.dropRule.kind == 'any')
          return null;
        return _drop(current, runId, batchId, fx);
      });
      finish(status, '$samples samples, $failed failed');
      // the shops' evidence: never lets the check fail
      if (trust != null && store.watch(w.id) != null) {
        try {
          await trust!.afterCheck(w.id);
        } on Object {
          // a signal that couldn't be found stays as it was
        }
      }
      return CheckReport(
        watchId: w.id,
        status: status,
        runId: runId,
        offers: store.offers(w.id),
        samples: samples,
        best: store.bestPrice(w.id),
        drop: drop,
        errors: failed - blocked,
        blocked: blocked,
      );
    } catch (e) {
      finish('failed', 'error: $e');
      rethrow;
    }
  }

  /// After a successful check: its best alertable price against the previous successful
  /// check's, by the watch's rule; a drop becomes an alert event (muted while snoozed or with
  /// the watch's alerts off — read again here, at commit time, so a change made during the
  /// check counts: kept and shown, but no notification).
  ///
  /// Exchange rates: the earlier best is taken as its shop asked for it and converted at
  /// today's rate, so both sides are compared at one rate. A change that only comes from the
  /// rate is not a drop; an earlier price that can't be converted today starts a new baseline.
  AlertEvent? _drop(Watch w, int runId, int? batchId, FxRates? fx) {
    final now = store.alertBest(runId);
    if (now == null) return null;
    final before = store.previousAlertBest(w.id, runId);
    int? old;
    // another area currency (the area changed): this check is the new baseline
    if (before != null && before.comparedCurrency == now.comparedCurrency) {
      old = before.shopCurrency == now.comparedCurrency
          ? before.shopTotal
          : fx?.convert(
              before.shopTotal,
              before.shopCurrency,
              now.comparedCurrency,
            );
    }
    if (decideDrop(w.dropRule, oldMinor: old, newMinor: now.compared) !=
        DropOutcome.drop)
      return null;
    final offer = store
        .offers(w.id)
        .where((o) => o.id == now.offerId)
        .firstOrNull;
    final at = _clock();
    return store.addAlert(
      AlertEvent(
        watchId: w.id,
        runId: runId,
        batchId: batchId,
        at: at,
        oldMinor: old,
        newMinor: now.compared,
        currency: now.comparedCurrency,
        offerId: now.offerId,
        shop: offer == null
            ? ''
            : (offer.shopName.isEmpty ? offer.domain : offer.shopName),
        url: offer == null
            ? ''
            : (offer.finalUrl.isEmpty ? offer.url : offer.finalUrl),
        rule: w.dropRule.kind,
        muted: w.snoozed(at) || !w.notify,
      ),
    );
  }

  /// The watch's product on the page (identity: GTIN, model, variant; else `mismatch`), and of
  /// its offers the cheapest eligible one by delivered price in the area's currency (item +
  /// the cheapest shipping option that reaches the area, each option converted first).
  Offer _offerFrom(
    Watch w,
    Area area,
    Extraction x, {
    required String url,
    required String finalUrl,
    required String host,
    required String shopName,
    required FxRates? fx,
    required DateTime at,
  }) {
    Offer bare(String status, String error, {ExtractedProduct? p}) => Offer(
      watchId: w.id,
      url: url,
      finalUrl: finalUrl,
      domain: host,
      shopName: shopName,
      title: p?.name ?? '',
      image: p?.image ?? '',
      gtin: p?.gtin ?? '',
      mpn: p?.mpn ?? '',
      sku: p?.sku ?? '',
      brand: p?.brand ?? '',
      status: status,
      error: error,
      lastCheckedAt: at,
    );
    if (x.products.isEmpty) return bare('no_price', 'no_product');
    final product = x.product(gtin: w.gtin, model: w.model, variant: w.variant);
    if (product == null)
      return bare('mismatch', 'mismatch', p: x.products.first);
    final candidates = <Offer>[
      for (final o in product.offers)
        if (o.priceMinor != null &&
            o.currency != null &&
            (w.condition == 'any' ||
                o.condition == null ||
                o.condition == w.condition))
          _candidate(
            w,
            area,
            product,
            o,
            url: url,
            finalUrl: finalUrl,
            host: host,
            shopName: shopName,
            fx: fx,
            at: at,
          ),
    ];
    if (candidates.isEmpty) return bare('no_price', 'no_price', p: product);
    // an AggregateOffer's lowPrice (maybe another variant) only when there is no real offer
    if (candidates.any((c) => !c.aggregate))
      candidates.removeWhere((c) => c.aggregate);
    // counted ones first, then priced ones, each by delivered price
    int rank(Offer o) =>
        eligibility(o, w).counted ? 0 : (o.comparedMinor != null ? 1 : 2);
    candidates.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return (a.comparedMinor ?? 0).compareTo(b.comparedMinor ?? 0);
    });
    return candidates.first;
  }

  Offer _candidate(
    Watch w,
    Area area,
    ExtractedProduct product,
    ExtractedOffer o, {
    required String url,
    required String finalUrl,
    required String host,
    required String shopName,
    required FxRates? fx,
    required DateTime at,
  }) {
    // the marketplace's own identity of the seller, only from the structured data's seller
    // (@id/url on the marketplace, in its seller-URL form); never from links in the page's HTML
    // (descriptions, comments and scripts are the seller's), never a display name; none or
    // several different ones: unresolved
    final domain = registrableDomain(host);
    final sellerId = sellerIdFrom(domain, o.sellerRefs) ?? '';
    final currency = o.currency!;
    // which options reach the area: one saying "does not ship" there rules the area out; when
    // every option names other countries only, it can't deliver here either
    final reaching = [
      for (final s in o.shipping)
        if (!s.doesNotShip && s.reaches(area.countries)) s,
    ];
    final priced = reaching
        .where((s) => s.rateMinor != null && s.currency != null)
        .toList();
    final refused = o.shipping.any(
      (s) => s.doesNotShip && s.reaches(area.countries),
    );
    bool? ships;
    if (refused) {
      // an explicit "does not ship" for the area wins over any general rate
      ships = false;
    } else if (reaching.isNotEmpty) {
      ships = true;
    } else if (o.shipping.isNotEmpty &&
        o.shipping.every((s) => s.countries.isNotEmpty || s.doesNotShip)) {
      ships = false;
    }
    // the cheapest reaching option, every rate in the offer's currency first
    int? shipping;
    ShippingOption? chosen;
    for (final s in reaching) {
      if (s.rateMinor == null || s.currency == null) continue;
      final inOffer = s.currency == currency
          ? s.rateMinor
          : fx?.convert(s.rateMinor!, s.currency!, currency);
      if (inOffer == null) continue;
      if (shipping == null || inOffer < shipping) {
        shipping = inOffer;
        chosen = s;
      }
    }
    final delivery = chosen ?? reaching.firstOrNull;
    // a known rate that can't be converted (no exchange rate) is not free shipping: the
    // delivered price is unknown then
    final unconvertible =
        ships != false && priced.isNotEmpty && shipping == null;
    final total = o.priceMinor! + (shipping ?? 0);
    final compared = unconvertible
        ? null
        : (currency == area.currency
              ? total
              : fx?.convert(total, currency, area.currency));
    return Offer(
      watchId: w.id,
      url: url,
      finalUrl: finalUrl,
      domain: host,
      shopName:
          o.seller.isNotEmpty &&
              shopName == host.replaceFirst(RegExp(r'^www\.'), '')
          ? o.seller
          : shopName,
      title: product.name,
      image: product.image,
      priceMinor: o.priceMinor,
      currency: currency,
      shippingMinor: ships == false ? null : shipping,
      deliveryMinDays: delivery?.deliveryMin,
      deliveryMaxDays: delivery?.deliveryMax,
      availability: o.availability,
      paymentMethods: o.paymentMethods,
      seller: o.seller,
      sellerId: sellerId,
      gtin: product.gtin,
      mpn: product.mpn,
      sku: product.sku,
      brand: product.brand,
      aggregate: o.aggregate,
      comparedMinor: compared,
      comparedCurrency: compared == null ? null : area.currency,
      fxDate: currency == area.currency ? null : fx?.date,
      lastCheckedAt: at,
      status: compared == null ? 'error' : 'ok',
      error: compared == null ? 'no_rate' : '',
      ships: ships,
    );
  }

  /// Check all now: every watch that is neither paused nor over (due or not), one batch.
  Future<RunSummary> checkAll({
    String trigger = 'manual',
    void Function(int watchId)? onWatch,
  }) {
    bool active(Watch w, DateTime now) =>
        !w.paused && w.started(now) && !w.ended(now) && w.seedUrls.isNotEmpty;
    // watches without pages come along when they are to look for shops (once a day)
    bool searching(Watch w, DateTime now) => finder?.autoDue(w, now) ?? false;
    return runWatches(
      () => [
        for (final w in store.watches())
          if (active(w, _clock()) || searching(w, _clock())) w.id,
      ],
      trigger: trigger,
      onWatch: onWatch,
      still: active,
    );
  }
}

/// Whether an offer read moments ago can stand for a check of the page: its product was read
/// (a price, no price, or no exchange rate yet), not a blocked or failed read.
bool reusableOffer(Offer o) =>
    o.status == 'ok' ||
    o.status == 'no_price' ||
    (o.status == 'error' && o.error == 'no_rate');

/// [o] as the offer of watch [watchId] for page [url] (the page as the watch names it).
Offer offerForWatch(Offer o, int watchId, String url) => Offer(
  watchId: watchId,
  url: url,
  domain: o.domain,
  shopName: o.shopName,
  title: o.title,
  image: o.image,
  priceMinor: o.priceMinor,
  currency: o.currency,
  shippingMinor: o.shippingMinor,
  deliveryMinDays: o.deliveryMinDays,
  deliveryMaxDays: o.deliveryMaxDays,
  availability: o.availability,
  paymentMethods: o.paymentMethods,
  seller: o.seller,
  gtin: o.gtin,
  mpn: o.mpn,
  sku: o.sku,
  brand: o.brand,
  aggregate: o.aggregate,
  comparedMinor: o.comparedMinor,
  comparedCurrency: o.comparedCurrency,
  fxDate: o.fxDate,
  lastCheckedAt: o.lastCheckedAt,
  status: o.status,
  error: o.error,
  linkOnly: o.linkOnly,
  ships: o.ships,
  finalUrl: o.finalUrl,
  sellerId: o.sellerId,
);

/// What a batch did.
final class RunSummary {
  RunSummary({required this.status, this.batchId, this.reports = const []});
  RunSummary.busy() : this(status: 'busy');

  /// ok · partial · failed · busy (another run holds the lock) · empty (nothing to check)
  final String status;
  final int? batchId;
  final List<CheckReport> reports;

  List<AlertEvent> get drops => [for (final r in reports) ?r.drop];

  Map<String, Object?> toJson() => {
    'status': status,
    'batch_id': batchId,
    'checked': reports.length,
    'drops': [for (final d in drops) d.toJson()],
    'errors': reports.fold<int>(0, (n, r) => n + r.errors),
    'blocked': reports.fold<int>(0, (n, r) => n + r.blocked),
    'watches': [
      for (final r in reports)
        {
          'watch_id': r.watchId,
          'status': r.status,
          'samples': r.samples,
          'drop': r.drop?.id,
        },
    ],
  };
}
