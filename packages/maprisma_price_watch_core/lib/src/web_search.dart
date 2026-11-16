/// A general web search for a product, its answer treated as data (Shop Watch 0.6's web_search).
///
/// DuckDuckGo's HTML page first (html.duckduckgo.com allows robots: `Allow: /`; robots.txt is
/// read every time like for any page). It answers automated requests with a bot check (HTTP 202)
/// at times: that is "no results", never worked around. Then the Brave Search API answers when the
/// user entered a key (Settings), sent only to api.search.brave.com. Results are shown, never
/// stored (Brave's terms allow only transient use): no page cache for either.
library;

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import 'domains.dart';
import 'fetcher.dart';
import 'models.dart';
import 'search.dart' show checkCandidateUrl;
import 'service.dart';

const ddgHost = 'html.duckduckgo.com';
const braveHost = 'api.search.brave.com';
const braveKeyPage = 'https://api-dashboard.search.brave.com/';

/// Where the Brave Search API key is kept: the private database (0600), never settings.json.
const braveKeyMeta = 'brave_search_key';

const maxWebResults = 12, maxTitleChars = 200, maxSnippetChars = 300, maxSearchPageChars = 2 * 1024 * 1024;

/// One web result: shown as a card, never stored.
final class WebResult {
  const WebResult({required this.title, required this.url, required this.domain, this.snippet = ''});
  final String title, url, domain, snippet;
  Map<String, Object?> toJson() => {'title': title, 'url': url, 'domain': domain, 'snippet': snippet};
}

/// DuckDuckGo region codes (country-language) for an area's only country.
const _regions = <String, String>{
  'DE': 'de-de', 'AT': 'at-de', 'CH': 'ch-de', 'FR': 'fr-fr', 'BE': 'be-fr', 'LU': 'fr-fr', 'NL': 'nl-nl',
  'ES': 'es-es', 'PT': 'pt-pt', 'IT': 'it-it', 'PL': 'pl-pl', 'CZ': 'cz-cs', 'SK': 'sk-sk', 'HU': 'hu-hu',
  'RO': 'ro-ro', 'BG': 'bg-bg', 'GR': 'gr-el', 'SE': 'se-sv', 'DK': 'dk-da', 'FI': 'fi-fi', 'NO': 'no-no',
  'IE': 'ie-en', 'GB': 'uk-en', 'UK': 'uk-en', 'US': 'us-en', 'CA': 'ca-en', 'AU': 'au-en', 'JP': 'jp-jp',
};

/// One country: its region; several (the EU) or none: no region (never one member's market).
String ddgRegion(Area? area) {
  final c = area?.countries ?? const <String>[];
  if (c.length == 1) return _regions[c.first.toUpperCase()] ?? 'wt-wt';
  return 'wt-wt';
}

String ddgAddress(String query, [Area? area]) => Uri.https(ddgHost, '/html/', {'q': query, 'kl': ddgRegion(area)}).toString();

String braveAddress(String query, [Area? area]) {
  final c = [for (final x in area?.countries ?? const <String>[]) if (RegExp(r'^[A-Za-z]{2}$').hasMatch(x)) x.toUpperCase()];
  final country = c.length == 1 ? (c.first == 'UK' ? 'GB' : c.first) : 'ALL';
  return Uri.https(braveHost, '/res/v1/web/search', {'q': query, 'count': '$maxWebResults', 'country': country}).toString();
}

String _clip(String s, int n) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length <= n ? t : t.substring(0, n).trimRight();
}

/// A result link: DuckDuckGo wraps it as //duckduckgo.com/l/?uddg=<address>. The parser already
/// decoded the attribute's entities (never twice). Anything not a plain public https address
/// (or a search engine's own page) is dropped.
String? resultTarget(String? href) {
  var h = (href ?? '').trim();
  if (h.startsWith('//')) h = 'https:$h';
  final u = Uri.tryParse(h);
  if (u != null && u.host.endsWith('duckduckgo.com') && u.path == '/l/') h = u.queryParameters['uddg'] ?? '';
  final c = checkCandidateUrl(h);
  return c.url;
}

/// The organic results of DuckDuckGo's HTML page, at most [maxWebResults]; ads (`result--ad`)
/// skipped; deduplicated by address.
List<WebResult> parseDdg(String? page) {
  final text = page ?? '';
  final doc = html.parse(text.length > maxSearchPageChars ? text.substring(0, maxSearchPageChars) : text);
  final out = <WebResult>[];
  final seen = <String>{};
  for (final block in doc.querySelectorAll('.result')) {
    if (block.classes.contains('result--ad')) continue;
    final a = block.querySelector('a.result__a');
    if (a == null) continue;
    final url = resultTarget(a.attributes['href']);
    if (url == null || !seen.add(url)) continue;
    final host = Uri.parse(url).host;
    if (host.endsWith('duckduckgo.com')) continue;
    final snippet = block.querySelector('.result__snippet');
    out.add(WebResult(
      title: _clip(a.text, maxTitleChars).isEmpty ? host : _clip(a.text, maxTitleChars),
      url: url,
      domain: registrableDomain(host).isEmpty ? host : registrableDomain(host),
      snippet: snippet == null ? '' : _clip(snippet.text, maxSnippetChars),
    ));
    if (out.length >= maxWebResults) break;
  }
  return out;
}

String _plain(Object? v, int n) {
  if (v is! String) return '';
  final frag = html.parseFragment(v.length > 4000 ? v.substring(0, 4000) : v);
  return _clip((frag.nodes.isEmpty ? '' : frag.text) ?? '', n);
}

/// The Brave Search API's JSON answer.
List<WebResult> parseBrave(String? text) {
  Object? data;
  try {
    data = jsonDecode((text ?? '').length > maxSearchPageChars ? '' : text ?? '');
  } on FormatException {
    return const [];
  }
  final web = data is Map ? data['web'] : null;
  final items = web is Map ? web['results'] : null;
  final out = <WebResult>[];
  final seen = <String>{};
  for (final item in items is List ? items : const []) {
    if (item is! Map) continue;
    final url = resultTarget(item['url'] is String ? item['url'] as String : null);
    if (url == null || !seen.add(url)) continue;
    final host = Uri.parse(url).host;
    final title = _plain(item['title'], maxTitleChars);
    out.add(WebResult(
      title: title.isEmpty ? host : title,
      url: url,
      domain: registrableDomain(host).isEmpty ? host : registrableDomain(host),
      snippet: _plain(item['description'], maxSnippetChars),
    ));
    if (out.length >= maxWebResults) break;
  }
  return out;
}

/// DuckDuckGo for [query] (robots.txt honoured, nothing cached).
Future<List<WebResult>> ddgSearch(PriceWatchCore core, String query, {Area? area, FetchBudget? budget}) async {
  if (query.isEmpty) return const [];
  final page = await core.fetcher.fetch(ddgAddress(query, area), automated: true, useCache: false, allow: (u) => u.host.toLowerCase() == ddgHost, budget: budget);
  return parseDdg(page.text);
}

/// The Brave Search API with the user's [key] (sent only to api.search.brave.com, nothing cached).
Future<List<WebResult>> braveSearch(PriceWatchCore core, String key, String query, {Area? area, FetchBudget? budget}) async {
  if (query.isEmpty || key.isEmpty) return const [];
  final page = await core.fetcher.fetch(
    braveAddress(query, area),
    automated: false,
    useCache: false,
    allow: (u) => u.host.toLowerCase() == braveHost,
    budget: budget,
    accept: 'application/json',
    extraHeaders: {'X-Subscription-Token': key, 'Accept': 'application/json'},
  );
  return parseBrave(page.text);
}

/// (results, source): DuckDuckGo, else Brave with the user's key; ([], null) when neither
/// answered. A refusal (HTTP 202, a block, robots) is no results; a cancel ends it (`aborted`).
Future<({List<WebResult> results, String? source})> searchWeb(PriceWatchCore core, String query, {Area? area, FetchBudget? budget, String key = ''}) async {
  Future<List<WebResult>> safe(Future<List<WebResult>> Function() f) async {
    try {
      return await f();
    } on FetchError catch (e) {
      if (e.code == 'aborted' && budget != null && budget.cancelled) rethrow;
      return const [];
    }
  }

  final ddg = await safe(() => ddgSearch(core, query, area: area, budget: budget));
  if (ddg.isNotEmpty) return (results: ddg, source: 'duckduckgo');
  if (key.isNotEmpty) {
    final brave = await safe(() => braveSearch(core, key, query, area: area, budget: budget));
    if (brave.isNotEmpty) return (results: brave, source: 'brave');
  }
  return (results: const <WebResult>[], source: null);
}

/// For tests: the text of a parsed element (kept public so a fixture can be checked).
String elementText(dom.Element e) => e.text;
