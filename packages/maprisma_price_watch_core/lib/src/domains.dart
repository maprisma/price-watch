/// Shop identity by registrable domain (eTLD+1, "www.shop.co.uk" → "shop.co.uk") with the complete
/// Public Suffix List (ICANN and private sections, wildcard and exception rules, all in ASCII form;
/// psl_generated.dart, made by tools/update-psl); every host is made ASCII (IDNA) first. Sellers on real marketplaces (an explicit list of their registrable
/// domains, exact matches only) are shops of their own only when the page gives the marketplace's
/// own seller identity (a profile URL or seller id); a display name is never an identity.
library;

import 'psl_generated.dart';

// --- IDNA: every label in its ASCII form (punycode, RFC 3492) -------------------------------

const _base = 36, _tMin = 1, _tMax = 26, _skew = 38, _damp = 700, _initialBias = 72, _initialN = 128;

int _adapt(int delta, int points, bool first) {
  delta = first ? delta ~/ _damp : delta ~/ 2;
  delta += delta ~/ points;
  var k = 0;
  while (delta > ((_base - _tMin) * _tMax) ~/ 2) {
    delta ~/= _base - _tMin;
    k += _base;
  }
  return k + ((_base - _tMin + 1) * delta) ~/ (delta + _skew);
}

String _digit(int d) => String.fromCharCode(d < 26 ? 0x61 + d : 0x30 + d - 26);

/// RFC 3492 punycode of [input] (without the "xn--" prefix).
String punycodeEncode(String input) {
  final cps = input.runes.toList();
  final out = StringBuffer();
  for (final c in cps) {
    if (c < 0x80) out.writeCharCode(c);
  }
  final b = out.length;
  var h = b;
  if (b > 0) out.write('-');
  var n = _initialN, delta = 0, bias = _initialBias;
  while (h < cps.length) {
    final m = cps.where((c) => c >= n).reduce((a, c) => c < a ? c : a);
    delta += (m - n) * (h + 1);
    n = m;
    for (final c in cps) {
      if (c < n) delta++;
      if (c == n) {
        var q = delta;
        for (var k = _base;; k += _base) {
          final t = k <= bias ? _tMin : (k >= bias + _tMax ? _tMax : k - bias);
          if (q < t) break;
          out.write(_digit(t + (q - t) % (_base - t)));
          q = (q - t) ~/ (_base - t);
        }
        out.write(_digit(q));
        bias = _adapt(delta, h + 1, h == b);
        delta = 0;
        h++;
      }
    }
    delta++;
    n++;
  }
  return out.toString();
}

/// [host] with every label in lower-case ASCII: Unicode labels as "xn--" + punycode, the
/// ideographic and full-width dots as dots, percent-encoded bytes decoded first (so "公司.香港",
/// "xn--55qx5d.香港" and "xn--55qx5d.xn--j6w193g" are one name).
String asciiHost(String host) {
  var h = host;
  if (h.contains('%')) {
    try {
      h = Uri.decodeComponent(h);
    } on ArgumentError {
      // left as it is
    }
  }
  h = h.replaceAll(RegExp('[\u3002\uff0e\uff61]'), '.').toLowerCase();
  return [for (final label in h.split('.')) label.runes.every((c) => c < 0x80) ? label : 'xn--${punycodeEncode(label)}'].join('.');
}

/// The public suffix of [host] by the list's rules (the default rule "*": the last label).
String publicSuffix(String host) {
  final labels = asciiHost(host).split('.');
  var best = 1;
  for (var n = 1; n <= labels.length; n++) {
    final candidate = labels.sublist(labels.length - n).join('.');
    if (pslExceptions.contains(candidate)) return labels.sublist(labels.length - n + 1).join('.');
    final parent = labels.sublist(labels.length - n + 1).join('.');
    if (pslRules.contains(candidate) || (n >= 2 && pslWildcards.contains(parent))) best = n;
  }
  return labels.sublist(labels.length - best).join('.');
}

/// The registrable domain of [host] (lower case, without a trailing dot, a port or a path): the
/// public suffix plus one label. An IP address, a single label or a suffix itself stays as it is.
String registrableDomain(String host) {
  var h = host.trim().toLowerCase();
  h = h.replaceFirst(RegExp(r'^[a-z][a-z0-9+.\-]*://'), '').split('/').first.split('?').first;
  if (h.contains('@')) h = h.split('@').last;
  if (h.startsWith('[')) return h;
  h = h.split(':').first;
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  if (h.isEmpty || RegExp(r'^[\d.]+$').hasMatch(h)) return h;
  h = asciiHost(h);
  final suffix = publicSuffix(h);
  if (h == suffix) return h;
  final rest = h.substring(0, h.length - suffix.length - 1).split('.');
  return '${rest.last}.$suffix';
}

/// The top-level label of [domain] ("de" for "shop.de", "uk" for "shop.co.uk").
String topLevel(String domain) => domain.split('.').last;

/// Real marketplaces (registrable domains, exact): many sellers sell there.
const marketplaceDomains = <String>{
  'ebay.de', 'ebay.com', 'ebay.co.uk', 'ebay.at', 'ebay.ch', 'ebay.fr', 'ebay.it', 'ebay.es', 'ebay.nl', 'ebay.be',
  'ebay.pl', 'ebay.ie', 'ebay.ca', 'ebay.com.au',
  'amazon.de', 'amazon.com', 'amazon.co.uk', 'amazon.fr', 'amazon.it', 'amazon.es', 'amazon.nl', 'amazon.pl',
  'amazon.se', 'amazon.com.be', 'amazon.ca', 'amazon.co.jp', 'amazon.com.au',
  'kaufland.de', 'kaufland.at', 'kaufland.cz', 'kaufland.sk', 'kaufland.pl', 'otto.de', 'allegro.pl', 'etsy.com',
  'cdiscount.com', 'bol.com', 'rakuten.fr', 'manomano.de', 'manomano.fr', 'manomano.es', 'manomano.it',
  'fnac.com', 'zalando.de', 'aliexpress.com', 'galaxus.de', 'galaxus.ch', 'digitec.ch', 'conrad.de', 'temu.com',
};

/// Whether [domain] (registrable) is one of the real marketplaces (a lookalike is not).
bool isMarketplace(String domain) => marketplaceDomains.contains(domain.toLowerCase());

/// Query parameters that carry a marketplace's seller id.
const _sellerParams = ['seller', 'sellerid', 'seller_id', 'merchant', 'merchantid', 'shopid'];

/// The marketplace's own identity of a seller from [refs] (profile URLs or `@id`s the page gives
/// for its seller), as a stable key: `/usr/<name>` or `/str/<store>` on eBay, `seller=<ID>` on
/// Amazon, `/shop/<name>` on Etsy, else a seller-id parameter or a seller/shop profile path. Only
/// URLs on the marketplace itself in its seller-URL form count, and only when all of them name
/// one seller; otherwise null (unresolved: the offer belongs to the marketplace page, no seller
/// shop). The refs come only from the page's structured data (JSON-LD or microdata `seller`),
/// never from links in its HTML.
String? sellerIdFrom(String domain, Iterable<String> refs) {
  if (!isMarketplace(domain)) return null;
  final ids = <String>{};
  for (final ref in refs) {
    final u = Uri.tryParse(ref);
    if (u == null || (u.scheme != 'https' && u.scheme != 'http') || registrableDomain(u.host) != domain) continue;
    final segments = [for (final s in u.pathSegments) if (s.isNotEmpty) s.toLowerCase()];
    final query = {for (final e in u.queryParameters.entries) e.key.toLowerCase(): e.value.trim()};
    String? id;
    if (domain.startsWith('ebay.')) {
      if (segments.length >= 2 && (segments[0] == 'usr' || segments[0] == 'str')) id = '/${segments[0]}/${segments[1]}';
      if (id == null && (query['_ssn'] ?? '').isNotEmpty) id = '/usr/${query['_ssn']!.toLowerCase()}';
    } else if (domain.startsWith('amazon.')) {
      final s = query['seller'] ?? query['me'] ?? '';
      if (RegExp(r'^[A-Za-z0-9]{8,20}$').hasMatch(s)) id = 'seller=${s.toUpperCase()}';
    } else if (domain == 'etsy.com') {
      if (segments.length >= 2 && segments[0] == 'shop') id = '/shop/${segments[1]}';
    } else {
      for (final p in _sellerParams) {
        final v = query[p];
        if (v != null && RegExp(r'^[\w\-.]{2,64}$').hasMatch(v)) {
          id = '$p=${v.toLowerCase()}';
          break;
        }
      }
      if (id == null && segments.length >= 2 && RegExp(r'^(seller|sellers|shop|shops|store|stores|haendler|verkaeufer|merchant|boutique|vendeur|venditore|tienda)$').hasMatch(segments[0])) {
        id = '/${segments[0]}/${segments[1]}';
      }
    }
    if (id != null) ids.add(id);
  }
  return ids.length == 1 ? ids.single : null;
}

/// The key a shop is stored under: its registrable domain, or for a seller on a marketplace
/// "`<domain>|<seller id>`".
String shopKey(String domain, [String sellerId = '']) => sellerId.isEmpty ? domain : '$domain|$sellerId';

/// The shop an offer belongs to: (registrable domain, seller id); the seller id only on a real
/// marketplace.
(String, String) shopIdentity(String host, String sellerId) {
  final domain = registrableDomain(host);
  if (sellerId.isEmpty || !isMarketplace(domain)) return (domain, '');
  return (domain, sellerId);
}
