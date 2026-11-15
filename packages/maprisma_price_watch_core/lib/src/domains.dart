/// Shop identity by registrable domain (eTLD+1, "www.shop.co.uk" → "shop.co.uk") with the complete
/// Public Suffix List (ICANN and private sections, wildcard and exception rules; psl_generated.dart,
/// made by tools/update-psl). Sellers on real marketplaces (an explicit list of their registrable
/// domains, exact matches only) are shops of their own only when the page gives the marketplace's
/// own seller identity (a profile URL or seller id); a display name is never an identity.
library;

import 'psl_generated.dart';

/// The public suffix of [host] by the list's rules (the default rule "*": the last label).
String publicSuffix(String host) {
  final labels = host.split('.');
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
/// URLs on the marketplace itself count, and only when all of them name one seller; otherwise
/// null (unresolved: the offer belongs to the marketplace page, no seller shop).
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

/// Links to seller profiles in a marketplace page's HTML (the page's seller link), for
/// [sellerIdFrom] when the structured data names none.
List<String> sellerLinks(String html, Uri base) {
  final out = <String>[];
  for (final m in RegExp(r'''href\s*=\s*["']([^"']+)["']''', caseSensitive: false).allMatches(html)) {
    final href = m[1]!.replaceAll('&amp;', '&');
    if (!RegExp(r'/usr/|/str/|[?&](seller|me|sellerid|seller_id|merchantid|shopid)=|/shop/|/shops?/|/sellers?/|/haendler/', caseSensitive: false).hasMatch(href)) continue;
    final u = Uri.tryParse(href);
    if (u == null) continue;
    out.add('${base.resolveUri(u)}');
  }
  return out;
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
