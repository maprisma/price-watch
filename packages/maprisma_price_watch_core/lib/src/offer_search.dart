/// Simple first (Shop Watch 0.6's concept, docs/concept-simple-first.md): the field's words become a
/// web search whose links show at once; each link's price is read card by card with the search's
/// area and parameters; the user picks the pages that show the product and the watch is made from
/// them, its first check taken from what was just read (no second fetch).
///
/// Nothing here runs in the background or on the timer: every search starts with the user's
/// click, and nothing is added to a watch without the user picking it. Web results are not stored.
library;

import 'dart:io';

import 'fetcher.dart';
import 'fx.dart';
import 'i18n.dart';
import 'models.dart';
import 'quick_prompt.dart';
import 'quick_watch.dart';
import 'service.dart';
import 'store.dart';
import 'web_search.dart';

/// Sites that are rarely a shop's product page: shown under "Other results".
const notShops = <String>{
  'wikipedia.org', 'wikimedia.org', 'youtube.com', 'reddit.com', 'facebook.com', 'instagram.com', 'x.com',
  'twitter.com', 'tiktok.com', 'pinterest.com', 'kleinanzeigen.de', 'willhaben.at', 'marktplaats.nl',
  'leboncoin.fr', 'subito.it', 'wallapop.com', 'olx.pl', 'idealo.de', 'geizhals.de', 'geizhals.at',
  'guenstiger.de', 'billiger.de', 'pricerunner.com', 'google.com', 'bing.com', 'duckduckgo.com',
};

const _searchKeys = {
  'q', 'query', 'search', 'page', 'sort', 'filter', 'sw', 's', 'k', 'ssearch', 'searchterm', 'search_value', 'word',
  'search_all', 'd', '_nkw', 'p', 'keyword', 'keywords', 'text', 'search_query', 'suche', 'search_term', 'search_term_string',
};
final _nav = RegExp(r'(^|/)(cart|basket|checkout|login|account|wishlist|compare|newsletter|terms|impressum|privacy|contact|help|faq|service|blog|search|suche|catalogsearch|s|search_dir)(/|$|\.)', caseSensitive: false);

/// Words that mark a page as something other than the plain new product, unless asked for.
const hintWords = <String, List<String>>{
  'accessory': ['case', 'koffer', 'gigbag', 'gig bag', 'tasche', 'bag', 'cover', 'hülle', 'huelle', 'etui', 'stand',
    'ständer', 'staender', 'strings', 'saiten', 'strap', 'gurt', 'capo', 'kapodaster', 'cable', 'kabel', 'adapter',
    'charger', 'ladegerät', 'holder', 'halter', 'mount', 'halterung', 'spare part', 'ersatzteil', 'housse', 'custodia',
    'funda', 'pokrowiec', 'hoes'],
  'b_stock': ['b stock', 'bstock', 'b ware', 'retoure', 'demo', 'vorführ', 'vorfuehr', 'ausstellungsstück', 'open box',
    'openbox', 'ex demo', 'second chance'],
  'used': ['used', 'gebraucht', 'second hand', 'secondhand', 'occasion', 'usato', 'usado', 'używany', 'uzywany',
    'tweedehands', 'pre owned', 'preowned', 'vintage'],
  'refurbished': ['refurbished', 'generalüberholt', 'generalueberholt', 'renewed', 'reconditionné', 'reconditionne',
    'ricondizionato', 'reacondicionado', 'odnowiony', 'refurb'],
};

/// Whole words, lower case; "_" "-" "." "/" split (URL slugs too), one-letter words kept.
List<String> offerWords(String text) => [for (final m in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(text.toLowerCase())) m[0]!];

/// The share of [query]'s words that are whole words of [text] (order-free): 0–1. "C9" ≠ "C90".
double matchScore(String query, String text) {
  final want = offerWords(query).toSet();
  if (want.isEmpty) return 0;
  final have = offerWords(text).toSet();
  return want.where(have.contains).length / want.length;
}

/// accessory · b_stock · used · refurbished the [texts] (title, name, URL path) show and [query]
/// doesn't ask for; terms match as whole word sequences.
List<String> offerHints(String query, List<String> texts) {
  final q = ' ${offerWords(query).join(' ')} ';
  final t = ' ${[for (final x in texts) ...offerWords(x)].join(' ')} ';
  final out = <String>[];
  hintWords.forEach((kind, terms) {
    for (final term in terms) {
      final needle = ' ${offerWords(term).join(' ')} ';
      if (needle.trim().isNotEmpty && t.contains(needle) && !q.contains(needle)) {
        out.add(kind);
        break;
      }
    }
  });
  return out;
}

bool isSearchPage(Uri u) => _nav.hasMatch(u.path) || u.queryParameters.keys.any((k) => _searchKeys.contains(k.toLowerCase()));

/// product: a shop's page; other: search/category pages, encyclopedias, classifieds, comparisons.
String resultKind(String url) {
  final u = Uri.parse(url);
  final host = u.host.toLowerCase();
  if (notShops.any((d) => host == d || host.endsWith('.$d'))) return 'other';
  if (u.path.isEmpty || u.path == '/' || isSearchPage(u)) return 'other';
  return 'product';
}

/// The country of the system's time zone (Europe/Berlin → DE): where the user is, unlike the
/// language (many people run en_US).
String? timezoneCountry({String localtime = '/etc/localtime', String zoneTab = '/usr/share/zoneinfo/zone.tab'}) {
  try {
    final target = File(localtime).resolveSymbolicLinksSync();
    final i = target.indexOf('/zoneinfo/');
    if (i < 0) return null;
    final zone = target.substring(i + '/zoneinfo/'.length);
    final f = File(zoneTab);
    if (f.lengthSync() > 256 * 1024) return null;
    for (final line in f.readAsLinesSync()) {
      final parts = line.split('\t');
      if (parts.length >= 3 && parts[2] == zone && RegExp(r'^[A-Z]{2}$').hasMatch(parts[0])) return parts[0];
    }
  } on Object {
    return null;
  }
  return null;
}

/// The user's country: the time zone's, else the locale's (LC_ALL, LC_MONETARY, LANG).
String? userCountry({Map<String, String>? environment, String? zone}) {
  final z = zone ?? (environment == null ? timezoneCountry() : null);
  if (z != null) return z;
  final env = environment ?? Platform.environment;
  for (final key in ['LC_ALL', 'LC_MONETARY', 'LANG']) {
    final m = RegExp(r'^[a-z]{2,3}_([A-Z]{2})').firstMatch(env[key] ?? '');
    if (m != null) return m[1];
  }
  return null;
}

/// The built-in area for [country] (exactly that country; else the EU's for a member), null: none.
int? areaIdForCountry(List<Area> areas, String? country) {
  if (country == null) return null;
  final exact = areas.where((a) => a.countries.length == 1 && a.countries.first == country).firstOrNull;
  if (exact != null) return exact.id;
  final eu = areas.where((a) => a.name == 'EU' && a.countries.contains(country)).firstOrNull;
  return eu?.id;
}

/// One result card: the link (shown at once) and what is known about it.
final class OfferCard {
  OfferCard({required this.result, required this.kind, required this.match, required this.hints, this.inWatch = const [], this.removedFrom = const []});
  final WebResult result;
  final String kind;
  final double? match;
  final List<String> hints;
  final List<int> inWatch, removedFrom;
  String get url => result.url;
  Map<String, Object?> toJson() => {...result.toJson(), 'kind': kind, 'match': match, 'hints': hints, 'in_watch': inWatch, 'removed_from': removedFrom};
}

/// A search: the field read as Quick watch reads it (draft, area, chips), and the link cards.
final class OfferSearchResult {
  OfferSearchResult({required this.quick, required this.status, required this.query, this.source, this.browser = '', this.cards = const [], this.watchId});

  /// The prompt's reading: [QuickResult.draft] holds the parameters and area the prices are read with.
  final QuickResult quick;

  /// ok · empty · url (a pasted page: one card) · invalid · ask (two destinations).
  final String status, query;
  final String? source;
  final String browser;
  final List<OfferCard> cards;

  /// Find more offers: the watch the pages go to.
  final int? watchId;

  /// The identity the prices are read with: the watch's for Find more, else none (the user picks
  /// the product; a shop that names it differently is no mismatch).
  Watch get identity => quick.draft.copyWith(gtin: watchId == null ? '' : null, model: watchId == null ? '' : null, variant: watchId == null ? '' : null);

  Map<String, Object?> toJson() => {
    'status': status, 'query': query, 'source': source, 'browser': browser, 'watch_id': watchId,
    'area': {'id': quick.area.id, 'name': quick.area.name, 'countries': quick.area.countries, 'currency': quick.area.currency},
    'cards': [for (final c in cards) c.toJson()],
  };
}

/// What reading one result page gave: its offer (as a check would store it) and the card's hints.
final class OfferPreview {
  OfferPreview({required this.offer, required this.hints, this.match});
  final Offer offer;
  final List<String> hints;
  final double? match;
}

final class OfferSearch {
  OfferSearch({required this.quick, required this.core, required this.store});
  final QuickWatch quick;
  final PriceWatchCore core;
  final PriceStore store;

  String get braveKey => store.meta(braveKeyMeta) ?? '';

  /// Searches the web for [prompt] (links only; [preview] reads the prices). [watchId]: Find more
  /// offers for that watch (its area and parameters).
  Future<OfferSearchResult> search(String prompt, {int? watchId, String? country, FetchBudget? budget}) async {
    final w = watchId == null ? null : store.watch(watchId);
    if (watchId != null && w == null) throw StoreError('not_found', 'watch $watchId');
    QuickResult r;
    if (w != null) {
      // Find more offers: the watch's own words (its title is no prompt: no wishes read from it)
      // a placeholder name (a pasted page's address, "EAN <n>" of a bare EAN) is no search word;
      // the EAN in it is (picked pages carry no EAN filter: the watch itself has none)
      final placeholder = RegExp(r'^EAN (\d{8,14})$').firstMatch(w.title);
      final title = w.title.startsWith('https://') || placeholder != null ? '' : w.title;
      final ean = w.gtin.isNotEmpty ? w.gtin : (placeholder?.group(1) ?? '');
      final words = [title, if (w.model.isNotEmpty && !w.title.toLowerCase().contains(w.model.toLowerCase())) w.model, if (w.variant.isNotEmpty && !w.title.toLowerCase().contains(w.variant.toLowerCase())) w.variant].join(' ').trim();
      final input = QuickInput(kind: QuickKind.name, prompt: words, rest: words, gtin: ean, params: QuickParams());
      r = QuickResult(input: input, draft: w, made: const [], area: store.area(w.areaId) ?? store.areas().first);
    } else {
      r = await quick.draftFor(prompt, country: country);
    }
    r.searchCondition = r.draft.condition;
    r.searched = r.draft;
    final input = r.input;
    if (w == null && country == null && input.params.countryChoices.isNotEmpty) {
      return OfferSearchResult(quick: r, status: 'ask', query: '');
    }
    final watched = <String, List<int>>{}, removed = <String, List<int>>{};
    for (final x in store.watches()) {
      for (final u in x.seedUrls) {
        (watched[u] ??= []).add(x.id);
      }
      for (final o in store.offers(x.id)) {
        for (final u in [o.url, o.finalUrl]) {
          if (u.isNotEmpty && !(watched[u] ??= []).contains(x.id)) watched[u]!.add(x.id);
        }
      }
      for (final p in store.removedPages(x.id)) {
        final u = p['url'];
        if (u is String) (removed[u] ??= []).add(x.id);
      }
    }
    OfferCard card(WebResult x, String kind, double? match, List<String> hints) =>
        OfferCard(result: x, kind: kind, match: match, hints: hints, inWatch: watched[x.url] ?? const [], removedFrom: removed[x.url] ?? const []);
    if (input.kind == QuickKind.url && w == null) {
      if (input.urlReject != null) return OfferSearchResult(quick: r, status: 'invalid', query: input.url);
      final u = Uri.parse(input.url);
      final host = u.host.replaceFirst(RegExp(r'^www\.'), '');
      return OfferSearchResult(quick: r, status: 'url', source: 'url', query: input.url,
          cards: [card(WebResult(title: host, url: input.url, domain: host), 'product', null, const [])]);
    }
    if (w == null && input.badGtin.isNotEmpty) return OfferSearchResult(quick: r, status: 'invalid', query: input.badGtin);
    // the EAN alone when the words are only "EAN <it>" (a watch made from an EAN)
    final words = input.rest.trim().replaceAll(RegExp('^EAN\\s+${RegExp.escape(input.gtin)}\$'), '').trim();
    final query = input.gtin.isNotEmpty && words.isEmpty ? input.gtin : [if (input.gtin.isNotEmpty && w == null) input.gtin, if (words.isNotEmpty && words != input.gtin) words].join(' ').trim();
    final terms = query.isEmpty ? (w?.title ?? prompt).trim() : query;
    if (terms.isEmpty) return OfferSearchResult(quick: r, status: 'invalid', query: '');
    final found = await searchWeb(core, terms, area: r.area, budget: budget, key: braveKey);
    final cards = [
      for (final x in found.results)
        card(x, resultKind(x.url), matchScore(terms, x.title), offerHints(terms, [x.title, Uri.parse(x.url).path])),
    ];
    // likely the product first: shop pages, no hint, best name match; other results last
    final order = [for (var i = 0; i < cards.length; i++) i]..sort((a, b) {
      final x = cards[a], y = cards[b];
      int k(OfferCard c) => (c.kind == 'product' ? 0 : 2) + (c.hints.isEmpty ? 0 : 1);
      final d = k(x).compareTo(k(y));
      if (d != 0) return d;
      final m = (y.match ?? 0).compareTo(x.match ?? 0);
      return m != 0 ? m : a.compareTo(b);
    });
    return OfferSearchResult(
      quick: r,
      status: cards.isEmpty ? 'empty' : 'ok',
      query: terms,
      source: found.source,
      browser: Uri.https('duckduckgo.com', '/', {'q': terms}).toString(),
      cards: [for (final i in order) cards[i]],
      watchId: w?.id,
    );
  }

  /// Reads one result page like a watched page (robots.txt honoured, nothing cached) with the
  /// search's area and parameters. A cancel ends it with FetchError `aborted`.
  Future<OfferPreview> preview(OfferSearchResult s, String url, {FetchBudget? budget, FxRates? fx}) async {
    // a vendor list in "only" mode: its shops alone (a check would never read the others)
    final listId = s.quick.draft.vendorListId;
    final list = listId == null ? null : store.vendorList(listId);
    final only = list != null && list.mode == 'only' ? list : null;
    final uri = Uri.tryParse(url);
    if (only != null && (uri == null || only.vendorFor(uri.host.toLowerCase()) == null)) {
      return OfferPreview(offer: Offer(watchId: 0, url: url, domain: uri?.host ?? '', status: 'blocked', error: 'not_in_list'), hints: const []);
    }
    final rates = fx ?? await core.rates();
    final read = await core.readProductPage(url, identities: [s.identity], area: s.quick.area, fx: rates, automated: true, budget: budget, useCache: false, allow: only == null ? null : (u) => only.vendorFor(u.host.toLowerCase()) != null);
    if (read.offer.error == 'aborted' && budget != null && budget.cancelled) throw FetchError('aborted', 'cancelled');
    final o = read.offer;
    final terms = s.query;
    return OfferPreview(
      offer: o,
      match: terms.isEmpty || o.title.isEmpty ? null : matchScore(terms, o.title),
      hints: offerHints(terms, [o.title, Uri.tryParse(url)?.path ?? '']),
    );
  }

  /// A new watch from the pages the user picked; the previews read with the same area and
  /// parameters are its first check (no second fetch). The watch's id.
  Future<int> watchSelected(OfferSearchResult s, List<String> urls, {Map<String, Offer> previews = const {}}) async {
    if (s.watchId != null) throw StateError('use addSelected');
    final picked = [for (final u in {...urls}) u];
    if (picked.isEmpty) throw StoreError('invalid', 'pick at least one page');
    if (picked.length > maxSellerLimit) throw StoreError('invalid', 'a watch checks at most $maxSellerLimit pages');
    final r = s.quick;
    // a pasted page or a bare EAN names no product: the name a read page shows, else a
    // placeholder the first check replaces
    final named = [for (final u in picked) if (previews[u]?.title case final t? when t.isNotEmpty) t].firstOrNull;
    final title = r.input.kind != QuickKind.url && r.input.rest.isNotEmpty
        ? r.input.rest
        : named ?? (r.input.gtin.isNotEmpty ? trf('EAN {0}', [r.input.gtin]) : (Uri.tryParse(s.query)?.host ?? s.query));
    // every picked page goes in: no identity filter, the seller limit at least the pages picked
    r.draft = r.draft.copyWith(sellerLimit: picked.length > r.draft.sellerLimit ? picked.length : null);
    final c = QuickCandidate(
      title: clipTitle(title),
      condition: r.draft.condition,
      pages: [
        for (final u in picked)
          QuickPage(
            url: u,
            status: previews[u] != null && reusableOffer(previews[u]!) ? 'confirmed' : 'possible',
            offer: previews[u] ?? Offer(watchId: 0, url: u, domain: Uri.tryParse(u)?.host ?? ''),
            source: 'page',
          ),
      ],
    );
    final id = await quick.createWatch(r, c, include: {for (final p in c.pages) if (!p.confirmed) p.url}, everyPage: true, titlePending: named == null && (r.input.kind == QuickKind.url || r.input.rest.isEmpty));
    // still a placeholder: the first check's product name becomes the watch's name
    final w = store.watch(id);
    if (w != null && named == null && (r.input.kind == QuickKind.url || r.input.rest.isEmpty)) {
      final read = [for (final o in store.offers(id)) if (o.title.isNotEmpty) o.title].firstOrNull;
      if (read != null) store.updateWatch(w.copyWith(title: clipTitle(read)));
    }
    return id;
  }

  /// Find more offers: the picked pages join the watch and it is checked (the previews read with
  /// the watch's own parameters count as their first read).
  ///
  /// The prices read count only while the watch is as it was when they were read (its area,
  /// condition, identity, delivery, payment, unknowns); a cheaper shop added now is no drop with
  /// "any drop" (the new baseline), a target it meets alerts as usual.
  Future<CheckReport> addSelected(OfferSearchResult s, List<String> urls, {Map<String, Offer> previews = const {}}) async {
    final id = s.watchId;
    if (id == null) throw StateError('use watchSelected');
    final w = store.watch(id);
    if (w == null) throw StoreError('not_found', 'watch $id');
    final seeds = [...w.seedUrls, for (final u in {...urls}) if (!w.seedUrls.contains(u)) u];
    if (seeds.length > maxSellerLimit) throw StoreError('invalid', 'a watch checks at most $maxSellerLimit pages');
    store.updateWatch(w.copyWith(seedUrls: seeds, sellerLimit: seeds.length > w.sellerLimit ? seeds.length : null));
    final then = s.quick.searched ?? s.quick.draft;
    final same = then.areaId == w.areaId && then.condition == w.condition && then.gtin == w.gtin && then.model == w.model &&
        then.variant == w.variant && then.maxDeliveryDays == w.maxDeliveryDays && then.unknownHandling == w.unknownHandling &&
        ([...then.paymentMethods]..sort()).join(',') == ([...w.paymentMethods]..sort()).join(',');
    return core.check(
      id,
      prefetched: same ? {for (final e in previews.entries) if (urls.contains(e.key) && reusableOffer(e.value)) e.key: e.value} : const {},
      discovery: true,
    );
  }
}
