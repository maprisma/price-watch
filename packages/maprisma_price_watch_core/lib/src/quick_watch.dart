/// Quick watch: one prompt ("What would you like to watch?") becomes a watch. The input is read
/// locally first (quick_prompt.dart); then
///
/// - a **product page's address**: the page is read (as the user asked, like Preview) and the
///   watch is made at once — the user named the product exactly — with the page's offer as its
///   first check; Find shops then looks for more shops in the background (the page's identity);
/// - an **EAN/GTIN**: the watch is made at once; Find shops (and the AI's web search when it is
///   allowed) fills in shops and the product's name;
/// - a **product's name**: Find shops (no AI) and Ask AI's search (only with web search allowed)
///   run together; what the pages confirm becomes one **Ready** product (or 2–5 to choose from
///   when several models or variants were found), made into a watch by the user's Enter/click;
/// - a **wish**: Ask AI's search; its products ranked, each with Watch.
///
/// The parameters: the default parameter set (copied into the watch), then the prompt's words.
/// The AI only proposes; prices come only from pages the app read itself; a watch is made only
/// by the user (for an address or an EAN their own Enter on their exact input counts).
library;

import 'dart:async';
import 'dart:convert';

import 'domains.dart';
import 'drops.dart';
import 'i18n.dart';
import 'models.dart';
import 'quick_prompt.dart';
import 'search.dart';
import 'search_service.dart';
import 'search_store.dart';
import 'service.dart';
import 'shop_finder.dart';
import 'shop_search.dart';
import 'store.dart';

/// One product page of a [QuickCandidate], as the app read it.
final class QuickPage {
  QuickPage({required this.url, required this.status, required this.offer, this.reason = '', this.source = 'shop', this.shop = ''});
  final String url;

  /// confirmed (the page names the product exactly and its price) · possible (it may be
  /// another variant: GTIN differs, the variant isn't named, only the title matches, no price)
  /// · link (a link-only shop, never read).
  final String status;
  final String reason;

  /// shop (Find shops: the shop's own search) · ai (Ask AI's web search) · page (the address the
  /// user gave)
  final String source;
  final String shop;
  final Offer offer;

  bool get confirmed => status == 'confirmed';
  bool get possible => status == 'possible';
  String get shopName => shop.isNotEmpty ? shop : (offer.shopName.isNotEmpty ? offer.shopName : offer.domain);

  /// The shop it belongs to (registrable domain, a marketplace seller apart).
  String get shopKeyOf {
    final host = Uri.tryParse(offer.finalUrl.isEmpty ? url : offer.finalUrl)?.host ?? offer.domain;
    final (d, seller) = shopIdentity(host.isEmpty ? offer.domain : host, offer.sellerId);
    return shopKey(d, seller);
  }

  Map<String, Object?> toJson() => {'url': url, 'status': status, 'reason': reason, 'source': source, 'shop': shopName, 'offer': offer.toJson()};
}

/// One product a watch can be made from.
final class QuickCandidate {
  QuickCandidate({required this.title, this.brand = '', this.model = '', this.variant = '', this.gtin = '', this.condition = 'new', List<QuickPage>? pages, this.productId, this.searchTerms = const [], this.watchId})
    : pages = pages ?? [];
  String title, brand, model, variant, gtin, condition;
  final List<QuickPage> pages;

  /// Ask AI's product it comes from (its session row shows "Watching" once watched).
  int? productId;
  final List<String> searchTerms;

  /// The watch made from it (null: none yet).
  int? watchId;

  /// The confirmed pages, one per shop (its cheapest), cheapest first.
  List<QuickPage> get confirmed {
    final all = [for (final p in pages) if (p.confirmed && p.offer.comparedMinor != null) p]..sort((a, b) => a.offer.comparedMinor!.compareTo(b.offer.comparedMinor!));
    final shops = <String>{};
    return [for (final p in all) if (shops.add(p.shopKeyOf)) p];
  }

  List<QuickPage> get possible => [for (final p in pages) if (p.possible) p];
  List<QuickPage> get links => [for (final p in pages) if (p.status == 'link') p];

  /// The cheapest confirmed page that delivers to the area and isn't out of stock.
  QuickPage? get best {
    for (final p in confirmed) {
      if (p.offer.ships == false || p.offer.availability == 'out_of_stock' || p.offer.availability == 'discontinued') continue;
      return p;
    }
    return null;
  }

  /// The cheapest confirmed page the watch [w] would count (its delivery time, payment
  /// methods, stock, delivery to the area); null: none.
  QuickPage? bestFor(Watch w) {
    for (final p in confirmed) {
      if (eligibility(p.offer, w).counted) return p;
    }
    return null;
  }

  /// The cheapest confirmed page, also when it is out of stock or doesn't deliver here.
  QuickPage? get cheapest => confirmed.firstOrNull;

  String get image => [for (final p in [...confirmed, ...pages]) if (p.offer.image.startsWith('https://')) p.offer.image].firstOrNull ?? '';

  Map<String, Object?> toJson() => {
    'title': title,
    'brand': brand,
    'model': model,
    'variant': variant,
    'gtin': gtin,
    'condition': condition,
    'image': image,
    'best': best == null ? null : {'minor': best!.offer.comparedMinor, 'currency': best!.offer.comparedCurrency, 'shop': best!.shopName, 'url': best!.url},
    'shops': confirmed.length,
    'pages': [for (final p in pages) p.toJson()],
    'search_terms': searchTerms,
    'product_id': productId,
    'watch_id': watchId,
  };
}

/// What a prompt led to.
final class QuickResult {
  QuickResult({required this.input, required this.draft, required List<String> made, required this.area, this.areaNew = false, this.set}) : made = [...made];
  final QuickInput input;

  /// The parameters: the set's with the prompt's over them (no product yet); the Ready card's
  /// chips change them before the watch is made.
  Watch draft;

  /// The fields the prompt set (still set: a chip's × takes one out).
  final List<String> made;

  /// The parameter set's values (what a chip's × goes back to).
  Map<String, Object?> get base {
    final s = set;
    return s == null ? quickValues(draft) : quickValues(s.applyTo(Watch(title: draft.title, areaId: s.areaId)));
  }

  /// A chip's × on the Ready card: [field] back to the set's value.
  void revertDraft(String field) {
    draft = withQuickValue(draft, field, base[field]);
    made.remove(field);
  }

  /// A chip's popover on the Ready card.
  void setDraft(String field, Object? value) => draft = withQuickValue(draft, field, value);

  /// The area the watch goes to (id 0: a single-country area to make with the watch).
  final Area area;
  final bool areaNew;
  final ParamSet? set;

  /// Whether the prompt's value of [field] differs from the parameter set's (its chip has ×).
  bool differs(String field) {
    final s = set;
    if (s == null || !made.contains(field)) return false;
    return !sameQuickValue(quickValues(s.applyTo(Watch(title: draft.title, areaId: s.areaId)))[field], quickValues(draft)[field]);
  }

  /// running · done · failed · cancelled
  String status = 'running';

  /// Why it failed or what to know ('' none): not_https, bad_url, link_only, bad_gtin, no_helper …
  String message = '';

  /// ready (one product) · choices (2–5 products, one to pick) · wish (ranked products) · created
  /// (an address or an EAN: the watch was made at once) · none
  String view = 'none';

  /// The AI's part: '' (it took part) · off (web search not allowed) · no_helper · no_web ·
  /// failed · cancelled · not_needed (an address)
  String aiReason = '';
  String aiMessage = '';
  int? sessionId;
  ShopFindResult? find;
  final candidates = <QuickCandidate>[];

  /// Browser searches when nothing could be read (the shops', DuckDuckGo).
  final browserLinks = <({String name, String url})>[];

  /// The watch made at once (an address, an EAN).
  int? createdWatchId;

  /// A wish's "under N", in the area's currency: no target by itself; a chip offers it ("Set
  /// target ≤ N"). Null: none, or its currency can't be converted.
  int? suggestedTarget;

  /// The condition the pages were read for (a changed one reads them again on Watch).
  String searchCondition = 'new';

  /// [QuickParams.countryChoices] when the prompt named several destinations: the user picks
  /// one (`run(prompt, country: …)`); nothing was searched.
  List<String> get countryChoices => input.params.countryChoices;

  QuickCandidate? get ready => view == 'ready' || view == 'created' ? candidates.firstOrNull : null;

  /// Everything needed to make a watch from this result later (kept results).
  Map<String, Object?> persist() => {
    'prompt': input.prompt,
    'country': area.countries.length == 1 ? area.countries.first : null,
    'draft': draft.toJson(),
    'made': made,
    'area': {'id': area.id, 'name': area.name, 'countries': area.countries, 'currency': area.currency, 'new': areaNew},
    'set_id': set?.id,
    'status': status,
    'message': message,
    'view': view,
    'ai_reason': aiReason,
    'ai_message': aiMessage,
    'session_id': sessionId,
    'suggested_target': suggestedTarget,
    'search_condition': searchCondition,
    'find': find?.toJson(),
    'browser_links': [for (final l in browserLinks) {'name': l.name, 'url': l.url}],
    'candidates': [
      for (final c in candidates)
        {
          'title': c.title, 'brand': c.brand, 'model': c.model, 'variant': c.variant, 'gtin': c.gtin, 'condition': c.condition,
          'product_id': c.productId, 'search_terms': c.searchTerms, 'watch_id': c.watchId,
          'pages': [for (final p in c.pages) p.toJson()],
        },
    ],
  };

  /// A kept result ([persist]) back.
  static QuickResult restore(Map<String, Object?> j, PriceStore store, {DateTime? now}) {
    final a = j['area'] is Map ? j['area'] as Map : const {};
    final area = Area(id: a['id'] as int? ?? 0, name: '${a['name'] ?? ''}', countries: [for (final c in (a['countries'] as List? ?? const [])) '$c'], currency: '${a['currency'] ?? 'EUR'}');
    final input = classifyPrompt('${j['prompt'] ?? ''}', now: now, currency: area.currency);
    final dj = Map<String, Object?>.from(j['draft'] is Map ? j['draft'] as Map : const {});
    final areaId = dj['area_id'] as int? ?? 0;
    var draft = Watch.fromJson({...dj, 'area_id': areaId > 0 ? areaId : 1}, base: Watch(title: input.rest, areaId: 1));
    if (areaId <= 0) draft = draft.copyWith(areaId: 0);
    final setId = j['set_id'] as int?;
    final r = QuickResult(input: input, draft: draft, made: [for (final m in (j['made'] as List? ?? const [])) '$m'], area: area, areaNew: a['new'] == true, set: setId == null ? null : store.paramSet(setId))
      ..status = '${j['status'] ?? 'done'}'
      ..message = '${j['message'] ?? ''}'
      ..view = '${j['view'] ?? 'none'}'
      ..aiReason = '${j['ai_reason'] ?? ''}'
      ..aiMessage = '${j['ai_message'] ?? ''}'
      ..sessionId = j['session_id'] as int?
      ..suggestedTarget = j['suggested_target'] as int?
      ..searchCondition = '${j['search_condition'] ?? 'new'}'
      ..find = j['find'] is Map ? ShopFindResult.fromJson(j['find'] as Map) : null;
    for (final l in (j['browser_links'] as List? ?? const [])) {
      if (l is Map) r.browserLinks.add((name: '${l['name']}', url: '${l['url']}'));
    }
    for (final c in (j['candidates'] as List? ?? const [])) {
      if (c is! Map) continue;
      r.candidates.add(QuickCandidate(
        title: '${c['title'] ?? ''}',
        brand: '${c['brand'] ?? ''}',
        model: '${c['model'] ?? ''}',
        variant: '${c['variant'] ?? ''}',
        gtin: '${c['gtin'] ?? ''}',
        condition: '${c['condition'] ?? 'new'}',
        productId: c['product_id'] as int?,
        searchTerms: [for (final t in (c['search_terms'] as List? ?? const [])) '$t'],
        watchId: c['watch_id'] as int?,
        pages: [
          for (final p in (c['pages'] as List? ?? const []))
            if (p is Map)
              QuickPage(url: '${p['url']}', status: '${p['status']}', reason: '${p['reason'] ?? ''}', source: '${p['source'] ?? 'shop'}', shop: '${p['shop'] ?? ''}', offer: offerFromJson(p['offer'] is Map ? p['offer'] as Map : const {})),
        ],
      ));
    }
    return r;
  }

  Map<String, Object?> toJson() => {
    'input': input.toJson(),
    'status': status,
    'message': message,
    'view': view,
    'area': {'id': area.id, 'name': area.name, 'countries': area.countries, 'currency': area.currency, 'new': areaNew},
    'parameters': {for (final f in quickFields) f: quickValues(draft)[f]},
    'from_prompt': made,
    'suggested_target': suggestedTarget,
    'ai': {'reason': aiReason, 'message': aiMessage, 'session_id': sessionId},
    'candidates': [for (final c in candidates) c.toJson()],
    'browser_links': [for (final l in browserLinks) {'name': l.name, 'url': l.url}],
    'created_watch_id': createdWatchId,
    if (find != null) 'find': {'status': find!.status, 'shops': [for (final s in find!.shops) s.toJson()], 'queries': find!.queries},
  };
}

/// The running prompt: what it does now.
final class QuickJob {
  QuickJob(this.input);
  final QuickInput input;

  /// reading (the page) · searching (Find shops and/or the AI) · creating · done
  String phase = 'reading';
  bool cancelled = false;
}

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

final class QuickWatch {
  QuickWatch({required this.store, required this.core, this.finder, this.search, DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final PriceStore store;
  final PriceWatchCore core;
  final ShopFinder? finder;
  final PriceSearch? search;
  final DateTime Function() _clock;

  /// Something changed (the window redraws).
  void Function()? onChange;
  void _changed() => onChange?.call();

  QuickJob? _job;
  QuickJob? get job => _job;

  /// Find shops after an address or an EAN made a watch, by watch (tests await it).
  final background = <int, Future<void>>{};

  /// The input as the app reads it (no AI, no network).
  QuickInput read(String prompt) {
    final set = store.defaultParamSet();
    return classifyPrompt(prompt, now: _clock(), currency: store.area(set.areaId)?.currency ?? 'EUR');
  }

  /// The area a prompt's country names: the EU's area for Europe, else an area of exactly that
  /// country (never a wider one: "in Austria" must not count shops that only deliver to Germany),
  /// made when there is none (id 0 until the watch is saved).
  (Area, bool) areaForCountry(String code) {
    final areas = store.areas();
    if (code == 'EU') return (areaFor('EU', areas) ?? areas.first, false);
    final exact = areas.where((a) => a.countries.length == 1 && a.countries.first == code).firstOrNull;
    if (exact != null) return (exact, false);
    final known = quickCountries[code];
    return (Area(name: known?.$1 ?? code, countries: [code], currency: known?.$2 ?? 'EUR'), true);
  }

  void cancel() {
    final j = _job;
    if (j == null) return;
    j.cancelled = true;
    finder?.cancel();
    search?.cancel();
    _changed();
  }

  /// The prompt read as a draft watch (the default parameter set, the prompt's words, its area):
  /// what Quick watch and the offers search (offer_search.dart) start from. Nothing is searched.
  Future<QuickResult> draftFor(String prompt, {String? country}) async => (await _draft(prompt, country: country)).$1;

  Future<(QuickResult, QuickInput, Area, QuickParams, bool)> _draft(String prompt, {String? country}) async {
    var input = read(prompt);
    final set = store.defaultParamSet();
    final code = country ?? input.params.country;
    final (area, areaNew) = code == null ? (store.area(set.areaId) ?? store.areas().first, false) : areaForCountry(code);
    // amounts without a currency are the destination's: read again in it when it differs
    final parsedIn = store.area(set.areaId)?.currency ?? 'EUR';
    if (area.currency != parsedIn) input = classifyPrompt(prompt, now: _clock(), currency: area.currency);
    var params = input.params;
    final fx = params.dropRule?.kind == 'below' && params.targetCurrency != area.currency || params.underMinor != null && params.underCurrency != area.currency ? await core.rates() : null;
    int? inArea(int? minor, String? currency) {
      if (minor == null) return null;
      if (currency == null || currency == area.currency) return minor;
      return fx?.convert(minor, currency, area.currency);
    }

    var targetLost = false;
    if (params.dropRule?.kind == 'below') {
      // an explicit currency is kept: converted to the area's at the ECB rate (exponents too)
      final v = inArea(params.dropRule!.value, params.targetCurrency);
      targetLost = v == null;
      params = QuickParams(
        maxDeliveryDays: params.maxDeliveryDays,
        paymentMethods: params.paymentMethods,
        periodDays: params.periodDays,
        periodTo: params.periodTo,
        intervalMinutes: params.intervalMinutes,
        country: params.country,
        dropRule: v == null ? null : DropRule.below(v),
        underMinor: params.underMinor,
        underCurrency: params.underCurrency,
        targetCurrency: area.currency,
        condition: params.condition,
        countryChoices: params.countryChoices,
      );
    }
    final (draft, made) = quickDraft(Watch(title: input.rest.isEmpty ? input.prompt : input.rest, areaId: set.areaId), set, params, area: code == null ? null : area, now: _clock());
    final r = QuickResult(input: input, draft: draft, made: made, area: area, areaNew: areaNew, set: set)
      ..searchCondition = draft.condition
      ..suggestedTarget = input.kind == QuickKind.wish ? inArea(input.params.underMinor, input.params.underCurrency) : null;
    if (targetLost) r.message = 'no_rate_target';
    return (r, input, area, params, targetLost);
  }

  /// Reads [prompt] and does what it asks (see the library's comment). An address or an EAN is
  /// made into a watch here (unless [create] is false); everything else waits for [createWatch].
  ///
  /// [country]: the destination the user picked when the prompt named several.
  Future<QuickResult> run(String prompt, {bool create = true, String? country}) async {
    if (_job != null) throw StateError('busy');
    final (r, input, area, params, targetLost) = await _draft(prompt, country: country);
    final job = _job = QuickJob(input);
    _changed();
    try {
      if (country == null && input.params.countryChoices.isNotEmpty) {
        // "in Austria … in Germany": which one? nothing is searched before the user says
        r
          ..status = 'ask'
          ..message = 'country_conflict';
        return r;
      }
      switch (input.kind) {
        case QuickKind.url:
          await _url(r, job, create: create);
        case QuickKind.gtin:
          r.aiReason = 'not_needed';
          final c = QuickCandidate(title: input.rest.isEmpty ? trf('EAN {0}', [input.gtin]) : input.rest, gtin: input.gtin, condition: r.draft.condition);
          r.candidates.add(c);
          r.view = 'created';
          if (create) {
            job.phase = 'creating';
            _changed();
            final id = await createWatch(r, c, titlePending: input.rest.isEmpty);
            r.createdWatchId = id;
          }
        case QuickKind.name:
          if (input.badGtin.isNotEmpty) {
            r
              ..message = 'bad_gtin'
              ..status = 'failed';
            return r;
          }
          job.phase = 'searching';
          _changed();
          await _name(r, job);
        case QuickKind.wish:
          job.phase = 'searching';
          _changed();
          await _wish(r, job);
      }
      if (r.status == 'running') r.status = job.cancelled ? 'cancelled' : 'done';
    } finally {
      job.phase = 'done';
      if (identical(_job, job)) _job = null;
      _changed();
    }
    return r;
  }

  Future<void> _url(QuickResult r, QuickJob job, {required bool create}) async {
    final input = r.input;
    r.aiReason = 'not_needed';
    if (input.urlReject != null) {
      r
        ..status = 'failed'
        ..message = input.urlReject!;
      return;
    }
    final fx = await core.rates();
    // read as the user asked (like Preview): robots.txt is not consulted for this one page; the
    // watch's own checks honour it later
    final read = await core.readProductPage(input.url, identities: [Watch(title: '', areaId: r.area.id, condition: r.draft.condition)], area: r.area, fx: fx, automated: false);
    final o = read.offer;
    if (o.status == 'link_only') {
      r
        ..status = 'failed'
        ..message = 'link_only';
      return;
    }
    final gtin = cleanGtin(o.gtin);
    final found = o.title.isNotEmpty && (o.status == 'ok' || o.status == 'no_price' || o.error == 'no_rate');
    final c = QuickCandidate(
      title: found ? clipTitle(o.title) : (input.rest.isNotEmpty ? input.rest : (Uri.tryParse(input.url)?.host ?? input.url)),
      brand: o.brand,
      gtin: gtin,
      // a page without a GTIN: its MPN keeps other shops' pages to the same product
      model: gtin.isEmpty ? o.mpn : '',
      condition: r.draft.condition,
      pages: [QuickPage(url: input.url, status: o.status == 'ok' ? 'confirmed' : 'possible', reason: o.status == 'ok' ? '' : (o.error.isEmpty ? o.status : o.error), offer: o, source: 'page')],
    );
    r.candidates.add(c);
    if (!found) {
      // nothing could be read: the card says so, Watch anyway keeps looking
      r
        ..view = 'ready'
        ..message = o.error.isEmpty ? o.status : o.error;
      return;
    }
    r.view = 'created';
    if (create && !job.cancelled) {
      job.phase = 'creating';
      _changed();
      r.createdWatchId = await createWatch(r, c, include: {input.url});
    }
  }

  Future<void> _name(QuickResult r, QuickJob job) async {
    final input = r.input;
    final f = finder;
    final s = search;
    final probe = r.draft.copyWith(title: input.rest, model: input.model);
    Future<ShopFindResult?> shops() async {
      if (f == null || f.job != null) return null;
      try {
        return await f.find(probe, trigger: 'quick', useAi: false, inArea: r.area);
      } on StateError {
        return null;
      }
    }

    Future<SearchSession?> ai() async {
      if (s == null) {
        r.aiReason = 'no_helper';
        return null;
      }
      if (!s.webSearchAllowed) {
        // a name needs pages: without web search the helper could only suggest it back
        r.aiReason = 'off';
        return null;
      }
      try {
        final c = SearchConstraints(category: clipTitle(input.rest), areaId: r.area.id, areaName: r.area.name, countries: r.area.countries, currency: r.area.currency, condition: r.draft.condition, vendorListId: r.draft.vendorListId);
        final session = await s.search(input.rest, c, onSession: (id) => r.sessionId = id);
        if (session.status == 'failed') {
          r
            ..aiReason = 'failed'
            ..aiMessage = session.error;
        } else if (session.status == 'cancelled') {
          r.aiReason = 'cancelled';
        } else if (session.mode != 'web') {
          r.aiReason = 'no_web';
        }
        return session;
      } on SearchUnavailable catch (e) {
        r
          ..aiReason = 'no_helper'
          ..aiMessage = e.message;
        return null;
      }
    }

    final results = await Future.wait<Object?>([shops(), ai()]);
    r.find = results[0] as ShopFindResult?;
    _assemble(r, results[1] as SearchSession?);
  }

  /// A name's products from what Find shops ([QuickResult.find]) and the AI's search
  /// ([session]) found.
  void _assemble(QuickResult r, SearchSession? session) {
    final input = r.input;
    final local = QuickCandidate(title: input.rest, brand: input.brand, model: input.model, condition: r.draft.condition);
    final find = r.find;
    r.candidates.clear();
    r.browserLinks.clear();
    if (find != null) {
      for (final p in find.pages) {
        if (p.offer == null || !(p.confirmed || p.offered)) continue;
        local.pages.add(QuickPage(url: p.url, status: p.confirmed ? 'confirmed' : 'possible', reason: p.reason, offer: p.offer!, source: p.source, shop: p.shop));
      }
      r.browserLinks.addAll(find.browserLinks);
    }
    // the AI's products: one that is the named product joins it, the others stay apart
    final others = <QuickCandidate>[];
    for (final p in session?.sorted ?? const <SearchProduct>[]) {
      final c = _fromProduct(p);
      if (_same(local, c)) {
        local.pages.addAll(c.pages);
        local.productId ??= c.productId;
      } else {
        others.add(c);
      }
    }
    // the named product's confirmed pages may show different GTINs: different variants to pick
    final groups = _byGtin(local);
    final withPrice = [for (final o in others) if (o.best != null) o];
    if (groups.length >= 2) {
      r.candidates.addAll([...groups, ...withPrice].take(5));
      r.view = 'choices';
    } else if (groups.length == 1) {
      r.candidates
        ..add(groups.first)
        ..addAll(withPrice.take(4));
      r.view = 'ready';
    } else if (withPrice.length >= 2) {
      r.candidates.addAll(withPrice.take(5));
      r.view = 'choices';
    } else if (withPrice.length == 1) {
      r.candidates.add(withPrice.first);
      r.view = 'ready';
    } else {
      // nothing confirmed: the named product with what may be it ("check the variant")
      r.candidates.add(local);
      r.view = 'ready';
    }
    if (r.browserLinks.isEmpty) r.browserLinks.add((name: 'DuckDuckGo', url: browserSearchUrl(input.rest)));
  }

  Future<void> _wish(QuickResult r, QuickJob job) async {
    final s = search;
    if (s == null) {
      r
        ..aiReason = 'no_helper'
        ..view = 'wish';
      r.browserLinks.add((name: 'DuckDuckGo', url: browserSearchUrl(r.input.rest)));
      return;
    }
    var c = readRequest(r.input.prompt, area: r.area, areas: store.areas(), vendorListId: r.draft.vendorListId);
    // the prompt's own country (a single-country area) wins over step 4's wider reading
    c = SearchConstraints(
      category: c.category,
      budgetKind: c.budgetKind,
      budgetMinor: c.budgetMinor,
      budgetMaxMinor: c.budgetMaxMinor,
      budgetCurrency: c.budgetCurrency,
      areaId: r.area.id,
      areaName: r.area.name,
      countries: r.area.countries,
      currency: r.area.currency,
      condition: c.condition,
      vendorListId: c.vendorListId,
    );
    try {
      final session = await s.search(r.input.prompt, c, onSession: (id) => r.sessionId = id);
      if (session.status == 'failed') {
        r
          ..aiReason = 'failed'
          ..aiMessage = session.error;
      } else if (session.status == 'cancelled') {
        r.aiReason = 'cancelled';
      } else if (session.mode != 'web') {
        r.aiReason = s.webSearchAllowed ? 'no_web' : 'off';
      }
      _wishFrom(r, session);
    } on SearchUnavailable catch (e) {
      r
        ..aiReason = 'no_helper'
        ..aiMessage = e.message;
      r.browserLinks.add((name: 'DuckDuckGo', url: browserSearchUrl(r.input.rest)));
    }
    r.view = 'wish';
  }

  void _wishFrom(QuickResult r, SearchSession session) {
    r.candidates
      ..clear()
      ..addAll([for (final p in session.sorted) _fromProduct(p)]);
  }

  /// Continue checking: the pages a stopped (or interrupted) AI search didn't read are read now
  /// (no new helper call, as Ask AI's Continue checking), and the products are put together again.
  Future<void> continueSearch(QuickResult r) async {
    final s = search;
    final id = r.sessionId;
    if (s == null || id == null || _job != null) return;
    final job = _job = QuickJob(r.input)..phase = 'searching';
    _changed();
    try {
      final session = await s.continueChecking(id);
      r.aiReason = session.status == 'cancelled' ? 'cancelled' : (session.status == 'failed' ? 'failed' : '');
      if (r.input.kind == QuickKind.wish) {
        _wishFrom(r, session);
      } else {
        _assemble(r, session);
      }
      r.status = 'done';
    } on SearchUnavailable catch (e) {
      r.aiMessage = e.message;
    } finally {
      job.phase = 'done';
      if (identical(_job, job)) _job = null;
      _changed();
    }
  }

  /// Whether the AI's part stopped before it read every page (Continue checking).
  bool canContinue(QuickResult r) {
    final id = r.sessionId;
    if (id == null || search == null) return false;
    search!.reconcile();
    final st = store.searchSession(id)?.status;
    return st == 'cancelled' || st == 'interrupted';
  }

  /// A session's product as a candidate: checked offers confirmed, not confirmed ones possible.
  QuickCandidate _fromProduct(SearchProduct p) => QuickCandidate(
    title: p.title,
    brand: p.brand,
    model: p.model,
    variant: p.variant,
    gtin: p.gtin,
    condition: p.condition,
    productId: p.id,
    watchId: p.watchId,
    searchTerms: p.searchTerms,
    pages: [
      for (final o in p.offers)
        if (o.checked)
          QuickPage(url: o.url, status: 'confirmed', offer: o.asOffer(), source: o.source == 'user' ? 'user' : 'ai', shop: o.displayShop)
        else if (o.status == 'not_confirmed')
          QuickPage(url: o.url, status: 'possible', reason: o.error, offer: o.asOffer(), source: 'ai', shop: o.displayShop)
        else if (o.linkOnly)
          QuickPage(url: o.url, status: 'link', offer: o.asOffer(), source: 'ai', shop: o.displayShop),
    ],
  );

  /// Whether the AI's [c] is the product the user named ([local]).
  bool _same(QuickCandidate local, QuickCandidate c) {
    final mine = _norm('${local.brand}${local.model}').isNotEmpty && local.model.isNotEmpty ? _norm('${local.brand}${local.model}') : _norm(local.title);
    if (mine.length < 3) return false;
    final theirs = [_norm('${c.brand}${c.model}'), _norm(c.title)];
    if (local.model.isNotEmpty && c.model.isNotEmpty && _norm(c.model) == _norm(local.model)) return true;
    return theirs.any((t) => t.isNotEmpty && t.contains(mine));
  }

  /// [c]'s confirmed pages grouped by the GTIN they show (pages without one join the first
  /// group): one group is one product; several are its variants to choose from.
  List<QuickCandidate> _byGtin(QuickCandidate c) {
    final confirmed = [for (final p in c.pages) if (p.confirmed) p];
    if (confirmed.isEmpty) return const [];
    final gtins = <String>{for (final p in confirmed) if (cleanGtin(p.offer.gtin).isNotEmpty) cleanGtin(p.offer.gtin)}.toList();
    if (gtins.length <= 1) {
      if (gtins.length == 1 && c.gtin.isEmpty) c.gtin = gtins.first;
      return [c];
    }
    final groups = <String, QuickCandidate>{};
    for (final g in gtins) {
      final pages = [for (final p in confirmed) if (cleanGtin(p.offer.gtin) == g) p];
      final title = pages.first.offer.title.isNotEmpty ? clipTitle(pages.first.offer.title) : c.title;
      groups[g] = QuickCandidate(title: title, brand: c.brand, model: c.model, gtin: g, condition: c.condition, pages: pages, productId: c.productId);
    }
    // pages without a GTIN can't say which variant they are: possible matches (with Include)
    // of the first (cheapest) group, never confirmed; the other possible ones go with it too
    final first = groups.values.toList()..sort((a, b) => (a.best?.offer.comparedMinor ?? 1 << 50).compareTo(b.best?.offer.comparedMinor ?? 1 << 50));
    first.first.pages.addAll([
      for (final p in c.pages)
        if (!p.confirmed) p else if (cleanGtin(p.offer.gtin).isEmpty) QuickPage(url: p.url, status: 'possible', reason: 'gtin_unknown', offer: p.offer, source: p.source, shop: p.shop),
    ]);
    return first;
  }

  /// Makes candidate [c] of [r] a watch: the parameters of [r] (the set's, the prompt's), the
  /// candidate's identity and confirmed pages (one per shop, cheapest first, up to the seller
  /// limit; [include]: possible ones the user took), the area made when it is new. The pages'
  /// offers are copied in as the watch's first check (no second fetch). [targetMinor]: the
  /// wish's "Set target ≤ N". Returns the watch's id.
  /// [everyPage]: the pages the user picked from the offers search: all of them go in (no
  /// identity filter, not one per shop), and nothing is searched afterwards.
  Future<int> createWatch(QuickResult r, QuickCandidate c, {Set<String> include = const {}, int? targetMinor, bool titlePending = false, bool everyPage = false}) async {
    if (c.watchId != null && store.watch(c.watchId!) != null) return c.watchId!;
    // The final destination first: the draft's area (a chip may have changed it), or the new
    // single-country area the prompt named. The pages read during the search are reused only
    // when they were read for the same destination (countries and currency).
    Area area;
    var areaCreated = false;
    final chosen = r.draft.areaId == 0 ? null : store.area(r.draft.areaId);
    if (chosen != null) {
      area = chosen;
    } else {
      final again = areaForCountry(r.area.countries.first);
      if (again.$1.id != 0) {
        area = again.$1;
      } else {
        area = store.addArea(r.area, provisional: true);
        areaCreated = true;
      }
    }
    final sameDestination = sameAreaFingerprint(area, r.area);
    var made = [...r.made];
    var w = r.draft.copyWith(
      title: c.title.isEmpty ? r.input.rest : c.title,
      gtin: c.gtin,
      model: c.model,
      variant: c.variant,
      // the prompt's or the card's condition, else the product's
      condition: r.made.contains('condition') || r.draft.condition != r.searchCondition ? r.draft.condition : c.condition,
      areaId: area.id,
    );
    if (targetMinor != null) {
      w = w.copyWith(dropRule: DropRule.below(targetMinor));
      if (!made.contains('drop')) made = [...made, 'drop'];
    }
    final pages = <QuickPage>[];
    final shops = <String>{};
    // every confirmed page again against the watch's final identity (its GTIN, model, variant):
    // one that doesn't fit is left out; the user's Include goes in, but is read by the check
    final included = {for (final p in c.pages) if (include.contains(p.url) && !p.confirmed) p.url};
    for (final p in [for (final p in c.confirmed) if (everyPage || offerFitsIdentity(p.offer, w)) p, for (final p in c.pages) if (included.contains(p.url)) p]) {
      if (pages.length >= w.sellerLimit) break;
      if (pages.any((x) => x.url == p.url)) continue;
      if (!shops.add(p.shopKeyOf) && !everyPage) continue;
      pages.add(p);
    }
    w = w.copyWith(seedUrls: [for (final p in pages) p.url]);
    // reused only when read for this destination and condition, and confirmed for this identity
    final reuse = sameDestination && w.condition == r.searchCondition;
    final saved = store.transaction(() {
      final s = store.addWatch(w, now: _clock());
      final set = r.set;
      final base = set == null ? null : quickValues(set.applyTo(Watch(title: s.title, areaId: set.areaId)));
      final values = quickValues(s);
      store.setWatchQuick(s.id, {
        'prompt': r.input.prompt,
        'kind': r.input.kind.name,
        'set': set == null ? null : {'id': set.id, 'name': set.name},
        'base': base,
        'made': {for (final f in made) f: values[f]},
        'area_created': areaCreated ? area.id : null,
        'title_pending': titlePending,
        'session_id': r.sessionId,
        'created_at': _clock().toUtc().toIso8601String(),
      });
      if (c.productId != null && store.hasSearchProduct(c.productId!)) store.setProductWatch(c.productId!, s.id);
      // the shop search this came from counts as the watch's (Find shops runs again only a day later)
      final find = r.find;
      if (find != null) {
        final id = store.startShopSearch(s.id, trigger: 'quick', at: find.startedAt);
        store.finishShopSearch(id, status: find.status, added: pages.where((p) => p.source == 'shop').length, result: find.toJson(), at: find.finishedAt ?? _clock());
      }
      return s;
    });
    c.watchId = saved.id;
    _changed();
    // the pages read during the search become the watch's first check, as they are
    if (pages.isNotEmpty) {
      await core.check(saved.id, trigger: 'quick', prefetched: reuse ? {for (final p in pages) if (!included.contains(p.url)) p.url: p.offer} : const {});
    }
    // an address or an EAN: more shops in the background (the page's identity), the name filled in
    final kind = r.input.kind;
    if (!everyPage && (kind == QuickKind.url || kind == QuickKind.gtin || pages.isEmpty && kind == QuickKind.wish)) {
      background[saved.id] = _findMore(saved.id);
    }
    _changed();
    return saved.id;
  }

  /// Find shops for a watch just made (under the runner lock), the pages it adds checked with the
  /// offers it read; an EAN's watch gets the cheapest confirmed page's name.
  Future<void> _findMore(int watchId) async {
    try {
      // the pages of the first check (moments ago) are not read again either
      final fresh = {for (final o in store.offers(watchId)) if (reusableOffer(o)) o.url: o};
      // with "any drop" a cheaper shop found in these first minutes is no drop (decided in the
      // check, so the run, the batch and the alerts agree); a target it meets alerts
      final r = await core.findShops(watchId, trigger: 'quick', thenCheck: true, reuse: true, prefetched: fresh, discovery: true);
      final q = store.watchQuick(watchId);
      final w = store.watch(watchId);
      if (r == null || q == null || w == null) return;
      if (q['title_pending'] == true) {
        final named = [for (final p in r.result.confirmed) if (p.title.isNotEmpty) p].firstOrNull;
        if (named != null) {
          store.updateWatch(w.copyWith(title: clipTitle(named.title)), now: _clock());
          store.setWatchQuick(watchId, {...q, 'title_pending': false});
        }
      }
    } on Object {
      // the watch stays; its first check looks again (once a day)
    } finally {
      _changed();
    }
  }

  // --- results kept for a while (CLI `watch --session <id> --pick <n>`) ----------------------

  /// Keeps [r] (the newest 20 are kept); returns its id.
  int saveResult(QuickResult r) => store.transaction(() {
    store.db.execute('INSERT INTO quick_results (prompt, result, created_at) VALUES (?, ?, ?)', [r.input.prompt, jsonEncode(r.persist()), PriceStore.stamp(_clock())]);
    final id = store.db.lastInsertRowId;
    store.db.execute('DELETE FROM quick_results WHERE id NOT IN (SELECT id FROM quick_results ORDER BY id DESC LIMIT 20)');
    return id;
  });

  /// A kept result as it was (nothing is searched again), null: no such one.
  QuickResult? loadResult(int id) {
    final rows = store.db.select('SELECT result FROM quick_results WHERE id = ?', [id]);
    if (rows.isEmpty) return null;
    final j = jsonDecode(rows.first['result'] as String);
    return j is Map ? QuickResult.restore(Map<String, Object?>.from(j), store, now: _clock()) : null;
  }

  /// Undo: the watch goes with its offers, samples and runs (and an area made for it, when
  /// nothing else uses it).
  void undo(int watchId) {
    if (store.watch(watchId) == null) return;
    // work still running for it stops (Find shops, its helper); a check that is under way
    // finds the watch gone and writes nothing (ids are never reused)
    if (finder?.job?.watchId == watchId) finder!.cancel();
    background.remove(watchId);
    // the watch, its offers, samples and runs; areas a prompt made that nothing uses any more
    store.removeWatch(watchId);
    _changed();
  }

  /// A chip's ×: [field] goes back to the parameter set's value the watch started from. The
  /// newest check's offers are judged again at once (no fetch).
  Watch? revert(int watchId, String field) {
    final q = store.watchQuick(watchId);
    final base = q?['base'];
    final w = store.watch(watchId);
    if (q == null || w == null || base is! Map || !base.containsKey(field)) return w;
    final made = Map<String, Object?>.from(q['made'] is Map ? q['made'] as Map : const {})..remove(field);
    final saved = store.updateWatch(withQuickValue(w, field, base[field]), now: _clock());
    store.setWatchQuick(watchId, {...q, 'made': made});
    store.reassessLatest(saved);
    _changed();
    return saved;
  }

  /// A chip's popover: [field] set to [value] (as [quickValues] writes it); judged again at once.
  Watch? setField(int watchId, String field, Object? value) {
    final w = store.watch(watchId);
    if (w == null) return null;
    final saved = store.updateWatch(withQuickValue(w, field, value), now: _clock());
    store.reassessLatest(saved);
    _changed();
    return saved;
  }
}

/// A page's product name as a watch's title (one line, at most 160 characters).
String clipTitle(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length <= 160 ? t : t.substring(0, 160).trimRight();
}

/// One chip of a watch's parameters.
typedef QuickChip = ({String field, bool fromPrompt, bool removable});

/// The chips of watch [w] ([quick]: its Quick record): the prompt's first (removable when the
/// value is still the prompt's and differs from the set's), then the others.
List<QuickChip> quickChips(Watch w, Map<String, Object?>? quick) {
  final values = quickValues(w);
  final made = quick?['made'] is Map ? quick!['made'] as Map : const {};
  final base = quick?['base'] is Map ? quick!['base'] as Map : const {};
  final prompt = <QuickChip>[], rest = <QuickChip>[];
  for (final f in quickFields) {
    final still = made.containsKey(f) && sameQuickValue(made[f], values[f]);
    if (still) {
      prompt.add((field: f, fromPrompt: true, removable: base.containsKey(f) && !sameQuickValue(base[f], values[f])));
    } else if (f != 'condition' || w.condition != 'new') {
      rest.add((field: f, fromPrompt: false, removable: false));
    }
  }
  return [...prompt, ...rest];
}

extension QuickStore on PriceStore {
  /// The newest check's samples of [w] judged again by its parameters as they are now (a chip
  /// changed the delivery, payment or alert rule): the card's best price follows at once.
  void reassessLatest(Watch w) => transaction(() {
    final run = db.select('SELECT MAX(run_id) AS r FROM samples WHERE watch_id = ? AND run_id IS NOT NULL', [w.id]).first['r'] as int?;
    if (run == null) return;
    // judged from what each sample itself kept (schema 9), never from the offer as it is now
    for (final s in samples(w.id).where((x) => x.runId == run && x.evidence)) {
      final o = Offer(
        watchId: w.id,
        url: '',
        domain: '',
        priceMinor: s.priceMinor,
        currency: s.currency,
        shippingMinor: s.shippingMinor,
        deliveryMaxDays: s.deliveryMaxDays,
        availability: s.availability,
        paymentMethods: s.paymentMethods,
        aggregate: s.aggregate,
        comparedMinor: s.comparedMinor,
        comparedCurrency: s.comparedCurrency,
        status: s.comparedMinor == null ? 'error' : 'ok',
        ships: s.ships,
      );
      db.execute('UPDATE samples SET eligible = ?, alertable = ? WHERE id = ?', [eligibility(o, w).counted ? 1 : 0, alertable(o, w) ? 1 : 0, s.id]);
    }
  });

  bool hasSearchProduct(int id) => db.select('SELECT id FROM search_products WHERE id = ?', [id]).isNotEmpty;
}


/// Whether two areas are the same destination: the same countries and currency.
bool sameAreaFingerprint(Area a, Area b) => a.currency == b.currency && ([...a.countries]..sort()).join(',') == ([...b.countries]..sort()).join(',');

/// Whether a page's offer fits watch [w]'s identity as its check would take it: another GTIN
/// never; without the GTIN the model must name it; a variant the watch names must be named.
bool offerFitsIdentity(Offer o, Watch w) {
  final g = cleanGtin(o.gtin);
  final words = '${o.title} ${o.mpn} ${o.sku}';
  if (w.gtin.isNotEmpty && g.isNotEmpty && g != w.gtin) return false;
  if (w.gtin.isNotEmpty && g.isEmpty && (w.model.isEmpty || !linkNamesProduct(words, Watch(title: '', areaId: 0, model: w.model)))) return false;
  if (w.gtin.isEmpty && w.model.isNotEmpty && !linkNamesProduct(words, Watch(title: '', areaId: 0, model: w.model))) return false;
  if (w.variant.isNotEmpty && !linkNamesProduct(words, Watch(title: '', areaId: 0, model: w.variant))) return false;
  return true;
}

/// An offer from its JSON form ([Offer.toJson]).
Offer offerFromJson(Map j) {
  int? i(String k) => j[k] is int ? j[k] as int : null;
  String t(String k) => j[k] is String ? j[k] as String : '';
  String? n(String k) => j[k] is String ? j[k] as String : null;
  return Offer(
    watchId: i('watch_id') ?? 0,
    url: t('url'),
    domain: t('domain'),
    shopName: t('shop_name'),
    title: t('title'),
    image: t('image'),
    priceMinor: i('price_minor'),
    currency: n('currency'),
    shippingMinor: i('shipping_minor'),
    deliveryMinDays: i('delivery_min_days'),
    deliveryMaxDays: i('delivery_max_days'),
    availability: n('availability'),
    paymentMethods: j['payment_methods'] is List ? [for (final p in j['payment_methods'] as List) '$p'] : null,
    seller: t('seller'),
    gtin: t('gtin'),
    mpn: t('mpn'),
    sku: t('sku'),
    brand: t('brand'),
    aggregate: j['aggregate'] == true,
    comparedMinor: i('compared_minor'),
    comparedCurrency: n('compared_currency'),
    fxDate: n('fx_date'),
    lastCheckedAt: DateTime.tryParse(t('last_checked_at'))?.toLocal(),
    status: j['status'] is String ? j['status'] as String : 'pending',
    error: t('error'),
    linkOnly: j['link_only'] == true,
    ships: j['ships'] is bool ? j['ships'] as bool : null,
    finalUrl: t('final_url'),
    sellerId: t('seller_id'),
  );
}
