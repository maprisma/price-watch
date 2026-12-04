/// What a product page says about itself: schema.org Product / Offer / AggregateOffer from
/// JSON-LD (every block, @graph, arrays, @id references), else microdata (itemprop), else
/// OpenGraph's product:price. Unknown stays unknown: nothing is guessed from the page's text.
/// Page content is data: it is only parsed, never followed or run.
library;

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import 'money.dart';

/// Shipping to some countries, as an OfferShippingDetails says it.
final class ShippingOption {
  ShippingOption({this.rateMinor, this.currency, this.countries = const [], this.handlingMin, this.handlingMax, this.transitMin, this.transitMax, this.doesNotShip = false});

  /// `doesNotShip: true`: the shop says it does not deliver to [countries].
  final bool doesNotShip;

  /// The rate in [currency]'s minor units (0: free; null: not said).
  final int? rateMinor;
  final String? currency;

  /// ISO 3166 alpha-2 codes it applies to (empty: not said, taken as anywhere).
  final List<String> countries;
  final int? handlingMin, handlingMax, transitMin, transitMax;

  /// Days until delivery (handling + transit), when both parts are known. A part given only as
  /// a minimum ("at least 2 days") leaves the maximum unknown, never the minimum taken for it.
  int? get deliveryMin => handlingMin != null && transitMin != null ? handlingMin! + transitMin! : null;
  int? get deliveryMax => handlingMax != null && transitMax != null ? handlingMax! + transitMax! : null;

  bool reaches(List<String> destination) => countries.isEmpty || destination.any(countries.contains);

  Map<String, Object?> toJson() => {
    if (doesNotShip) 'does_not_ship': true,
    'rate_minor': rateMinor,
    'currency': currency,
    'countries': countries,
    'handling_days': [handlingMin, handlingMax],
    'transit_days': [transitMin, transitMax],
    'delivery_days': [deliveryMin, deliveryMax],
  };
}

final class ExtractedOffer {
  ExtractedOffer({
    this.priceMinor,
    this.currency,
    this.availability,
    this.shipping = const [],
    this.paymentMethods,
    this.seller = '',
    this.sellerRefs = const [],
    this.url = '',
    this.aggregate = false,
    this.offerCount,
    this.condition,
  });

  /// Where the page points for its seller (JSON-LD seller `@id` and `url`, absolute): on a
  /// marketplace one of them may be the seller's profile (domains.dart, sellerIdFrom).
  final List<String> sellerRefs;
  final int? priceMinor;
  final String? currency, availability, condition;
  final List<ShippingOption> shipping;

  /// The shop's claims (null: not said).
  final List<String>? paymentMethods;
  final String seller, url;

  /// From an AggregateOffer's lowPrice: may be another variant.
  final bool aggregate;
  final int? offerCount;

  Map<String, Object?> toJson() => {
    'price_minor': priceMinor,
    'currency': currency,
    'availability': availability,
    'condition': condition,
    'shipping': [for (final s in shipping) s.toJson()],
    'payment_methods': paymentMethods,
    'seller': seller,
    if (sellerRefs.isNotEmpty) 'seller_refs': sellerRefs,
    'url': url,
    'aggregate': aggregate,
    if (aggregate) 'note': 'lowPrice of an AggregateOffer: may be another variant',
    'offer_count': offerCount,
  };
}

final class ExtractedProduct {
  ExtractedProduct({this.name = '', this.brand = '', this.image = '', this.gtin = '', this.mpn = '', this.sku = '', this.offers = const []});
  final String name, brand, image, gtin, mpn, sku;
  final List<ExtractedOffer> offers;

  Map<String, Object?> toJson() => {
    'name': name,
    'brand': brand,
    'image': image,
    'gtin': gtin,
    'mpn': mpn,
    'sku': sku,
    'offers': [for (final o in offers) o.toJson()],
  };
}

/// What was found and where: jsonld, microdata, opengraph or none.
final class Extraction {
  Extraction({required this.source, this.products = const [], this.siteName = ''});
  final String source;
  final List<ExtractedProduct> products;
  final String siteName;

  bool get found => products.any((p) => p.offers.any((o) => o.priceMinor != null));

  /// The product a watch with this identity means, or null: with a [gtin] only the product
  /// with that GTIN; else with a [model] one whose MPN, SKU or name names it; with a [variant]
  /// only one whose name or SKU names it too. Without any identity the page's first product
  /// (its main one). Never another product with a price instead: that is a mismatch.
  ExtractedProduct? product({String gtin = '', String model = '', String variant = ''}) {
    if (products.isEmpty) return null;
    bool rest(ExtractedProduct p) => (model.isEmpty || namesModel(p, model)) && (variant.isEmpty || namesWord(p, variant));
    if (gtin.isNotEmpty) {
      for (final p in products) {
        // the GTIN matches, and a model or variant the watch also names must not contradict it
        if (_sameGtin(p.gtin, gtin)) return rest(p) ? p : null;
      }
      // a product without a GTIN may still be it when the model says so
      if (model.isEmpty) return null;
      return products.where((p) => p.gtin.isEmpty && rest(p)).firstOrNull;
    }
    if (model.isNotEmpty || variant.isNotEmpty) return products.where(rest).firstOrNull;
    return products.first;
  }

  /// Lower-case words of [s] (letters and digits; every other character separates).
  static List<String> _tokens(String s) => s.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((t) => t.isNotEmpty).toList();

  /// Whether the words of [phrase] appear in [text] as whole words, joined or not: "CG-182C"
  /// names "Yamaha CG182C" and "CG 182 C", but "C40" never names "C40II".
  static bool _phraseIn(String phrase, String text) {
    final want = _tokens(phrase).join();
    if (want.isEmpty) return false;
    final t = _tokens(text);
    for (var i = 0; i < t.length; i++) {
      var joined = '';
      for (var j = i; j < t.length && joined.length < want.length; j++) {
        joined += t[j];
        if (joined == want) return true;
      }
    }
    return false;
  }

  /// [model] is the product's MPN or SKU, or a whole word (group) of its name.
  static bool namesModel(ExtractedProduct p, String model) => [p.mpn, p.sku, p.name].any((x) => _phraseIn(model, x));

  /// [word] (a variant) is a whole word (group) of the product's name, SKU or MPN.
  static bool namesWord(ExtractedProduct p, String word) => [p.name, p.sku, p.mpn].any((x) => _phraseIn(word, x));

  Map<String, Object?> toJson() => {'source': source, 'site_name': siteName, 'products': [for (final p in products) p.toJson()]};
}

/// GTIN-8/12/13/14 compared without leading zeros.
bool _sameGtin(String a, String b) => a.isNotEmpty && b.isNotEmpty && a.replaceFirst(RegExp('^0+'), '') == b.replaceFirst(RegExp('^0+'), '');

/// Deepest element nesting kept when a fetched page is parsed ([parsePage]).
const maxPageDepth = 256;

/// [text] (a fetched page) parsed, with every element below [maxPageDepth] levels dropped: the
/// parser copes with any depth, but walking the tree (its own querySelectorAll too) recurses, and
/// a hostile page can nest far deeper than the call stack. No real page comes near the limit.
dom.Document parsePage(String text) {
  final doc = html.parse(text);
  final stack = <(dom.Node, int)>[(doc, 0)];
  while (stack.isNotEmpty) {
    final (node, depth) = stack.removeLast();
    if (depth >= maxPageDepth) {
      node.nodes.clear();
      continue;
    }
    for (final child in node.nodes) {
      if (child.nodes.isNotEmpty) stack.add((child, depth + 1));
    }
  }
  return doc;
}

/// Reads [page] (HTML text) fetched from [base].
Extraction extractProducts(String page, {Uri? base}) {
  final doc = parsePage(page);
  final site = _meta(doc, 'og:site_name') ?? '';
  final fromLd = _jsonLd(doc, base);
  if (fromLd.isNotEmpty) return Extraction(source: 'jsonld', products: fromLd, siteName: site);
  final fromMicro = _microdata(doc, base);
  if (fromMicro.isNotEmpty) return Extraction(source: 'microdata', products: fromMicro, siteName: site);
  final og = _openGraph(doc, base);
  if (og != null) return Extraction(source: 'opengraph', products: [og], siteName: site);
  return Extraction(source: 'none', siteName: site);
}

// --- JSON-LD ---------------------------------------------------------------------------------

List<ExtractedProduct> _jsonLd(dom.Document doc, Uri? base) {
  final nodes = <Map>[];
  void collect(Object? v, int depth) {
    if (depth > 12) return;
    if (v is List) {
      for (final e in v) {
        collect(e, depth + 1);
      }
    } else if (v is Map) {
      nodes.add(v);
      if (v['@graph'] != null) collect(v['@graph'], depth + 1);
    }
  }

  for (final s in doc.querySelectorAll('script')) {
    final type = (s.attributes['type'] ?? '').toLowerCase().trim();
    if (type != 'application/ld+json') continue;
    var text = s.text.trim();
    text = text.replaceAll(RegExp(r'^\s*(<!--|<!\[CDATA\[)'), '').replaceAll(RegExp(r'(-->|\]\]>)\s*$'), '').trim();
    if (text.isEmpty) continue;
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      // Some shops leave raw newlines in strings: try once without control characters.
      try {
        json = jsonDecode(text.replaceAll(RegExp(r'[\u0000-\u001f]'), ' '));
      } on FormatException {
        continue;
      }
    }
    collect(json, 0);
  }
  final byId = <String, Map>{};
  for (final n in nodes) {
    final id = n['@id'];
    if (id is String && n.length > 1) byId[id] = n;
  }
  Object? deref(Object? v) {
    if (v is Map && v.length == 1 && v['@id'] is String) return byId[v['@id']] ?? v;
    return v;
  }

  final products = <ExtractedProduct>[];
  final seen = <Map>{};
  // A graph can define a variant before the group that supplies its common fields.
  for (final n in [...nodes.where((n) => _isType(n, 'ProductGroup')), ...nodes.where((n) => !_isType(n, 'ProductGroup'))]) {
    if (seen.contains(n)) continue;
    if (_isType(n, 'Product') || _isType(n, 'IndividualProduct') || _isType(n, 'ProductModel')) {
      seen.add(n);
      products.add(_ldProduct(n, deref, base, null));
    } else if (_isType(n, 'ProductGroup')) {
      seen.add(n);
      final variants = n['hasVariant'];
      final list = variants is List ? variants : [?variants];
      for (final v in list) {
        final variant = deref(v);
        if (variant is Map && (_isType(variant, 'Product') || variant['offers'] != null)) {
          seen.add(variant);
          products.add(_ldProduct(variant, deref, base, n));
        }
      }
      if (list.isEmpty) products.add(_ldProduct(n, deref, base, null));
    }
  }
  return products;
}

bool _isType(Map n, String type) {
  final t = n['@type'];
  bool one(Object? v) => v is String && (v == type || v.endsWith('/$type') || v.endsWith(':$type'));
  return t is List ? t.any(one) : one(t);
}

/// A JSON-LD value as text; nested lists and objects are followed at most 8 deep (a page's JSON
/// can nest far deeper than the call stack).
String _str(Object? v, [int depth = 0]) {
  if (v is String) return v.trim();
  if (v is num) return '$v';
  if (depth >= 8) return '';
  if (v is List && v.isNotEmpty) return _str(v.first, depth + 1);
  if (v is Map) return _str(v['name'] ?? v['@value'] ?? v['url'] ?? v['contentUrl'], depth + 1);
  return '';
}

String _url(Object? v, Uri? base) {
  final s = _str(v);
  if (s.isEmpty) return '';
  final u = Uri.tryParse(s);
  if (u == null) return '';
  final full = base != null ? base.resolveUri(u) : u;
  return full.scheme == 'https' || full.scheme == 'http' ? '$full' : '';
}

String _gtinOf(Map n) {
  for (final k in ['gtin', 'gtin13', 'gtin14', 'gtin12', 'gtin8', 'isbn']) {
    final v = _str(n[k]).replaceAll(RegExp(r'[\s-]'), '');
    if (RegExp(r'^\d{8,14}$').hasMatch(v)) return v;
  }
  return '';
}

ExtractedProduct _ldProduct(Map n, Object? Function(Object?) deref, Uri? base, Map? group) {
  final rawOffers = deref(n['offers']) ?? (group == null ? null : deref(group['offers']));
  final offers = <ExtractedOffer>[];
  for (final o in rawOffers is List ? rawOffers : [?rawOffers]) {
    final offer = deref(o);
    if (offer is! Map) continue;
    if (_isType(offer, 'AggregateOffer')) {
      final inner = deref(offer['offers']);
      final list = inner is List ? inner : [?inner];
      final real = [for (final i in list) if (deref(i) case final Map m) _ldOffer(m, deref, base, aggregate: false)];
      if (real.any((r) => r.priceMinor != null)) {
        offers.addAll(real);
      } else {
        offers.add(_ldOffer(offer, deref, base, aggregate: true));
      }
    } else {
      offers.add(_ldOffer(offer, deref, base, aggregate: false));
    }
  }
  final brand = deref(n['brand'] ?? group?['brand']);
  return ExtractedProduct(
    name: _str(n['name']).isNotEmpty ? _str(n['name']) : _str(group?['name']),
    brand: _str(brand),
    image: _url(n['image'] ?? group?['image'], base),
    gtin: _gtinOf(n),
    mpn: _str(n['mpn']),
    sku: _str(n['sku']),
    offers: offers,
  );
}

ExtractedOffer _ldOffer(Map o, Object? Function(Object?) deref, Uri? base, {required bool aggregate}) {
  var currency = normalizeCurrency(_str(o['priceCurrency']));
  Object? priceValue = aggregate ? (o['lowPrice'] ?? o['price']) : o['price'];
  final spec = deref(o['priceSpecification']);
  final specs = spec is List ? spec : [?spec];
  if (priceValue == null || currency == null) {
    for (final s in specs) {
      final sp = deref(s);
      if (sp is! Map) continue;
      // a list price ("strikethrough") is not what you pay
      final type = _str(sp['priceType']);
      if (type.contains('ListPrice') || type.contains('StrikethroughPrice')) continue;
      priceValue ??= sp['price'];
      currency ??= normalizeCurrency(_str(sp['priceCurrency']));
      if (priceValue != null) break;
    }
  }
  final price = currency == null ? null : parseAmount(priceValue, currencyExponent(currency));
  final ship = deref(o['shippingDetails']);
  final shipping = <ShippingOption>[
    for (final s in ship is List ? ship : [?ship])
      if (deref(s) case final Map m) _ldShipping(m, deref, currency),
  ];
  final seller = deref(o['seller']);
  var payment = _payments(o['acceptedPaymentMethod']);
  if (payment == null && seller is Map) payment = _payments(seller['acceptedPaymentMethod']);
  return ExtractedOffer(
    priceMinor: price,
    currency: price == null ? null : currency,
    availability: _availability(_str(o['availability'])),
    condition: _condition(_str(o['itemCondition'])),
    shipping: shipping,
    paymentMethods: payment,
    seller: _str(seller),
    sellerRefs: {
      for (final node in [o['seller'], seller])
        if (node is Map)
          for (final k in ['@id', 'url'])
            if (_url(node[k], base) case final u when u.isNotEmpty) u,
    }.toList(),
    url: _url(o['url'], base),
    aggregate: aggregate,
    offerCount: int.tryParse(_str(o['offerCount'])),
  );
}

ShippingOption _ldShipping(Map s, Object? Function(Object?) deref, String? offerCurrency) {
  final rate = deref(s['shippingRate']);
  int? rateMinor;
  String? currency;
  if (rate is Map) {
    currency = normalizeCurrency(_str(rate['currency'] ?? rate['priceCurrency'])) ?? offerCurrency;
    if (currency != null) rateMinor = parseAmount(rate['value'] ?? rate['price'], currencyExponent(currency));
  } else if (rate != null && offerCurrency != null) {
    currency = offerCurrency;
    rateMinor = parseAmount(rate, currencyExponent(offerCurrency));
  }
  final noShipping = s['doesNotShip'] == true || '${s['doesNotShip']}'.toLowerCase() == 'true';
  if (noShipping) {
    rateMinor = null;
    currency = null;
  }
  final countries = <String>[];
  final dest = deref(s['shippingDestination']);
  for (final d in dest is List ? dest : [?dest]) {
    final region = deref(d);
    final c = region is Map ? region['addressCountry'] : region;
    for (final code in c is List ? c : [?c]) {
      final v = _str(code).toUpperCase();
      if (RegExp(r'^[A-Z]{2}$').hasMatch(v)) countries.add(v);
    }
  }
  final time = deref(s['deliveryTime']);
  (int?, int?) days(Object? v) {
    final q = deref(v);
    if (q is! Map) return (null, null);
    final unit = _str(q['unitCode']).toUpperCase();
    final factor = unit.isEmpty || unit == 'DAY' || unit == 'D' || unit == 'DAYS' ? 1 : (unit == 'WEE' || unit == 'WK' ? 7 : 0);
    if (factor == 0) return (null, null);
    int? n(Object? x) {
      final d = num.tryParse(_str(x));
      return d == null || d < 0 || d > 365 ? null : (d * factor).ceil();
    }

    final single = n(q['value']);
    return (n(q['minValue']) ?? single, n(q['maxValue']) ?? single);
  }

  final (hMin, hMax) = time is Map ? days(time['handlingTime']) : (null, null);
  final (tMin, tMax) = time is Map ? days(time['transitTime']) : (null, null);
  return ShippingOption(rateMinor: rateMinor, currency: rateMinor == null ? null : currency, countries: countries, handlingMin: hMin, handlingMax: hMax, transitMin: tMin, transitMax: tMax, doesNotShip: noShipping);
}

String? _availability(String v) {
  if (v.isEmpty) return null;
  final word = v.split(RegExp(r'[/#:]')).last;
  const known = {
    'InStock': 'in_stock', 'OutOfStock': 'out_of_stock', 'PreOrder': 'pre_order', 'PreSale': 'pre_order',
    'BackOrder': 'back_order', 'LimitedAvailability': 'limited', 'Discontinued': 'discontinued', 'SoldOut': 'out_of_stock',
    'InStoreOnly': 'in_store_only', 'OnlineOnly': 'in_stock', 'MadeToOrder': 'made_to_order',
    'instock': 'in_stock', 'in stock': 'in_stock', 'oos': 'out_of_stock', 'out of stock': 'out_of_stock', 'preorder': 'pre_order',
  };
  return known[word] ?? known[word.toLowerCase()];
}

String? _condition(String v) {
  if (v.isEmpty) return null;
  final w = v.split(RegExp(r'[/#:]')).last.toLowerCase();
  if (w.startsWith('new')) return 'new';
  if (w.startsWith('used')) return 'used';
  if (w.startsWith('refurbished')) return 'refurbished';
  if (w.startsWith('damaged')) return 'used';
  return null;
}

/// GoodRelations / schema.org payment method names → ours (null: nothing said).
List<String>? _payments(Object? v) {
  if (v == null) return null;
  final out = <String>[];
  for (final e in v is List ? v : [v]) {
    final raw = _str(e is Map ? (e['@id'] ?? e['name'] ?? e['@type']) : e);
    final word = raw.split(RegExp(r'[/#:]')).last.toLowerCase().replaceAll(RegExp(r'[\s_-]'), '');
    final id = switch (word) {
      'paypal' => 'paypal',
      'visa' || 'mastercard' || 'americanexpress' || 'amex' || 'dinersclub' || 'discover' || 'jcb' || 'creditcard' || 'paymentcard' => 'card',
      'bybanktransferinadvance' || 'banktransfer' || 'prepayment' || 'checkinadvance' => 'bank_transfer',
      'byinvoice' || 'invoice' => 'invoice',
      'directdebit' || 'sepadirectdebit' => 'direct_debit',
      'cod' || 'cashondelivery' => 'cash_on_delivery',
      _ => null,
    };
    if (id != null && !out.contains(id)) out.add(id);
  }
  return out;
}

// --- microdata -------------------------------------------------------------------------------

bool _itemType(dom.Element e, String type) {
  final t = e.attributes['itemtype'] ?? '';
  return t.split(RegExp(r'\s+')).any((x) => x.endsWith('schema.org/$type'));
}

/// An item scope's properties: name → values (a String, or a nested Map for an itemscope).
Map<String, List<Object>> _scope(dom.Element root, Uri? base, int depth) {
  final props = <String, List<Object>>{};
  // an explicit stack in document order, not recursion: a page can nest elements far deeper
  // than the call stack
  final stack = [...root.children.reversed];
  while (stack.isNotEmpty) {
    final child = stack.removeLast();
    final prop = child.attributes['itemprop'];
    final nested = child.attributes.containsKey('itemscope');
    if (prop != null) {
      final value = nested && depth < 6
          ? <String, Object>{
              '@type': child.attributes['itemtype'] ?? '',
              // a scope's global identifier (a seller's profile on a marketplace)
              if (child.attributes['itemid'] case final id? when id.trim().isNotEmpty) '@id': [id.trim()],
              ..._scope(child, base, depth + 1),
            }
          : _propValue(child, base);
      for (final name in prop.split(RegExp(r'\s+')).where((n) => n.isNotEmpty)) {
        (props[name] ??= []).add(value);
      }
    }
    if (!nested) stack.addAll(child.children.reversed);
  }
  return props;
}

String _propValue(dom.Element e, Uri? base) {
  final content = e.attributes['content'];
  if (content != null) return content.trim();
  switch (e.localName) {
    case 'meta':
      return '';
    case 'a' || 'link' || 'area':
      return _url(e.attributes['href'], base);
    case 'img' || 'source' || 'video' || 'audio' || 'iframe' || 'embed':
      return _url(e.attributes['src'], base);
    case 'data' || 'meter':
      return (e.attributes['value'] ?? e.text).trim();
    case 'time':
      return (e.attributes['datetime'] ?? e.text).trim();
  }
  return e.text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

List<ExtractedProduct> _microdata(dom.Document doc, Uri? base) {
  final out = <ExtractedProduct>[];
  for (final e in doc.querySelectorAll('[itemscope]')) {
    if (!_itemType(e, 'Product')) continue;
    // a product nested in another product's scope is that one's part
    if (e.attributes.containsKey('itemprop')) continue;
    final p = _scope(e, base, 0);
    String first(String k) => p[k]?.whereType<String>().firstOrNull ?? (p[k]?.firstOrNull is Map ? _str(p[k]!.first) : '');
    final offers = <ExtractedOffer>[];
    for (final o in p['offers'] ?? const <Object>[]) {
      if (o is! Map) continue;
      final m = _flatten(o);
      offers.add(_ldOffer(m, (v) => v, base, aggregate: '${m['@type']}'.endsWith('AggregateOffer')));
    }
    out.add(ExtractedProduct(
      name: first('name'),
      brand: first('brand'),
      image: first('image'),
      gtin: _gtinOf({for (final k in ['gtin', 'gtin13', 'gtin14', 'gtin12', 'gtin8']) k: first(k)}),
      mpn: first('mpn'),
      sku: first('sku'),
      offers: offers,
    ));
  }
  return out;
}

/// A microdata scope's single-value lists as plain values (nested scopes too).
Map _flatten(Map m) => {
  for (final e in m.entries)
    e.key: switch (e.value) {
      final List l when l.length == 1 => l.first is Map ? _flatten(l.first as Map) : l.first,
      final List l => [for (final x in l) x is Map ? _flatten(x) : x],
      final Map x => _flatten(x),
      final v => v,
    },
};

// --- OpenGraph -------------------------------------------------------------------------------

String? _meta(dom.Document doc, String property) {
  for (final m in doc.querySelectorAll('meta')) {
    final key = m.attributes['property'] ?? m.attributes['name'];
    if (key != null && key.toLowerCase() == property) {
      final v = m.attributes['content']?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
  }
  return null;
}

ExtractedProduct? _openGraph(dom.Document doc, Uri? base) {
  final amount = _meta(doc, 'product:price:amount') ?? _meta(doc, 'og:price:amount');
  final currency = normalizeCurrency(_meta(doc, 'product:price:currency') ?? _meta(doc, 'og:price:currency'));
  if (amount == null || currency == null) return null;
  final price = parseAmount(amount, currencyExponent(currency));
  if (price == null) return null;
  final shippingAmount = _meta(doc, 'product:shipping_cost:amount');
  final shippingCurrency = normalizeCurrency(_meta(doc, 'product:shipping_cost:currency')) ?? currency;
  final shipping = shippingAmount == null ? null : parseAmount(shippingAmount, currencyExponent(shippingCurrency));
  return ExtractedProduct(
    name: _meta(doc, 'og:title') ?? '',
    brand: _meta(doc, 'product:brand') ?? _meta(doc, 'og:brand') ?? '',
    image: _url(_meta(doc, 'og:image'), base),
    gtin: RegExp(r'^\d{8,14}$').hasMatch(_meta(doc, 'product:ean') ?? _meta(doc, 'product:gtin') ?? '') ? (_meta(doc, 'product:ean') ?? _meta(doc, 'product:gtin'))! : '',
    sku: _meta(doc, 'product:retailer_item_id') ?? '',
    mpn: _meta(doc, 'product:mfr_part_no') ?? '',
    offers: [
      ExtractedOffer(
        priceMinor: price,
        currency: currency,
        availability: _availability(_meta(doc, 'product:availability') ?? _meta(doc, 'og:availability') ?? ''),
        condition: _condition(_meta(doc, 'product:condition') ?? ''),
        shipping: shipping == null ? const [] : [ShippingOption(rateMinor: shipping, currency: shippingCurrency)],
      ),
    ],
  );
}
