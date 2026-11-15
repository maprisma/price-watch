/// Find shops, the pure parts: a shop's own search page as a URL template (`https://…{q}…`),
/// detected from its home page (a schema.org `WebSite` `SearchAction`, an OpenSearch
/// description, or a GET form with a search field), the search for a watch's identity (GTIN
/// first, then model + variant, then the title), and the product links on a result page
/// (JSON-LD `ItemList`/`Product` URLs, then links on the shop's own domain that name the product).
///
/// Nothing here fetches: shop_finder.dart does, through the polite fetcher.
library;

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import 'domains.dart';
import 'extractor.dart';
import 'models.dart';
import 'search.dart';

/// The placeholder of a search URL template.
const searchPlaceholder = '{q}';

/// At most this many product links are taken from one result page.
const maxLinksPerShop = 5;

/// [template] as a search URL template Price Watch may use for the shop at [domain]: https on
/// 443, no user info, on [domain] or a subdomain of it (by registrable domain), with [searchPlaceholder]
/// exactly once (in the path or the query), at most 512 characters. Null when it can't be one.
String? cleanSearchTemplate(String template, {String? domain}) {
  final t = template.trim();
  if (t.isEmpty || t.length > 512 || t.contains(RegExp(r'\s'))) return null;
  if (searchPlaceholder.allMatches(t).length != 1) return null;
  final uri = Uri.tryParse(t.replaceAll(searchPlaceholder, 'QQQ'));
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  if (uri.hasPort && uri.port != 443) return null;
  if (uri.fragment.contains('QQQ') || uri.host.contains('QQQ')) return null;
  if (domain != null && domain.isNotEmpty && registrableDomain(uri.host) != registrableDomain(domain)) return null;
  return t;
}

/// The search page of [template] for [query] (the placeholder replaced, encoded for where it
/// stands: a query value or a path segment).
String searchPageUrl(String template, String query) {
  final i = template.indexOf(searchPlaceholder);
  final q = template.indexOf('?');
  final inQuery = q >= 0 && q < i;
  final encoded = inQuery ? Uri.encodeQueryComponent(query) : Uri.encodeComponent(query);
  return template.replaceFirst(searchPlaceholder, encoded);
}

// --- detection --------------------------------------------------------------------------------

/// How a template was found: searchaction · opensearch · form.
typedef DetectedTemplate = ({String template, String how});

/// The OpenSearch description a home page names (`<link rel="search"
/// type="application/opensearchdescription+xml">`), resolved against [base]; https only.
Uri? openSearchLink(String page, Uri base) {
  final doc = html.parse(page);
  for (final l in doc.querySelectorAll('link')) {
    final rel = (l.attributes['rel'] ?? '').toLowerCase().split(RegExp(r'\s+'));
    final type = (l.attributes['type'] ?? '').toLowerCase().trim();
    if (!rel.contains('search') || type != 'application/opensearchdescription+xml') continue;
    final href = l.attributes['href'];
    if (href == null || href.trim().isEmpty) continue;
    final u = Uri.tryParse(href.trim());
    if (u == null) continue;
    final full = base.resolveUri(u);
    if (full.scheme == 'https') return full;
  }
  return null;
}

/// The HTML search template of an OpenSearch description: its `<Url type="text/html"
/// template="…{searchTerms}…">` with `{searchTerms}` as [searchPlaceholder]; optional
/// parameters (`{startPage?}`) dropped, other required ones refused. GET only.
String? templateFromOpenSearch(String xml, {required String domain}) {
  final urls = RegExp(r'<(?:[\w-]+:)?Url\b([^>]*)>', caseSensitive: false).allMatches(xml);
  for (final m in urls) {
    final attrs = m[1]!;
    String? attr(String name) {
      final a = RegExp('\\b$name\\s*=\\s*("([^"]*)"|\'([^\']*)\')', caseSensitive: false).firstMatch(attrs);
      return a == null ? null : (a[2] ?? a[3]);
    }

    final type = (attr('type') ?? '').toLowerCase();
    final method = (attr('method') ?? 'get').toLowerCase();
    if (type != 'text/html' || method != 'get') continue;
    var t = _unescapeXml(attr('template') ?? '');
    if (!t.contains('{searchTerms}')) continue;
    t = t.replaceAll('{searchTerms}', searchPlaceholder);
    // optional parameters go; a parameter whose value is only an optional one goes with it
    t = t.replaceAll(RegExp(r'[?&][\w.\-]+=\{[\w:]+\?\}'), '');
    t = t.replaceAll(RegExp(r'\{[\w:]+\?\}'), '');
    if (RegExp(r'\{(?!q\})[\w:]+\}').hasMatch(t)) continue;
    if (!t.contains('?') && t.contains('&')) t = t.replaceFirst('&', '?');
    final clean = cleanSearchTemplate(t, domain: domain);
    if (clean != null) return clean;
  }
  return null;
}

String _unescapeXml(String s) => s.replaceAll('&amp;', '&').replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&lt;', '<').replaceAll('&gt;', '>');

/// schema.org `WebSite.potentialAction` `SearchAction`'s target (a string, an `EntryPoint`'s
/// `urlTemplate`, or a list of them) with its `query-input` name as [searchPlaceholder].
String? templateFromSearchAction(String page, {required String domain, Uri? base}) {
  final doc = html.parse(page);
  for (final s in doc.querySelectorAll('script')) {
    if ((s.attributes['type'] ?? '').toLowerCase().trim() != 'application/ld+json') continue;
    Object? json;
    try {
      json = jsonDecode(s.text.trim());
    } on FormatException {
      continue;
    }
    final found = <Map>[];
    void collect(Object? v, int depth) {
      if (depth > 10) return;
      if (v is List) {
        for (final e in v) {
          collect(e, depth + 1);
        }
      } else if (v is Map) {
        final pa = v['potentialAction'];
        if (pa != null) {
          for (final a in pa is List ? pa : [pa]) {
            if (a is Map && _typeIs(a, 'SearchAction')) found.add(a);
          }
        }
        if (v['@graph'] != null) collect(v['@graph'], depth + 1);
      }
    }

    collect(json, 0);
    for (final a in found) {
      var name = 'search_term_string';
      final input = a['query-input'] ?? a['query'];
      if (input is String) {
        final n = RegExp(r'name=([\w\-]+)').firstMatch(input);
        if (n != null) name = n[1]!;
      } else if (input is Map && input['valueName'] is String) {
        name = input['valueName'] as String;
      }
      final targets = a['target'] is List ? a['target'] as List : [a['target']];
      for (final t in targets) {
        final text = t is String ? t : (t is Map ? (t['urlTemplate'] ?? '') : '');
        if (text is! String || !text.contains('{$name}')) continue;
        var tpl = text.replaceAll('{$name}', searchPlaceholder);
        if (base != null && !tpl.startsWith('https://')) {
          final u = Uri.tryParse(tpl.replaceAll(searchPlaceholder, 'QQQ'));
          if (u == null) continue;
          tpl = base.resolveUri(u).toString().replaceAll('QQQ', searchPlaceholder);
        }
        final clean = cleanSearchTemplate(tpl, domain: domain);
        if (clean != null) return clean;
      }
    }
  }
  return null;
}

bool _typeIs(Map n, String type) {
  final t = n['@type'];
  bool one(Object? v) => v is String && (v == type || v.endsWith('/$type'));
  return t is List ? t.any(one) : one(t);
}

/// Names a search field usually has.
const _searchFieldNames = {
  'q', 'query', 'search', 's', 'k', 'keyword', 'keywords', 'searchterm', 'search_term', 'searchterms', 'term', 'text',
  'sw', 'ssearch', 'search_query', 'search_value', 'w', 'word', 'qs', 'find', 'searchstring', 'suchbegriff', 'suche',
  'search-term', 'searchtext', 'p',
};

/// A GET form with a search field: its action (resolved against [base]) + the field's name, the
/// form's hidden fields kept. A field counts when it is `type="search"`, or a text field whose
/// name is a usual search name or whose form/field says "search" (role, id, class, placeholder).
String? templateFromForm(String page, Uri base, {required String domain}) {
  final doc = html.parse(page);
  final scored = <(int, String)>[];
  for (final f in doc.querySelectorAll('form')) {
    final method = (f.attributes['method'] ?? 'get').toLowerCase().trim();
    if (method != 'get') continue;
    final formWords = '${f.attributes['role'] ?? ''} ${f.attributes['id'] ?? ''} ${f.attributes['class'] ?? ''} ${f.attributes['action'] ?? ''} ${f.attributes['name'] ?? ''}'.toLowerCase();
    dom.Element? field;
    var score = 0;
    for (final i in f.querySelectorAll('input')) {
      final type = (i.attributes['type'] ?? 'text').toLowerCase();
      final name = i.attributes['name'] ?? '';
      if (name.isEmpty || !(type == 'search' || type == 'text')) continue;
      final words = '${i.attributes['id'] ?? ''} ${i.attributes['class'] ?? ''} ${i.attributes['placeholder'] ?? ''} ${i.attributes['aria-label'] ?? ''}'.toLowerCase();
      var s = 0;
      if (type == 'search') s += 3;
      if (_searchFieldNames.contains(name.toLowerCase())) s += 2;
      if (RegExp(r'search|such|recherche|busca|cerca|zoek|szukaj|pesquis').hasMatch(words)) s += 1;
      if (RegExp(r'search|such|recherche|busca|cerca|zoek|szukaj|pesquis').hasMatch(formWords)) s += 1;
      if (s > score) {
        score = s;
        field = i;
      }
    }
    if (field == null || score < 2) continue;
    final actionText = (f.attributes['action'] ?? '').trim();
    final action = actionText.isEmpty ? base : base.resolveUri(Uri.tryParse(actionText) ?? Uri());
    if (action.scheme != 'https') continue;
    final params = <String>[];
    for (final h in f.querySelectorAll('input[type=hidden]')) {
      final n = h.attributes['name'], v = h.attributes['value'] ?? '';
      if (n == null || n.isEmpty || n.length > 40 || v.length > 80) continue;
      // tokens and session ids are not part of a search address
      if (RegExp(r'token|csrf|session|sid|nonce|_key', caseSensitive: false).hasMatch(n)) continue;
      params.add('${Uri.encodeQueryComponent(n)}=${Uri.encodeQueryComponent(v)}');
    }
    params.add('${Uri.encodeQueryComponent(field.attributes['name']!)}=$searchPlaceholder');
    final a = action.replace(query: '').removeFragment().toString().replaceFirst(RegExp(r'\?$'), '');
    final tpl = '$a?${[if (action.query.isNotEmpty) action.query, ...params].join('&')}';
    final clean = cleanSearchTemplate(tpl, domain: domain);
    if (clean != null) scored.add((score, clean));
  }
  scored.sort((a, b) => b.$1.compareTo(a.$1));
  return scored.firstOrNull?.$2;
}

// --- what is searched -------------------------------------------------------------------------

/// The searches for [w], best first: its GTIN, then model + variant (with the title's first
/// word in front when the model doesn't already carry it, standing for the brand), then the
/// title. Duplicates dropped.
List<String> shopQueries(Watch w) {
  final out = <String>[];
  void add(String s) {
    final t = s.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isNotEmpty && !out.any((o) => o.toLowerCase() == t.toLowerCase())) out.add(t);
  }

  if (w.gtin.isNotEmpty) add(w.gtin);
  if (w.model.isNotEmpty) {
    final model = [w.model, w.variant].where((x) => x.isNotEmpty).join(' ');
    final title = w.title.trim();
    if (title.toLowerCase().contains(w.model.toLowerCase())) {
      // the title names the model: its words up to and with the model, plus the variant
      final at = title.toLowerCase().indexOf(w.model.toLowerCase());
      add([title.substring(0, at + w.model.length), w.variant].where((x) => x.isNotEmpty).join(' '));
    } else {
      final brand = title.split(RegExp(r'\s+')).first;
      add(brand.isEmpty || model.toLowerCase().startsWith(brand.toLowerCase()) ? model : '$brand $model');
    }
  }
  add(w.title);
  return out;
}

/// Lower-case words of [s] (letters and digits).
List<String> _words(String s) => s.toLowerCase().split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)).where((t) => t.isNotEmpty).toList();

/// Words that say nothing about a product.
const _filler = {
  'the', 'a', 'an', 'and', 'or', 'for', 'with', 'of', 'in', 'der', 'die', 'das', 'und', 'mit', 'für', 'fur', 'le', 'la',
  'les', 'et', 'de', 'el', 'y', 'con', 'il', 'e', 'di', 'en', 'het', 'een', 'z', 'i', 'w', 'new', 'neu',
};

/// Whether [text] (a link's address and words) names the product [w] is: its GTIN, or its
/// model (+ variant) as whole words, or — with only a title — most of the title's words.
bool linkNamesProduct(String text, Watch w) {
  final words = _words(text);
  if (w.gtin.isNotEmpty && text.contains(w.gtin)) return true;
  bool phrase(String p) {
    final want = _words(p).join();
    if (want.isEmpty) return false;
    for (var i = 0; i < words.length; i++) {
      var j = '';
      for (var k = i; k < words.length && j.length < want.length; k++) {
        j += words[k];
        if (j == want) return true;
      }
    }
    return false;
  }

  // the variant is often left out of a result's words: the product page decides it
  if (w.model.isNotEmpty) return phrase(w.model);
  final title = [for (final t in _words(w.title)) if (!_filler.contains(t)) t];
  if (title.isEmpty) return false;
  // each word whole, or written apart ("C9" in "C 9")
  final hits = title.where(phrase).length;
  return hits >= (title.length * 0.75).ceil();
}

/// Paths that are never a product page (cart, account, help, the search itself, …).
final _navPath = RegExp(
  r'(^|/)(cart|basket|warenkorb|checkout|kasse|login|logout|register|account|konto|mein-konto|myaccount|wishlist|wunschliste|merkzettel|'
  r'compare|vergleich|newsletter|agb|terms|impressum|imprint|datenschutz|privacy|kontakt|contact|help|hilfe|faq|service|blog|magazin|'
  r'ratgeber|jobs|karriere|filialen|stores|search|suche|search_dir\.html|catalogsearch|s)(/|$|\.|\?)',
  caseSensitive: false,
);

/// The product links on a shop's result page [page] (fetched from [base]) for [w]: first the
/// URLs of the JSON-LD `ItemList`'s elements and of `Product`s, then `<a href>` links whose
/// address or words name the product; only https links on the shop's own registrable domain,
/// never the search page or navigation, each once, at most [cap]. [exact]: the search was the
/// GTIN itself, so the structured results (JSON-LD) are the shop's answer to it and taken
/// without naming the product (an EAN-only watch has no name yet); each page must still show
/// that GTIN to be confirmed.
List<String> resultLinks(String page, Uri base, Watch w, {int cap = maxLinksPerShop, bool exact = false}) {
  final domain = registrableDomain(base.host);
  final out = <String>[];
  bool take(String href, {String words = '', bool named = false}) {
    if (out.length >= cap) return false;
    final u = Uri.tryParse(href.trim());
    if (u == null) return false;
    final full = base.resolveUri(u);
    if (full.scheme != 'https' || registrableDomain(full.host) != domain) return false;
    if (full.path.isEmpty || full.path == '/') return false;
    if (_navPath.hasMatch(full.path)) return false;
    if (full.queryParameters.keys.any((k) => RegExp(r'^(q|query|search|s|k|sw|ssearch|searchterm|page|p|sort|filter)$', caseSensitive: false).hasMatch(k))) return false;
    final check = checkCandidateUrl(full.removeFragment().toString());
    if (check.url == null || check.linkOnly) return false;
    if (check.url == base.removeFragment().toString()) return false;
    if (!named && !linkNamesProduct('${Uri.decodeFull(full.path)} $words', w)) return false;
    if (out.contains(check.url)) return false;
    out.add(check.url!);
    return true;
  }

  final doc = html.parse(page);
  // JSON-LD: an ItemList's elements and every Product's url (named when the item names it)
  for (final s in doc.querySelectorAll('script')) {
    if ((s.attributes['type'] ?? '').toLowerCase().trim() != 'application/ld+json') continue;
    Object? json;
    try {
      json = jsonDecode(s.text.trim());
    } on FormatException {
      continue;
    }
    void walk(Object? v, int depth) {
      if (depth > 10 || out.length >= cap) return;
      if (v is List) {
        for (final e in v) {
          walk(e, depth + 1);
        }
        return;
      }
      if (v is! Map) return;
      if (_typeIs(v, 'ItemList') && v['itemListElement'] is List) {
        for (final e in v['itemListElement'] as List) {
          if (e is! Map) continue;
          final item = e['item'] is Map ? e['item'] as Map : e;
          final url = item['url'] ?? e['url'] ?? (item['@id'] is String && '${item['@id']}'.startsWith('http') ? item['@id'] : null);
          final name = '${item['name'] ?? e['name'] ?? ''} ${item['mpn'] ?? ''} ${item['gtin13'] ?? item['gtin'] ?? ''}';
          if (url is String) take(url, words: name, named: exact);
        }
      }
      if (_typeIs(v, 'Product') && v['url'] is String) {
        take(v['url'] as String, words: '${v['name'] ?? ''} ${v['mpn'] ?? ''} ${v['sku'] ?? ''} ${v['gtin13'] ?? v['gtin'] ?? ''}', named: exact);
      }
      for (final k in ['@graph', 'mainEntity', 'itemListElement']) {
        if (v[k] != null && !(k == 'itemListElement' && _typeIs(v, 'ItemList'))) walk(v[k], depth + 1);
      }
    }

    walk(json, 0);
  }
  for (final a in doc.querySelectorAll('a[href]')) {
    if (out.length >= cap) break;
    final words = '${a.text} ${a.attributes['title'] ?? ''} ${a.attributes['aria-label'] ?? ''} ${a.querySelector('img')?.attributes['alt'] ?? ''}';
    take(a.attributes['href']!, words: words.length > 400 ? words.substring(0, 400) : words);
  }
  return out;
}

/// Whether a result page is itself the product's page (a shop that sends a GTIN search straight
/// to the product): it has product data naming the watch's GTIN or model.
bool resultIsProduct(String page, Uri base, Watch w) {
  if (w.gtin.isEmpty && w.model.isEmpty) return false;
  final x = extractProducts(page, base: base);
  if (x.products.length != 1) return false;
  return x.product(gtin: w.gtin, model: w.model) != null;
}
