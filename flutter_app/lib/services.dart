import 'dart:async';
import 'dart:io';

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
    this.finder,
    BackgroundControl? background,
  }) : background = background ?? BackgroundControl();

  /// Find shops (null: none, tests of other parts); also the core's, so checks search first.
  final ShopFinder? finder;

  /// Quick watch: the one prompt "What would you like to watch?" (Find shops + Ask AI's search).
  late final QuickWatch quick = QuickWatch(
    store: store,
    core: core,
    finder: finder,
    search: search,
    clock: now,
  );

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
    final finder = ShopFinder(store: store, core: core, ai: search.pagesFor)
      ..aiCancel = search.cancelPages;
    core.finder = finder;
    return PriceServices(
      finder: finder,
      store: store,
      core: core,
      settings: settings,
      readLook: () => desktopLook(LookContext()),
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

  /// A product picture through the fetcher (https, public hosts, at most 2 MiB), kept for the
  /// session.
  Future<Uint8List?> image(String url) => _images[url] ??= () async {
    try {
      final r = await core.fetcher.fetch(
        url,
        automated: false,
        maxBytes: 2 * 1024 * 1024,
        accept: 'image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8',
      );
      return r.truncated ? null : r.body;
    } on FetchError {
      return null;
    }
  }();
}

/// The window's state over the store: lists, the selected watch, running checks.
final class PriceModel extends ChangeNotifier {
  PriceModel(this.services) {
    services.search?.onChange = _searchChanged;
    services.finder?.onChange = _findChanged;
    services.quick.onChange = notifyListeners;
    reload();
  }

  // --- Quick watch ------------------------------------------------------------------------

  /// What the last prompt led to (null: none shown).
  QuickResult? quickResult;

  /// A prompt is being looked into.
  bool get quickRunning => services.quick.job != null;

  /// The watch Quick watch made last and when (the "Watching …" line with Undo).
  ({int watchId, DateTime at})? lastCreated;

  /// Each Quick watch's record (its chips).
  Map<int, Map<String, Object?>> quickRecords = const {};

  /// The prompt: read, searched, and for an address or an EAN watched at once (then selected).
  ///
  /// [country]: the destination picked when the prompt named several.
  Future<QuickResult?> runQuick(String prompt, {String? country}) async {
    if (prompt.trim().isEmpty || quickRunning) return null;
    quickResult = null;
    notifyListeners();
    try {
      final r = await services.quick.run(prompt, country: country);
      quickResult = r;
      if (r.createdWatchId != null) _created(r.createdWatchId!);
      return r;
    } on StateError {
      return null;
    } finally {
      reload();
      final id = quickResult?.createdWatchId;
      if (id != null) {
        final b = services.quick.background[id];
        if (b != null) unawaited(b.whenComplete(reload));
      }
    }
  }

  void _created(int id) {
    selected = id;
    lastCreated = (watchId: id, at: now);
    unawaited(refreshTimer());
  }

  /// Watch on a product of the last prompt (Enter on the Ready card): made from the existing
  /// save path with the pages read copied in, then selected; the list of products stays.
  Future<int?> quickWatch(
    QuickCandidate c, {
    Set<String> include = const {},
    int? target,
  }) async {
    final r = quickResult;
    if (r == null || c.watchId != null && watches.any((w) => w.id == c.watchId))
      return c.watchId;
    checking.add(0);
    notifyListeners();
    try {
      final id = await services.quick.createWatch(
        r,
        c,
        include: include,
        targetMinor: target,
      );
      _created(id);
      final b = services.quick.background[id];
      if (b != null) unawaited(b.whenComplete(reload));
      return id;
    } finally {
      checking.remove(0);
      reload();
    }
  }

  /// Undo: the watch made a moment ago goes, with its data.
  void undoQuick(int watchId) {
    services.quick.undo(watchId);
    if (lastCreated?.watchId == watchId) lastCreated = null;
    for (final c in quickResult?.candidates ?? const <QuickCandidate>[]) {
      if (c.watchId == watchId) c.watchId = null;
    }
    if (quickResult?.createdWatchId == watchId) quickResult = null;
    reload();
  }

  void closeQuick() {
    quickResult = null;
    notifyListeners();
  }

  void cancelQuick() => services.quick.cancel();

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

  bool _finding = false;

  /// Find shops changed: redraw; when it ended, read everything again (the pages it added).
  void _findChanged() {
    final running = services.finder?.job != null;
    if (_finding && !running) {
      _finding = false;
      reload();
      return;
    }
    _finding = running;
    notifyListeners();
  }

  /// The running Find shops (null: none); its watch id is 0 for the watch dialog's draft.
  ShopFindJob? get findJob => services.finder?.job;

  /// Each watch's newest Find shops result (null: never searched).
  final lastFind = <int, ShopFindResult?>{};

  /// Find shops now for [watchId]: searched under the runner lock, the confirmed pages added and
  /// then checked. Another run holding the lock: [notice] busy.
  Future<ShopFindResult?> findShops(int watchId) async {
    final f = services.finder;
    if (f == null || f.job != null) return null;
    checking.add(watchId);
    notifyListeners();
    try {
      final r = await services.core.findShops(watchId);
      if (r == null) {
        notice = 'busy';
        return null;
      }
      if (r.check?.drop != null) store.markNotified([r.check!.drop!.id]);
      return r.result;
    } finally {
      checking.remove(watchId);
      reload();
    }
  }

  void cancelFind() => services.finder?.cancel();

  /// "Add" on a page Find shops offered (not confirmed): it joins the watch's pages.
  void addFoundPage(int watchId, String url, {int? searchId}) {
    services.finder?.addPage(watchId, url, searchId: searchId);
    reload();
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
    if (w.seedUrls.length >= w.sellerLimit)
      return trf('The watch already has {0} shops (“Shops to check”).', [
        w.sellerLimit,
      ]);
    store.addFoundPages(watchId, [c.url!], at: now, note: false, user: true);
    reload();
    return null;
  }

  /// A vendor card's Remove: the page leaves the watch, with its offer.
  void removePage(int watchId, String url) {
    store.removeSeedUrl(watchId, url);
    reload();
  }

  /// Vendor lists › Restore the starter shops.
  void restoreStarter() {
    store.starterList(restore: true);
    reload();
  }

  /// Detects a shop's search page from its home page now (the vendor dialog's Detect).
  Future<({String? template, String how, String error})> detectSearch(
    String domain,
  ) async {
    final f = services.finder;
    if (f == null) return (template: null, how: '', error: 'unavailable');
    return f.detectTemplate(registrableDomain(domain));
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
      checkingAll ||
      services.search?.job != null ||
      services.finder?.job != null ||
      quickRunning;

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
    lastFind.clear();
    for (final w in watches) {
      offers[w.id] = store.offers(w.id);
      best[w.id] = store.bestPrice(w.id);
      lastFind[w.id] = services.finder?.lastResult(w.id);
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

  // --- Shop tests per area (as Shop Watch 0.3) ----------------------------------------------

  /// Tests running in this window, per area: progress and its cancel. A test by another process
  /// (the timer) shows through shopList()['refreshing'].
  final shopTests = <int, ({int done, int total, String shop, ShopRefreshCancel cancel})>{};
  bool _dueTestsRunning = false;

  /// The area's shops with their state, schedule and dates (null: no such area).
  Map<String, Object?>? shopList(int areaId) {
    try {
      return services.core.shopList(areaId);
    } on StoreError {
      return null;
    }
  }

  void setShopSchedule(int areaId, String schedule) {
    services.core.setShopSchedule(areaId, schedule);
    notifyListeners();
  }

  void setShopUse(int areaId, String domain, bool on) {
    services.core.setShopUse(areaId, domain, on ? 'auto' : 'off');
    notifyListeners();
  }

  /// Test now: every shop of [areaId]; another test of it (here or by the timer): busy notice.
  Future<Map<String, Object?>?> testShops(int areaId) async {
    if (shopTests.containsKey(areaId)) return null;
    final cancel = ShopRefreshCancel();
    shopTests[areaId] = (done: 0, total: 0, shop: '', cancel: cancel);
    notifyListeners();
    try {
      final r = await services.core.refreshShops(areaId, cancel: cancel, progress: (done, total, shop) {
        if (!shopTests.containsKey(areaId)) return;
        shopTests[areaId] = (done: done, total: total, shop: shop, cancel: cancel);
        notifyListeners();
      });
      if (r['status'] == 'busy') notice = 'shops_busy';
      return r;
    } finally {
      shopTests.remove(areaId);
      notifyListeners();
    }
  }

  void stopShopTest(int areaId) => shopTests[areaId]?.cancel.cancel();

  /// The areas whose test is due by their schedule (never tested: due), one after another, each
  /// shown like Test now. On start and hourly while the window runs; the timer does the same.
  Future<void> testDueShops() async {
    if (_dueTestsRunning) return;
    _dueTestsRunning = true;
    try {
      for (final area in List.of(areas)) {
        final list = shopList(area.id);
        if (list == null || list['schedule'] == 'off' || list['refreshing'] == true || shopTests.containsKey(area.id)) continue;
        final next = list['next_at'] as String?;
        if (list['refreshed_at'] != null && (next == null || DateTime.parse(next).isAfter(DateTime.now()))) continue;
        await testShops(area.id);
      }
    } finally {
      _dueTestsRunning = false;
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
}
