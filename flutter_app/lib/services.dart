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
  });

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

  static PriceServices start({PricePaths? paths}) {
    final where = paths ?? PricePaths.fromEnvironment();
    where.ensure();
    final settings = SettingsStore(where.settingsFile);
    final store = PriceStore.open(where.database);
    final fetcher = Fetcher(cache: StoreFetchCache(store), gap: Duration(seconds: settings.read()['politeness_seconds'] as int));
    return PriceServices(
      store: store,
      core: PriceWatchCore(store: store, fetcher: fetcher, lockPath: where.runnerLock),
      settings: settings,
      readLook: () => desktopLook(LookContext()),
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
    unawaited(Process.start('xdg-open', [url], mode: ProcessStartMode.detached).then((_) {}, onError: (_) {}));
  }

  Future<bool> openAi() async {
    final custom = openAiSettings;
    if (custom != null) return custom();
    try {
      await Process.start('maprisma-settings', ['--page', 'ai'], mode: ProcessStartMode.detached);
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
      final r = await core.fetcher.fetch(url, automated: false, maxBytes: 2 * 1024 * 1024, accept: 'image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8');
      return r.truncated ? null : r.body;
    } on FetchError {
      return null;
    }
  }();
}

/// The window's state over the store: lists, the selected watch, running checks.
final class PriceModel extends ChangeNotifier {
  PriceModel(this.services) {
    reload();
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
  int? selected;
  final checking = <int>{};
  bool checkingAll = false;

  /// The last check problem shown once (busy, …).
  String? notice;

  bool get busy => checking.isNotEmpty || checkingAll;

  Watch? get selectedWatch => watches.where((w) => w.id == selected).firstOrNull;

  void reload() {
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
    if (selected != null && !watches.any((w) => w.id == selected)) selected = null;
    selected ??= watches.firstOrNull?.id;
    notifyListeners();
  }

  Area? area(int id) => areas.where((a) => a.id == id).firstOrNull;
  VendorList? vendorList(int? id) => id == null ? null : vendorLists.where((l) => l.id == id).firstOrNull;

  /// The vendor lists [domain] is in.
  List<VendorList> listsWith(String domain) => [for (final l in vendorLists) if (l.vendorFor(domain) != null) l];

  void select(int id) {
    selected = id;
    notifyListeners();
  }

  Watch saveWatch(Watch w) {
    final saved = w.id == 0 ? store.addWatch(w, now: now) : store.updateWatch(w, now: now);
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
      return r;
    } finally {
      checking.remove(id);
      reload();
    }
  }

  Future<void> checkAll() async {
    if (checkingAll) return;
    checkingAll = true;
    notifyListeners();
    try {
      final t = now;
      for (final w in [...watches]) {
        if (w.paused || w.ended(t) || !w.started(t)) continue;
        await check(w.id);
      }
    } finally {
      checkingAll = false;
      reload();
    }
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
    store.addVendor(listId, Vendor(name: o.shopName.isEmpty ? domain : o.shopName, domains: [domain], linkOnly: o.linkOnly));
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
