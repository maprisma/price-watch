/// Ask AI's search sessions in the database (schema 6): a session keeps the request, the app's
/// reading of it, the products the helper proposed and what the app read on their pages, until
/// the user deletes it. A product a watch was defined from keeps the watch ("Watching").
library;

import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'domains.dart';
import 'models.dart';
import 'search.dart';
import 'store.dart';

/// One offer of a proposed product, as the app read its page.
final class SearchOffer {
  SearchOffer({
    this.id = 0,
    this.productId = 0,
    this.position = 0,
    this.source = 'ai',
    required this.url,
    this.namedShop = '',
    this.finalUrl = '',
    this.domain = '',
    this.shopName = '',
    this.status = 'pending',
    this.error = '',
    this.identity = '',
    this.pageTitle = '',
    this.pageGtin = '',
    this.pageMpn = '',
    this.image = '',
    this.priceMinor,
    this.currency,
    this.shippingMinor,
    this.ships,
    this.comparedMinor,
    this.comparedCurrency,
    this.fxDate,
    this.deliveryMinDays,
    this.deliveryMaxDays,
    this.availability,
    this.paymentMethods,
    this.seller = '',
    this.sellerId = '',
    this.aggregate = false,
    this.checkedAt,
    this.shopId,
  });

  final int id, productId, position;

  /// ai (the helper proposed it) · user (pasted)
  final String source;
  final String url;

  /// The shop's name as the helper gave it (shown only until the page is read).
  final String namedShop;
  final String finalUrl, domain, shopName;

  /// pending · checked (the page confirmed the product and its price) · not_confirmed (no
  /// price, no identity, maybe another variant, no exchange rate) · mismatch (another product)
  /// · blocked (robots.txt, a refused redirect) · error · link_only · cancelled
  final String status;
  final String error;

  /// How the page confirmed the product: gtin · model (the whole proposed identity) ·
  /// gtin_differs / variant_unconfirmed (only a weaker match: not confirmed) · '' (not at all).
  final String identity;
  final String pageTitle, pageGtin, pageMpn, image;
  final int? priceMinor, shippingMinor, comparedMinor, deliveryMinDays, deliveryMaxDays;
  final String? currency, comparedCurrency, fxDate, availability;
  final bool? ships;
  final List<String>? paymentMethods;
  final String seller, sellerId;
  final bool aggregate;
  final DateTime? checkedAt;
  final int? shopId;

  bool get checked => status == 'checked' && comparedMinor != null;
  bool get linkOnly => status == 'link_only';

  /// Where it leads (after redirects, when read).
  String get link => finalUrl.isEmpty ? url : finalUrl;

  /// The name shown: the page's shop once read, else the domain.
  String get displayShop => shopName.isNotEmpty ? shopName : (domain.isNotEmpty ? domain : (Uri.tryParse(url)?.host ?? url)).replaceFirst(RegExp(r'^www\.'), '');

  /// As a watch's offer (the evidence panel and the trust widgets take those).
  Offer asOffer() => Offer(
    watchId: 0,
    url: url,
    finalUrl: finalUrl,
    domain: domain.isEmpty ? (Uri.tryParse(url)?.host ?? '') : domain,
    shopName: shopName,
    title: pageTitle,
    image: image,
    priceMinor: priceMinor,
    currency: currency,
    shippingMinor: shippingMinor,
    deliveryMinDays: deliveryMinDays,
    deliveryMaxDays: deliveryMaxDays,
    availability: availability,
    paymentMethods: paymentMethods,
    seller: seller,
    sellerId: sellerId,
    gtin: pageGtin,
    mpn: pageMpn,
    aggregate: aggregate,
    comparedMinor: comparedMinor,
    comparedCurrency: comparedCurrency,
    fxDate: fxDate,
    lastCheckedAt: checkedAt,
    status: checked ? 'ok' : (linkOnly ? 'link_only' : status),
    error: error,
    linkOnly: linkOnly,
    ships: ships,
    shopId: shopId,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'source': source,
    'url': url,
    'named_shop': namedShop,
    'final_url': finalUrl,
    'domain': domain,
    'shop_name': shopName,
    'status': status,
    'error': error,
    'identity': identity,
    'page_title': pageTitle,
    'page_gtin': pageGtin,
    'page_mpn': pageMpn,
    'price_minor': priceMinor,
    'currency': currency,
    'shipping_minor': shippingMinor,
    'ships': ships,
    'compared_minor': comparedMinor,
    'compared_currency': comparedCurrency,
    'fx_date': fxDate,
    'delivery_min_days': deliveryMinDays,
    'delivery_max_days': deliveryMaxDays,
    'availability': availability,
    'payment_methods': paymentMethods,
    'seller': seller,
    'checked_at': checkedAt?.toUtc().toIso8601String(),
    'shop_id': shopId,
  };
}

/// One product of a session.
final class SearchProduct {
  SearchProduct({
    this.id = 0,
    this.sessionId = 0,
    this.position = 0,
    required this.title,
    this.brand = '',
    this.model = '',
    this.variant = '',
    this.gtin = '',
    this.condition = 'new',
    this.searchTerms = const [],
    this.watchId,
    this.offers = const [],
  });
  final int id, sessionId, position;
  final String title, brand, model, variant, gtin, condition;
  final List<String> searchTerms;

  /// The watch defined from it (null: none yet, or deleted).
  final int? watchId;
  final List<SearchOffer> offers;

  /// The cheapest checked offer (in the area's currency) that delivers to the area and isn't
  /// out of stock, or null.
  SearchOffer? get best {
    SearchOffer? b;
    for (final o in offers) {
      if (!o.checked || o.ships == false || o.availability == 'out_of_stock' || o.availability == 'discontinued') continue;
      if (b == null || o.comparedMinor! < b.comparedMinor!) b = o;
    }
    return b;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'brand': brand,
    'model': model,
    'variant': variant,
    'gtin': gtin,
    'condition': condition,
    'search_terms': searchTerms,
    'watch_id': watchId,
    'best': best == null ? null : {'minor': best!.comparedMinor, 'currency': best!.comparedCurrency, 'offer_id': best!.id},
    'offers': [for (final o in offers) o.toJson()],
  };
}

/// A search: the request, the app's reading, how products were found, and the products.
final class SearchSession {
  SearchSession({
    this.id = 0,
    required this.query,
    required this.constraints,
    this.mode = 'web',
    this.status = 'discovering',
    this.helper = '',
    this.helperName = '',
    this.error = '',
    this.note = '',
    required this.createdAt,
    DateTime? updatedAt,
    this.checkedAt,
    this.products = const [],
  }) : updatedAt = updatedAt ?? createdAt;
  final int id;
  final String query;
  final SearchConstraints constraints;

  /// web (the helper searched the web; the app read every page) · suggest (models and search
  /// terms only)
  final String mode;

  /// discovering · checking · done · failed · cancelled · interrupted (its process ended
  /// without finishing: a crash, a forced quit)
  final String status;
  final String helper, helperName, error, note;
  final DateTime createdAt, updatedAt;
  final DateTime? checkedAt;
  final List<SearchProduct> products;

  bool get running => status == 'discovering' || status == 'checking';

  /// Products sorted by their best checked price (the cheapest first; unchecked ones after, in
  /// the helper's order).
  List<SearchProduct> get sorted {
    final list = [...products];
    list.sort((a, b) {
      final x = a.best?.comparedMinor, y = b.best?.comparedMinor;
      if (x != null && y != null) return x != y ? x.compareTo(y) : a.position.compareTo(b.position);
      if (x != null) return -1;
      if (y != null) return 1;
      return a.position.compareTo(b.position);
    });
    return list;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'query': query,
    'constraints': constraints.toJson(),
    'mode': mode,
    'status': status,
    'helper': helper,
    'helper_name': helperName,
    'error': error,
    'note': note,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'checked_at': checkedAt?.toUtc().toIso8601String(),
    'products': [for (final p in sorted) p.toJson()],
  };
}

/// A session in the list of earlier searches.
typedef SessionSummary = ({int id, String query, String status, String mode, DateTime createdAt, int products, int checked, int watching});

DateTime? _date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;

Object? _json(Object? v) {
  if (v is! String) return null;
  try {
    return jsonDecode(v);
  } on FormatException {
    return null;
  }
}

List<String>? _stringsOrNull(Object? v) {
  final j = _json(v);
  return j is List ? [for (final e in j) if (e is String) e] : null;
}

/// When process [processId] started (`/proc/<pid>/stat` field 22, clock ticks since boot), or
/// null when there is no such process: with the pid it names one process run, also after the
/// pid was reused.
String? processStart(int processId) {
  try {
    final stat = File('/proc/$processId/stat').readAsStringSync();
    final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
    return fields.length > 19 ? fields[19] : null;
  } on Object {
    return null;
  }
}

extension SearchStore on PriceStore {
  int createSession(String query, SearchConstraints constraints, {required String mode, String helper = '', String helperName = '', required DateTime now}) {
    db.execute(
      'INSERT INTO search_sessions (query, constraints, mode, status, helper, helper_name, owner_pid, owner_start, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [query, jsonEncode(constraints.toJson()), mode, 'discovering', helper, helperName, pid, processStart(pid), PriceStore.stamp(now), PriceStore.stamp(now)],
    );
    return db.lastInsertRowId;
  }

  /// This process runs session [id] now (Continue checking).
  void claimSession(int id, {required String status, required DateTime now}) =>
      db.execute('UPDATE search_sessions SET status = ?, owner_pid = ?, owner_start = ?, updated_at = ? WHERE id = ?', [status, pid, processStart(pid), PriceStore.stamp(now), id]);

  /// Sessions still marked running, with the process that runs them.
  List<({int id, int? ownerPid, String? ownerStart})> runningSessions() => [
    for (final r in db.select("SELECT id, owner_pid, owner_start FROM search_sessions WHERE status IN ('discovering', 'checking')"))
      (id: r['id'] as int, ownerPid: r['owner_pid'] as int?, ownerStart: r['owner_start'] as String?),
  ];

  /// Pages a stopped or interrupted search didn't read: pending again (Continue checking).
  int reopenCancelled(int sessionId) {
    db.execute(
      "UPDATE search_offers SET status = 'pending' WHERE status = 'cancelled' AND product_id IN (SELECT id FROM search_products WHERE session_id = ?)",
      [sessionId],
    );
    return db.updatedRows;
  }

  void updateSession(int id, {String? status, String? error, String? note, DateTime? checkedAt, required DateTime now}) {
    final sets = <String>['updated_at = ?'];
    final args = <Object?>[PriceStore.stamp(now)];
    if (status != null) {
      sets.add('status = ?');
      args.add(status);
    }
    if (error != null) {
      sets.add('error = ?');
      args.add(error);
    }
    if (note != null) {
      sets.add('note = ?');
      args.add(note);
    }
    if (checkedAt != null) {
      sets.add('checked_at = ?');
      args.add(PriceStore.stamp(checkedAt));
    }
    db.execute('UPDATE search_sessions SET ${sets.join(', ')} WHERE id = ?', [...args, id]);
  }

  /// Adds the proposed products (and their pages as pending offers) to session [sessionId].
  void addProposed(int sessionId, List<ProposedProduct> products) => transaction(() {
    final start = (db.select('SELECT COALESCE(MAX(position) + 1, 0) AS n FROM search_products WHERE session_id = ?', [sessionId]).first['n'] as int);
    for (var i = 0; i < products.length; i++) {
      final p = products[i];
      db.execute(
        'INSERT INTO search_products (session_id, position, title, brand, model, variant, gtin, condition, search_terms) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [sessionId, start + i, p.title, p.brand, p.model, p.variant, p.gtin, p.condition, jsonEncode(p.searchTerms)],
      );
      final productId = db.lastInsertRowId;
      for (var j = 0; j < p.offers.length; j++) {
        final o = p.offers[j];
        db.execute(
          'INSERT OR IGNORE INTO search_offers (product_id, position, source, url, named_shop, domain, status) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [productId, j, 'ai', o.url, o.shop, Uri.parse(o.url).host, o.linkOnly ? 'link_only' : 'pending'],
        );
      }
    }
  });

  /// A product page the user pasted for [productId] (pending; a link-only shop's as a link).
  int addUserOffer(int productId, String url, {bool linkOnly = false}) => transaction(() {
    final have = db.select('SELECT id FROM search_offers WHERE product_id = ? AND url = ?', [productId, url]);
    if (have.isNotEmpty) return have.first['id'] as int;
    final pos = db.select('SELECT COALESCE(MAX(position) + 1, 0) AS n FROM search_offers WHERE product_id = ?', [productId]).first['n'] as int;
    db.execute('INSERT INTO search_offers (product_id, position, source, url, domain, status) VALUES (?, ?, ?, ?, ?, ?)', [productId, pos, 'user', url, Uri.parse(url).host, linkOnly ? 'link_only' : 'pending']);
    return db.lastInsertRowId;
  });

  /// What the app read on an offer's page.
  void putSearchOffer(SearchOffer o) {
    db.execute(
      '''UPDATE search_offers SET final_url = ?, domain = ?, shop_name = ?, status = ?, error = ?, identity = ?, page_title = ?, page_gtin = ?,
         page_mpn = ?, image = ?, price_minor = ?, currency = ?, shipping_minor = ?, ships = ?, compared_minor = ?, compared_currency = ?,
         fx_date = ?, delivery_min_days = ?, delivery_max_days = ?, availability = ?, payment_methods = ?, seller = ?, seller_id = ?,
         aggregate = ?, checked_at = ?, shop_id = ? WHERE id = ?''',
      [
        o.finalUrl, o.domain, o.shopName, o.status, o.error, o.identity, o.pageTitle, o.pageGtin, o.pageMpn, o.image, o.priceMinor, o.currency,
        o.shippingMinor, o.ships == null ? null : (o.ships! ? 1 : 0), o.comparedMinor, o.comparedCurrency, o.fxDate, o.deliveryMinDays,
        o.deliveryMaxDays, o.availability, o.paymentMethods == null ? null : jsonEncode(o.paymentMethods), o.seller, o.sellerId,
        o.aggregate ? 1 : 0, o.checkedAt == null ? null : PriceStore.stamp(o.checkedAt!), o.shopId, o.id,
      ],
    );
  }

  /// Offers still pending in [sessionId] become cancelled (a search was stopped).
  void cancelPending(int sessionId) => db.execute(
    "UPDATE search_offers SET status = 'cancelled' WHERE status = 'pending' AND product_id IN (SELECT id FROM search_products WHERE session_id = ?)",
    [sessionId],
  );

  /// The watch defined from product [productId].
  void setProductWatch(int productId, int? watchId) => db.execute('UPDATE search_products SET watch_id = ? WHERE id = ?', [watchId, productId]);

  /// The earlier searches, newest first.
  List<SessionSummary> searchSessions({int limit = 100}) => [
    for (final r in db.select('''
      SELECT s.id, s.query, s.status, s.mode, s.created_at,
        (SELECT COUNT(*) FROM search_products p WHERE p.session_id = s.id) AS products,
        (SELECT COUNT(DISTINCT p.id) FROM search_products p JOIN search_offers o ON o.product_id = p.id WHERE p.session_id = s.id AND o.status = 'checked') AS checked,
        (SELECT COUNT(*) FROM search_products p WHERE p.session_id = s.id AND p.watch_id IS NOT NULL) AS watching
      FROM search_sessions s ORDER BY s.id DESC LIMIT ?''', [limit]))
      (
        id: r['id'] as int,
        query: r['query'] as String,
        status: r['status'] as String,
        mode: r['mode'] as String,
        createdAt: _date(r['created_at']) ?? DateTime(2000),
        products: r['products'] as int,
        checked: r['checked'] as int,
        watching: r['watching'] as int,
      ),
  ];

  static SearchOffer _offer(Row r) => SearchOffer(
    id: r['id'] as int,
    productId: r['product_id'] as int,
    position: r['position'] as int,
    source: r['source'] as String,
    url: r['url'] as String,
    namedShop: r['named_shop'] as String,
    finalUrl: r['final_url'] as String,
    domain: r['domain'] as String,
    shopName: r['shop_name'] as String,
    status: r['status'] as String,
    error: r['error'] as String,
    identity: r['identity'] as String,
    pageTitle: r['page_title'] as String,
    pageGtin: r['page_gtin'] as String,
    pageMpn: r['page_mpn'] as String,
    image: r['image'] as String,
    priceMinor: r['price_minor'] as int?,
    currency: r['currency'] as String?,
    shippingMinor: r['shipping_minor'] as int?,
    ships: r['ships'] == null ? null : r['ships'] == 1,
    comparedMinor: r['compared_minor'] as int?,
    comparedCurrency: r['compared_currency'] as String?,
    fxDate: r['fx_date'] as String?,
    deliveryMinDays: r['delivery_min_days'] as int?,
    deliveryMaxDays: r['delivery_max_days'] as int?,
    availability: r['availability'] as String?,
    paymentMethods: _stringsOrNull(r['payment_methods']),
    seller: r['seller'] as String,
    sellerId: r['seller_id'] as String,
    aggregate: r['aggregate'] == 1,
    checkedAt: _date(r['checked_at']),
    shopId: r['shop_id'] as int?,
  );

  SearchOffer? searchOffer(int id) {
    final r = db.select('SELECT * FROM search_offers WHERE id = ?', [id]);
    return r.isEmpty ? null : _offer(r.first);
  }

  /// Session [id] with its products and offers (null: no such session).
  SearchSession? searchSession(int id) {
    final s = db.select('SELECT * FROM search_sessions WHERE id = ?', [id]);
    if (s.isEmpty) return null;
    final r = s.first;
    final offers = <int, List<SearchOffer>>{};
    for (final o in db.select('SELECT o.* FROM search_offers o JOIN search_products p ON p.id = o.product_id WHERE p.session_id = ? ORDER BY o.position, o.id', [id])) {
      (offers[o['product_id'] as int] ??= []).add(_offer(o));
    }
    // a watch deleted since: no longer "Watching" (its foreign key set the id to null)
    final products = [
      for (final p in db.select('SELECT * FROM search_products WHERE session_id = ? ORDER BY position, id', [id]))
        SearchProduct(
          id: p['id'] as int,
          sessionId: id,
          position: p['position'] as int,
          title: p['title'] as String,
          brand: p['brand'] as String,
          model: p['model'] as String,
          variant: p['variant'] as String,
          gtin: p['gtin'] as String,
          condition: p['condition'] as String,
          searchTerms: _stringsOrNull(p['search_terms']) ?? const [],
          watchId: p['watch_id'] as int?,
          offers: offers[p['id'] as int] ?? const [],
        ),
    ];
    return SearchSession(
      id: id,
      query: r['query'] as String,
      constraints: SearchConstraints.fromJson(_json(r['constraints'])),
      mode: r['mode'] as String,
      status: r['status'] as String,
      helper: r['helper'] as String,
      helperName: r['helper_name'] as String,
      error: r['error'] as String,
      note: r['note'] as String,
      createdAt: _date(r['created_at']) ?? DateTime(2000),
      updatedAt: _date(r['updated_at']),
      checkedAt: _date(r['checked_at']),
      products: products,
    );
  }

  void removeSession(int id) {
    db.execute('DELETE FROM search_sessions WHERE id = ?', [id]);
    if (db.updatedRows == 0) throw StoreError('not_found', 'session $id');
  }

  /// The shop an offer belongs to (its registrable domain, or a marketplace seller of its own).
  int? linkSearchShop(String domain, String sellerId, String name, DateTime now) {
    final (d, seller) = shopIdentity(domain, sellerId);
    if (d.isEmpty) return null;
    return ensureShop(d, seller: seller, name: name, now: now).id;
  }
}

/// A watch to define from [p] of [s] (the Define watch dialog fills it in; Save makes it): the
/// default parameter set [set], the search's area and vendor list, the proposed identity as it
/// is (GTIN, model, variant; a GTIN the pages showed fills in only a missing one, when every
/// checked page showed the same), and its pages as seed URLs (checked ones first, cheapest first;
/// not those that showed another product or were blocked). The budget is no target price: the
/// drop rule stays the set's.
Watch watchDraft(SearchSession s, SearchProduct p, ParamSet set, {List<Area> areas = const [], List<VendorList> lists = const []}) {
  var w = set.applyTo(Watch(title: p.title, areaId: set.areaId));
  final c = s.constraints;
  final area = areas.where((a) => a.id == c.areaId).firstOrNull;
  final listOk = c.vendorListId != null && lists.any((l) => l.id == c.vendorListId);
  final checked = [for (final o in p.offers) if (o.checked) o]..sort((a, b) => a.comparedMinor!.compareTo(b.comparedMinor!));
  final gtins = {for (final o in checked) if (o.pageGtin.isNotEmpty) o.pageGtin};
  final confirmedGtin = gtins.length == 1 && checked.every((o) => o.pageGtin.isEmpty || o.pageGtin == gtins.first) && (p.gtin.isEmpty || p.gtin == gtins.first) ? gtins.first : '';
  final rest = [
    for (final o in p.offers)
      if (!o.checked && const {'not_confirmed', 'link_only', 'pending', 'cancelled', 'error'}.contains(o.status)) o,
  ];
  final urls = <String>[];
  for (final o in [...checked, ...rest]) {
    if (!urls.contains(o.url)) urls.add(o.url);
  }
  w = w.copyWith(
    title: p.title,
    gtin: p.gtin.isNotEmpty ? p.gtin : confirmedGtin,
    model: p.model,
    variant: p.variant,
    condition: p.condition,
    seedUrls: urls,
    areaId: area?.id,
    vendorListId: listOk ? () => c.vendorListId : null,
  );
  return w;
}

/// Whether a checked offer fits the budget: only with a delivered total the page confirmed
/// (shipping to the area known) in the budget's currency; null when that can't be said.
bool? fitsBudget(SearchConstraints c, SearchOffer o) {
  if (!o.checked || o.shippingMinor == null || o.ships == false || !c.hasBudget || o.comparedCurrency != c.budgetCurrency) return null;
  final (lo, hi) = c.budgetRange;
  if (lo == null && hi == null) return null;
  final m = o.comparedMinor!;
  return (lo == null || m >= lo) && (hi == null || m <= hi);
}
