/// A general web search for a product, its answer treated as data (Shop Watch 0.6's web_search).
///
/// The engines the user switched on in Settings › Web search are asked one after the other and
/// their results merged (taking turns, no duplicates, at most [maxMergedResults]):
/// - DuckDuckGo's HTML page (html.duckduckgo.com allows robots: `Allow: /`; robots.txt is read
///   every time like for any page). It answers automated requests with a bot check (HTTP 202) at
///   times: that is "no results", never worked around.
/// - the Brave Search API with the user's key (header, only to api.search.brave.com);
/// - Google's Programmable Search JSON API with the user's key and search engine ID (the key in a
///   header, only to www.googleapis.com);
/// - a SearXNG server the user named (https, its JSON format on; no key).
/// No key is bundled (public code, the services' terms): each user brings their own. Keys live in
/// the private database (0600), are never cached, logged or sent on a redirect. Results are shown,
/// never stored: no page cache.
library;

import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;

import 'domains.dart';
import 'extractor.dart' show parsePage;
import 'fetcher.dart';
import 'models.dart';
import 'search.dart' show checkCandidateUrl;
import 'service.dart';
import 'store.dart';

const ddgHost = 'html.duckduckgo.com';
const braveHost = 'api.search.brave.com';
const braveKeyPage = 'https://api-dashboard.search.brave.com/';
const googleHost = 'www.googleapis.com';
const googleKeyPage = 'https://developers.google.com/custom-search/v1/introduction';
const googleEnginePage = 'https://programmablesearchengine.google.com/controlpanel/create';
const searxngPage = 'https://docs.searxng.org/admin/settings/settings_search.html';

/// Where the keys and the engines' switches are kept: the private database (0600), never
/// settings.json.
const braveKeyMeta = 'brave_search_key', googleKeyMeta = 'google_search_key', googleCxMeta = 'google_search_cx', searxngMeta = 'searxng_url', enginesMeta = 'search_engines';

/// The engines in the order they are asked.
const searchEngines = ['duckduckgo', 'brave', 'google', 'searxng'];

/// Merged results of every engine: at most this many.
const maxMergedResults = 20;

/// What the user set up in Settings › Web search.
final class EngineSettings {
  const EngineSettings({this.on = const {'duckduckgo': true, 'brave': true}, this.braveKey = '', this.googleKey = '', this.googleCx = '', this.searxngUrl = ''});

  /// The switches (missing: DuckDuckGo and Brave on, the others off).
  final Map<String, bool> on;
  final String braveKey, googleKey, googleCx, searxngUrl;

  bool isOn(String engine) => on[engine] ?? (engine == 'duckduckgo' || engine == 'brave');

  /// Whether [engine] has what it needs (a key, an ID, an address).
  bool isSetUp(String engine) => switch (engine) {
    'duckduckgo' => true,
    'brave' => braveKey.isNotEmpty,
    'google' => googleKey.isNotEmpty && googleCx.isNotEmpty,
    'searxng' => searxngUrl.isNotEmpty,
    _ => false,
  };

  /// The engines asked, in order: switched on and set up.
  List<String> get asked => [for (final e in searchEngines) if (isOn(e) && isSetUp(e)) e];

  static EngineSettings read(PriceStore store) {
    final on = <String, bool>{};
    try {
      final j = jsonDecode(store.meta(enginesMeta) ?? '{}');
      if (j is Map) {
        for (final e in searchEngines) {
          if (j[e] is bool) on[e] = j[e] as bool;
        }
      }
    } on FormatException {
      // a damaged value: the defaults
    }
    return EngineSettings(
      on: {'duckduckgo': true, 'brave': true, ...on},
      braveKey: store.meta(braveKeyMeta) ?? '',
      googleKey: store.meta(googleKeyMeta) ?? '',
      googleCx: store.meta(googleCxMeta) ?? '',
      searxngUrl: store.meta(searxngMeta) ?? '',
    );
  }
}

/// [engine] switched on or off (Settings › Web search).
void setEngineOn(PriceStore store, String engine, bool on) {
  if (!searchEngines.contains(engine)) throw ArgumentError(engine);
  store.setMeta(enginesMeta, jsonEncode({...EngineSettings.read(store).on, engine: on}));
}

bool validBraveKey(String k) => RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(k);
bool validGoogleKey(String k) => RegExp(r'^[A-Za-z0-9_-]{20,80}$').hasMatch(k);
bool validGoogleCx(String k) => RegExp(r'^[A-Za-z0-9:_-]{5,80}$').hasMatch(k);

/// A SearXNG server's address: https, no query, no user info, at most 200 characters ('' = none).
bool validSearxngUrl(String u) {
  if (u.length > 200) return false;
  final x = Uri.tryParse(u);
  if (x == null || x.scheme != 'https' || x.host.isEmpty || x.hasQuery || x.hasFragment || x.userInfo.isNotEmpty || (x.hasPort && x.port != 443)) return false;
  try {
    checkUrl(u);
    return true;
  } on FetchError {
    return false;
  }
}

/// Whether [u]'s host can be on the internet: no private, loopback or link-local address, no
/// single-label or home-network name (the fetcher reads only public addresses; one it would refuse
/// at search time is refused when saved instead).
bool publicServer(String u) {
  final host = (Uri.tryParse(u)?.host ?? '').toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  final ip = InternetAddress.tryParse(host);
  if (ip != null) return isPublicAddress(ip);
  if (!host.contains('.')) return false;
  return !['.lan', '.home', '.corp', '.intranet', '.private', '.localdomain', '.arpa', '.fritz.box', '.local', '.localhost', '.internal', '.test', '.invalid', '.onion'].any(host.endsWith);
}

/// The fields of each engine in Settings › Web search (meta keys); the secret ones are hidden.
const engineFields = {'brave': [braveKeyMeta], 'google': [googleKeyMeta, googleCxMeta], 'searxng': [searxngMeta]};
const secretFields = {braveKeyMeta, googleKeyMeta};

/// Saves [engine]'s fields from [values] (meta key → text): every field must end up valid — an
/// empty secret field keeps the saved key when there is one — or nothing is written. A saved
/// engine is switched on. Returns null, or why not: `missing:<field>`, `invalid:<field>`, `not_public`.
String? saveEngineFields(PriceStore store, String engine, Map<String, String> values) {
  final fields = engineFields[engine];
  if (fields == null) throw ArgumentError(engine);
  final out = <String, String>{};
  for (final f in fields) {
    var v = (values[f] ?? '').trim();
    if (v.isEmpty && secretFields.contains(f)) v = store.meta(f) ?? '';
    if (v.isEmpty) return 'missing:$f';
    // an https address in the home network (localhost, .local, 192.168.…): said as such, not as a bad address
    final u = f == searxngMeta ? Uri.tryParse(v) : null;
    if (u != null && u.scheme == 'https' && u.host.isNotEmpty && !publicServer(v)) return 'not_public';
    final ok = switch (f) {
      braveKeyMeta => validBraveKey(v),
      googleKeyMeta => validGoogleKey(v),
      googleCxMeta => validGoogleCx(v),
      _ => validSearxngUrl(v),
    };
    if (!ok) return 'invalid:$f';
    out[f] = v;
  }
  for (final e in out.entries) {
    store.setMeta(e.key, e.value);
  }
  setEngineOn(store, engine, true);
  return null;
}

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
  final doc = parsePage(text.length > maxSearchPageChars ? text.substring(0, maxSearchPageChars) : text);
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

String googleAddress(String query, String cx, [Area? area]) {
  final c = [for (final x in area?.countries ?? const <String>[]) if (RegExp(r'^[A-Za-z]{2}$').hasMatch(x)) x.toLowerCase()];
  return Uri.https(googleHost, '/customsearch/v1', {'cx': cx, 'q': query, 'num': '10', if (c.length == 1) 'gl': c.first == 'uk' ? 'gb' : c.first}).toString();
}

String searxngAddress(String base, String query) {
  final b = Uri.parse(base);
  final path = b.path.endsWith('/') ? b.path.substring(0, b.path.length - 1) : b.path;
  return b.replace(path: '$path/search', queryParameters: {'format': 'json', 'q': query}).toString();
}

/// A JSON answer's items as results (title, address, text under the fields named).
List<WebResult> _jsonResults(String? text, String list, String urlField, String snippetField) {
  Object? data;
  try {
    data = jsonDecode((text ?? '').length > maxSearchPageChars ? '' : text ?? '');
  } on FormatException {
    return const [];
  }
  final items = data is Map ? data[list] : null;
  final out = <WebResult>[];
  final seen = <String>{};
  for (final item in items is List ? items : const []) {
    if (item is! Map) continue;
    final url = resultTarget(item[urlField] is String ? item[urlField] as String : null);
    if (url == null || !seen.add(url)) continue;
    final host = Uri.parse(url).host;
    final title = _plain(item['title'], maxTitleChars);
    out.add(WebResult(
      title: title.isEmpty ? host : title,
      url: url,
      domain: registrableDomain(host).isEmpty ? host : registrableDomain(host),
      snippet: _plain(item[snippetField], maxSnippetChars),
    ));
    if (out.length >= maxWebResults) break;
  }
  return out;
}

/// Google Programmable Search's JSON answer: items[] {title, link, snippet}.
List<WebResult> parseGoogle(String? text) => _jsonResults(text, 'items', 'link', 'snippet');

/// SearXNG's JSON answer: results[] {title, url, content}.
List<WebResult> parseSearxng(String? text) => _jsonResults(text, 'results', 'url', 'content');

/// Google's official search API with the user's key (a header, only to www.googleapis.com, never in
/// the address) and search engine ID; nothing cached.
Future<List<WebResult>> googleSearch(PriceWatchCore core, String key, String cx, String query, {Area? area, FetchBudget? budget}) async {
  if (query.isEmpty || key.isEmpty || cx.isEmpty) return const [];
  final page = await core.fetcher.fetch(
    googleAddress(query, cx, area),
    automated: false,
    useCache: false,
    allow: (u) => u.host.toLowerCase() == googleHost,
    budget: budget,
    accept: 'application/json',
    extraHeaders: {'X-Goog-Api-Key': key, 'Accept': 'application/json'},
  );
  return parseGoogle(page.text);
}

/// The SearXNG server the user named (its own host only, nothing cached).
Future<List<WebResult>> searxngSearch(PriceWatchCore core, String base, String query, {FetchBudget? budget}) async {
  if (query.isEmpty || base.isEmpty) return const [];
  final host = Uri.parse(base).host.toLowerCase();
  final page = await core.fetcher.fetch(searxngAddress(base, query), automated: false, useCache: false, allow: (u) => u.host.toLowerCase() == host, budget: budget, accept: 'application/json');
  return parseSearxng(page.text);
}

/// (results, source): every engine [engines] switches on and has set up is asked, one after the
/// other; their results are merged taking turns, without duplicates, at most [maxMergedResults].
/// source names the engines that answered ("duckduckgo+google"), null when none did. An engine
/// that fails or refuses (HTTP 202, a block, robots) is skipped; a cancel ends it (`aborted`).
Future<({List<WebResult> results, String? source})> searchWeb(PriceWatchCore core, String query, {Area? area, FetchBudget? budget, EngineSettings engines = const EngineSettings()}) async {
  Future<List<WebResult>> safe(Future<List<WebResult>> Function() f) async {
    try {
      return await f();
    } on FetchError catch (e) {
      if (e.code == 'aborted' && budget != null && budget.cancelled) rethrow;
      return const [];
    }
  }

  final lists = <List<WebResult>>[], answered = <String>[];
  for (final e in engines.asked) {
    final found = await safe(() => switch (e) {
      'duckduckgo' => ddgSearch(core, query, area: area, budget: budget),
      'brave' => braveSearch(core, engines.braveKey, query, area: area, budget: budget),
      'google' => googleSearch(core, engines.googleKey, engines.googleCx, query, area: area, budget: budget),
      _ => searxngSearch(core, engines.searxngUrl, query, budget: budget),
    });
    if (found.isNotEmpty) {
      lists.add(found);
      answered.add(e);
    }
  }
  final merged = <WebResult>[];
  final seen = <String>{};
  for (var i = 0; merged.length < maxMergedResults && lists.any((l) => i < l.length); i++) {
    for (final l in lists) {
      if (i < l.length && seen.add(l[i].url) && merged.length < maxMergedResults) merged.add(l[i]);
    }
  }
  return (results: merged, source: answered.isEmpty ? null : answered.join('+'));
}

/// For tests: the text of a parsed element (kept public so a fixture can be checked).
String elementText(dom.Element e) => e.text;
