/// Ask AI's search (step 4): one helper call turns a request into products, then the app opens
/// every proposed product page itself through the polite fetcher and keeps only what the page
/// confirms. The helper is the shared one (Maprisma Settings › AI); it may search the web only
/// when the shared `web_search` is on and the helper can.
///
/// The helper only proposes products and addresses: it never sets a price, a trust level or a
/// watch. Its answer is untrusted data (closed schema, search.dart); a watch is made only by the
/// user's own Save in the Define watch dialog, so Price Watch needs no action id of the shared
/// Ask AI rules (docs/architecture.md, "Ask AI").
///
/// What was sent is kept **in memory** ([log], the window's "N KB → helper" pill); the optional
/// debug log (setting `ai_debug_log`) keeps it 24 hours in `~/.local/state/maprisma-price-watch/
/// ai-log.jsonl` (0600).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:maprisma_core_kit/ai.dart' hide AskRunner;
import 'package:maprisma_core_kit/files.dart';
import 'package:path/path.dart' as p;

import 'ai/ask_ai.dart';
import 'ai/sanitize.dart';
import 'fx.dart';
import 'i18n.dart';
import 'models.dart';
import 'search.dart';
import 'search_store.dart';
import 'service.dart';
import 'store.dart';
import 'trust.dart';

/// Whether the shared helper may search the web (`web_search`, set in Maprisma Settings › AI;
/// missing, broken or anything but true = no).
bool readSharedWebSearch(String path) => readSharedObject(path)?['web_search'] == true;

/// The helper a search uses, and whether it searches the web.
typedef SearchHelper = ({String id, String name, bool web, bool webAllowed, bool webCapable});

/// The warning shown with every send to an AI helper, always (never folded away or switched
/// off): the helper (named, or "the AI helper" before one is known) may pass the request on.
/// Price Watch makes no promise about where a request ends up, not even for a model server at
/// 127.0.0.1 (a local proxy, or Ollama with a cloud model, could forward it).
String forwardingWarning([String? helperName]) => helperName == null || helperName.isEmpty
    ? tr('The AI helper may pass your request on to other services (for example a cloud model); Maprisma Price Watch cannot check this.')
    : trf('{0} may pass your request on to other services (for example a cloud model); Maprisma Price Watch cannot check this.', [helperName]);

/// Why a search can't run (shown as it is).
final class SearchUnavailable implements Exception {
  SearchUnavailable(this.message, {this.settings = false});
  final String message;

  /// The fix is in Maprisma Settings › AI.
  final bool settings;
  @override
  String toString() => message;
}

/// One entry of the AI log: exactly what was sent.
final class SearchAiLog {
  SearchAiLog({required this.helperId, required this.helperName, required this.prompt, required this.web, required this.sessionId, DateTime? time}) : time = time ?? DateTime.now();
  final DateTime time;
  final String helperId, helperName, prompt;
  final bool web;
  final int sessionId;
  String result = 'running';
  int answerBytes = 0;
  int get promptBytes => utf8.encode(prompt).length;

  Map<String, Object?> toJson() => {
    'time': time.toUtc().toIso8601String(),
    'helper': helperId,
    'web': web,
    'session': sessionId,
    'result': result,
    'prompt': prompt,
    'answer_bytes': answerBytes,
  };
}

/// The running search: its session, what it does now and how far it is.
final class SearchJob {
  SearchJob(this.sessionId, this.helperName);
  final int sessionId;
  final String helperName;

  /// asking (the helper) · checking (the pages) · shops (trust lookups) · done
  String phase = 'asking';
  int done = 0, total = 0;
  bool cancelled = false;
}

final class PriceSearch {
  PriceSearch({
    required this.store,
    required this.core,
    required this.home,
    required this.environment,
    required this.sharedSettingsFile,
    required this.stateDir,
    this.trust,
    this.debugLog,
    AskRunner? runner,
    this.askOverride,
    this.statesOverride,
    DateTime Function()? clock,
    this.onChange,
    this.onSend,
    this.workers = 4,
  }) : runner = runner ?? AskRunner(home: home, environment: environment),
       _clock = clock ?? DateTime.now;

  final PriceStore store;
  final PriceWatchCore core;
  final ShopTrust? trust;
  final String home, sharedSettingsFile, stateDir;
  final Map<String, String> environment;
  final AskRunner runner;
  final DateTime Function() _clock;

  /// Whether the 24-hour debug log is on (null: off).
  final bool Function()? debugLog;

  /// Tests: an answer instead of the real helper, helper states instead of looking.
  final Future<String> Function(String helperId, String prompt, bool web)? askOverride;
  final Future<List<Map<String, dynamic>>> Function()? statesOverride;

  /// Something changed (the window redraws; the CLI ignores it).
  void Function()? onChange;

  /// Told right before a request goes to the helper, with [sendNote] (the command line writes it
  /// to stderr; the window names the helper before Search already).
  final void Function(String note)? onSend;

  /// Where a request to [h] goes, as Price Watch names it before it is sent: the helper, and when
  /// it runs a model of a model server (pi or Hermes on a loopback server), that server's address.
  String destinationOf(SearchHelper h) {
    final m = localModelOf(h.id, home);
    if (m == null) return h.name;
    final host = m.host.contains(':') ? '[${m.host}]' : m.host;
    return trf('{0}, with the model server at {1}', [h.name, '$host:${m.port}']);
  }

  /// `Sent to <destination>.` and the [forwardingWarning]; only the warning while no helper is
  /// known.
  String sendNote(SearchHelper? h, {String? destination}) =>
      h == null ? forwardingWarning() : '${trf('Sent to {0}.', [destination ?? destinationOf(h)])} ${forwardingWarning(h.name)}';

  /// Pages read at once (each shop still one request at a time, politely spaced).
  final int workers;

  final log = <SearchAiLog>[];
  static const logMax = 50;

  SearchJob? _job;
  SearchJob? get job => _job;

  List<Map<String, dynamic>>? _states;
  DateTime _statesAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _changed() => onChange?.call();

  /// Helper states (installed, signed in), at most once a minute.
  Future<List<Map<String, dynamic>>> helperStates({bool fresh = false}) async {
    if (statesOverride != null) return statesOverride!();
    if (!fresh && _states != null && _clock().difference(_statesAt) < const Duration(minutes: 1)) return _states!;
    _states = await _helperStates(home, environment);
    _statesAt = _clock();
    return _states!;
  }

  static Future<List<Map<String, dynamic>>> _helperStates(String home, Map<String, String> env) => helperStatesOf(home, env);

  /// Whether Maprisma Settings › AI lets the helper search the web.
  bool get webSearchAllowed => readSharedWebSearch(sharedSettingsFile);

  /// The shared helper as it can be used now, or why none. With web search off only helpers
  /// whose "no tools, no web" is set by our own argv ([enforcesNoWeb]) are used: a catalog-only
  /// helper runs as its catalog entry says and can't be held to it.
  ///
  /// [fresh]: the helpers are looked at again (a search does, so a helper signed out or removed
  /// within the last minute is not used).
  Future<SearchHelper> helper({bool fresh = false}) async {
    final states = await helperStates(fresh: fresh);
    final ready = [for (final s in states) if (s['installed'] == true && s['signed_in'] == true) s];
    if (ready.isEmpty) throw SearchUnavailable(tr('No AI helper is installed and signed in (Maprisma Settings › AI).'), settings: true);
    // Only a missing file, no helper or "auto" is Automatic: a settings file that can't be read,
    // or a helper this version doesn't know, never turns into Automatic (that could send the
    // request to an AI the user didn't choose).
    final shared = readSharedObject(sharedSettingsFile);
    if (shared == null) {
      throw SearchUnavailable(tr('The AI settings of Maprisma Settings can’t be read (~/.config/maprisma-ai/settings.json): nothing is sent to an AI until they can.'), settings: true);
    }
    // web search and the helper from the same reading of the file
    final allowed = shared['web_search'] == true;
    final raw = shared['helper'];
    if (raw != null && raw != '' && raw != sharedHelperAuto && !validSharedHelperId(raw)) {
      throw SearchUnavailable(tr('The AI helper chosen in Maprisma Settings › AI is not one Maprisma Price Watch knows: choose it again there.'), settings: true);
    }
    final choice = validSharedHelperId(raw) ? raw as String : sharedHelperAuto;
    // Automatic: maprisma-kit's order (orderSharedHelperIds): a local model server first
    // (llama: / lmstudio:), then Ollama (ollama:, never counted as local: it can forward a
    // request to a cloud model), AI agents last (never local, whatever model they run).
    final fit = [for (final s in ready) if (allowed || enforcesNoWeb('${s['id']}')) '${s['id']}'];
    final usable = orderSharedHelperIds(fit);
    final chosen = choice != sharedHelperAuto;
    // A chosen helper is used only while it is ready, never replaced by another one (that could
    // send the search to an AI the user didn't choose). Checked here, so it holds whichever
    // maprisma-kit resolves the choice.
    if (chosen && !ready.any((s) => s['id'] == choice)) {
      final name = states.where((s) => s['id'] == choice).map((s) => '${s['name']}').firstOrNull ?? choice;
      throw SearchUnavailable(trf('{0}, the AI helper chosen in Maprisma Settings › AI, is not available.', [name]), settings: true);
    }
    if (usable.isEmpty || (chosen && !usable.contains(choice))) {
      throw SearchUnavailable(tr('This helper can’t be limited to no web search: switch web search on in Maprisma Settings › AI, or choose another helper there.'), settings: true);
    }
    final id = resolveSharedHelper(choice, usable);
    if (id == null) throw SearchUnavailable(tr('No AI helper is installed and signed in (Maprisma Settings › AI).'), settings: true);
    final s = ready.firstWhere((x) => x['id'] == id);
    final capable = canSearchWeb(id);
    return (id: id, name: '${s['name']}', web: allowed && capable, webAllowed: allowed, webCapable: capable);
  }

  /// Sessions still marked running whose process is gone (a crash, a forced quit) or, in this
  /// process, that no job runs any more: "interrupted", their unread pages cancelled; what was
  /// read stays. Called when sessions are listed or opened.
  void reconcile() {
    for (final r in store.runningSessions()) {
      var alive = r.ownerPid != null && r.ownerStart != null && processStart(r.ownerPid!) == r.ownerStart;
      if (alive && r.ownerPid == pid) alive = _job?.sessionId == r.id;
      if (alive) continue;
      store.cancelPending(r.id);
      store.updateSession(r.id, status: 'interrupted', now: _clock());
    }
  }

  /// Continue checking: the pages a stopped or interrupted search didn't read are read now (no
  /// new helper call), then the shops are looked up.
  Future<SearchSession> continueChecking(int sessionId) async {
    if (_job != null) throw SearchUnavailable(tr('Another search is still running.'));
    reconcile();
    final s = store.searchSession(sessionId);
    if (s == null || s.running) throw SearchUnavailable(tr('Nothing to continue: search again.'));
    final j = _begin(sessionId, s.helperName);
    try {
      store.reopenCancelled(sessionId);
      store.claimSession(sessionId, status: 'checking', now: _clock());
      await _checkPages(j, automated: true);
      if (j.cancelled) {
        store.cancelPending(sessionId);
        store.updateSession(sessionId, status: 'cancelled', now: _clock());
      } else {
        store.updateSession(sessionId, status: 'done', checkedAt: _clock(), now: _clock());
        _changed();
        await _lookUpShops(j);
      }
    } on Object catch (e) {
      store.updateSession(sessionId, status: 'failed', error: '$e', now: _clock());
    } finally {
      _end(j);
    }
    return store.searchSession(sessionId)!;
  }

  /// Stops the running search (also the helper: its whole process group); what was read stays.
  void cancel() {
    final j = _job;
    if (j == null) return;
    j.cancelled = true;
    runner.cancel();
    _changed();
  }

  SearchJob _begin(int sessionId, String helperName) {
    final j = _job = SearchJob(sessionId, helperName);
    _changed();
    return j;
  }

  void _end(SearchJob j) {
    if (identical(_job, j)) _job = null;
    _changed();
  }

  /// A search for [query] as the app read it ([constraints]): the helper's call, then every
  /// proposed page read, then the shops' evidence in the background. [onSession] gets the new
  /// session's id at once (the window shows it while it runs). Throws [SearchUnavailable] before
  /// a session exists; afterwards every failure is recorded in the session.
  ///
  /// [expectedHelper] and [expectedDestination]: the helper id and [destinationOf] the window
  /// named before Search; when either changed meanwhile (Maprisma Settings or a helper's model
  /// config), nothing is sent and the search says so.
  Future<SearchSession> search(
    String query,
    SearchConstraints constraints, {
    void Function(int sessionId)? onSession,
    String? expectedHelper,
    String? expectedDestination,
  }) async {
    if (_job != null) throw SearchUnavailable(tr('Another search is still running.'));
    final q = clipLine(query, 600);
    if (q.isEmpty) throw SearchUnavailable(tr('Type what you are looking for.'));
    // the slot first, so a second click can't start another one while the helper is looked up
    final reserved = _job = SearchJob(0, '');
    SearchHelper h;
    try {
      h = await helper(fresh: true);
    } finally {
      if (identical(_job, reserved)) _job = null;
    }
    if (reserved.cancelled) throw SearchUnavailable(tr('Cancelled.'));
    final destination = destinationOf(h);
    if ((expectedHelper != null && h.id != expectedHelper) || (expectedDestination != null && destination != expectedDestination)) {
      throw SearchUnavailable(trf('The AI helper is now {0}: check where the request goes, then search again.', [destination]));
    }
    onSend?.call(sendNote(h, destination: destination));
    final mode = h.web ? 'web' : 'suggest';
    final id = store.createSession(q, constraints, mode: mode, helper: h.id, helperName: h.name, now: _clock());
    final j = _begin(id, h.name);
    onSession?.call(id);
    try {
      await _discover(j, h, q, constraints, mode);
      if (!j.cancelled && mode == 'web') await _checkPages(j);
      final s = store.searchSession(id)!;
      if (j.cancelled) {
        store.cancelPending(id);
        if (s.status != 'failed') store.updateSession(id, status: 'cancelled', now: _clock());
      } else if (s.status != 'failed') {
        store.updateSession(id, status: 'done', checkedAt: mode == 'web' ? _clock() : null, now: _clock());
        _changed();
        await _lookUpShops(j);
      }
    } on Object catch (e) {
      store.updateSession(id, status: 'failed', error: '$e', now: _clock());
    } finally {
      _end(j);
    }
    return store.searchSession(id)!;
  }

  Future<void> _discover(SearchJob j, SearchHelper h, String query, SearchConstraints c, String mode) async {
    final lists = store.vendorLists();
    final list = c.vendorListId == null ? null : lists.where((l) => l.id == c.vendorListId).firstOrNull;
    final tag = frameTag();
    final prompt = discoveryPrompt(
      request: query,
      constraints: c,
      web: mode == 'web',
      tag: tag,
      preferredShops: [for (final v in list?.vendors ?? const <Vendor>[]) if (!v.linkOnly) ...v.domains],
      onlyPreferred: list?.mode == 'only',
    );
    final entry = SearchAiLog(helperId: h.id, helperName: h.name, prompt: prompt, web: mode == 'web', sessionId: j.sessionId, time: _clock());
    log.insert(0, entry);
    if (log.length > logMax) log.removeRange(logMax, log.length);
    _changed();
    String answer;
    try {
      if (j.cancelled) throw AskError('cancelled');
      final timeout = mode == 'web' ? const Duration(minutes: 6) : const Duration(minutes: 3);
      answer = askOverride != null ? await askOverride!(h.id, prompt, mode == 'web') : await runner.run(h.id, prompt, web: mode == 'web', timeout: timeout);
      if (j.cancelled) throw AskError('cancelled');
      entry
        ..result = 'done'
        ..answerBytes = utf8.encode(answer).length;
    } on AskError catch (e) {
      entry.result = j.cancelled || e.message == 'cancelled' ? 'cancelled' : 'failed';
      if (entry.result == 'failed') store.updateSession(j.sessionId, status: 'failed', error: e.message, now: _clock());
      return;
    } finally {
      _writeDebug(entry);
      _changed();
    }
    final d = parseDiscovery(answer, web: mode == 'web', condition: c.condition, lists: lists);
    if (d == null || d.products.isEmpty) {
      store.updateSession(j.sessionId, status: 'failed', error: d == null ? tr('The AI did not answer in the expected form. Try again.') : tr('The AI found no products for this request.'), now: _clock());
      return;
    }
    store.addProposed(j.sessionId, d.products);
    final notes = [
      if (d.rejectedUrls > 0) trf('{0} addresses were left out (not https, not a shop page, duplicates or too many).', [d.rejectedUrls]),
      if (d.droppedProducts > 0) trf('{0} proposals were left out (duplicates or too many).', [d.droppedProducts]),
    ];
    store.updateSession(j.sessionId, status: mode == 'web' ? 'checking' : 'done', note: notes.join(' '), now: _clock());
    _changed();
  }

  /// Reads every pending page of the session, [workers] at a time.
  Future<void> _checkPages(SearchJob j, {bool automated = true}) async {
    final s = store.searchSession(j.sessionId)!;
    final queue = <(SearchProduct, SearchOffer)>[
      for (final p in s.products)
        for (final o in p.offers)
          if (o.status == 'pending') (p, o),
    ];
    j
      ..phase = 'checking'
      ..total = queue.length
      ..done = 0;
    _changed();
    if (queue.isEmpty) return;
    final fx = await core.rates();
    var next = 0;
    Future<void> worker() async {
      while (!j.cancelled && next < queue.length) {
        final (p, o) = queue[next++];
        await verifyOffer(s, p, o, fx, automated: automated);
        j.done++;
        _changed();
      }
    }

    await Future.wait([for (var i = 0; i < workers; i++) worker()]);
  }

  /// Reads one offer's page and stores what it confirms.
  Future<SearchOffer> verifyOffer(SearchSession s, SearchProduct p, SearchOffer o, FxRates? fx, {bool automated = true}) async {
    final c = s.constraints;
    final area = Area(id: c.areaId, name: c.areaName, countries: c.countries.isEmpty ? const ['DE'] : c.countries, currency: c.currency);
    final base = Watch(title: p.title, areaId: area.id, condition: p.condition);
    // Only the whole proposed identity confirms a product: GTIN, model and variant as a watch's
    // check takes them. The weaker reads below only say what the page shows instead (another
    // GTIN with the same model, the model without the variant): never "checked".
    final identities = <(Watch, String)>[
      if (p.gtin.isNotEmpty || p.model.isNotEmpty) (base.copyWith(gtin: p.gtin, model: p.model, variant: p.variant), 'model'),
      if (p.gtin.isNotEmpty && p.model.isNotEmpty) (base.copyWith(model: p.model, variant: p.variant), 'gtin_differs'),
      if (p.model.isNotEmpty && p.variant.isNotEmpty) (base.copyWith(model: p.model), 'variant_unconfirmed'),
    ];
    final noIdentity = identities.isEmpty;
    final r = await core.readProductPage(o.url, identities: noIdentity ? [base] : [for (final i in identities) i.$1], area: area, fx: fx, automated: automated);
    final x = r.offer;
    var status = switch (x.status) {
      'ok' => 'checked',
      'link_only' => 'link_only',
      'blocked' => 'blocked',
      'mismatch' => 'mismatch',
      'no_price' => 'not_confirmed',
      _ => x.error == 'no_rate' ? 'not_confirmed' : 'error',
    };
    var error = x.error;
    if (status == 'checked' && noIdentity) {
      status = 'not_confirmed';
      error = 'no_identity';
    } else if (status == 'checked' && x.aggregate) {
      status = 'not_confirmed';
      error = 'aggregate';
    }
    var identity = '';
    if (r.matched == 0 && !noIdentity) {
      identity = p.gtin.isNotEmpty && x.gtin.isNotEmpty && cleanGtin(x.gtin) == p.gtin ? 'gtin' : 'model';
    } else if (r.matched > 0) {
      // a weaker match: the page may show another variant or product; the user checks it
      identity = identities[r.matched].$2;
      if (status == 'checked' || status == 'not_confirmed' && error.isEmpty) {
        status = 'not_confirmed';
        error = identity;
      }
    }
    final now = _clock();
    final name = x.sellerId.isNotEmpty ? x.seller : PriceStore.offerShopName(x.shopName, x.domain, '');
    final shopId = x.domain.isEmpty ? null : store.linkSearchShop(x.domain, x.sellerId, name, now);
    final out = SearchOffer(
      id: o.id,
      productId: p.id,
      position: o.position,
      source: o.source,
      url: o.url,
      namedShop: o.namedShop,
      finalUrl: x.finalUrl,
      domain: x.domain,
      shopName: x.shopName,
      status: status,
      error: error,
      identity: identity,
      pageTitle: clipLine(x.title, 200),
      pageGtin: x.gtin,
      pageMpn: x.mpn,
      image: x.image,
      priceMinor: x.priceMinor,
      currency: x.currency,
      shippingMinor: x.shippingMinor,
      ships: x.ships,
      comparedMinor: x.comparedMinor,
      comparedCurrency: x.comparedCurrency,
      fxDate: x.fxDate,
      deliveryMinDays: x.deliveryMinDays,
      deliveryMaxDays: x.deliveryMaxDays,
      availability: x.availability,
      paymentMethods: x.paymentMethods,
      seller: x.seller,
      sellerId: x.sellerId,
      aggregate: x.aggregate,
      checkedAt: now,
      shopId: shopId,
    );
    // the session may have been deleted while the page loaded
    if (store.searchOffer(o.id) != null) store.putSearchOffer(out);
    return out;
  }

  /// The shops of the session's offers: their evidence (domain age, Impressum, Safe Browsing
  /// with a key) where it expired, [workers] shops at a time; never fails the search.
  Future<void> _lookUpShops(SearchJob j) async {
    final t = trust;
    if (t == null || !t.options.enabled) return;
    final s = store.searchSession(j.sessionId);
    if (s == null) return;
    final ids = {for (final p in s.products) for (final o in p.offers) ?o.shopId}.toList();
    j
      ..phase = 'shops'
      ..total = ids.length
      ..done = 0;
    _changed();
    var next = 0;
    Future<void> worker() async {
      while (!j.cancelled && next < ids.length) {
        final shop = store.shop(ids[next++]);
        if (shop != null) {
          try {
            await t.refresh(shop);
          } on Object {
            // a signal that couldn't be found stays as it was
          }
        }
        j.done++;
        _changed();
      }
    }

    await Future.wait([for (var i = 0; i < workers; i++) worker()]);
  }

  /// A product page the user pasted for [productId] (read as asked, like Preview: robots.txt
  /// is not consulted for it; a watch's checks later honour it). Throws [SearchUnavailable] for
  /// an address that can't be one.
  Future<SearchOffer> addUrl(int sessionId, int productId, String url) async {
    final check = checkCandidateUrl(url, lists: store.vendorLists());
    if (check.url == null) {
      throw SearchUnavailable(switch (check.reject) {
        'not_https' => tr('Only https:// addresses can be read.'),
        'search_page' => tr('That is a search page, not a product page.'),
        _ => tr('That is not the address of a shop page.'),
      });
    }
    final offerId = store.addUserOffer(productId, check.url!, linkOnly: check.linkOnly);
    _changed();
    final s = store.searchSession(sessionId)!;
    final p = s.products.firstWhere((x) => x.id == productId);
    final o = p.offers.firstWhere((x) => x.id == offerId);
    if (o.status != 'pending') return o;
    final out = await verifyOffer(s, p, o, await core.rates(), automated: false);
    _changed();
    return out;
  }

  // --- the debug log ------------------------------------------------------------------------

  String get debugLogFile => p.join(stateDir, 'ai-log.jsonl');

  void _writeDebug(SearchAiLog entry) {
    try {
      if (debugLog?.call() != true) return;
      makePrivateFolder(stateDir);
      final cutoff = DateTime.now().toUtc().subtract(const Duration(hours: 24));
      final kept = <String>[];
      for (final line in readRegularNoFollow(debugLogFile, maxBytes: 4 * 1024 * 1024).split('\n')) {
        if (line.trim().isEmpty) continue;
        try {
          final v = jsonDecode(line);
          final t = v is Map ? DateTime.tryParse('${v['time']}') : null;
          if (t != null && t.isAfter(cutoff)) kept.add(line);
        } on FormatException {
          continue;
        }
      }
      kept.add(jsonEncode(entry.toJson()));
      _writePrivate(debugLogFile, '${kept.join('\n')}\n');
    } on Object {
      // a record only
    }
  }

  /// Drops debug entries older than 24 hours (and the file when the log is off).
  void pruneDebugLog() {
    try {
      final f = File(debugLogFile);
      if (!f.existsSync()) return;
      if (debugLog?.call() != true) {
        f.deleteSync();
        return;
      }
      final cutoff = DateTime.now().toUtc().subtract(const Duration(hours: 24));
      final kept = <String>[];
      for (final line in readRegularNoFollow(debugLogFile, maxBytes: 4 * 1024 * 1024).split('\n')) {
        if (line.trim().isEmpty) continue;
        try {
          final t = DateTime.tryParse('${(jsonDecode(line) as Map)['time']}');
          if (t != null && t.isAfter(cutoff)) kept.add(line);
        } on Object {
          continue;
        }
      }
      _writePrivate(debugLogFile, kept.isEmpty ? '' : '${kept.join('\n')}\n');
    } on Object {
      // best effort
    }
  }
}

/// Whether our own argv keeps helper [id] from tools and the web (Claude Code, Codex, pi, Hermes;
/// a catalog-only helper's restrictions are its adapter's, not ours).
bool enforcesNoWeb(String id) {
  final h = helperFor(id);
  return h != null && h.catalog == null;
}

/// The real helper states (ask_ai.dart's [helperStates]).
Future<List<Map<String, dynamic>>> helperStatesOf(String home, Map<String, String> env) => helperStates(home, env);

/// Replaces [path] with [text]: a new 0600 file in its private folder, then renamed over it.
void _writePrivate(String path, String text) {
  final dir = p.dirname(path);
  makePrivateFolder(dir);
  final folder = PrivateFolder.open(dir);
  final tmp = '.${p.basename(path)}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp';
  try {
    folder.writeNew(tmp, utf8.encode(text));
  } finally {
    folder.close();
  }
  File(p.join(dir, tmp)).renameSync(path);
}

/// Where the shared AI settings are for [environment] (XDG_CONFIG_HOME or ~/.config).
String sharedAiFileFor(Map<String, String> environment) {
  final home = environment['HOME'] ?? '/';
  final x = environment['XDG_CONFIG_HOME'];
  return sharedAiSettingsFile(x != null && x.isNotEmpty && p.isAbsolute(x) ? x : p.join(home, '.config'));
}
