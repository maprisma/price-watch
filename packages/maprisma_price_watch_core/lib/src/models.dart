/// What Price Watch keeps: watches, the shops' offers for them, price samples, areas and vendor
/// lists. Plain values with JSON forms (the CLI's output and the store's JSON columns).
library;

/// Payment methods a watch can ask for (schema.org / GoodRelations names map onto these).
const paymentMethodIds = <String>['paypal', 'card', 'bank_transfer', 'invoice', 'direct_debit', 'cash_on_delivery'];

/// Conditions of a product.
const conditionIds = <String>['new', 'used', 'refurbished', 'any'];

/// What happens with an offer whose required value (shipping, delivery, payment) is unknown:
/// shown flagged (no constrained alert), left out, or counted as a match.
const unknownHandlingIds = <String>['flag', 'exclude', 'accept'];

/// When a lower price counts as a drop.
final class DropRule {
  const DropRule.any() : kind = 'any', value = null;
  const DropRule.below(int minor) : kind = 'below', value = minor;
  const DropRule.percent(int percent) : kind = 'percent', value = percent;

  /// 'any' · 'below' (value: a target price in the area currency's minor units) · 'percent'
  /// (value: at least that many percent lower than the previous check).
  final String kind;
  final int? value;

  static DropRule fromJson(Object? json) {
    if (json is Map) {
      final kind = json['kind'], value = json['value'];
      if (kind == 'below' && value is int && value > 0) return DropRule.below(value);
      if (kind == 'percent' && value is int && value >= 1 && value <= 90) return DropRule.percent(value);
    }
    return const DropRule.any();
  }

  Map<String, Object?> toJson() => {'kind': kind, if (value != null) 'value': value};

  @override
  bool operator ==(Object other) => other is DropRule && other.kind == kind && other.value == value;
  @override
  int get hashCode => Object.hash(kind, value);
}

/// An area: where the goods go (the destination countries, ISO 3166 alpha-2) and the currency
/// prices are compared in.
final class Area {
  Area({this.id = 0, required this.name, required this.countries, required this.currency, this.builtin = false, this.position = 0});
  final int id;
  final String name;
  final List<String> countries;
  final String currency;

  /// One of the four the app starts with (still editable).
  final bool builtin;
  final int position;

  Area copyWith({String? name, List<String>? countries, String? currency}) =>
      Area(id: id, name: name ?? this.name, countries: countries ?? this.countries, currency: currency ?? this.currency, builtin: builtin, position: position);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'countries': countries, 'currency': currency, 'builtin': builtin, 'position': position};
}

/// The EU's 27 members (2026).
const euCountries = <String>[
  'AT', 'BE', 'BG', 'HR', 'CY', 'CZ', 'DK', 'EE', 'FI', 'FR', 'DE', 'GR', 'HU', 'IE',
  'IT', 'LV', 'LT', 'LU', 'MT', 'NL', 'PL', 'PT', 'RO', 'SK', 'SI', 'ES', 'SE',
];

/// The areas a new database starts with.
final defaultAreas = <Area>[
  Area(name: 'Germany', countries: const ['DE'], currency: 'EUR', builtin: true),
  Area(name: 'EU', countries: euCountries, currency: 'EUR', builtin: true),
  Area(name: 'America', countries: const ['US'], currency: 'USD', builtin: true),
  Area(name: 'Japan', countries: const ['JP'], currency: 'JPY', builtin: true),
];

/// A shop in a vendor list. [linkOnly]: never fetched (Amazon and others that don't want bots):
/// shown as a link to check in the browser and taken as pasted URLs.
final class Vendor {
  Vendor({
    this.id = 0,
    this.listId = 0,
    required this.name,
    required this.domains,
    this.note = '',
    this.linkOnly = false,
    this.position = 0,
    this.searchUrl = '',
    this.searchSource = '',
    this.searchCheckedAt,
    this.countries = const [],
  });
  final int id, listId;
  final String name;
  final List<String> domains;
  final String note;
  final bool linkOnly;
  final int position;

  /// The shop's own search page (Find shops): `https://…{q}…`, '' = none known.
  final String searchUrl;

  /// Where [searchUrl] came from: user · detected · starter, 'none' = looked for on the home page
  /// and not found ([searchCheckedAt]), '' = never looked for.
  final String searchSource;
  final DateTime? searchCheckedAt;

  /// The destination countries the shop serves (ISO codes; empty = any area). Starter shops
  /// name theirs, so a watch's area picks the right ones.
  final List<String> countries;

  /// Whether [host] is one of the vendor's domains or below one ("www.thomann.de" for "thomann.de").
  bool matches(String host) {
    final h = host.toLowerCase();
    return domains.any((d) => h == d || h.endsWith('.$d'));
  }

  /// Whether the shop serves one of [areaCountries] (or says nothing).
  bool serves(List<String> areaCountries) => countries.isEmpty || countries.any(areaCountries.contains);

  Vendor copyWith({String? name, List<String>? domains, String? note, bool? linkOnly, String? searchUrl, String? searchSource, List<String>? countries}) => Vendor(
    id: id,
    listId: listId,
    name: name ?? this.name,
    domains: domains ?? this.domains,
    note: note ?? this.note,
    linkOnly: linkOnly ?? this.linkOnly,
    position: position,
    searchUrl: searchUrl ?? this.searchUrl,
    searchSource: searchSource ?? this.searchSource,
    searchCheckedAt: searchCheckedAt,
    countries: countries ?? this.countries,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'list_id': listId,
    'name': name,
    'domains': domains,
    'note': note,
    'link_only': linkOnly,
    'position': position,
    'search_url': searchUrl,
    'search_source': searchSource,
    'search_checked_at': searchCheckedAt?.toUtc().toIso8601String(),
    'countries': countries,
  };
}

/// A named, ordered list of shops: [mode] 'prefer' (checked and shown first) or 'only'.
final class VendorList {
  VendorList({this.id = 0, required this.name, this.mode = 'prefer', this.vendors = const [], this.position = 0, this.kind = ''});
  final int id;
  final String name, mode;

  /// 'starter' for Price Watch's own starter shops (Find shops), else ''.
  final String kind;
  bool get starter => kind == 'starter';
  final List<Vendor> vendors;
  final int position;

  /// The vendor [host] belongs to, if any.
  Vendor? vendorFor(String host) {
    for (final v in vendors) {
      if (v.matches(host)) return v;
    }
    return null;
  }

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'mode': mode, 'kind': kind, 'position': position, 'vendors': [for (final v in vendors) v.toJson()]};
}

/// One product watched for a while in an area.
final class Watch {
  Watch({
    this.id = 0,
    required this.title,
    this.gtin = '',
    this.model = '',
    this.variant = '',
    this.condition = 'new',
    this.seedUrls = const [],
    required this.areaId,
    this.periodFrom,
    this.periodTo,
    this.periodDays = 90,
    this.intervalMinutes = 1440,
    this.maxDeliveryDays,
    this.paymentMethods = const [],
    this.unknownHandling = 'flag',
    this.sellerLimit = 50,
    this.vendorListId,
    this.dropRule = const DropRule.any(),
    this.notify = true,
    this.paused = false,
    this.snoozedUntil,
    DateTime? createdAt,
    DateTime? updatedAt,
    this.lastCheckAt,
    this.lastCheckStatus = '',
    this.shopsFound = 0,
    this.shopsFoundAt,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? createdAt ?? DateTime.now();

  final int id;
  final String title;

  /// The product's identity: EAN/GTIN, model, variant (colour, size), condition.
  final String gtin, model, variant, condition;

  /// Product pages to check (pasted or found).
  final List<String> seedUrls;
  final int areaId;

  /// The period: [periodFrom]–[periodTo] (dates, local), or [periodDays] from the start
  /// ([periodFrom] or the day the watch was made).
  final DateTime? periodFrom, periodTo;
  final int periodDays;
  final int intervalMinutes;

  /// At most this many days until delivery (null: any).
  final int? maxDeliveryDays;
  final List<String> paymentMethods;
  final String unknownHandling;
  final int sellerLimit;
  final int? vendorListId;
  final DropRule dropRule;
  final bool notify, paused;

  /// Alerts muted until then (checks go on).
  final DateTime? snoozedUntil;
  final DateTime createdAt, updatedAt;
  final DateTime? lastCheckAt;
  final String lastCheckStatus;

  /// Find shops added this many product pages by itself, at [shopsFoundAt] (the note on the
  /// watch: "N shops found automatically on …"); 0 = none.
  final int shopsFound;
  final DateTime? shopsFoundAt;

  DateTime get periodStart => periodFrom ?? DateTime(createdAt.year, createdAt.month, createdAt.day);

  /// The end of the period (exclusive): the day after [periodTo], or start + days.
  DateTime get periodEnd {
    final to = periodTo;
    if (to != null) return DateTime(to.year, to.month, to.day + 1);
    final s = periodStart;
    return DateTime(s.year, s.month, s.day + periodDays);
  }

  /// How much of the period has passed (0…1).
  double periodUsed(DateTime now) {
    final total = periodEnd.difference(periodStart).inSeconds;
    if (total <= 0) return 1;
    return (now.difference(periodStart).inSeconds / total).clamp(0, 1).toDouble();
  }

  bool ended(DateTime now) => !now.isBefore(periodEnd);
  bool started(DateTime now) => !now.isBefore(periodStart);
  bool snoozed(DateTime now) => snoozedUntil != null && now.isBefore(snoozedUntil!);

  /// When the next check is due (null: paused or the period is over). Overdue = now.
  DateTime? nextCheck(DateTime now) {
    if (paused || ended(now)) return null;
    final last = lastCheckAt;
    var next = last == null ? now : last.add(Duration(minutes: intervalMinutes));
    if (next.isBefore(periodStart)) next = periodStart;
    final due = next.isBefore(now) ? now : next;
    return due.isBefore(periodEnd) ? due : null;
  }

  Watch copyWith({
    int? id,
    String? title,
    String? gtin,
    String? model,
    String? variant,
    String? condition,
    List<String>? seedUrls,
    int? areaId,
    DateTime? Function()? periodFrom,
    DateTime? Function()? periodTo,
    int? periodDays,
    int? intervalMinutes,
    int? Function()? maxDeliveryDays,
    List<String>? paymentMethods,
    String? unknownHandling,
    int? sellerLimit,
    int? Function()? vendorListId,
    DropRule? dropRule,
    bool? notify,
    bool? paused,
    DateTime? Function()? snoozedUntil,
    DateTime? lastCheckAt,
    String? lastCheckStatus,
  }) => Watch(
    id: id ?? this.id,
    title: title ?? this.title,
    gtin: gtin ?? this.gtin,
    model: model ?? this.model,
    variant: variant ?? this.variant,
    condition: condition ?? this.condition,
    seedUrls: seedUrls ?? this.seedUrls,
    areaId: areaId ?? this.areaId,
    periodFrom: periodFrom != null ? periodFrom() : this.periodFrom,
    periodTo: periodTo != null ? periodTo() : this.periodTo,
    periodDays: periodDays ?? this.periodDays,
    intervalMinutes: intervalMinutes ?? this.intervalMinutes,
    maxDeliveryDays: maxDeliveryDays != null ? maxDeliveryDays() : this.maxDeliveryDays,
    paymentMethods: paymentMethods ?? this.paymentMethods,
    unknownHandling: unknownHandling ?? this.unknownHandling,
    sellerLimit: sellerLimit ?? this.sellerLimit,
    vendorListId: vendorListId != null ? vendorListId() : this.vendorListId,
    dropRule: dropRule ?? this.dropRule,
    notify: notify ?? this.notify,
    paused: paused ?? this.paused,
    snoozedUntil: snoozedUntil != null ? snoozedUntil() : this.snoozedUntil,
    createdAt: createdAt,
    updatedAt: updatedAt,
    lastCheckAt: lastCheckAt ?? this.lastCheckAt,
    lastCheckStatus: lastCheckStatus ?? this.lastCheckStatus,
    shopsFound: shopsFound,
    shopsFoundAt: shopsFoundAt,
  );

  /// What a watch can be made from (CLI `--json`, the dialog): unknown keys are ignored,
  /// broken values refused with [FormatException].
  static Watch fromJson(Map<String, Object?> j, {Watch? base}) {
    T pick<T>(String key, T fallback, bool Function(Object?) ok) {
      if (!j.containsKey(key)) return fallback;
      final v = j[key];
      if (!ok(v)) throw FormatException('bad value for $key', '$v');
      return v as T;
    }

    DateTime? date(String key, DateTime? fallback) {
      if (!j.containsKey(key)) return fallback;
      final v = j[key];
      if (v == null) return null;
      final d = v is String ? DateTime.tryParse(v) : null;
      if (d == null) throw FormatException('bad date for $key', '$v');
      return DateTime(d.year, d.month, d.day);
    }

    List<String> strings(String key, List<String> fallback) {
      if (!j.containsKey(key)) return fallback;
      final v = j[key];
      if (v is! List || v.any((e) => e is! String)) throw FormatException('bad list for $key');
      return [for (final e in v) (e as String).trim()].where((e) => e.isNotEmpty).toList();
    }

    final b = base;
    final payment = strings('payment_methods', b?.paymentMethods ?? const []);
    if (payment.any((p) => !paymentMethodIds.contains(p))) throw const FormatException('unknown payment method');
    final title = pick<String>('title', b?.title ?? '', (v) => v is String).trim();
    return Watch(
      id: b?.id ?? 0,
      title: title,
      gtin: pick<String>('gtin', b?.gtin ?? '', (v) => v is String && RegExp(r'^\d{0,14}$').hasMatch(v)),
      model: pick<String>('model', b?.model ?? '', (v) => v is String).trim(),
      variant: pick<String>('variant', b?.variant ?? '', (v) => v is String).trim(),
      condition: pick<String>('condition', b?.condition ?? 'new', (v) => conditionIds.contains(v)),
      seedUrls: strings('seed_urls', b?.seedUrls ?? const []),
      areaId: pick<int>('area_id', b?.areaId ?? 1, (v) => v is int && v > 0),
      periodFrom: date('period_from', b?.periodFrom),
      periodTo: date('period_to', b?.periodTo),
      periodDays: pick<int>('period_days', b?.periodDays ?? 30, (v) => v is int && v >= 1 && v <= 365),
      intervalMinutes: pick<int>('interval_minutes', b?.intervalMinutes ?? 1440, (v) => v is int && v >= 15 && v <= 10080),
      maxDeliveryDays: pick<int?>('max_delivery_days', b?.maxDeliveryDays, (v) => v == null || (v is int && v >= 0 && v <= 90)),
      paymentMethods: payment,
      unknownHandling: pick<String>('unknown_handling', b?.unknownHandling ?? 'flag', (v) => unknownHandlingIds.contains(v)),
      sellerLimit: pick<int>('seller_limit', b?.sellerLimit ?? 10, (v) => v is int && v >= 1 && v <= 50),
      vendorListId: pick<int?>('vendor_list_id', b?.vendorListId, (v) => v == null || (v is int && v > 0)),
      dropRule: j.containsKey('drop_rule') ? DropRule.fromJson(j['drop_rule']) : (b?.dropRule ?? const DropRule.any()),
      notify: pick<bool>('notify', b?.notify ?? true, (v) => v is bool),
      paused: pick<bool>('paused', b?.paused ?? false, (v) => v is bool),
      snoozedUntil: j.containsKey('snoozed_until')
          ? (j['snoozed_until'] == null ? null : DateTime.tryParse('${j['snoozed_until']}'))
          : b?.snoozedUntil,
      createdAt: b?.createdAt,
      updatedAt: b?.updatedAt,
      lastCheckAt: b?.lastCheckAt,
      lastCheckStatus: b?.lastCheckStatus ?? '',
      shopsFound: b?.shopsFound ?? 0,
      shopsFoundAt: b?.shopsFoundAt,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'gtin': gtin,
    'model': model,
    'variant': variant,
    'condition': condition,
    'seed_urls': seedUrls,
    'area_id': areaId,
    'period_from': _day(periodFrom),
    'period_to': _day(periodTo),
    'period_days': periodDays,
    'interval_minutes': intervalMinutes,
    'max_delivery_days': maxDeliveryDays,
    'payment_methods': paymentMethods,
    'unknown_handling': unknownHandling,
    'seller_limit': sellerLimit,
    'vendor_list_id': vendorListId,
    'drop_rule': dropRule.toJson(),
    'notify': notify,
    'paused': paused,
    'snoozed_until': snoozedUntil?.toUtc().toIso8601String(),
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'last_check_at': lastCheckAt?.toUtc().toIso8601String(),
    'last_check_status': lastCheckStatus,
    'shops_found': shopsFound,
    'shops_found_at': shopsFoundAt?.toUtc().toIso8601String(),
  };
}

String? _day(DateTime? d) => d == null
    ? null
    : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// A shop's offer for a watch, as last checked. Unknown values are null, never guessed.
final class Offer {
  Offer({
    this.id = 0,
    required this.watchId,
    required this.url,
    required this.domain,
    this.shopName = '',
    this.title = '',
    this.image = '',
    this.priceMinor,
    this.currency,
    this.shippingMinor,
    this.deliveryMinDays,
    this.deliveryMaxDays,
    this.availability,
    this.paymentMethods,
    this.seller = '',
    this.gtin = '',
    this.mpn = '',
    this.sku = '',
    this.brand = '',
    this.aggregate = false,
    this.comparedMinor,
    this.comparedCurrency,
    this.fxDate,
    this.lastCheckedAt,
    this.status = 'pending',
    this.error = '',
    this.linkOnly = false,
    this.ships,
    this.finalUrl = '',
    this.shopId,
    this.sellerId = '',
  });

  final int id, watchId;

  /// The marketplace's own identity of the seller (a profile URL's key or a seller id, see
  /// domains.dart sellerIdFrom); '' when the page gives none ([seller] is only a display name).
  final String sellerId;

  /// The shop it belongs to (shops.dart; null: not linked yet).
  final int? shopId;

  /// [url] is the product page as given (the offer's key); [finalUrl] where it led after
  /// redirects, and [domain] that page's shop.
  final String url, domain, shopName, title, image, finalUrl;

  /// Whether the shop delivers to the area: true (an option reaches it), false (it says it
  /// doesn't, or ships only to other countries), null (the page doesn't say).
  final bool? ships;
  final int? priceMinor;
  final String? currency;

  /// Shipping to the area as the shop quotes it (0: free; null: unknown).
  final int? shippingMinor;
  final int? deliveryMinDays, deliveryMaxDays;

  /// schema.org availability as a word: in_stock, out_of_stock, pre_order, back_order, … (null: unknown).
  final String? availability;

  /// The shop's claims (null: the page says nothing; [] would mean an empty list).
  final List<String>? paymentMethods;
  final String seller, gtin, mpn, sku, brand;

  /// The price is an AggregateOffer's lowPrice: maybe another variant.
  final bool aggregate;

  /// Item + known shipping in the area's currency, at the ECB rate of [fxDate].
  final int? comparedMinor;
  final String? comparedCurrency, fxDate;
  final DateTime? lastCheckedAt;

  /// pending · ok · no_price · mismatch (the page shows another product) · blocked (robots.txt,
  /// or a redirect to a shop the watch may not read) · error · link_only
  final String status;
  final String error;
  final bool linkOnly;

  Map<String, Object?> toJson() => {
    'id': id,
    'watch_id': watchId,
    'url': url,
    'domain': domain,
    'shop_name': shopName,
    'title': title,
    'image': image,
    'price_minor': priceMinor,
    'currency': currency,
    'shipping_minor': shippingMinor,
    'delivery_min_days': deliveryMinDays,
    'delivery_max_days': deliveryMaxDays,
    'availability': availability,
    'payment_methods': paymentMethods,
    'seller': seller,
    'gtin': gtin,
    'mpn': mpn,
    'sku': sku,
    'brand': brand,
    'aggregate': aggregate,
    'compared_minor': comparedMinor,
    'compared_currency': comparedCurrency,
    'fx_date': fxDate,
    'last_checked_at': lastCheckedAt?.toUtc().toIso8601String(),
    'status': status,
    'error': error,
    'link_only': linkOnly,
    'ships': ships,
    'final_url': finalUrl,
    'shop_id': shopId,
    'seller_id': sellerId,
  };
}

/// One price seen at one check.
final class PriceSample {
  PriceSample({
    this.id = 0,
    required this.offerId,
    required this.watchId,
    this.runId,
    required this.at,
    required this.priceMinor,
    required this.currency,
    this.shippingMinor,
    this.comparedMinor,
    this.comparedCurrency,
    this.fxRate,
    this.fxDate,
    this.availability,
    this.eligible = true,
    this.alertable = false,
    this.evidence = false,
    this.deliveryMaxDays,
    this.paymentMethods,
    this.ships,
    this.aggregate = false,
  });
  final int id, offerId, watchId;

  /// What it was judged by is kept with it ([deliveryMaxDays], [paymentMethods], [ships],
  /// [aggregate]; schema 9): a change of the watch's parameters judges it again from this, never
  /// from the offer as it is later. False for samples from before.
  final bool evidence;
  final int? deliveryMaxDays;
  final List<String>? paymentMethods;
  final bool? ships;
  final bool aggregate;

  /// Met the watch's constraints (delivery, payment, condition, stock) at that check.
  final bool eligible;

  /// May raise an alert: eligible, and nothing the watch asks for is unknown (unless the watch
  /// counts unknowns as fine). See drops.dart.
  final bool alertable;
  final int? runId;
  final DateTime at;
  final int priceMinor;
  final String currency;
  final int? shippingMinor, comparedMinor;
  final String? comparedCurrency;

  /// Units of the compared currency per unit of the shop's, and the ECB date it is from.
  final double? fxRate;
  final String? fxDate;
  final String? availability;

  Map<String, Object?> toJson() => {
    'id': id,
    'offer_id': offerId,
    'watch_id': watchId,
    'run_id': runId,
    'at': at.toUtc().toIso8601String(),
    'price_minor': priceMinor,
    'currency': currency,
    'shipping_minor': shippingMinor,
    'compared_minor': comparedMinor,
    'compared_currency': comparedCurrency,
    'fx_rate': fxRate,
    'fx_date': fxDate,
    'availability': availability,
    'eligible': eligible,
    'alertable': alertable,
  };
}

/// A price drop found by a check: the best alertable price against the previous successful
/// check's ([oldMinor] → [newMinor], in [currency]), at the shop of the new best offer.
final class AlertEvent {
  AlertEvent({
    this.id = 0,
    required this.watchId,
    this.runId,
    this.batchId,
    required this.at,
    this.kind = 'drop',
    this.oldMinor,
    this.newMinor,
    this.currency = '',
    this.offerId,
    this.shop = '',
    this.url = '',
    this.rule = '',
    this.muted = false,
    this.notified = false,
    this.seen = false,
    this.attempts = 0,
    this.lastAttemptAt,
    this.gaveUp = false,
  });
  final int id, watchId;
  final int? runId, batchId, offerId;

  /// Failed notification attempts, the last one, and whether delivery was given up.
  final int attempts;
  final DateTime? lastAttemptAt;
  final bool gaveUp;
  final DateTime at;

  /// 'drop'.
  final String kind;
  final int? oldMinor, newMinor;
  final String currency, shop, url;

  /// The watch's drop rule when it fired: any · below · percent.
  final String rule;

  /// Snoozed or the watch's alerts off when it happened: kept, but no notification.
  final bool muted;

  /// A desktop notification was sent for it.
  final bool notified;

  /// Read in the window.
  final bool seen;

  /// How much lower, in whole percent (at least 1 for any drop).
  int get percent {
    final o = oldMinor, n = newMinor;
    if (o == null || n == null || o <= 0 || n >= o) return 0;
    final p = ((o - n) * 100 / o).round();
    return p < 1 ? 1 : p;
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'watch_id': watchId,
    'run_id': runId,
    'batch_id': batchId,
    'at': at.toUtc().toIso8601String(),
    'kind': kind,
    'old_minor': oldMinor,
    'new_minor': newMinor,
    'currency': currency,
    'percent': percent,
    'offer_id': offerId,
    'shop': shop,
    'url': url,
    'rule': rule,
    'muted': muted,
    'notified': notified,
    'seen': seen,
    'attempts': attempts,
    'gave_up': gaveUp,
  };
}

/// One batch of checks: a timer tick, Check all now, or Check now on one watch.
final class RunBatch {
  RunBatch({
    required this.id,
    required this.startedAt,
    this.finishedAt,
    this.trigger = 'manual',
    this.status = 'running',
    this.watches = 0,
    this.drops = 0,
    this.errors = 0,
    this.blocked = 0,
    this.note = '',
  });
  final int id;
  final DateTime startedAt;
  final DateTime? finishedAt;

  /// manual (the window) · timer · tray (Check all now in the bar menu) · cli
  final String trigger;

  /// running · ok · partial · failed
  final String status;

  /// Watches checked, drops found, pages that failed, pages a shop's robots.txt or a redirect kept us from.
  final int watches, drops, errors, blocked;
  final String note;

  Map<String, Object?> toJson() => {
    'id': id,
    'started_at': startedAt.toUtc().toIso8601String(),
    'finished_at': finishedAt?.toUtc().toIso8601String(),
    'trigger': trigger,
    'status': status,
    'watches': watches,
    'drops': drops,
    'errors': errors,
    'blocked': blocked,
    'note': note,
  };
}

/// A watch's best eligible price at its last two checks (for the card: best price + change).
final class BestPrice {
  const BestPrice({required this.minor, required this.currency, this.previousMinor, this.offerId});
  final int minor;
  final String currency;
  final int? previousMinor;
  final int? offerId;
  int? get change => previousMinor == null ? null : minor - previousMinor!;
}

/// A named set of watch parameters (Default parameters): new watches start from the default
/// set, and the dialog's "Start from" applies any of them.
final class ParamSet {
  ParamSet({
    this.id = 0,
    required this.name,
    this.isDefault = false,
    this.areaId = 1,
    this.periodDays = 90,
    this.intervalMinutes = 1440,
    this.maxDeliveryDays,
    this.paymentMethods = const [],
    this.unknownHandling = 'flag',
    this.sellerLimit = 50,
    this.vendorListId,
    this.dropRule = const DropRule.any(),
    this.notify = true,
    this.position = 0,
  });

  /// What a new database starts with: the user's country's area (else Germany), 90 days, daily,
  /// every picked page (50), any drop.
  static final standard = ParamSet(name: 'Standard', isDefault: true);

  final int id;
  final String name;
  final bool isDefault;
  final int areaId, periodDays, intervalMinutes, sellerLimit, position;
  final int? maxDeliveryDays, vendorListId;
  final List<String> paymentMethods;
  final String unknownHandling;
  final DropRule dropRule;
  final bool notify;

  /// The parameters as watch JSON keys (what [Watch.fromJson] takes).
  Map<String, Object?> get params => {
    'area_id': areaId,
    'period_days': periodDays,
    'interval_minutes': intervalMinutes,
    'max_delivery_days': maxDeliveryDays,
    'payment_methods': paymentMethods,
    'unknown_handling': unknownHandling,
    'seller_limit': sellerLimit,
    'vendor_list_id': vendorListId,
    'drop_rule': dropRule.toJson(),
    'notify': notify,
  };

  /// From stored params; broken or missing values fall back to the standard ones.
  static ParamSet fromParams({int id = 0, required String name, bool isDefault = false, Object? params, int position = 0}) {
    final j = params is Map ? Map<String, Object?>.from(params) : <String, Object?>{};
    Watch w;
    try {
      w = Watch.fromJson(j, base: Watch(title: name, areaId: 1));
    } on FormatException {
      w = Watch(title: name, areaId: 1);
    }
    return ParamSet(
      id: id,
      name: name,
      isDefault: isDefault,
      areaId: w.areaId,
      periodDays: w.periodDays,
      intervalMinutes: w.intervalMinutes,
      maxDeliveryDays: w.maxDeliveryDays,
      paymentMethods: w.paymentMethods,
      unknownHandling: w.unknownHandling,
      sellerLimit: w.sellerLimit,
      vendorListId: w.vendorListId,
      dropRule: w.dropRule,
      notify: w.notify,
      position: position,
    );
  }

  /// The parameters of [w] as a set named [name].
  static ParamSet fromWatch(Watch w, {int id = 0, required String name, bool isDefault = false}) =>
      fromParams(id: id, name: name, isDefault: isDefault, params: w.toJson());

  /// [w] with this set's parameters (identity, URLs and period dates stay).
  Watch applyTo(Watch w) => Watch.fromJson({...params, 'period_from': null, 'period_to': null}, base: w);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'is_default': isDefault, 'position': position, 'params': params};
}
