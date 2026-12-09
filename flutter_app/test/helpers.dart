import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:async';
import 'dart:convert';

import 'package:maprisma_price_watch/app.dart';
import 'package:maprisma_price_watch/services.dart';
import 'package:maprisma_ui/voice.dart';
import 'package:maprisma_core_kit/process.dart' as kit show ProcessRunner;
import 'package:maprisma_core_kit/testing.dart' show FakeProcessRunner;
import 'package:maprisma_ui/window.dart' show WindowChannelApi;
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
  // Ask AI (step 4): the pages the fake helper proposes
  ...askPages(),
};

/// A shop's product page with schema.org JSON-LD.
String productPage(String name, {String gtin = '', String mpn = '', String price = '999.00', String currency = 'EUR', String? shipping = '0.00', bool aggregate = false, List<String>? payment, int? days}) {
  final offer = {
    '@type': aggregate ? 'AggregateOffer' : 'Offer',
    if (aggregate) 'lowPrice': price else 'price': price,
    'priceCurrency': currency,
    'availability': 'https://schema.org/InStock',
    'acceptedPaymentMethod': ?payment,
    if (shipping != null)
      'shippingDetails': {
        '@type': 'OfferShippingDetails',
        'shippingRate': {'@type': 'MonetaryAmount', 'value': shipping, 'currency': currency},
        'shippingDestination': {'@type': 'DefinedRegion', 'addressCountry': 'DE'},
        if (days != null)
          'deliveryTime': {
            '@type': 'ShippingDeliveryTime',
            'handlingTime': {'@type': 'QuantitativeValue', 'minValue': 0, 'maxValue': 1, 'unitCode': 'DAY'},
            'transitTime': {'@type': 'QuantitativeValue', 'minValue': 1, 'maxValue': days - 1, 'unitCode': 'DAY'},
          },
      },
  };
  final product = {'@context': 'https://schema.org', '@type': 'Product', 'name': name, if (gtin.isNotEmpty) 'gtin13': gtin, if (mpn.isNotEmpty) 'mpn': mpn, 'offers': offer};
  return '<html><head><script type="application/ld+json">${jsonEncode(product)}</script></head><body><h1>$name</h1></body></html>';
}

Map<String, Object> askPages() => {
  'https://gitarren.example/p/c40': Canned(200, body: productPage('Yamaha C40 II Konzertgitarre', gtin: '4006381333931', mpn: 'C40II', price: '1049.00', payment: ['http://purl.org/goodrelations/v1#PayPal'], days: 3)),
  'https://musik.example/yamaha-c40ii': Canned(200, body: productPage('Yamaha C40II natur', mpn: 'C40II', price: '989.00', shipping: '4.90', days: 2)),
  'https://other.example/p/1': Canned(200, body: productPage('Cordoba C5 Classical', mpn: 'C5', price: '399.00')),
  'https://gitarren.example/p/cordoba-c10': Canned(200, body: productPage('Cordoba C10 Crossover', mpn: 'C10', price: '1129.00', days: 4)),
  'https://us.example/cordoba-c10': Canned(200, body: productPage('Cordoba C10 Crossover', mpn: 'C10', price: '1099.00', currency: 'USD', shipping: '30.00')),
  'https://variants.example/alhambra': Canned(200, body: productPage('Alhambra 4P (all sizes)', mpn: '4P', price: '1150.00', aggregate: true)),
  'https://musik.example/alhambra-4p': Canned(200, body: productPage('Alhambra 4P', mpn: '4P', price: '1189.00', shipping: '0.00', days: 5)),
};

/// What the fake helper answers with web search.
final askWebAnswer = jsonEncode({
  'products': [
    {'title': 'Yamaha C40 II', 'brand': 'Yamaha', 'model': 'C40II', 'gtin': '4006381333931', 'condition': 'new', 'offers': [
      {'shop': 'Gitarren', 'url': 'https://gitarren.example/p/c40'},
      {'shop': 'Musik', 'url': 'https://musik.example/yamaha-c40ii'},
      {'shop': 'Other', 'url': 'https://other.example/p/1'},
      {'shop': 'Amazon', 'url': 'https://www.amazon.de/dp/B0001'},
    ]},
    {'title': 'Cordoba C10 Crossover', 'brand': 'Cordoba', 'model': 'C10', 'offers': [
      {'url': 'https://gitarren.example/p/cordoba-c10'},
      {'url': 'https://us.example/cordoba-c10'},
    ]},
    {'title': 'Alhambra 4P', 'brand': 'Alhambra', 'model': '4P', 'offers': [
      {'url': 'https://variants.example/alhambra'},
      {'url': 'https://musik.example/alhambra-4p'},
    ]},
  ],
});

/// What it answers without web search: models and search terms.
final askSuggestAnswer = jsonEncode({
  'products': [
    {'title': 'Yamaha C40 II', 'brand': 'Yamaha', 'model': 'C40II', 'search_terms': ['Yamaha C40II Konzertgitarre']},
    {'title': 'Cordoba C10 Crossover', 'brand': 'Cordoba', 'model': 'C10', 'search_terms': ['Cordoba C10 Crossover nylon']},
  ],
});

/// A transport whose answers wait for [gate] (a screenshot of the checking state).
final class GatedTransport implements HttpTransport {
  GatedTransport(this.inner);
  final FakeTransport inner;
  Completer<void>? gate;
  @override
  Future<TransportResponse> get(Uri uri, InternetAddress address, Map<String, String> headers, {required int maxBytes, required Duration timeout, Future<void>? abort}) async {
    final g = gate;
    if (g != null && !uri.path.endsWith('robots.txt') && uri.host != 'www.ecb.europa.eu' && (uri.host.endsWith('.example') && uri.path != '/')) await g.future;
    return inner.get(uri, address, headers, maxBytes: maxBytes, timeout: timeout);
  }

  @override
  Future<TransportResponse> post(Uri uri, InternetAddress address, Map<String, String> headers, List<int> body, {required int maxBytes, required Duration timeout, Future<void>? abort}) =>
      inner.post(uri, address, headers, body, maxBytes: maxBytes, timeout: timeout);
}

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
  TestWindow(this.services, this.dir, this.pages, this.opened, this.systemctl, this.copied, this.transport, this.gated, this.asked);
  final GatedTransport gated;

  /// What the fake helper was asked: (helper, prompt, web).
  final List<(String, String, bool)> asked;
  PriceSearch get search => services.search!;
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
  bool webSearch = true,
  String? askAnswer,
  Completer<void>? askGate,
  String helper = 'claude',
  List<Map<String, dynamic>>? helperStates,
  Future<List<Map<String, dynamic>>> Function()? helperStatesOverride,
  WindowChannelApi? window,
  Map<String, String>? windowEnvironment,
  kit.ProcessRunner? windowProcessRunner,
  Future<Map<String, dynamic>> Function()? readLook,
}) async {
  configureLanguage('en');
  // no real voice service in tests: the mic button stays hidden
  VoiceInput.environment = {'HOME': '/nonexistent', 'PATH': '/nonexistent'};
  VoiceInput.forget();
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
  final gated = GatedTransport(transport);
  final fetcher = Fetcher(transport: gated, resolver: fakeResolver(), cache: StoreFetchCache(store), gap: Duration.zero, clock: () => testNow);
  final opened = <String>[], copied = <String>[];
  final systemctl = FakeSystemctl();
  final shopTrust = trust ? ShopTrust(store: store, fetcher: fetcher, clock: () => testNow, options: trustOptionsFrom(settingsStore, store)) : null;
  final core = PriceWatchCore(store: store, fetcher: fetcher, clock: () => testNow, trust: shopTrust);
  final shared = '${dir.path}/config/maprisma-ai/settings.json';
  Directory('${dir.path}/config/maprisma-ai').createSync(recursive: true);
  File(shared).writeAsStringSync(jsonEncode({'helper': helper, 'web_search': webSearch}));
  final asked = <(String, String, bool)>[];
  final search = PriceSearch(
    store: store,
    core: core,
    trust: shopTrust,
    home: dir.path,
    environment: {'HOME': dir.path},
    sharedSettingsFile: shared,
    stateDir: '${dir.path}/state',
    clock: () => testNow,
    statesOverride:
        helperStatesOverride ??
        () async =>
            helperStates ??
            [
              {
                'id': 'claude',
                'name': 'Claude Code',
                'installed': true,
                'signed_in': true,
                'local': false,
              },
            ],
    askOverride: (id, prompt, web) async {
      asked.add((id, prompt, web));
      if (askGate != null) await askGate.future;
      return askAnswer ?? (web ? askWebAnswer : askSuggestAnswer);
    },
  );
  final services = PriceServices(
    search: search,
    background: BackgroundControl(run: systemctl.call, systemctl: 'fake-systemctl'),
    store: store,
    core: core,
    trust: shopTrust,
    copyText: copied.add,
    settings: settingsStore,
    readLook: readLook ?? () async => look,
    openUrl: opened.add,
    openAiSettings: () async {
      opened.add('maprisma-settings --page ai');
      return true;
    },
    now: () => testNow,
  );
  if (demo) await tester.runAsync(() => addDemo(services, pages));
  // never the real desktop: a private COSMIC home (no Maprisma Tiling, no Hyprland) and no hyprctl
  await tester.pumpWidget(
    PriceWatchApp(
      key: UniqueKey(),
      services: services,
      look: look,
      relook: null,
      screenshots: '${dir.path}/shots',
      window: window,
      windowEnvironment: windowEnvironment ?? privateDesktop(dir, 'COSMIC'),
      windowProcessRunner: windowProcessRunner ?? FakeProcessRunner(),
    ),
  );
  await settle(tester);
  return TestWindow(services, dir, pages, opened, systemctl, copied, transport, gated, asked);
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

/// Ask AI's page: the sidebar's Ask AI leads to the field "What would you like to watch?", whose
/// clock menu lists the earlier searches ([session]) and the page with all of them.
Future<void> openAskPage(WidgetTester tester, {int? session}) async {
  await tester.tap(find.byKey(const ValueKey('nav-ask')));
  await settle(tester);
  await tester.tap(find.byKey(const ValueKey('quick-history')));
  await settle(tester);
  await tester.tap(find.byKey(ValueKey(session == null ? 'quick-history-ask-page' : 'quick-history-$session')));
  await settle(tester);
}

/// A private desktop environment under [dir] (never the real config): [desktop] as
/// XDG_CURRENT_DESKTOP, its own XDG folders, optionally a kwinrc; FLUTTER_TEST unless [live]
/// (then a Hyprland place keeper is active).
Map<String, String> privateDesktop(Directory dir, String desktop, {String? kwinrc, bool live = false}) {
  final home = '${dir.path}/desktop-$desktop';
  final env = {
    'HOME': home,
    'XDG_CONFIG_HOME': '$home/.config',
    'XDG_DATA_HOME': '$home/.local/share',
    'XDG_STATE_HOME': '$home/.local/state',
    'XDG_CURRENT_DESKTOP': desktop,
    if (!live) 'FLUTTER_TEST': 'true',
  };
  Directory(env['XDG_CONFIG_HOME']!).createSync(recursive: true);
  Directory(env['XDG_DATA_HOME']!).createSync(recursive: true);
  if (kwinrc != null) File('${env['XDG_CONFIG_HOME']}/kwinrc').writeAsStringSync(kwinrc);
  return env;
}
