import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

/// What the window works with; tests build it on an in-memory store and a fake transport.
final class PriceServices {
  PriceServices({
    required this.store,
    required this.core,
    required this.settings,
    required this.readLook,
    this.openUrl,
    this.openAiSettings,
    this.now,
    this.trust,
    this.copyText,
    this.search,
    BackgroundControl? background,
  }) : background = background ?? BackgroundControl();

  /// Quick watch: the prompt's reading (draft, area, chips), the watch made from picked pages,
  /// Undo; Ask AI's search for a wish.
  late final QuickWatch quick = QuickWatch(
    store: store,
    core: core,
    search: search,
    clock: now,
  );

  /// The field's search (simple first): the web search's links, a price per card, the watch from
  /// the pages the user picked.
  late final OfferSearch offers = OfferSearch(quick: quick, core: core, store: store);

  /// Ask AI's search (step 4; null: no Ask AI, tests of other parts).
  final PriceSearch? search;

  /// Shop trust (step 3): the evidence panel's Check again; checks use the core's own.
  final ShopTrust? trust;

  /// Puts text on the clipboard (null: the system clipboard; tests record it).
  final void Function(String text)? copyText;

  final PriceStore store;
  final PriceWatchCore core;
  final SettingsStore settings;
  final Future<Map<String, dynamic>> Function() readLook;

  /// Opens a link in the browser (null: xdg-open; tests record it).
  final void Function(String url)? openUrl;

  /// Opens Maprisma Settings › AI (null: `maprisma-settings --page ai`).
  final Future<bool> Function()? openAiSettings;

  /// The clock (tests).
  final DateTime Function()? now;

  /// The systemd user timer (Settings › Background checks); tests give a fake systemctl.
  final BackgroundControl background;

  static PriceServices start({PricePaths? paths}) {
    final where = paths ?? PricePaths.fromEnvironment();
    where.ensure();
    final settings = SettingsStore(where.settingsFile);
    final store = PriceStore.open(where.database);
    final fetcher = Fetcher(
      cache: StoreFetchCache(store),
      gap: Duration(seconds: settings.read()['politeness_seconds'] as int),
    );
    final trust = ShopTrust(
      store: store,
      fetcher: fetcher,
      options: trustOptionsFrom(settings, store),
    );
    final core = PriceWatchCore(
      store: store,
      fetcher: fetcher,
      lockPath: where.runnerLock,
      trust: trust,
    );
    final env = Platform.environment;
    final search = PriceSearch(
      store: store,
      core: core,
      trust: trust,
      home: env['HOME'] ?? where.home,
      environment: env,
      sharedSettingsFile: sharedAiFileFor(env),
      stateDir: where.state,
      debugLog: () => settings.read()['ai_debug_log'] == true,
    )..pruneDebugLog();
    return PriceServices(
      store: store,
      core: core,
      settings: settings,
      readLook: () => readDesktopLook(desktop: detectDesktop(Platform.environment, 'MAPRISMA_PRICE_WATCH_DESKTOP')),
      trust: trust,
      search: search,
    );
  }

  void open(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) return;
    final custom = openUrl;
    if (custom != null) {
      custom(url);
      return;
    }
    unawaited(
      Process.start('xdg-open', [
        url,
      ], mode: ProcessStartMode.detached).then((_) {}, onError: (_) {}),
    );
  }

  /// The user manual in [lang] (else English), a PDF among the app's own assets; null: not there.
  /// [assetsRoot] is for tests (the bundle's flutter_assets folder by default).
  static String? manualPath(String lang, {String? assetsRoot}) {
    final root = assetsRoot ?? '${File(Platform.resolvedExecutable).parent.path}/data/flutter_assets';
    for (final code in [lang, 'en']) {
      if (!RegExp(r'^[a-z]{2}$').hasMatch(code)) continue;
      final path = '$root/assets/manual/price-watch-manual${code == 'en' ? '' : '.$code'}.pdf';
      if (FileSystemEntity.typeSync(path, followLinks: false) == FileSystemEntityType.file) return path;
    }
    return null;
  }

  /// Opens the manual in the PDF viewer (xdg-open; tests record the file:// address). False: not there.
  bool openManual(String lang, {String? assetsRoot}) {
    final path = manualPath(lang, assetsRoot: assetsRoot);
    if (path == null) return false;
    final url = Uri.file(path).toString();
    final custom = openUrl;
    if (custom != null) {
      custom(url);
      return true;
    }
    unawaited(Process.start('xdg-open', [url], mode: ProcessStartMode.detached).then((_) {}, onError: (_) {}));
    return true;
  }

  Future<bool> openAi() async {
    final custom = openAiSettings;
    if (custom != null) return custom();
    try {
      await Process.start('maprisma-settings', [
        '--page',
        'ai',
      ], mode: ProcessStartMode.detached);
      return true;
    } on ProcessException {
      return false;
    }
  }

  final _images = <String, Future<Uint8List?>>{};

  /// Pictures kept in memory at once (the oldest one goes first).
  static const imagesKept = 100;

  /// A product picture through the fetcher (https, public hosts, at most 2 MiB, not put in the
  /// page cache), kept for the session (the newest [imagesKept]); null when it isn't a picture
  /// whose size is checked to be sane ([pictureSizeOk]).
  Future<Uint8List?> image(String url) {
    final known = _images[url];
    if (known != null) return known;
    if (_images.length >= imagesKept) _images.remove(_images.keys.first);
    return _images[url] = () async {
      try {
        final r = await core.fetcher.fetch(
          url,
          automated: false,
          maxBytes: 2 * 1024 * 1024,
          accept: 'image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8',
          useCache: false,
        );
        if (r.truncated || !await pictureSizeOk(r.body)) return null;
        return r.body;
      } on FetchError {
        return null;
      }
    }();
  }
}

/// Largest side and pixel count of a product picture that is decoded at all: a small file can
/// claim a huge canvas (a decompression bomb), so the header is read first.
const pictureMaxSide = 8192, pictureMaxPixels = 32 * 1000 * 1000;

/// Whether [bytes] is a picture Flutter can read whose header claims at most [pictureMaxSide] per
/// side and [pictureMaxPixels] (only the header is read, no pixels decoded).
Future<bool> pictureSizeOk(Uint8List bytes) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width, h = descriptor.height;
    return w > 0 && h > 0 && w <= pictureMaxSide && h <= pictureMaxSide && w * h <= pictureMaxPixels;
  } on Object {
    return false;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// The window's state over the store: lists, the selected watch, running checks.
final class PriceModel extends ChangeNotifier {
  PriceModel(this.services) {
    services.search?.onChange = _searchChanged;
    services.quick.onChange = notifyListeners;
    reload();
  }

  // --- the field's search (simple first) ----------------------------------------------------

  /// Prices of one search are read at most this many at a time (one per shop) and for at most
  /// [offersSeconds] together.
  static const offersWorkers = 4, offersPreviewLimit = 10, offersSeconds = 90;

  /// The search shown under the field (null: none).
  OffersState? offerSearch;
  int _offersGen = 0;

  /// The watch made last and when (the "Watching …" line with Undo).
  ({int watchId, DateTime at})? lastCreated;

  /// Each Quick watch's record (its chips).
  Map<int, Map<String, Object?>> quickRecords = const {};

  /// The field's Enter (or Find more offers with [watchId]): the web search's links at once, then
  /// the prices card by card. Nothing is added before the user picks.
  Future<void> searchOffers(String prompt, {int? watchId}) async {
    if (prompt.trim().isEmpty) return;
    offerSearch?.end();
    final s = offerSearch = OffersState(prompt: prompt.trim(), watchId: watchId, gen: ++_offersGen, budget: FetchBudget(now.add(const Duration(seconds: offersSeconds)), clock: () => now));
    notifyListeners();
    try {
      final r = await services.offers.search(s.prompt, watchId: watchId, budget: s.budget);
      if (!identical(offerSearch, s)) return;
      s.result = r;
      // a pasted page is ticked (unless the watch's "only" list leaves it out)
      if (r.status == 'url' && services.offers.mayPick(r, r.cards.first.url)) s.picked.add(r.cards.first.url);
      s.pending.addAll([for (final c in r.cards) if (c.kind == 'product') c.url].take(offersPreviewLimit));
    } on Object catch (e) {
      if (!identical(offerSearch, s)) return;
      s.error = e is StoreError ? e.message : '$e';
    } finally {
      if (identical(offerSearch, s)) {
        s.searching = false;
        // the search has answered: its budget (and timer) ends; the prices get their own
        s.budget.cancel();
        notifyListeners();
      }
    }
    // the links show first; the exchange rates (stored, at most once a day from the ECB) come
    // before the prices, and Esc/Close don't wait for them
    if (!identical(offerSearch, s) || s.pending.isEmpty) return _pumpOffers(s);
    return _readPrices(s);
  }

  /// The price reading: its own 90 s (Stop reading ends it; the search is over by now), at the
  /// exchange rates fetched once for the whole search (never per card; a chip's reading again
  /// waits for the same fetch, the stored rates when its time runs out).
  Future<void> _readPrices(OffersState s) async {
    s.read = FetchBudget(now.add(const Duration(seconds: offersSeconds)), clock: () => now);
    s.rates ??= services.core.rates();
    s.fx = await Future.any([s.rates!, s.read.over.then((_) => services.core.storedRates())]);
    _pumpOffers(s);
  }

  void _pumpOffers(OffersState s) {
    if (!identical(offerSearch, s)) return;
    if (!s.searching && s.pending.isEmpty && s.reading.isEmpty) {
      // everything read: the budget (and its timer) ends here
      if (!s.read.isOver) s.read.cancel();
      notifyListeners();
      return;
    }
    if (s.read.isOver) {
      for (final u in s.pending) {
        s.failed[u] = s.read.cancelled ? 'cancelled' : 'timeout';
      }
      s.pending.clear();
      // over by its clock before its timer fired: the timer ends too (cards still reading then
      // say "not read in time", not "cancelled")
      if (!s.read.cancelled) s.timedOut = true;
      s.read.cancel();
      notifyListeners();
      return;
    }
    while (s.reading.length < offersWorkers) {
      // one request per shop at a time (www.shop.de and shop.de are one shop): the next card of a
      // shop waits for the one being read
      String shop(String u) {
        final h = Uri.parse(u).host.toLowerCase();
        final d = registrableDomain(h);
        return d.isEmpty ? h : d;
      }

      final url = s.pending.where((u) => !s.hosts.contains(shop(u))).firstOrNull;
      if (url == null) break;
      s.pending.remove(url);
      s.reading.add(url);
      final host = shop(url);
      s.hosts.add(host);
      unawaited(() async {
        try {
          final p = await services.offers.preview(s.result!, url, budget: s.read, fx: s.fx);
          if (identical(offerSearch, s)) s.previews[url] = p;
        } on FetchError catch (e) {
          if (identical(offerSearch, s)) s.failed[url] = e.code == 'aborted' ? (e.message == 'time' || s.timedOut ? 'timeout' : 'cancelled') : 'error';
        } on Object {
          if (identical(offerSearch, s)) s.failed[url] = 'error';
        } finally {
          s.reading.remove(url);
          s.hosts.remove(host);
          if (identical(offerSearch, s)) {
            notifyListeners();
            _pumpOffers(s);
          }
        }
      }());
    }
    notifyListeners();
  }

  /// Stop reading: the price reading ends (cards not read yet say so); the links stay.
  void stopReading() {
    final s = offerSearch;
    if (s == null || s.searching) return;
    s.read.cancel();
    _pumpOffers(s);
    notifyListeners();
  }

  /// Whether a card may be ticked: not with a watch's "only" vendor list that leaves its shop out.
  bool mayPick(String url) {
    final r = offerSearch?.result;
    return r != null && services.offers.mayPick(r, url);
  }

  void togglePick(String url) {
    final s = offerSearch;
    if (s == null || s.saving || !mayPick(url)) return;
    s.picked.contains(url) ? s.picked.remove(url) : s.picked.add(url);
    notifyListeners();
  }

  /// A parameter chip's × on the results: the draft goes back to the set's value; prices read
  /// with the old parameters are read again when the watch is made.
  void revertOfferChip(String field) {
    final s = offerSearch;
    final r = s?.result?.quick;
    if (s == null || r == null || s.saving) return;
    final before = r.draft;
    // the set's target is in its area's currency: converted to the draft's
    r.revertDraft(field, setCurrency: r.set == null ? null : store.area(r.set!.areaId)?.currency, fx: services.core.storedRates());
    _afterChip(s, before, field, lost: field == 'drop' && DropRule.fromJson(r.base['drop']).kind == 'below' && r.draft.dropRule.kind != 'below');
  }

  /// A parameter chip's popover on the results: the draft changes.
  void setOfferChip(String field, Object? value) {
    final s = offerSearch;
    final r = s?.result?.quick;
    if (s == null || r == null || s.saving) return;
    final before = r.draft;
    r.setDraft(field, value);
    _afterChip(s, before, field);
  }

  /// After a chip changed the draft: another area takes the target along in its currency (stored
  /// rates; none: no target, said so); a chip that changes what a page shows (area, condition)
  /// has the prices read again.
  ///
  /// [lost]: the set's target could not be converted ("No target price set").
  void _afterChip(OffersState s, Watch before, String field, {bool lost = false}) {
    final r = s.result!.quick;
    // a target chosen or moved: the old "no target" note goes (said again when lost again)
    if ((field == 'drop' || field == 'area') && r.message == 'no_rate_target') r.message = '';
    if (lost) r.message = 'no_rate_target';
    if (r.draft.areaId != before.areaId) {
      final next = store.area(r.draft.areaId);
      if (next != null) {
        final moved = targetIn(r.draft.dropRule, r.area.currency, next.currency, services.core.storedRates());
        if (r.draft.dropRule.kind == 'below' && moved.kind != 'below') r.message = 'no_rate_target';
        r
          ..draft = r.draft.copyWith(dropRule: moved)
          ..area = next
          ..areaNew = false;
      }
    }
    if (r.draft.areaId == before.areaId && r.draft.condition == before.condition) {
      notifyListeners();
      return;
    }
    // read again: what was read was for the old destination or condition (the search's exchange
    // rates stay, fetched or still being fetched)
    s.end();
    final again = OffersState(prompt: s.prompt, watchId: s.watchId, gen: ++_offersGen, budget: FetchBudget(now.add(const Duration(seconds: offersSeconds)), clock: () => now))
      ..result = s.result
      ..searching = false
      ..rates = s.rates
      ..picked.addAll(s.picked);
    again.budget.cancel();          // nothing is searched again: only the prices are read
    again.pending.addAll([for (final c in s.result!.cards) if (c.kind == 'product') c.url].take(offersPreviewLimit));
    offerSearch = again;
    notifyListeners();
    unawaited(_readPrices(again));
  }

  /// Watch selected / Add selected pages: the watch is made (or the pages join it) and its first
  /// check reads the picked pages (the cards' prices were only shown). The watch's id.
  Future<int?> watchPicked() async {
    final s = offerSearch;
    final r = s?.result;
    if (s == null || r == null || s.picked.isEmpty || s.saving) return null;
    s.saving = true;
    s.end();
    s.pending.clear();
    // busy while the first check runs, whatever happens to the results meanwhile (closed,
    // hidden): tied to the check itself
    _firstChecks++;
    notifyListeners();
    try {
      int id;
      if (r.watchId != null) {
        final report = await services.offers.addSelected(r, s.picked);
        id = r.watchId!;
        // a drop this window shows now is no notification later
        if (report.drop != null) store.markNotified([report.drop!.id]);
        if (report.status == 'busy') {
          // another check holds the lock: the pages are in, the next check reads them
          notice = 'busy';
        }
      } else {
        id = await services.offers.watchSelected(r, s.picked);
        // no first check (another check held the lock): said so; the next check reads the pages
        if (store.watch(id)?.lastCheckAt == null) notice = 'busy';
        lastCreated = (watchId: id, at: now);
        unawaited(refreshTimer());
      }
      if (identical(offerSearch, s)) offerSearch = null;
      selected = id;
      return id;
    } on StoreError catch (e) {
      s.error = e.message;
      return null;
    } finally {
      s.saving = false;
      _firstChecks--;
      reload();
    }
  }

  /// First checks running after Watch selected / Add selected pages (one count each).
  int _firstChecks = 0;

  /// Closes the results (Esc, Back, the window closed or hidden): the search and its price
  /// reading stop.
  void closeOffers() {
    if (offerSearch == null) return;
    offerSearch?.end();
    offerSearch = null;
    notifyListeners();
  }

  @override
  void dispose() {
    offerSearch?.end();
    offerSearch = null;
    super.dispose();
  }

  bool get offersRunning => offerSearch != null && (offerSearch!.searching || offerSearch!.reading.isNotEmpty || offerSearch!.pending.isNotEmpty);

  /// Undo: the watch made a moment ago goes, with its data.
  void undoQuick(int watchId) {
    services.quick.undo(watchId);
    if (lastCreated?.watchId == watchId) lastCreated = null;
    reload();
  }

  /// A watch chip's ×: the parameter goes back to the set's value (judged again at once).
  void revertChip(int watchId, String field) {
    services.quick.revert(watchId, field);
    reload();
    if (field == 'area') unawaited(check(watchId));
  }

  /// A watch chip's popover: the parameter changed (judged again at once; a new area is checked).
  void setChip(int watchId, String field, Object? value) {
    services.quick.setField(watchId, field, value);
    reload();
    if (field == 'area') unawaited(check(watchId));
  }

  /// A product page pasted in the empty vendor view: a shop page address, added to the watch.
  /// Returns why not, or null when it was added.
  String? pastePage(int watchId, String text) {
    final c = checkCandidateUrl(text.trim(), lists: vendorLists);
    if (c.url == null) {
      return switch (c.reject) {
        'not_https' => tr('Only https:// addresses can be read.'),
        'search_page' => tr('That is a search page, not a product page.'),
        _ => tr('That is not the address of a shop page.'),
      };
    }
    final w = store.watch(watchId);
    if (w == null) return null;
    if (w.seedUrls.length >= maxSellerLimit) return trf('A watch checks at most {0} pages.', [maxSellerLimit]);
    // an "only" vendor list: a shop outside it would never be checked
    final list = w.vendorListId == null ? null : store.vendorList(w.vendorListId!);
    if (list != null && list.mode == 'only' && list.vendorFor(Uri.parse(c.url!).host.toLowerCase()) == null) return tr('Not in the watch’s vendor list (“only these shops”)');
    store.addPages(watchId, [c.url!]);
    reload();
    return null;
  }

  /// A vendor card's Remove: the page leaves the watch, with its offer.
  void removePage(int watchId, String url) {
    store.removeSeedUrl(watchId, url);
    reload();
  }

  bool _searching = false;

  /// Ask AI's search changed: redraw; when it ended, read everything again (its shops).
  void _searchChanged() {
    final running = services.search?.job != null;
    if (_searching && !running) {
      _searching = false;
      reload();
      return;
    }
    _searching = running;
    notifyListeners();
  }

  /// A product of a search got its watch (Define watch → Save).
  void watchDefined(int productId, int watchId) {
    store.setProductWatch(productId, watchId);
    reload();
  }

  void removeSession(int id) {
    store.removeSession(id);
    notifyListeners();
  }

  final PriceServices services;
  PriceStore get store => services.store;
  DateTime get now => (services.now ?? DateTime.now)();

  List<Watch> watches = const [];
  List<Area> areas = const [];
  List<VendorList> vendorLists = const [];
  List<ParamSet> paramSets = const [];
  final offers = <int, List<Offer>>{};
  final best = <int, BestPrice?>{};

  /// Unread drops per watch, and each watch's newest unread one (its shop is marked).
  Map<int, int> unread = const {};
  final latestDrop = <int, AlertEvent>{};

  /// The newest batches (the Runs page).
  List<RunBatch> batches = const [];

  /// Shops (step 3) with their evidence and level.
  List<Shop> shops = const [];
  final shopById = <int, Shop>{};
  final shopByKey = <String, Shop>{};
  final assessments = <int, TrustAssessment>{};
  final shopSignals = <int, List<ShopSignal>>{};
  final shopWarnings = <int, List<ShopWarning>>{};

  /// Shops whose evidence is being looked up now (Check again).
  final refreshingShops = <int>{};

  /// The background timer as systemd sees it (null: not asked yet).
  TimerStatus? timer;
  bool timerBusy = false;
  int? _dataVersion;
  int? selected;
  final checking = <int>{};
  bool checkingAll = false;

  /// The last check problem shown once (busy, …).
  String? notice;

  /// A check or an Ask AI search runs (the close button hides then).
  bool get busy =>
      checking.isNotEmpty ||
      _firstChecks > 0 ||
      checkingAll ||
      services.search?.job != null;

  Watch? get selectedWatch =>
      watches.where((w) => w.id == selected).firstOrNull;

  void reload() {
    // a search left running by a process that is gone: interrupted (its results stay)
    services.search?.reconcile();
    watches = store.watches();
    areas = store.areas();
    vendorLists = store.vendorLists();
    paramSets = store.paramSets();
    offers.clear();
    best.clear();
    for (final w in watches) {
      offers[w.id] = store.offers(w.id);
      best[w.id] = store.bestPrice(w.id);
    }
    unread = store.unreadCounts();
    latestDrop.clear();
    for (final e in store.alerts(unreadOnly: true)) {
      latestDrop.putIfAbsent(e.watchId, () => e);
    }
    batches = store.batches(limit: 100);
    quickRecords = store.watchQuicks();
    if (lastCreated != null &&
        !watches.any((w) => w.id == lastCreated!.watchId))
      lastCreated = null;
    _loadShops();
    _dataVersion = store.dataVersion;
    if (selected != null && !watches.any((w) => w.id == selected))
      selected = null;
    selected ??= watches.firstOrNull?.id;
    // a watch gone (removed, Undo, the CLI): its Find more offers results go with it
    final o = offerSearch;
    if (o?.watchId != null && !watches.any((w) => w.id == o!.watchId)) {
      o!.end();
      offerSearch = null;
    }
    notifyListeners();
  }

  /// Notes and warnings from before the shop list was corrected that belong to no shop yet.
  List<Shop> unassignedShops = const [];

  void _loadShops() {
    final all = store.shops();
    shops = [
      for (final s in all)
        if (!s.unassigned) s,
    ];
    unassignedShops = [
      for (final s in all)
        if (s.unassigned) s,
    ];
    shopById
      ..clear()
      ..addAll({for (final s in shops) s.id: s});
    shopByKey
      ..clear()
      ..addAll({for (final s in shops) s.key: s});
    shopSignals
      ..clear()
      ..addAll(store.allSignals());
    shopWarnings
      ..clear()
      ..addAll(store.allWarnings());
    final sbOn = safeBrowsingKey.isNotEmpty;
    assessments
      ..clear()
      ..addAll({
        for (final s in shops)
          s.id: assess(
            s,
            shopSignals[s.id] ?? const [],
            shopWarnings[s.id] ?? const [],
            safeBrowsingOn: sbOn,
            now: now,
          ),
      });
  }

  /// The shop of an offer: its link, else by its domain (and seller on a marketplace).
  Shop? shopOf(Offer o) {
    final linked = o.shopId == null ? null : shopById[o.shopId];
    if (linked != null) return linked;
    final (domain, seller) = shopIdentity(o.domain, o.seller);
    return shopByKey[shopKey(domain, seller)];
  }

  /// The shop of a vendor in a list (by its first domain).
  Shop? shopOfVendor(Vendor v) =>
      v.domains.isEmpty ? null : shopByKey[registrableDomain(v.domains.first)];

  TrustAssessment? assessmentOf(Shop? s) =>
      s == null ? null : assessments[s.id];

  /// The watches a shop appears in: (id, title).
  List<(int, String)> watchesOfShop(int shopId) => store.watchesOfShop(shopId);

  void setShopNotes(int shopId, String notes) {
    store.setShopNotes(shopId, notes, now: now);
    reload();
  }

  ShopWarning addWarning(ShopWarning w) {
    final saved = store.addWarning(w);
    reload();
    return saved;
  }

  /// An unassigned shop's notes and warnings given to [toId].
  void assignEvidence(int fromId, int toId) {
    store.assignShopEvidence(fromId, toId, now: now);
    reload();
  }

  void deleteUnassigned(int id) {
    store.deleteUnassignedShop(id);
    reload();
  }

  void removeWarning(int id) {
    store.removeWarning(id);
    reload();
  }

  /// Check again: every signal of the shop now (domain age, Impressum, Safe Browsing with a
  /// key; payment and price from the offers).
  Future<void> refreshShop(int shopId) async {
    final shop = shopById[shopId];
    final trust = services.trust;
    if (shop == null || trust == null || refreshingShops.contains(shopId))
      return;
    refreshingShops.add(shopId);
    notifyListeners();
    try {
      await trust.refresh(shop, force: true);
    } finally {
      refreshingShops.remove(shopId);
      reload();
    }
  }

  /// Settings › Web search: the engines' switches, keys and the SearXNG address (the private
  /// database; each key is sent only to its own service).
  EngineSettings get engines => EngineSettings.read(store);

  void setEngine(String engine, bool on) {
    setEngineOn(store, engine, on);
    notifyListeners();
  }

  /// [engine]'s fields saved ([values]: meta key → text; see [saveEngineFields]): null, or why
  /// not (`missing:<field>`, `invalid:<field>`, `not_public`; nothing written then).
  String? saveEngine(String engine, Map<String, String> values) {
    final why = saveEngineFields(store, engine, values);
    notifyListeners();
    return why;
  }

  /// [engine]'s keys (or address) removed, the engine switched off.
  void removeEngine(String engine) {
    for (final k in switch (engine) {
      'brave' => [braveKeyMeta],
      'google' => [googleKeyMeta, googleCxMeta],
      'searxng' => [searxngMeta],
      _ => const <String>[],
    }) {
      store.setMeta(k, '');
    }
    setEngineOn(store, engine, false);
    notifyListeners();
  }

  /// The Google Safe Browsing key (Settings; kept in the private database, '' = off).
  String get safeBrowsingKey => store.meta(safeBrowsingMeta) ?? '';

  void setSafeBrowsingKey(String key) {
    store.setMeta(safeBrowsingMeta, key.trim());
    reload();
  }

  Area? area(int id) => areas.where((a) => a.id == id).firstOrNull;
  VendorList? vendorList(int? id) =>
      id == null ? null : vendorLists.where((l) => l.id == id).firstOrNull;

  /// The vendor lists [domain] is in.
  List<VendorList> listsWith(String domain) => [
    for (final l in vendorLists)
      if (l.vendorFor(domain) != null) l,
  ];

  void select(int id) {
    selected = id;
    notifyListeners();
  }

  Watch saveWatch(Watch w) {
    final saved = w.id == 0
        ? store.addWatch(w, now: now)
        : store.updateWatch(w, now: now);
    if (w.id != 0) store.pruneOffers(saved.id, saved.seedUrls);
    selected = saved.id;
    reload();
    return saved;
  }

  void removeWatch(int id) {
    store.removeWatch(id);
    reload();
  }

  Future<CheckReport> check(int id) async {
    checking.add(id);
    notifyListeners();
    try {
      final r = await services.core.check(id);
      if (r.status == 'busy') notice = 'busy';
      // the window shows its own drops: they are not for the notification queue
      if (r.drop != null) store.markNotified([r.drop!.id]);
      return r;
    } finally {
      checking.remove(id);
      reload();
    }
  }

  /// Check all now: one batch under the runner lock (the same code as the timer's run).
  Future<void> checkAll() async {
    if (checkingAll) return;
    checkingAll = true;
    notifyListeners();
    try {
      final r = await services.core.checkAll(
        onWatch: (id) {
          checking
            ..clear()
            ..add(id);
          notifyListeners();
        },
      );
      if (r.status == 'busy') notice = 'busy';
      store.markNotified([for (final d in r.drops) d.id]);
    } finally {
      checking.clear();
      checkingAll = false;
      reload();
    }
  }

  int get unreadTotal => unread.values.fold(0, (a, b) => a + b);

  /// The drops of [watchId] (null: all) are read.
  void markRead([int? watchId]) {
    store.markRead(watchId: watchId);
    reload();
  }

  /// Another process (the timer's run, the tray's Check all now, the CLI) changed the database:
  /// read it again. Cheap (PRAGMA data_version); the window calls it every few seconds.
  bool pollExternal() {
    if (busy) return false;
    final v = store.dataVersion;
    if (v == _dataVersion) return false;
    reload();
    return true;
  }

  /// Reads the timer's state from systemd.
  Future<void> refreshTimer() async {
    timer = await services.background.status();
    notifyListeners();
  }

  /// Settings › Background checks: the timer on or off; the setting follows what systemd did.
  Future<TimerStatus> setBackground(bool on) async {
    timerBusy = true;
    notifyListeners();
    try {
      final t = await services.background.set(on);
      timer = t;
      if (t.error.isEmpty && t.installed)
        services.settings.set('background_checks', on);
      return t;
    } finally {
      timerBusy = false;
      notifyListeners();
    }
  }

  /// Snooze for a day (true) or not any more (false): alerts muted, checks go on.
  void snooze(int watchId, bool on) {
    store.setSnoozed([watchId], on ? now.add(const Duration(days: 1)) : null);
    reload();
  }

  // --- vendor lists, areas, parameter sets ------------------------------------------------

  VendorList addList(String name, {String mode = 'prefer'}) {
    final l = store.addVendorList(name, mode: mode);
    reload();
    return l;
  }

  void updateList(int id, {String? name, String? mode}) {
    store.updateVendorList(id, name: name, mode: mode);
    reload();
  }

  void removeList(int id) {
    store.removeVendorList(id);
    reload();
  }

  void saveVendor(int listId, Vendor v) {
    v.id == 0 ? store.addVendor(listId, v) : store.updateVendor(v);
    reload();
  }

  void removeVendor(int id) {
    store.removeVendor(id);
    reload();
  }

  void moveVendor(int id, int position) {
    store.moveVendor(id, position);
    reload();
  }

  /// The pin button: the offer's shop into [listId] (nothing when it is in there already).
  void pin(Offer o, int listId) {
    final list = vendorList(listId);
    if (list == null || list.vendorFor(o.domain) != null) return;
    final domain = o.domain.replaceFirst(RegExp(r'^www\.'), '');
    store.addVendor(
      listId,
      Vendor(
        name: o.shopName.isEmpty ? domain : o.shopName,
        domains: [domain],
        linkOnly: o.linkOnly,
      ),
    );
    reload();
  }

  /// Takes the offer's shop out of [listId].
  void unpin(Offer o, int listId) {
    final v = vendorList(listId)?.vendorFor(o.domain);
    if (v == null) return;
    store.removeVendor(v.id);
    reload();
  }

  void saveArea(Area a) {
    a.id == 0 ? store.addArea(a) : store.updateArea(a);
    reload();
  }

  void removeArea(int id) {
    store.removeArea(id);
    reload();
  }

  ParamSet saveParamSet(ParamSet s) {
    final saved = s.id == 0 ? store.addParamSet(s) : store.updateParamSet(s);
    reload();
    return saved;
  }

  void makeDefault(int id) {
    store.setDefaultParamSet(id);
    reload();
  }

  void removeParamSet(int id) {
    store.removeParamSet(id);
    reload();
  }

  ParamSet get defaultSet => store.defaultParamSet();

  /// Settings › Web search: the area searches and new watches use (the default set's area).
  void setDefaultArea(int areaId) {
    final s = store.defaultParamSet();
    if (s.id == 0 || s.areaId == areaId) return;
    // a below-target goes along in the new area's currency (stored rates; none: any drop)
    final from = store.area(s.areaId)?.currency, to = store.area(areaId)?.currency;
    final drop = from == null || to == null ? s.dropRule : targetIn(s.dropRule, from, to, services.core.storedRates());
    saveParamSet(ParamSet(id: s.id, name: s.name, isDefault: true, areaId: areaId, periodDays: s.periodDays, intervalMinutes: s.intervalMinutes, maxDeliveryDays: s.maxDeliveryDays, paymentMethods: s.paymentMethods, unknownHandling: s.unknownHandling, sellerLimit: s.sellerLimit, vendorListId: s.vendorListId, dropRule: drop, notify: s.notify, position: s.position));
  }
}

/// One search under the field: its links, the prices read so far, what the user picked.
final class OffersState {
  OffersState({required this.prompt, required this.watchId, required this.gen, required this.budget});
  final String prompt;

  /// Find more offers: the watch the pages go to.
  final int? watchId;
  final int gen;

  /// Ends the web search (90 s, or Close/Esc/Back/hide).
  final FetchBudget budget;

  /// Ends the price reading: its own 90 s from when the links came, Stop reading, or [end].
  late FetchBudget read = budget;

  /// Close/Esc/Back/hide/dispose: the search and the reading end (and their timers).
  void end() {
    budget.cancel();
    if (!identical(read, budget)) read.cancel();
  }
  OfferSearchResult? result;
  bool searching = true, saving = false;


  /// The 90 s ran out (its budget was then ended): cards still reading say "not read in time".
  bool timedOut = false;
  String? error;
  /// The exchange rates: fetched once per search ([rates], kept when a chip reads the prices
  /// again), [fx] once they came (or the stored ones).
  Future<FxRates?>? rates;
  FxRates? fx;
  final previews = <String, OfferPreview>{};

  /// Pages whose price could not be read: timeout · cancelled · error.
  final failed = <String, String>{};
  final pending = <String>[];
  final reading = <String>{}, hosts = <String>{};
  final picked = <String>[];
}
