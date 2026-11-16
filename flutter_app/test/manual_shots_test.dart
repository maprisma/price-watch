// The pictures of the user manual (docs/manual/manual.html; docs/manual/shots.sh runs this in
// every language): one window at 1280×860 in the dark look, demo data on fictitious *.example
// shops (fake transport, fake AI helper, temp folders, no network). MAPRISMA_SHOTS=<dir> saves
// the pictures, MAPRISMA_SHOT_LANG=<code> picks the window's language; without MAPRISMA_SHOTS it
// only checks that every state the manual shows draws.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide TestWindow;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';

import 'helpers.dart';
import 'page_shots.dart';

const gtin = '4006381333931';
const paypal = ['http://purl.org/goodrelations/v1#PayPal'];

/// The prompts of the manual, in the window's language (each reads as a product's name with
/// PayPal and a delivery time, or as a wish).
const namePrompt = {
  'en': 'Cordoba C9 Crossover with PayPal within 3 days',
  'de': 'Cordoba C9 Crossover mit PayPal innerhalb von 3 Tagen',
  'fr': 'Cordoba C9 Crossover avec PayPal livraison sous 3 jours',
  'es': 'Cordoba C9 Crossover con PayPal entrega en 3 días',
  'it': 'Cordoba C9 Crossover con PayPal consegna entro 3 giorni',
  'pt': 'Cordoba C9 Crossover com PayPal em até 3 dias',
  'nl': 'Cordoba C9 Crossover met PayPal binnen 3 dagen',
  'pl': 'Cordoba C9 Crossover z PayPal w ciągu 3 dni',
};
const wishPrompt = {
  'en': 'a good nylon string guitar under 1100 €',
  'de': 'eine gute Konzertgitarre unter 1100 €',
  'fr': 'une bonne guitare classique moins de 1100 €',
  'es': 'una buena guitarra clásica por menos de 1100 €',
  'it': 'una buona chitarra classica a meno di 1100 €',
  'pt': 'uma boa guitarra clássica abaixo de 1100 €',
  'nl': 'een goede klassieke gitaar onder 1100 €',
  'pl': 'dobra gitara klasyczna poniżej 1100 €',
};

String itemList(List<String> urls) =>
    '<html><head><script type="application/ld+json">${jsonEncode({
      '@context': 'https://schema.org',
      '@type': 'ItemList',
      'itemListElement': [
        for (final (i, u) in urls.indexed) {'@type': 'ListItem', 'position': i + 1, 'url': u},
      ],
    })}</script></head><body></body></html>';

/// A strings product page (JSON-LD, shipping to Germany).
String stringsPage(String name, {String mpn = '540J', String price = '12.90'}) => productPage(name, mpn: mpn, price: price, shipping: '3.90', payment: paypal, days: 3);

/// The demo: shops on *.example only. Three vendor lists, four watches (one with a drop between
/// its two checks, one paused, one without product pages for Find shops); the default parameter
/// set searches "My shops" for a quick watch.
Future<({int guitar, int strings, int stringsList, int guitarList})> manualDemo(TestWindow w) async {
  final store = w.store, core = w.services.core;
  w.pages.addAll({
    // Quick watch: two shops with their own search pages carry the Cordoba C9 Crossover
    'https://qa.example/s?q=Cordoba+C9+Crossover': Canned(200, body: itemList(['https://qa.example/p/cordoba-c9-crossover-natural'])),
    'https://qa.example/s?q=$gtin': Canned(200, body: itemList(['https://qa.example/p/cordoba-c9-crossover-natural'])),
    'https://qa.example/p/cordoba-c9-crossover-natural': Canned(
      200,
      body: productPage('Cordoba C9 Crossover Natural', gtin: gtin, mpn: 'C9 Crossover', price: '899.00', payment: paypal, days: 2),
    ),
    'https://qb.example/s?q=Cordoba+C9+Crossover': Canned(200, body: itemList(['https://qb.example/p/cordoba-c9-crossover'])),
    'https://qb.example/p/cordoba-c9-crossover': Canned(
      200,
      body: productPage('Cordoba C9 Crossover', mpn: 'C9 Crossover', price: '879.00', days: 5),
    ),
    // Find shops: one shop has the strings, one only without the variant, one forbids its search
    'https://s1.example/search?q=Savarez+540J+High+tension': Canned(200, body: '<html><body><a href="/p/savarez-540j-high">Savarez Alliance 540J High tension</a></body></html>'),
    'https://s1.example/p/savarez-540j-high': Canned(200, body: stringsPage('Savarez Alliance 540J High tension')),
    'https://s2.example/suche?text=Savarez+540J+High+tension': Canned(200, body: '<html><body><a href="/saiten/savarez-540j">Savarez 540J</a></body></html>'),
    'https://s2.example/saiten/savarez-540j': Canned(200, body: stringsPage('Savarez 540J classical guitar strings', price: '11.50')),
    'https://s3.example/robots.txt': Canned(200, body: 'User-agent: *\nDisallow: /search\n'),
  });

  final mine = store.addVendorList('My shops', mode: 'only');
  store.addVendor(mine.id, Vendor(name: 'Gitarrenwelt', domains: ['qa.example'], searchUrl: 'https://qa.example/s?q={q}'));
  store.addVendor(mine.id, Vendor(name: 'Saitenklang', domains: ['qb.example'], searchUrl: 'https://qb.example/s?q={q}'));
  final set = store.defaultParamSet();
  store.updateParamSet(ParamSet(id: set.id, name: set.name, isDefault: true, areaId: 1, vendorListId: mine.id));
  store.addParamSet(ParamSet(name: 'Quick look', periodDays: 7, intervalMinutes: 180, maxDeliveryDays: 3, paymentMethods: ['paypal']));

  final guitars = store.addVendorList('Guitar shops');
  store.addVendor(guitars.id, Vendor(name: 'Musikhaus Beispiel', domains: ['shop.example'], note: 'Ordered here before: fast delivery.'));
  store.addVendor(guitars.id, Vendor(name: 'Laden Beispiel', domains: ['laden.example']));
  store.addVendor(guitars.id, Vendor(name: 'Marktplatz Beispiel', domains: ['marketplace.example'], linkOnly: true, searchUrl: 'https://marketplace.example/find?k={q}'));

  final stringsList = store.addVendorList('String shops', mode: 'only');
  store.addVendor(stringsList.id, Vendor(name: 'Saitenhaus', domains: ['s1.example'], searchUrl: 'https://s1.example/search?q={q}'));
  store.addVendor(stringsList.id, Vendor(name: 'Gitarrenladen', domains: ['s2.example'], searchUrl: 'https://s2.example/suche?text={q}'));
  store.addVendor(stringsList.id, Vendor(name: 'Musik Drei', domains: ['s3.example'], searchUrl: 'https://s3.example/search?q={q}'));
  store.addVendor(stringsList.id, Vendor(name: 'Marktplatz Beispiel', domains: ['marketplace.example'], linkOnly: true, searchUrl: 'https://marketplace.example/find?k={q}'));

  final guitar = store.addWatch(
    Watch(
      title: 'Yamaha CG182C classical guitar',
      areaId: 2,
      seedUrls: ['https://shop.example/p/cg182c', 'https://laden.example/4p', 'https://blocked.example/p'],
      intervalMinutes: 360,
      maxDeliveryDays: 5,
      paymentMethods: ['paypal'],
      vendorListId: guitars.id,
      createdAt: DateTime(2026, 11, 5),
    ),
    now: DateTime(2026, 11, 5),
  );
  final capo = store.addWatch(
    Watch(title: 'Capo deluxe', areaId: 1, seedUrls: ['https://capo.example/p'], periodDays: 14, paused: true, createdAt: DateTime(2026, 11, 10)),
    now: DateTime(2026, 11, 10),
  );
  final strings = store.addWatch(
    Watch(title: 'Savarez Alliance strings', model: '540J', variant: 'High tension', areaId: 1, vendorListId: stringsList.id, dropRule: const DropRule.percent(10), createdAt: DateTime(2026, 11, 14)),
    now: DateTime(2026, 11, 14),
  );
  await core.check(guitar.id);
  // the second check: Musikhaus Beispiel is €50 cheaper
  w.pages['https://shop.example/p/cg182c'] = Canned(200, body: fixture('jsonld_graph.html'));
  await core.check(guitar.id);
  await core.check(capo.id);
  return (guitar: guitar.id, strings: strings.id, stringsList: stringsList.id, guitarList: guitars.id);
}

/// Lets the prompt's work, Find shops and the checks after them finish.
Future<void> allDone(WidgetTester tester, TestWindow w) async {
  final model = w.state(tester).model;
  for (var i = 0; i < 400; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
    final background = model.services.quick.background.values.toList();
    if (!model.quickRunning && model.checking.isEmpty && model.findJob == null && model.services.search?.job == null && w.services.finder?.job == null && !model.busy) {
      await tester.runAsync(() => Future.wait(background).timeout(const Duration(seconds: 5), onTimeout: () => const []));
      break;
    }
  }
  await settle(tester);
}

Future<void> prompt(WidgetTester tester, TestWindow w, String text) async {
  await tester.enterText(find.byKey(const ValueKey('quick-field')), text);
  await tester.pump();
  await tester.testTextInput.receiveAction(TextInputAction.go);
  await tester.pump();
  await allDone(tester, w);
}

/// A few frames while the gated pages wait (a search in progress).
Future<void> someFrames(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void setWebSearch(TestWindow w, bool on) => File('${w.dir.path}/config/maprisma-ai/settings.json').writeAsStringSync(jsonEncode({'helper': 'claude', 'web_search': on}));

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await settle(tester);
}

/// The window's interface font in the pictures: Liberation Sans (the test fonts' Roboto has no
/// arrow "→", and the test has no font fallback); without MAPRISMA_SHOTS it isn't loaded and the
/// test font draws.
const shotFamily = 'Liberation Sans';

Future<void> loadUiFont() async {
  if (shotsDir == null) return;
  final loader = FontLoader(shotFamily);
  var any = false;
  for (final f in ['Regular', 'Bold']) {
    final file = File('/usr/share/fonts/liberation/LiberationSans-$f.ttf');
    if (!file.existsSync()) continue;
    any = true;
    loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  if (any) await loader.load();
}

/// What the fake AI helper answers with web search: three guitars on *.example shops.
final askAnswer = jsonEncode({
  'products': [
    {
      'title': 'Yamaha C40 II',
      'brand': 'Yamaha',
      'model': 'C40II',
      'gtin': '4006381333931',
      'condition': 'new',
      'offers': [
        {'shop': 'Gitarren', 'url': 'https://gitarren.example/p/c40'},
        {'shop': 'Musik', 'url': 'https://musik.example/yamaha-c40ii'},
        {'shop': 'Other', 'url': 'https://other.example/p/1'},
      ],
    },
    {
      'title': 'Cordoba C10 Crossover',
      'brand': 'Cordoba',
      'model': 'C10',
      'offers': [
        {'url': 'https://gitarren.example/p/cordoba-c10'},
        {'url': 'https://us.example/cordoba-c10'},
      ],
    },
    {
      'title': 'Alhambra 4P',
      'brand': 'Alhambra',
      'model': '4P',
      'offers': [
        {'url': 'https://variants.example/alhambra'},
        {'url': 'https://musik.example/alhambra-4p'},
      ],
    },
  ],
});

void main() {
  setUpAll(() async {
    await loadShotFonts();
    await loadUiFont();
  });

  testWidgets('manual: every page and state the manual shows', (tester) async {
    final lang = Platform.environment['MAPRISMA_SHOT_LANG'] ?? 'en';
    // Without MAPRISMA_SHOTS the test font draws every letter as a wide box, so longer
    // translations overflow where real fonts fit (shots.sh always draws with real fonts).
    final reported = FlutterError.onError;
    if (shotsDir == null && lang != 'en') {
      FlutterError.onError = (d) {
        if (!d.exceptionAsString().contains('overflowed')) reported?.call(d);
      };
    }
    try {
      await manualShots(tester, lang);
    } finally {
      FlutterError.onError = reported;
    }
    configureLanguage('en');
  });
}

/// Opens every page and state the manual shows, saving its pictures (see main).
Future<void> manualShots(WidgetTester tester, String lang) async {
  // the app takes the language from its settings when it starts (openWindow's 'en' is only
  // the default before that)
  final w = await openWindow(
    tester,
    look: {
      ...darkLook,
      'fonts': {'ui': shotFamily},
    },
    size: const Size(1280, 860),
    demo: false,
    trust: true,
    webSearch: false,
    askAnswer: askAnswer,
    settings: {'language': lang, 'appearance': 'dark'},
  );
  final model = w.state(tester).model;
  expect(currentLanguage, lang);

  // the first start: the field in the middle
  expect(find.byKey(const ValueKey('no-watches')), findsOneWidget);
  await saveShot(tester, 'first-start');

  final demo = (await tester.runAsync(() => manualDemo(w)))!;
  model.reload();
  await settle(tester);

  // the watches and the selected watch's shops (a drop on Musikhaus Beispiel)
  await tap(tester, find.byKey(ValueKey('watch-${demo.guitar}')));
  expect(find.byKey(ValueKey('unread-${demo.guitar}')), findsOneWidget);
  await saveShot(tester, 'watches');

  // Quick watch: a product's name with its wishes → the Ready card with its chips
  await prompt(tester, w, namePrompt[lang] ?? namePrompt['en']!);
  expect(find.byKey(const ValueKey('quick-ready')), findsOneWidget);
  expect(find.byKey(const ValueKey('chip-x-payment')), findsOneWidget);
  expect(find.byKey(const ValueKey('chip-x-delivery')), findsOneWidget);
  await saveShot(tester, 'quick');
  // Enter on the same words: the watch, selected, with the prompt's chips in its header
  await tester.showKeyboard(find.byKey(const ValueKey('quick-field')));
  await tester.testTextInput.receiveAction(TextInputAction.go);
  await tester.pump();
  await allDone(tester, w);
  final cordoba = w.store.watches().last;
  expect(cordoba.title, 'Cordoba C9 Crossover');
  expect(find.byKey(const ValueKey('quick-created')), findsOneWidget);
  expect(find.byKey(ValueKey('watch-chips-${cordoba.id}')), findsOneWidget);
  await saveShot(tester, 'quick-watching');
  await tap(tester, find.byKey(const ValueKey('quick-created-close')));
  await tap(tester, find.byKey(const ValueKey('quick-close')));

  // a wish, with the AI's web search on: ranked products, each with Watch
  setWebSearch(w, true);
  await prompt(tester, w, wishPrompt[lang] ?? wishPrompt['en']!);
  expect(find.byKey(const ValueKey('quick-wish-0')), findsOneWidget);
  await saveShot(tester, 'quick-wish');
  await tap(tester, find.byKey(const ValueKey('quick-close')));
  await tester.enterText(find.byKey(const ValueKey('quick-field')), '');
  FocusManager.instance.primaryFocus?.unfocus();
  await settle(tester);
  setWebSearch(w, false);

  // the whole parameter dialog of a watch
  await tap(tester, find.byKey(ValueKey('watch-params-${demo.guitar}')));
  expect(find.byKey(const ValueKey('watch-save')), findsOneWidget);
  await saveShot(tester, 'watch-dialog');
  await key(tester, LogicalKeyboardKey.escape);
  expect(find.byKey(const ValueKey('watch-save')), findsNothing);

  // Find shops: a watch without product pages
  await tap(tester, find.byKey(ValueKey('watch-${demo.strings}')));
  expect(find.byKey(const ValueKey('find-shops-view')), findsOneWidget);
  await saveShot(tester, 'find-shops');
  final gate = Completer<void>();
  w.gated.gate = gate;
  await tester.tap(find.byKey(const ValueKey('find-shops')));
  await someFrames(tester);
  expect(find.byKey(const ValueKey('finding')), findsOneWidget);
  await saveShot(tester, 'find-searching');
  w.gated.gate = null;
  gate.complete();
  await allDone(tester, w);
  expect(w.store.watch(demo.strings)!.seedUrls, ['https://s1.example/p/savarez-540j-high']);
  expect(find.byKey(const ValueKey('offered-https://s2.example/saiten/savarez-540j')), findsOneWidget);
  await saveShot(tester, 'find-results');

  // Ask AI's page: the wish's search, its products with Define watch
  final session = w.store.searchSessions().first.id;
  await openAskPage(tester, session: session);
  expect(find.byKey(ValueKey('ask-session-$session')), findsOneWidget);
  await saveShot(tester, 'ask');
  await tap(tester, find.byKey(const ValueKey('ask-back')));
  await openAskPage(tester);
  expect(find.byKey(const ValueKey('ask-prompt')), findsOneWidget);
  await saveShot(tester, 'ask-prompt');

  // Runs: the batch with the drop, opened
  await tap(tester, find.byKey(const ValueKey('nav-runs')));
  await tap(tester, find.byKey(ValueKey('batch-${w.store.batches().firstWhere((b) => b.drops > 0).id}')));
  await saveShot(tester, 'runs');

  // Vendor lists: the overview and one list
  await tap(tester, find.byKey(const ValueKey('nav-vendorLists')));
  await saveShot(tester, 'vendor-lists');
  await tap(tester, find.byKey(ValueKey('nav-list-${demo.guitarList}')));
  await saveShot(tester, 'vendor-list');

  // Shops: their evidence (a warning someone attached, a note)
  final laden = w.store.shopByKey('laden.example')!;
  w.store.setShopNotes(laden.id, 'Phoned them on Monday: nobody answered.');
  final us = w.store.shopByKey('us.example')!;
  w.store.addWarning(ShopWarning(shopId: us.id, source: 'Example Consumer Watch', url: 'https://consumer-watch.example/warnings/us-example', date: DateTime(2026, 11, 2)));
  model.reload();
  await settle(tester);
  await tap(tester, find.byKey(const ValueKey('nav-shops')));
  await saveShot(tester, 'shops');
  await tap(tester, find.byKey(ValueKey('shop-row-${laden.id}')));
  await saveShot(tester, 'shop-evidence');
  await tap(tester, find.byKey(const ValueKey('shop-back')));

  // Areas and the default parameters
  await tap(tester, find.byKey(const ValueKey('nav-areas')));
  await saveShot(tester, 'areas');
  await tap(tester, find.byKey(const ValueKey('nav-params')));
  await saveShot(tester, 'params');

  // Shop tests of an area: the schedule and the built-in shops, then a test running
  final germany = model.areas.first;
  await tap(tester, find.byKey(ValueKey('nav-tests-${germany.id}')));
  expect(find.byKey(const ValueKey('shop-test-schedule')), findsOneWidget);
  await saveShot(tester, 'shop-tests');
  final shops = (model.shopList(germany.id)!['shops'] as List).cast<Map<String, Object?>>();
  model.shopTests[germany.id] = (done: 5, total: shops.length, shop: shops[5]['name'] as String, cancel: ShopRefreshCancel());
  model.notifyListeners();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.byKey(const ValueKey('shop-test-now')), findsOneWidget);
  await saveShot(tester, 'shop-tests-testing');
  model.shopTests.remove(germany.id);
  model.notifyListeners();
  await settle(tester);

  // Settings: the window's part, then the checks in the background
  w.systemctl.enabled = true;
  await tap(tester, find.byKey(const ValueKey('nav-settings')));
  await saveShot(tester, 'settings');
  await tester.ensureVisible(find.byKey(const ValueKey('settings-bar-icon')));
  await settle(tester);
  await saveShot(tester, 'settings-checks');

  expect(tester.takeException(), isNull);
}
