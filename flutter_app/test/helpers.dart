import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/app.dart';
import 'package:maprisma_price_watch/services.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';

/// A dark palette like a Maprisma Theme scheme (the layout skill's test look).
const darkLook = {
  'desktop': 'hyprland',
  'colors': {'background': '#231a13', 'accent': '#e78a4e', 'foreground': '#e8d5b7', 'muted': '#928374', 'selection': '#3c3836', 'red': '#ea6962', 'yellow': '#d8a657', 'green': '#a9b665', 'orange': '#e78a4e'},
  'rounding': 10,
  'is_dark': true,
};

/// A light KDE-like palette.
const lightLook = {
  'desktop': 'kde',
  'colors': {'background': '#eff0f1', 'accent': '#3daee9', 'foreground': '#232627', 'muted': '#707d8a', 'selection': '#d6ecf8', 'red': '#da4453', 'yellow': '#f67400', 'green': '#27ae60'},
  'rounding': 8,
  'is_dark': false,
};

final testNow = DateTime(2026, 11, 15, 10, 0);

String fixture(String name) => File('../packages/maprisma_price_watch_core/test/fixtures/$name').readAsStringSync();

/// The shops of the demo, as the fake transport serves them (no network).
Map<String, Object> demoPages() => {
  'https://shop.example/p/cg182c': Canned(200, body: fixture('jsonld_graph.html').replaceAll('"949.00"', '"999.00"')),
  'https://laden.example/4p': Canned(200, body: fixture('microdata.html')),
  'https://us.example/guitar': Canned(200, body: fixture('jsonld_aggregate.html').replaceAll('"lowPrice":199', '"lowPrice":219')),
  'https://blocked.example/robots.txt': Canned(200, body: 'User-agent: *\nDisallow: /\n'),
  'https://blocked.example/p': Canned(200, body: fixture('opengraph.html')),
  'https://capo.example/p': Canned(200, body: fixture('opengraph.html')),
  ecbDailyUrl: Canned(200, body: fixture('ecb.xml')),
  // shop trust (step 3): a registry for ".example", one old and one young domain, the shops' home pages
  rdapBootstrapUrl: Canned(200, body: '{"services":[[["example"],["https://rdap.example/"]]]}'),
  'https://rdap.example/domain/shop.example': Canned(200, body: fixture('rdap_old.json')),
  'https://rdap.example/domain/laden.example': Canned(200, body: fixture('rdap_young.json')),
  'https://shop.example/': Canned(200, body: fixture('impressum_home_de.html')),
  'https://shop.example/impressum': Canned(200, body: fixture('impressum_de.html')),
  // its certificate is not valid: the home page can't be read (Impressum unknown, TLS a concern)
  'https://laden.example/': (Map<String, String> _) => throw const HandshakeException('CERTIFICATE_VERIFY_FAILED: certificate has expired'),
};

/// A fake `systemctl --user` for the background timer: records calls, keeps the timer's state.
final class FakeSystemctl {
  bool installed = true, enabled = false;
  String error = '';
  final calls = <List<String>>[];
  Future<ProcessResult> call(String exe, List<String> args) async {
    calls.add(args);
    if (error.isNotEmpty) return ProcessResult(0, 1, '', error);
    if (args.contains('show')) {
      return ProcessResult(0, 0, installed
          ? 'LoadState=loaded\nUnitFileState=${enabled ? 'enabled' : 'disabled'}\nActiveState=${enabled ? 'active' : 'inactive'}\nNextElapseUSecRealtime=${enabled ? '@1794733260' : ''}\nLastTriggerUSec=\n'
          : 'LoadState=not-found\n', '');
    }
    if (args.contains('enable')) enabled = true;
    if (args.contains('disable')) enabled = false;
    return ProcessResult(0, 0, '', '');
  }
}

final class TestWindow {
  TestWindow(this.services, this.dir, this.pages, this.opened, this.systemctl, this.copied, this.transport);
  final List<String> copied;
  final FakeTransport transport;
  final FakeSystemctl systemctl;
  final PriceServices services;
  final Directory dir;
  final Map<String, Object> pages;
  final List<String> opened;
  PriceStore get store => services.store;
  PriceWatchAppState state(WidgetTester tester) => tester.state<PriceWatchAppState>(find.byType(PriceWatchApp));
}

/// Two watches, two checks (a price drop between them), a vendor list and a second parameter set.
Future<void> addDemo(PriceServices s, Map<String, Object> pages) async {
  final store = s.store;
  final list = store.addVendorList('Guitar shops');
  store.addVendor(list.id, Vendor(name: 'Musikhaus Beispiel', domains: ['shop.example']));
  store.addVendor(list.id, Vendor(name: 'Amazon', domains: ['amazon.de'], linkOnly: true, note: 'links only'));
  store.addParamSet(ParamSet(name: 'Quick look', periodDays: 7, intervalMinutes: 180, maxDeliveryDays: 3, paymentMethods: ['paypal']));
  final guitar = store.addWatch(
    Watch(
      title: 'Yamaha CG182C classical guitar',
      areaId: 2,
      seedUrls: ['https://shop.example/p/cg182c', 'https://laden.example/4p', 'https://us.example/guitar', 'https://www.amazon.de/dp/B000', 'https://blocked.example/p'],
      intervalMinutes: 360,
      maxDeliveryDays: 5,
      paymentMethods: ['paypal'],
      vendorListId: list.id,
      createdAt: DateTime(2026, 11, 5),
    ),
    now: DateTime(2026, 11, 5),
  );
  final capo = store.addWatch(Watch(title: 'Capo deluxe', areaId: 1, seedUrls: ['https://capo.example/p'], periodDays: 14, paused: true, createdAt: DateTime(2026, 11, 10)));
  store.addWatch(Watch(title: 'Nylon strings, high tension', areaId: 3, seedUrls: const [], createdAt: DateTime(2026, 11, 14), dropRule: const DropRule.percent(10)));
  await s.core.check(guitar.id);
  pages['https://shop.example/p/cg182c'] = Canned(200, body: fixture('jsonld_graph.html'));
  pages['https://us.example/guitar'] = Canned(200, body: fixture('jsonld_aggregate.html'));
  await s.core.check(guitar.id);
  await s.core.check(capo.id);
}

Future<TestWindow> openWindow(
  WidgetTester tester, {
  Map<String, dynamic> look = darkLook,
  Size size = const Size(1280, 800),
  Map<String, Object?> settings = const {},
  bool demo = true,
  bool trust = false,
}) async {
  configureLanguage('en');
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final dir = Directory.systemTemp.createTempSync('pw-widget-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final store = PriceStore.memory();
  addTearDown(store.close);
  final settingsStore = SettingsStore('${dir.path}/settings.json');
  settings.forEach(settingsStore.set);
  final pages = demoPages();
  final transport = FakeTransport(pages);
  final fetcher = Fetcher(transport: transport, resolver: fakeResolver(), cache: StoreFetchCache(store), gap: Duration.zero, clock: () => testNow);
  final opened = <String>[], copied = <String>[];
  final systemctl = FakeSystemctl();
  final shopTrust = trust ? ShopTrust(store: store, fetcher: fetcher, clock: () => testNow, options: trustOptionsFrom(settingsStore, store)) : null;
  final services = PriceServices(
    background: BackgroundControl(run: systemctl.call, systemctl: 'fake-systemctl'),
    store: store,
    core: PriceWatchCore(store: store, fetcher: fetcher, clock: () => testNow, trust: shopTrust),
    trust: shopTrust,
    copyText: copied.add,
    settings: settingsStore,
    readLook: () async => look,
    openUrl: opened.add,
    openAiSettings: () async {
      opened.add('maprisma-settings --page ai');
      return true;
    },
    now: () => testNow,
  );
  if (demo) await tester.runAsync(() => addDemo(services, pages));
  await tester.pumpWidget(PriceWatchApp(key: UniqueKey(), services: services, look: look, relook: null, screenshots: '${dir.path}/shots'));
  await settle(tester);
  return TestWindow(services, dir, pages, opened, systemctl, copied, transport);
}

/// Lets async work (fake fetches) finish and the frames settle.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> key(WidgetTester tester, LogicalKeyboardKey key, {bool shift = false, bool ctrl = false, String? character}) async {
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  if (ctrl) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(key, character: character);
  if (ctrl) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await settle(tester);
}
