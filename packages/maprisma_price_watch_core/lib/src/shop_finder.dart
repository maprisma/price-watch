/// Find shops: a watch without product pages gets them by itself. Each shop of the watch's
/// vendor list (or, without one, the starter shops of its area) is searched on its **own search
/// page** (a URL template; detected once from the shop's home page when it has none: a
/// schema.org SearchAction, an OpenSearch description or a GET search form), the product links
/// on the result page are read through the polite fetcher, and only pages whose product is the
/// watch's own by step 4's strict identity (its GTIN, or its model + variant) are **confirmed**
/// and added to the watch (up to its seller limit). Others are offered ("not confirmed").
/// With the shared helper's web search allowed (Maprisma Settings › AI), the helper proposes
/// pages too (search_service.dart `pagesFor`); they go through the same reading.
///
/// robots.txt is honoured for search pages, home pages and products (a shop that disallows its
/// search is skipped and named); link-only shops (Amazon …) and comparison sites are never read,
/// they become "search in the browser" links. Each shop one request at a time, spaced; an overall
/// time cap; Cancel.
library;

import 'dart:async';

import 'domains.dart';
import 'fetcher.dart';
import 'fx.dart';
import 'models.dart';
import 'search.dart';
import 'service.dart';
import 'shop_search.dart';
import 'shop_lists.dart';
import 'store.dart';

/// Pages the AI helper proposes for [w] in [area] within [timeout], or why it wasn't asked
/// (`reason`: off · no_web · no_helper · busy · failed · '').
typedef AiPages =
    Future<({List<String> urls, String reason})> Function(
      Watch w,
      Area area,
      Duration timeout,
    );

/// A search page not found on a home page is looked for again after this long.
const searchRecheck = Duration(days: 30);

/// Find shops runs by itself at most this often per watch.
const autoFindEvery = Duration(hours: 24);
const autoRefillEvery = Duration(days: 7);

/// What one shop's search did. [status]: found (a confirmed page) · maybe (only not confirmed
/// ones) · no_match (pages read, none the product) · no_results (no product links on the result
/// page) · no_search_page · robots (the shop asks not to be searched automatically) · link_only
/// · error ([error] the fetch code) · not_reached (time ran out) · cancelled.
final class ShopRun {
  ShopRun({
    required this.name,
    required this.domain,
    this.list = '',
    this.source = 'list',
    this.template = '',
    this.how = '',
    this.status = 'not_reached',
    this.error = '',
    this.query = '',
    this.links = 0,
  });
  final String name, domain, list;

  /// list (a vendor list) · starter · ai (proposed by the helper)
  final String source;
  String template, how, status, error, query;
  int links;

  Map<String, Object?> toJson() => {
    'name': name,
    'domain': domain,
    'list': list,
    'source': source,
    'template': template,
    'how': how,
    'status': status,
    'error': error,
    'query': query,
    'links': links,
  };

  static ShopRun fromJson(Map j) => ShopRun(
    name: '${j['name'] ?? ''}',
    domain: '${j['domain'] ?? ''}',
    list: '${j['list'] ?? ''}',
    source: '${j['source'] ?? 'list'}',
    template: '${j['template'] ?? ''}',
    how: '${j['how'] ?? ''}',
    status: '${j['status'] ?? ''}',
    error: '${j['error'] ?? ''}',
    query: '${j['query'] ?? ''}',
    links: j['links'] is int ? j['links'] as int : 0,
  );
}

/// One product page found. [status]: confirmed · not_confirmed ([reason]: gtin_differs ·
/// variant_unconfirmed · title_only · aggregate · no_price · no_rate) · mismatch · blocked · error.
final class FoundPage {
  FoundPage({
    required this.url,
    this.finalUrl = '',
    required this.domain,
    this.shop = '',
    required this.status,
    this.reason = '',
    this.title = '',
    this.gtin = '',
    this.mpn = '',
    this.image = '',
    this.priceMinor,
    this.currency,
    this.comparedMinor,
    this.comparedCurrency,
    this.source = 'shop',
    this.added = false,
    this.sellerId = '',
    this.offer,
  });
  final String url,
      finalUrl,
      domain,
      shop,
      status,
      reason,
      title,
      gtin,
      mpn,
      image;

  /// What the page said, as read (shipping, delivery, payment …; not stored with the result):
  /// a Quick watch copies it instead of reading the page again.
  final Offer? offer;

  /// The marketplace's own id of the seller ('' elsewhere): with the domain the shop's identity.
  final String sellerId;

  /// The shop this page belongs to (shops.dart's key: domain, or domain|seller on a marketplace).
  String get shopKeyOf {
    final host =
        Uri.tryParse(finalUrl.isEmpty ? url : finalUrl)?.host ?? domain;
    final (d, seller) = shopIdentity(host.isEmpty ? domain : host, sellerId);
    return shopKey(d, seller);
  }

  final int? priceMinor, comparedMinor;
  final String? currency, comparedCurrency;

  /// shop (its search page) · ai
  final String source;
  bool added;

  bool get confirmed => status == 'confirmed';
  bool get offered => status == 'not_confirmed';

  Map<String, Object?> toJson() => {
    'url': url,
    'final_url': finalUrl,
    'domain': domain,
    'shop': shop,
    'status': status,
    'reason': reason,
    'title': title,
    'gtin': gtin,
    'mpn': mpn,
    'image': image,
    'price_minor': priceMinor,
    'currency': currency,
    'compared_minor': comparedMinor,
    'compared_currency': comparedCurrency,
    'source': source,
    'added': added,
    'seller_id': sellerId,
  };

  static FoundPage fromJson(Map j) => FoundPage(
    url: '${j['url'] ?? ''}',
    finalUrl: '${j['final_url'] ?? ''}',
    domain: '${j['domain'] ?? ''}',
    shop: '${j['shop'] ?? ''}',
    status: '${j['status'] ?? ''}',
    reason: '${j['reason'] ?? ''}',
    title: '${j['title'] ?? ''}',
    gtin: '${j['gtin'] ?? ''}',
    mpn: '${j['mpn'] ?? ''}',
    image: '${j['image'] ?? ''}',
    priceMinor: j['price_minor'] as int?,
    currency: j['currency'] as String?,
    comparedMinor: j['compared_minor'] as int?,
    comparedCurrency: j['compared_currency'] as String?,
    source: '${j['source'] ?? 'shop'}',
    added: j['added'] == true,
    sellerId: '${j['seller_id'] ?? ''}',
  );
}

/// What a Find shops run did: what was searched, each shop, the pages, the AI's part, the
/// browser links, how many pages were added.
final class ShopFindResult {
  ShopFindResult({
    required this.watchId,
    required this.trigger,
    required this.startedAt,
    this.finishedAt,
    this.status = 'running',
    this.queries = const [],
    List<ShopRun>? shops,
    List<FoundPage>? pages,
    this.aiUsed = false,
    this.aiReason = '',
    this.aiPages = 0,
    List<({String name, String url})>? browserLinks,
    this.added = 0,
    this.identity = '',
    this.searchId,
  }) : shops = shops ?? [],
       pages = pages ?? [],
       browserLinks = browserLinks ?? [];
  final int watchId;
  final String trigger;
  final DateTime startedAt;
  DateTime? finishedAt;

  /// running · done · timeout (the time cap ended it; what was found stays) · cancelled ·
  /// stale (the watch's product, area or vendor list changed during the search: nothing added)
  String status;
  final List<String> queries;
  final List<ShopRun> shops;
  final List<FoundPage> pages;
  bool aiUsed;
  String aiReason;
  int aiPages;
  final List<({String name, String url})> browserLinks;
  int added;

  /// What can confirm a page: gtin · model · title (a title alone never confirms).
  final String identity;

  /// The stored row (null: a draft's search, nothing stored).
  int? searchId;

  List<FoundPage> get confirmed => [
    for (final p in pages)
      if (p.confirmed) p,
  ];
  List<FoundPage> get offered => [
    for (final p in pages)
      if (p.offered) p,
  ];

  Map<String, Object?> toJson() => {
    'watch_id': watchId,
    'trigger': trigger,
    'status': status,
    'started_at': startedAt.toUtc().toIso8601String(),
    'finished_at': finishedAt?.toUtc().toIso8601String(),
    'identity': identity,
    'queries': queries,
    'shops': [for (final s in shops) s.toJson()],
    'pages': [for (final p in pages) p.toJson()],
    'ai': {'used': aiUsed, 'reason': aiReason, 'pages': aiPages},
    'browser_links': [
      for (final l in browserLinks) {'name': l.name, 'url': l.url},
    ],
    'added': added,
    'search_id': searchId,
  };

  static ShopFindResult fromJson(Map j) {
    final ai = j['ai'] is Map ? j['ai'] as Map : const {};
    return ShopFindResult(
      watchId: j['watch_id'] as int? ?? 0,
      trigger: '${j['trigger'] ?? ''}',
      status: '${j['status'] ?? ''}',
      startedAt:
          DateTime.tryParse('${j['started_at']}')?.toLocal() ?? DateTime(2000),
      finishedAt: DateTime.tryParse('${j['finished_at']}')?.toLocal(),
      identity: '${j['identity'] ?? ''}',
      queries: [for (final q in (j['queries'] as List? ?? const [])) '$q'],
      shops: [
        for (final s in (j['shops'] as List? ?? const []))
          if (s is Map) ShopRun.fromJson(s),
      ],
      pages: [
        for (final p in (j['pages'] as List? ?? const []))
          if (p is Map) FoundPage.fromJson(p),
      ],
      aiUsed: ai['used'] == true,
      aiReason: '${ai['reason'] ?? ''}',
      aiPages: ai['pages'] is int ? ai['pages'] as int : 0,
      browserLinks: [
        for (final l in (j['browser_links'] as List? ?? const []))
          if (l is Map) (name: '${l['name'] ?? ''}', url: '${l['url'] ?? ''}'),
      ],
      added: j['added'] as int? ?? 0,
      searchId: j['search_id'] as int?,
    );
  }
}

/// The running Find shops: which watch (0: the watch dialog's draft), what it does now.
final class ShopFindJob {
  ShopFindJob(this.watchId);
  final int watchId;

  /// shops (searching their pages) · ai (asking the helper) · done
  String phase = 'shops';
  int done = 0, total = 0, found = 0;
  final current = <String>{};
  bool cancelled = false;
}

final class ShopFinder {
  ShopFinder({
    required this.store,
    required this.core,
    this.ai,
    DateTime Function()? clock,
    this.workers = 4,
    this.timeCap = const Duration(minutes: 4),
    this.autoTimeCap = const Duration(minutes: 3),
  }) : _clock = clock ?? DateTime.now;

  final PriceStore store;
  final PriceWatchCore core;

  /// The AI helper's pages (null: never asked; tests and builds without Ask AI).
  AiPages? ai;
  final DateTime Function() _clock;

  /// Shops searched at once (each still one request at a time, spaced).
  final int workers;

  /// The overall time cap of a search asked for (Find shops) and of one the app starts by
  /// itself (a watch's first check, the timer).
  final Duration timeCap, autoTimeCap;

  /// Something changed (the window redraws).
  void Function()? onChange;

  ShopFindJob? _job;
  ShopFindJob? get job => _job;

  /// The running search's budget: every fetch, detection and page read is bounded by it, so
  /// nothing runs past the cap or after Cancel.
  FetchBudget? _budget;
  void _changed() => onChange?.call();

  /// Stops the AI helper's part (its process group).
  void Function()? aiCancel;

  /// Stops the running search; what was found stays.
  void cancel() {
    final j = _job;
    if (j == null) return;
    j.cancelled = true;
    _budget?.cancel();
    aiCancel?.call();
    _changed();
  }

  /// Empty watches search as before. A watch with pages joins the refill schedule only
  /// after a previous search; checking a newly created watch must check its pages first.
  bool autoDue(Watch w, DateTime now) {
    if (w.seedUrls.length >= w.sellerLimit ||
        w.paused ||
        !w.started(now) ||
        w.ended(now))
      return false;
    final last = store.lastShopSearch(w.id);
    final at = last?['started_at'] as DateTime?;
    if (w.seedUrls.isNotEmpty && at == null)
      return store.removedPages(w.id).isNotEmpty;
    return at == null ||
        now.difference(at) >=
            (w.seedUrls.isEmpty ? autoFindEvery : autoRefillEvery);
  }

  /// The shops a search of [w] asks, in order: its vendor list's (in "prefer" mode then the
  /// starter shops of its area too); without a list the starter shops of its area (the user's
  /// lists when the starter list was deleted). One per registrable domain.
  List<(Vendor, String list, String source)> plannedShops(Watch w, Area area) {
    final list = w.vendorListId == null
        ? null
        : store.vendorList(w.vendorListId!);
    final out = <(Vendor, String, String)>[];
    final seen = <String>{};
    final state = {
      for (final s
          in (core.shopList(area.id, draft: area)['shops'] as List)
              .cast<Map<String, Object?>>())
        s['domain'] as String: s,
    };
    void add(Iterable<Vendor> vendors, VendorList l) {
      for (final v in vendors) {
        if (v.domains.isEmpty || !v.serves(area.countries)) continue;
        final domain = registrableDomain(v.domains.first);
        if (state[domain]?['use'] == 'off' || !seen.add(domain)) continue;
        out.add((v, l.name, l.starter ? 'starter' : 'list'));
      }
    }

    if (list != null) {
      add(list.vendors, list);
      if (list.mode == 'only') return out;
    }
    store
        .starterList(); // keep the editable starter vendor list available to existing watches
    final entries = catalogShops(area);
    entries.sort((a, b) {
      int rank(CatalogShop s) => state[s.domain]?['searched'] == true
          ? (state[s.domain]?['status'] == 'works' ? 0 : 2)
          : 4;
      final n = rank(a).compareTo(rank(b));
      return n != 0
          ? n
          : (a.source == 'starter' ? 0 : 1).compareTo(
              b.source == 'starter' ? 0 : 1,
            );
    });
    for (final s in entries) {
      final listed = state[s.domain]!;
      if (listed['use'] == 'off' ||
          listed['searched'] != true &&
              !const {
                'blocked',
                'robots',
                'no_search_page',
                'link_only',
              }.contains(listed['status']) ||
          !seen.add(s.domain))
        continue;
      out.add((
        Vendor(
          name: s.name,
          domains: s.domains,
          linkOnly: s.linkOnly,
          searchUrl: s.searchUrl,
          countries: area.countries,
        ),
        'Shop list',
        s.source,
      ));
    }
    return out;
  }

  /// Searches the shops for [w] (a stored watch or the dialog's draft): nothing of the watch is
  /// written here; detected search pages are kept on their vendors. [cap]: the time cap.
  ///
  /// [inArea]: the area to search for (a Quick watch's country before its area is stored; null:
  /// the watch's own).
  Future<ShopFindResult> find(
    Watch w, {
    String trigger = 'manual',
    Duration? cap,
    bool useAi = true,
    Area? inArea,
  }) async {
    if (_job != null) throw StateError('busy');
    final job = _job = ShopFindJob(w.id);
    final started = _clock();
    final deadline = started.add(
      cap ?? (trigger == 'auto' || trigger == 'timer' ? autoTimeCap : timeCap),
    );
    final budget = _budget = FetchBudget(deadline, clock: _clock);
    // at the cap the helper stops too
    var aiRunning = false;
    unawaited(
      budget.over.then((_) {
        if (aiRunning) aiCancel?.call();
      }),
    );
    final area = inArea ?? store.area(w.areaId) ?? store.areas().first;
    final queries = shopQueries(w);
    final result = ShopFindResult(
      watchId: w.id,
      trigger: trigger,
      startedAt: started,
      queries: queries,
      identity: w.gtin.isNotEmpty
          ? 'gtin'
          : (w.model.isNotEmpty ? 'model' : 'title'),
    );
    bool over() => job.cancelled || budget.isOver;
    try {
      final shops = plannedShops(w, area);
      job
        ..total = shops.length
        ..done = 0;
      _changed();
      final fx = await core.rates();
      final all = store.vendorLists();
      final seenUrls = <String>{};
      // the helper's pages, while the shops are searched
      Future<void>? aiRun;
      final aiPages = ai;
      if (useAi && aiPages != null && queries.isNotEmpty) {
        aiRun = () async {
          final left = deadline.difference(_clock());
          if (left < const Duration(seconds: 20)) {
            result.aiReason = 'no_time';
            return;
          }
          aiRunning = true;
          final r = await aiPages(
            w,
            area,
            left,
          ).whenComplete(() => aiRunning = false);
          if (over()) return;
          result.aiReason = r.reason;
          result.aiUsed = r.reason.isEmpty;
          final urls = <String>[];
          // a vendor list in "only" mode keeps the helper to its shops too
          final only = w.vendorListId == null
              ? null
              : all
                    .where((l) => l.id == w.vendorListId && l.mode == 'only')
                    .firstOrNull;
          for (final u in r.urls) {
            final c = checkCandidateUrl(u, lists: all);
            if (c.url == null || c.linkOnly) continue;
            if (only != null && only.vendorFor(Uri.parse(c.url!).host) == null)
              continue;
            if (w.id != 0 && store.wasRemoved(w.id, c.url!)) continue;
            if (!seenUrls.add(c.url!)) continue;
            urls.add(c.url!);
          }
          result.aiPages = urls.length;
          for (final u in urls) {
            if (over()) break;
            final p = await _verify(
              w,
              u,
              area,
              fx,
              source: 'ai',
              allow: only == null
                  ? null
                  : (x) => only.vendorFor(x.host) != null,
            );
            if (w.id != 0 &&
                p.finalUrl.isNotEmpty &&
                store.wasRemoved(w.id, p.finalUrl))
              continue;
            if (p.confirmed || p.offered) result.pages.add(p);
            if (p.confirmed) job.found++;
            _changed();
          }
        }();
      }
      var next = 0;
      Future<void> worker() async {
        while (next < shops.length) {
          final (v, listName, source) = shops[next++];
          final run = ShopRun(
            name: v.name,
            domain: v.domains.first,
            list: listName,
            source: source,
            template: v.searchUrl,
          );
          result.shops.add(run);
          if (over()) {
            run.status = job.cancelled ? 'cancelled' : 'not_reached';
            continue;
          }
          job.current.add(run.domain);
          _changed();
          try {
            await _searchShop(
              w,
              v,
              run,
              result,
              area,
              fx,
              all,
              queries,
              seenUrls,
              over,
            );
          } on FetchError catch (e) {
            if (e.code == 'aborted') {
              run.status = job.cancelled ? 'cancelled' : 'not_reached';
            } else {
              run
                ..status = 'error'
                ..error = e.code;
            }
          } on Object {
            run
              ..status = 'error'
              ..error = 'failed';
          }
          job.current.remove(run.domain);
          job.done++;
          _changed();
        }
      }

      job.phase = 'shops';
      await Future.wait([for (var i = 0; i < workers; i++) worker()]);
      if (aiRun != null) {
        job.phase = 'ai';
        _changed();
        await aiRun;
      }
      result.browserLinks.add((
        name: 'DuckDuckGo',
        url: browserSearchUrl(
          queries.length > 1 && w.gtin.isNotEmpty
              ? queries[1]
              : (queries.firstOrNull ?? w.title),
        ),
      ));
      // cheapest confirmed first
      result.pages.sort((a, b) {
        final r = (a.confirmed ? 0 : 1).compareTo(b.confirmed ? 0 : 1);
        return r != 0
            ? r
            : (a.comparedMinor ?? 1 << 50).compareTo(
                b.comparedMinor ?? 1 << 50,
              );
      });
      result.status = job.cancelled
          ? 'cancelled'
          : (budget.isOver ? 'timeout' : 'done');
    } finally {
      budget.close();
      if (identical(_budget, budget)) _budget = null;
      result.finishedAt = _clock();
      job.phase = 'done';
      if (identical(_job, job)) _job = null;
      _changed();
    }
    return result;
  }

  Future<void> _searchShop(
    Watch w,
    Vendor v,
    ShopRun run,
    ShopFindResult result,
    Area area,
    FxRates? fx,
    List<VendorList> all,
    List<String> queries,
    Set<String> seenUrls,
    bool Function() over,
  ) async {
    final domain = registrableDomain(run.domain);
    {
      final state = (core.shopList(area.id, draft: area)['shops'] as List)
          .cast<Map<String, Object?>>()
          .where((s) => s['domain'] == domain)
          .firstOrNull;
      if (state != null && state['searched'] != true) {
        run.status = state['status'] == 'blocked'
            ? 'error'
            : state['status'] as String;
        if (state['status'] == 'blocked') run.error = 'blocked';
        final template = v.searchUrl.isNotEmpty
            ? v.searchUrl
            : state['template'] as String? ?? '';
        final query = queries.isEmpty ? w.title : _browserQuery(w, queries);
        result.browserLinks.add((
          name: v.name,
          url: template.isNotEmpty
              ? searchPageUrl(template, query)
              : '${Uri.https('duckduckgo.com', '/', {'q': 'site:$domain $query'})}',
        ));
        return;
      }
    }
    var template = v.searchUrl;
    final linkOnly = v.linkOnly || linkOnlyHost(run.domain, null, all);
    if (linkOnly) {
      run.status = 'link_only';
      if (template.isNotEmpty && queries.isNotEmpty)
        result.browserLinks.add((
          name: v.name,
          url: searchPageUrl(template, _browserQuery(w, queries)),
        ));
      return;
    }
    if (template.isEmpty) {
      final again =
          v.searchSource != 'none' ||
          v.searchCheckedAt == null ||
          _clock().difference(v.searchCheckedAt!) >= searchRecheck;
      if (again) {
        final d = await detectTemplate(domain, budget: _budget);
        if (d.error == 'aborted') throw FetchError('aborted');
        if (d.template != null) {
          template = d.template!;
          run.how = d.how;
          for (final x in store.vendorsForDomain(domain)) {
            store.setVendorSearch(x.id, template, 'detected', _clock());
          }
        } else if (d.error.isEmpty) {
          for (final x in store.vendorsForDomain(domain)) {
            store.setVendorSearch(x.id, '', 'none', _clock());
          }
        } else {
          run
            ..status = d.error == 'robots_disallowed' ? 'robots' : 'error'
            ..error = d.error;
          return;
        }
      }
      if (template.isEmpty) {
        run.status = 'no_search_page';
        return;
      }
    }
    run.template = template;
    bool sameShop(Uri u) =>
        registrableDomain(u.host) == domain &&
        !linkOnlyHost(u.host.toLowerCase(), null, all);
    var links = <String>[];
    // at most two searches per shop: the best one and, when it finds nothing, the next
    for (final q in queries.take(2)) {
      if (over()) {
        run.status = 'not_reached';
        return;
      }
      run.query = q;
      final url = searchPageUrl(template, q);
      FetchResult page;
      try {
        page = await core.fetcher.fetch(
          url,
          automated: true,
          allow: sameShop,
          budget: _budget,
        );
      } on FetchError catch (e) {
        if (e.code == 'aborted') rethrow;
        if (e.code == 'robots_disallowed') {
          run.status = 'robots';
          result.browserLinks.add((name: v.name, url: url));
        } else {
          run
            ..status = 'error'
            ..error = e.code == 'http_status' && e.status != null
                ? 'http_${e.status}'
                : e.code;
          // the shop refused or failed: the user can still search there
          result.browserLinks.add((name: v.name, url: url));
        }
        return;
      }
      final text = page.text;
      links = resultIsProduct(text, page.url, w)
          ? ['${page.url}']
          : resultLinks(
              text,
              page.url,
              w,
              exact: w.gtin.isNotEmpty && q == w.gtin,
            );
      if (links.isNotEmpty) break;
    }
    run.links = links.length;
    if (links.isEmpty) {
      run.status = 'no_results';
      return;
    }
    var maybe = false;
    for (final u in links) {
      if (over()) break;
      // the watch's own page: this shop is found already, nothing to read again
      if (w.seedUrls.contains(u)) {
        run.status = 'found';
        return;
      }
      if (w.id != 0 && store.wasRemoved(w.id, u)) continue;
      if (!seenUrls.add(u)) continue;
      // a result may only lead to a page of this shop (redirects and cached final addresses too)
      final p = await _verify(
        w,
        u,
        area,
        fx,
        shop: v.name,
        allow: (x) => registrableDomain(x.host) == domain,
      );
      if (w.id != 0 &&
          p.finalUrl.isNotEmpty &&
          store.wasRemoved(w.id, p.finalUrl))
        continue;
      if (p.offered) {
        maybe = true;
        result.pages.add(p);
      }
      if (p.confirmed) {
        result.pages.add(p);
        _job?.found++;
        run.status = 'found';
        _changed();
        // one confirmed page per shop is enough
        return;
      }
    }
    run.status = maybe
        ? 'maybe'
        : (over()
              ? (_job?.cancelled == true ? 'cancelled' : 'not_reached')
              : 'no_match');
  }

  String _browserQuery(Watch w, List<String> queries) =>
      queries.length > 1 && w.gtin.isNotEmpty ? queries[1] : queries.first;

  /// A shop's search page from its home page (`https://<domain>/`, robots.txt honoured):
  /// SearchAction, then OpenSearch, then a search form. [error]: the home page couldn't be read.
  Future<({String? template, String how, String error})> detectTemplate(
    String domain, {
    FetchBudget? budget,
  }) async {
    bool sameShop(Uri u) => registrableDomain(u.host) == domain;
    FetchResult home;
    try {
      home = await core.fetcher.fetch(
        'https://$domain/',
        automated: true,
        allow: sameShop,
        budget: budget,
      );
    } on FetchError catch (e) {
      try {
        if (e.code == 'robots_disallowed' ||
            e.code == 'redirect_refused' ||
            e.code == 'aborted')
          rethrow;
        home = await core.fetcher.fetch(
          'https://www.$domain/',
          automated: true,
          allow: sameShop,
          budget: budget,
        );
      } on FetchError catch (e2) {
        return (template: null, how: '', error: e2.code);
      }
    }
    final page = home.text;
    final sa = templateFromSearchAction(page, domain: domain, base: home.url);
    if (sa != null) return (template: sa, how: 'searchaction', error: '');
    final link = openSearchLink(page, home.url);
    if (link != null && sameShop(link)) {
      try {
        final x = await core.fetcher.fetch(
          '$link',
          automated: true,
          allow: sameShop,
          budget: budget,
          maxBytes: 64 * 1024,
          accept:
              'application/opensearchdescription+xml,application/xml;q=0.9,*/*;q=0.5',
        );
        final t = templateFromOpenSearch(x.text, domain: domain);
        if (t != null) return (template: t, how: 'opensearch', error: '');
      } on FetchError catch (e) {
        if (e.code == 'aborted')
          return (template: null, how: '', error: 'aborted');
        // the form may still say it
      }
    }
    final form = templateFromForm(page, home.url, domain: domain);
    if (form != null) return (template: form, how: 'form', error: '');
    return (template: null, how: '', error: '');
  }

  /// Reads one product page for [w] with step 4's strict identity: the whole of its GTIN, model
  /// and variant confirms; the same model with another GTIN, the model without the variant, or —
  /// a watch with only a title — a page naming the title are offered (not confirmed).
  Future<FoundPage> _verify(
    Watch w,
    String url,
    Area area,
    FxRates? fx, {
    String shop = '',
    String source = 'shop',
    bool Function(Uri uri)? allow,
  }) async {
    final base = Watch(title: w.title, areaId: area.id, condition: w.condition);
    final ids = <(Watch, String)>[
      if (w.gtin.isNotEmpty || w.model.isNotEmpty)
        (base.copyWith(gtin: w.gtin, model: w.model, variant: w.variant), ''),
      if (w.gtin.isNotEmpty && w.model.isNotEmpty)
        (base.copyWith(model: w.model, variant: w.variant), 'gtin_differs'),
      if (w.model.isNotEmpty && w.variant.isNotEmpty)
        (base.copyWith(gtin: w.gtin, model: w.model), 'variant_unconfirmed'),
      // only a title: the page's main product, when its name says most of the title's words
      if (w.gtin.isEmpty && w.model.isEmpty) (base, 'title_only'),
    ];
    final r = await core.readProductPage(
      url,
      identities: [for (final i in ids) i.$1],
      area: area,
      fx: fx,
      automated: true,
      allow: allow,
      budget: _budget,
    );
    var x = r.offer;
    if (w.gtin.isEmpty &&
        w.model.isEmpty &&
        r.matched >= 0 &&
        !linkNamesProduct('${x.title} ${x.mpn}', w)) {
      x = Offer(
        watchId: 0,
        url: url,
        finalUrl: x.finalUrl,
        domain: x.domain,
        shopName: x.shopName,
        title: x.title,
        status: 'mismatch',
        error: 'mismatch',
      );
    }
    String status, reason = '';
    switch (x.status) {
      case 'ok' when r.matched >= 0:
        reason = ids[r.matched].$2;
        if (x.aggregate && reason.isEmpty) reason = 'aggregate';
        status = reason.isEmpty ? 'confirmed' : 'not_confirmed';
      case 'no_price' when r.matched >= 0 && x.error == 'no_price':
        status = 'not_confirmed';
        reason = 'no_price';
      case 'error' when r.matched >= 0 && x.error == 'no_rate':
        status = 'not_confirmed';
        reason = 'no_rate';
      case 'mismatch' || 'no_price':
        status = 'mismatch';
      case 'blocked':
        status = 'blocked';
        reason = x.error;
      case 'link_only':
        status = 'link_only';
      default:
        status = 'error';
        reason = x.error;
    }
    return FoundPage(
      url: url,
      finalUrl: x.finalUrl,
      domain: x.domain,
      shop: shop.isNotEmpty
          ? shop
          : (x.shopName.isEmpty ? x.domain : x.shopName),
      status: status,
      reason: reason,
      title: x.title,
      gtin: x.gtin,
      mpn: x.mpn,
      image: x.image,
      priceMinor: x.priceMinor,
      currency: x.currency,
      comparedMinor: x.comparedMinor,
      comparedCurrency: x.comparedCurrency,
      source: source,
      sellerId: x.sellerId,
      offer: x,
    );
  }

  /// Find shops for a stored watch: searches ([find]), then adds the confirmed pages (cheapest
  /// first, up to the seller limit) with the note "N shops found automatically", and keeps the
  /// result (the window's view, the CLI). Throws [StoreError] not_found.
  Future<ShopFindResult> findAndAdd(
    int watchId, {
    String trigger = 'manual',
    Duration? cap,
    bool useAi = true,
  }) async {
    final w = store.watch(watchId);
    if (w == null) throw StoreError('not_found', 'watch $watchId');
    final searchId = store.startShopSearch(
      watchId,
      trigger: trigger,
      at: _clock(),
    );
    ShopFindResult r;
    try {
      r = await find(w, trigger: trigger, cap: cap, useAi: useAi);
    } on Object {
      if (store.watch(watchId) != null)
        store.finishShopSearch(
          searchId,
          status: 'failed',
          added: 0,
          result: const {},
          at: _clock(),
        );
      rethrow;
    }
    r.searchId = searchId;
    if (store.watch(watchId) == null) return r;
    final before = searchKey(w);
    // the watch read again in the same transaction as the additions: a watch whose product,
    // area or vendor list changed meanwhile gets nothing from a search made for the old one
    final added = store.transaction(() {
      final now = store.watch(watchId);
      if (now == null) return const <String>[];
      if (searchKey(now) != before) {
        r.status = 'stale';
        return const <String>[];
      }
      return store.addFoundPages(
        watchId,
        pagesToAdd(
          [
            for (final p in r.confirmed)
              if (!store.wasRemoved(watchId, p.url) &&
                  (p.finalUrl.isEmpty ||
                      !store.wasRemoved(watchId, p.finalUrl)))
                p,
          ],
          existing: now.seedUrls,
          offers: store.offers(watchId),
        ),
        at: _clock(),
      );
    });
    for (final p in r.pages) {
      if (added.contains(p.url)) p.added = true;
    }
    r.added = added.length;
    store.finishShopSearch(
      searchId,
      status: r.status,
      added: r.added,
      result: r.toJson(),
      at: _clock(),
    );
    return r;
  }

  /// What a search of [w] depends on: its product (title, GTIN, model, variant, condition), area
  /// and vendor list (with its mode and, in "only" mode, its shops).
  String searchKey(Watch w) {
    final list = w.vendorListId == null
        ? null
        : store.vendorList(w.vendorListId!);
    return [
      w.title,
      w.gtin,
      w.model,
      w.variant,
      w.condition,
      w.areaId,
      w.vendorListId,
      list?.mode,
      if (list?.mode == 'only')
        ([for (final v in list!.vendors) ...v.domains]..sort()).join(','),
    ].join('\u0000');
  }

  /// The newest stored result of [watchId] (null: never searched).
  ShopFindResult? lastResult(int watchId) {
    final row = store.lastShopSearch(watchId);
    final j = row?['result'];
    if (row == null || j is! Map || j.isEmpty) return null;
    return ShopFindResult.fromJson(j)..searchId = row['id'] as int;
  }

  /// "Add" on a page that was offered: it joins the watch's pages (no automatic note).
  bool addPage(int watchId, String url, {int? searchId}) {
    final added = store.addFoundPages(
      watchId,
      [url],
      at: _clock(),
      note: false,
      user: true,
    );
    if (searchId != null) store.markCandidateAdded(searchId, url);
    return added.isNotEmpty;
  }
}

/// The confirmed pages worth adding, cheapest first: one per shop (its registrable domain, or a
/// marketplace seller), none for a shop the watch already has a page of, none whose address or
/// final address it already has. [existing]: the watch's pages; [offers]: what its checks found
/// on them (their final addresses and sellers).
List<String> pagesToAdd(
  List<FoundPage> confirmed, {
  List<String> existing = const [],
  List<Offer> offers = const [],
}) {
  final shops = <String>{};
  final urls = <String>{...existing};
  for (final u in existing) {
    final o = offers.where((o) => o.url == u).firstOrNull;
    if (o != null) {
      final (d, seller) = shopIdentity(
        Uri.tryParse(o.finalUrl.isEmpty ? o.url : o.finalUrl)?.host ?? o.domain,
        o.sellerId,
      );
      shops.add(shopKey(d, seller));
      if (o.finalUrl.isNotEmpty) urls.add(o.finalUrl);
    } else {
      shops.add(registrableDomain(Uri.tryParse(u)?.host ?? u));
    }
  }
  final out = <String>[];
  for (final p in confirmed) {
    if (urls.contains(p.url) ||
        (p.finalUrl.isNotEmpty && urls.contains(p.finalUrl)))
      continue;
    // a marketplace seller is its own shop; a page without a known seller counts as the domain's
    final key = p.shopKeyOf;
    if (shops.contains(key)) continue;
    shops.add(key);
    urls
      ..add(p.url)
      ..add(p.finalUrl);
    out.add(p.url);
  }
  return out;
}
