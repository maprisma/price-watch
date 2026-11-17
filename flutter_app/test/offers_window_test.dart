// The field's search in the window (simple first; fake DuckDuckGo page and shops, no network):
// Enter → the web search's cards at once → prices card by card with hints → select → Watch
// selected (the first check reads the picked pages again); Find more offers on a watch; DuckDuckGo
// refusing → the browser search; Ctrl+K, / and Esc; the field alone when there are no watches;
// Settings › Web search (Brave key, the area). Screenshots with MAPRISMA_SHOTS.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide TestWindow;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';

import 'package:maprisma_price_watch/services.dart';
import 'package:maprisma_price_watch/watch_dialog.dart';

import 'helpers.dart';
import 'page_shots.dart';

const a = 'https://qa.example/p/cordoba-c9-crossover-natural', b = 'https://qb.example/p/cordoba-c9-crossover', gig = 'https://qb.example/p/cordoba-c9-gigbag';

String ddgResults(List<(String, String, String)> results) => [
  for (final (title, url, snippet) in results) '<div class="result"><a class="result__a" href="$url">$title</a><a class="result__snippet">$snippet</a></div>',
].join();

/// DuckDuckGo's page for the Cordoba C9 Crossover (Germany) and the three shop pages it lists.
Future<void> webShops(WidgetTester tester, TestWindow w, {bool ddg = true}) async {
  w.state(tester).model.setDefaultArea(1);
  w.pages.addAll({
    ddgAddress('Cordoba C9 Crossover', defaultAreas.first): ddg
        ? Canned(200, body: ddgResults([
            ('Cordoba C9 Crossover Natural – Gitarrenwelt', a, 'Solid cedar top.'),
            ('Cordoba C9 Crossover – Saitenklang', b, 'Nylon string crossover guitar.'),
            ('Cordoba C9 Gigbag – Saitenklang', gig, 'Padded bag.'),
            ('Cordoba Guitars – Encyclopedia', 'https://de.wikipedia.org/wiki/Cordoba', 'A guitar maker.'),
          ]))
        : Canned(202, body: 'anomaly'),
    a: Canned(200, body: productPage('Cordoba C9 Crossover Natural', price: '899.00', days: 2)),
    b: Canned(200, body: productPage('Cordoba C9 Crossover', price: '879.00', shipping: null)),
    gig: Canned(200, body: productPage('Cordoba C9 Gigbag', price: '59.00')),
  });
  await settle(tester);
}

/// Lets the search, its price reading and the checks finish.
Future<void> done(WidgetTester tester, TestWindow w) async {
  final model = w.state(tester).model;
  for (var i = 0; i < 400; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
    if (!model.busy) break;
  }
  await settle(tester);
}

Future<void> search(WidgetTester tester, TestWindow w, String text) async {
  await tester.enterText(find.byKey(const ValueKey('quick-field')), text);
  await tester.pump();
  await tester.testTextInput.receiveAction(TextInputAction.go);
  await tester.pump();
  await done(tester, w);
}

Future<void> tapOn(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await settle(tester);
}

void main() {
  setUpAll(loadShotFonts);

  for (final (name, look) in [('dark', darkLook), ('light', lightLook)]) {
    testWidgets('the field → cards with prices and hints → select → Watch selected ($name)', (tester) async {
      final w = await openWindow(tester, look: look, webSearch: false);
      await webShops(tester, w);
      await search(tester, w, 'Cordoba C9 Crossover mit PayPal');
      expect(find.byKey(const ValueKey('offers-results')), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-x-payment')), findsOneWidget);
      expect(find.textContaining('€899.00 delivered'), findsOneWidget);
      expect(find.textContaining('+ shipping unknown'), findsOneWidget);
      expect(find.byKey(const ValueKey('offer-hint-accessory-$gig')), findsOneWidget);
      expect(find.byKey(const ValueKey('offers-others')), findsOneWidget);
      // nothing is ticked for the user
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('offers-watch'))).onPressed, isNull);
      await saveShot(tester, '$name-33-offers');
      await tapOn(tester, find.byKey(const ValueKey('offer-pick-$a')));
      await tapOn(tester, find.byKey(const ValueKey('offer-pick-$b')));
      expect(find.text('Watch 2 selected pages'), findsOneWidget);
      final before = w.transport.urls.length;
      await tapOn(tester, find.byKey(const ValueKey('offers-watch')));
      await done(tester, w);
      final watch = w.store.watches().last;
      expect(watch.title, 'Cordoba C9 Crossover');
      expect(watch.seedUrls.toSet(), {a, b});
      expect(watch.paymentMethods, ['paypal']);
      expect(w.transport.urls.where((u) => u == a || u == b).length, greaterThan(before - before + 2), reason: 'the first check reads the picked pages again');
      expect(w.store.bestPrice(watch.id)?.minor, 87900);
      expect(find.byKey(const ValueKey('offers-results')), findsNothing);
      expect(w.state(tester).model.selected, watch.id);
    });
  }

  testWidgets('Find more offers: the watch’s pages marked, a picked one added and checked', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    await webShops(tester, w);
    final model = w.state(tester).model;
    final id = w.store.addWatch(Watch(title: 'Cordoba C9 Crossover', areaId: 1, seedUrls: [a])).id;
    model.reload();
    model.select(id);
    await settle(tester);
    await tapOn(tester, find.byKey(const ValueKey('header-find-more')));
    await done(tester, w);
    expect(find.textContaining('More offers for'), findsOneWidget);
    expect(find.text('In this watch'), findsOneWidget);
    await tapOn(tester, find.byKey(const ValueKey('offer-pick-$b')));
    expect(find.text('Add 1 page to this watch'), findsOneWidget);
    await tapOn(tester, find.byKey(const ValueKey('offers-watch')));
    await done(tester, w);
    expect(w.store.watch(id)!.seedUrls, [a, b]);
  });

  testWidgets('a watch without pages: Find offers and the paste field', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    await webShops(tester, w);
    final model = w.state(tester).model;
    final id = w.store.addWatch(Watch(title: 'Cordoba C9 Crossover', areaId: 1)).id;
    model.reload();
    model.select(id);
    await settle(tester);
    expect(find.byKey(const ValueKey('no-pages-view')), findsOneWidget);
    await tapOn(tester, find.byKey(const ValueKey('find-offers')));
    await done(tester, w);
    expect(find.byKey(const ValueKey('offers-results')), findsOneWidget);
    expect(model.offerSearch!.watchId, id);
  });

  testWidgets('DuckDuckGo refuses: no results, the browser search; nothing searched by itself', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    await webShops(tester, w, ddg: false);
    await search(tester, w, 'Cordoba C9 Crossover');
    expect(find.byKey(const ValueKey('offers-empty')), findsOneWidget);
    await tapOn(tester, find.byKey(const ValueKey('offers-browser')));
    expect(w.opened.last, startsWith('https://duckduckgo.com/?q=Cordoba+C9+Crossover'));
    await saveShot(tester, 'dark-34-offers-none');
  });

  testWidgets('Ctrl+K, / and the sidebar’s Ask AI focus the field; --focus-prompt too; Esc closes the results', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    FocusNode field() => tester.widget<TextField>(find.byKey(const ValueKey('quick-field'))).focusNode!;
    expect(field().hasFocus, isFalse);
    await key(tester, LogicalKeyboardKey.keyK, ctrl: true);
    expect(field().hasFocus, isTrue);
    field().unfocus();
    await settle(tester);
    await key(tester, LogicalKeyboardKey.slash, character: '/');
    expect(field().hasFocus, isTrue);
    field().unfocus();
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('nav-ask')));
    await settle(tester);
    expect(find.byKey(const ValueKey('watches-page')), findsOneWidget);
    expect(field().hasFocus, isTrue);
    field().unfocus();
    w.state(tester).openWords(['--focus-prompt']);
    await settle(tester);
    expect(field().hasFocus, isTrue);
    await webShops(tester, w);
    await search(tester, w, 'Cordoba C9 Crossover');
    expect(find.byKey(const ValueKey('offers-results')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('offers-results')), findsNothing);
    expect(w.state(tester).model.offerSearch, isNull);
  });

  testWidgets('no watches: the field in the middle; a pasted page is one card, watched from there', (tester) async {
    final w = await openWindow(tester, demo: false, webSearch: false);
    expect(find.descendant(of: find.byKey(const ValueKey('no-watches')), matching: find.byKey(const ValueKey('quick-field'))), findsOneWidget);
    await webShops(tester, w);
    await search(tester, w, a);
    expect(find.byKey(const ValueKey('offer-$a')), findsOneWidget);
    await tapOn(tester, find.byKey(const ValueKey('offers-watch')));
    await done(tester, w);
    expect(w.store.watches().single.seedUrls, [a]);
    expect(find.byKey(const ValueKey('no-watches')), findsNothing);
  });

  testWidgets('Settings › Web search: engines switched on and off, keys kept private and checked, help with links, the area', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    final model = w.state(tester).model;
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    expect(model.engines.asked, ['duckduckgo'], reason: 'DuckDuckGo on; Brave on but without a key; no key comes with the app');
    expect(find.text('Switched on, but its key is missing'), findsOneWidget);
    // Brave: a wrong key is refused, a right one saved privately
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-brave-edit')));
    await tester.enterText(find.byKey(const ValueKey('engine-field-$braveKeyMeta')), 'short');
    await tester.tap(find.byKey(const ValueKey('engine-save')));
    await settle(tester);
    expect(model.engines.braveKey, '');
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-brave-edit')));
    await tester.enterText(find.byKey(const ValueKey('engine-field-$braveKeyMeta')), 'BSA0123456789abcdefXYZ');
    await tester.tap(find.byKey(const ValueKey('engine-save')));
    await settle(tester);
    expect(w.store.meta(braveKeyMeta), 'BSA0123456789abcdefXYZ');
    expect(w.services.settings.read().values.whereType<String>().any((v) => v.contains('BSA0')), isFalse);
    expect(find.text('Saved, ending in fXYZ'), findsOneWidget);
    // Google: key and ID; a saved key switches it on; an empty key field keeps the saved key
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-google-edit')));
    await tester.enterText(find.byKey(const ValueKey('engine-field-$googleKeyMeta')), 'AIzaSyA-0123456789abcdefghij');
    await tester.enterText(find.byKey(const ValueKey('engine-field-$googleCxMeta')), 'abc123:xyz');
    await tester.tap(find.byKey(const ValueKey('engine-save')));
    await settle(tester);
    expect(model.engines.asked, ['duckduckgo', 'brave', 'google']);
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-google-edit')));
    expect(tester.widget<TextField>(find.byKey(const ValueKey('engine-field-$googleKeyMeta'))).controller!.text, '', reason: 'a saved key is never shown');
    await tester.enterText(find.byKey(const ValueKey('engine-field-$googleCxMeta')), 'def456:uvw');
    await tester.tap(find.byKey(const ValueKey('engine-save')));
    await settle(tester);
    expect((model.engines.googleKey, model.engines.googleCx), ('AIzaSyA-0123456789abcdefghij', 'def456:uvw'));
    // Google with only one of its fields: refused, said what is missing
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-google-edit')));
    await tester.tap(find.byKey(const ValueKey('engine-remove')));
    await settle(tester);
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-google-edit')));
    await tester.enterText(find.byKey(const ValueKey('engine-field-$googleCxMeta')), 'abc123:xyz');
    await tester.tap(find.byKey(const ValueKey('engine-save')));
    await settle(tester);
    expect(find.text('API key is missing.'), findsOneWidget);
    expect(model.engines.googleCx, '');
    // a SearXNG server in the home network: refused at Save, said why
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-searxng-edit')));
    await tester.enterText(find.byKey(const ValueKey('engine-field-$searxngMeta')), 'https://192.168.1.5');
    await tester.tap(find.byKey(const ValueKey('engine-save')));
    await settle(tester);
    expect(find.textContaining('Price Watch reads only public addresses'), findsOneWidget);
    expect(model.engines.searxngUrl, '');
    // SearXNG: only an https address without a query
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-searxng-edit')));
    await tester.enterText(find.byKey(const ValueKey('engine-field-$searxngMeta')), 'http://searx.example');
    await tester.tap(find.byKey(const ValueKey('engine-save')));
    await settle(tester);
    expect(model.engines.searxngUrl, '');
    // switched off; Remove takes the key and switches it off
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-duckduckgo')));
    expect(model.engines.asked, ['brave']);
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-brave-edit')));
    await tester.tap(find.byKey(const ValueKey('engine-remove')));
    await settle(tester);
    expect((model.engines.braveKey, model.engines.isOn('brave')), ('', false));
    expect(model.engines.asked, isEmpty);
    // the help: numbered steps and the pages to open
    await tapOn(tester, find.byKey(const ValueKey('settings-engine-google-help')));
    expect(find.textContaining('Google may no longer offer this to new projects'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('engine-link-$googleKeyPage')));
    await settle(tester);
    expect(w.opened, contains(googleKeyPage));
    await tester.tap(find.text('Close'));
    await settle(tester);
    model.setDefaultArea(3);
    expect(model.defaultSet.areaId, 3);
  });

  group('Antigravity round 1', () {
    testWidgets('H3: hiding the window, leaving the page or disposing the model stops the search', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      final gate = Completer<void>();
      w.gated.gate = gate;
      await tester.enterText(find.byKey(const ValueKey('quick-field')), 'Cordoba C9 Crossover');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      for (var i = 0; i < 20 && (model.offerSearch?.reading.isEmpty ?? true); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump();
      }
      final s = model.offerSearch!;
      expect(s.reading, isNotEmpty);
      expect(model.busy, isFalse, reason: 'a search is no work the close button must keep running');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(model.offerSearch, isNull);
      expect(s.budget.cancelled, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      w.gated.gate = null;
      gate.complete();
      await done(tester, w);
      // another page: the search stops too
      await search(tester, w, 'Cordoba C9 Crossover');
      expect(model.offerSearch, isNotNull);
      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await settle(tester);
      expect(model.offerSearch, isNull);
      // a model disposed with a search running leaves no timer behind
      final other = PriceModel(w.services);
      unawaited(other.searchOffers('Cordoba C9 Crossover'));
      other.dispose();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    });

    testWidgets('M8: two pages of one shop (www. and without) are never read at once', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      w.state(tester).model.setDefaultArea(1);
      w.pages.addAll({
        ddgAddress('Cordoba C9 Crossover', defaultAreas.first): Canned(200, body: ddgResults([
          ('Cordoba C9 – A', 'https://www.qa.example/p/1', ''),
          ('Cordoba C9 – A too', 'https://qa.example/p/2', ''),
        ])),
        'https://www.qa.example/p/1': Canned(200, body: productPage('Cordoba C9 Crossover', price: '899.00')),
        'https://qa.example/p/2': Canned(200, body: productPage('Cordoba C9 Crossover', price: '889.00')),
      });
      final model = w.state(tester).model;
      final gate = Completer<void>();
      w.gated.gate = gate;
      await tester.enterText(find.byKey(const ValueKey('quick-field')), 'Cordoba C9 Crossover');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      for (var i = 0; i < 40 && (model.offerSearch?.reading.isEmpty ?? true); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump();
      }
      expect(model.offerSearch!.reading.length, 1);
      expect(model.offerSearch!.pending.length, 1);
      w.gated.gate = null;
      gate.complete();
      await done(tester, w);
      expect(model.offerSearch!.previews.length, 2);
    });

    testWidgets('M5: another area on the results: prices read again, the target converted', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      w.pages[ddgAddress('Cordoba C9 Crossover', model.areas.firstWhere((a) => a.currency == 'USD'))] = w.pages[ddgAddress('Cordoba C9 Crossover', defaultAreas.first)]!;
      await search(tester, w, 'Cordoba C9 Crossover benachrichtige mich unter 700 €');
      final r = model.offerSearch!.result!.quick;
      expect(r.draft.dropRule.kind, 'below');
      final before = w.transport.urls.where((u) => u == a).length;
      final usd = model.areas.firstWhere((x) => x.currency == 'USD');
      model.setOfferChip('area', usd.id);
      await done(tester, w);
      final now = model.offerSearch!.result!.quick;
      expect(now.area.currency, 'USD');
      expect(now.draft.dropRule.value, isNot(70000), reason: 'converted to USD');
      expect(w.transport.urls.where((u) => u == a).length, before + 1, reason: 'read again for America');
    });

    testWidgets('M7/M9: the dialog raises the page limit; About names the search services; no dead controls', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      final model = w.state(tester).model;
      final id = w.store.addWatch(Watch(title: 'Many', areaId: 1, sellerLimit: 2)).id;
      model.reload();
      final ctx = tester.element(find.byKey(const ValueKey('watches-page')));
      unawaited(showWatchDialog(ctx, model, watch: w.store.watch(id)));
      await settle(tester);
      await tester.enterText(find.byKey(const ValueKey('watch-urls')), [for (var i = 0; i < 5; i++) 'https://s$i.example/p'].join('\n'));
      await tapOn(tester, find.byKey(const ValueKey('watch-save')));
      expect(w.store.watch(id)!.sellerLimit, 5);
      // About › Your data
      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await settle(tester);
      expect(find.textContaining('DuckDuckGo', findRichText: true), findsWidgets);
      expect(find.textContaining('Brave Search'), findsWidgets);
      // the results' chips have no ⚙ (no watch yet); the vendor editor no unused country field
      await tester.tap(find.byKey(const ValueKey('nav-watches')));
      await settle(tester);
      await webShops(tester, w);
      await search(tester, w, 'Cordoba C9 Crossover mit PayPal');
      expect(find.descendant(of: find.byKey(const ValueKey('offers-chips')), matching: find.byKey(const ValueKey('chip-settings'))), findsNothing);
    });
  });

  group('Antigravity round 2', () {
    testWidgets('M1: × on a prompt\'s area: back to the set\'s area, prices read again, the target converted', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      final america = model.areas.firstWhere((x) => x.countries.length == 1 && x.countries.first == 'US');
      w.pages[ddgAddress('Cordoba C9 Crossover', america)] = w.pages[ddgAddress('Cordoba C9 Crossover', defaultAreas.first)]!;
      await search(tester, w, 'Cordoba C9 Crossover in America notify me below \$700');
      final r = model.offerSearch!.result!.quick;
      expect((r.area.currency, r.draft.dropRule.kind, r.draft.dropRule.value), ('USD', 'below', 70000));
      expect(find.byKey(const ValueKey('chip-x-area')), findsOneWidget);
      final before = w.transport.urls.where((u) => u == a).length;
      await tapOn(tester, find.byKey(const ValueKey('chip-x-area')));
      await done(tester, w);
      final now = model.offerSearch!.result!.quick;
      expect(now.area.currency, 'EUR');
      expect(now.draft.areaId, model.defaultSet.areaId);
      expect(now.draft.dropRule.value, isNot(70000), reason: r'$700 converted to euros');
      expect(w.transport.urls.where((u) => u == a).length, before + 1, reason: 'read again for the set\'s area');
    });

    testWidgets('M4: the field\'s Ask AI menu stops the search too', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      await search(tester, w, 'Cordoba C9 Crossover');
      final model = w.state(tester).model;
      expect(model.offerSearch, isNotNull);
      await tapOn(tester, find.byKey(const ValueKey('quick-history')));
      await tapOn(tester, find.byKey(const ValueKey('quick-history-ask-page')));
      expect(model.offerSearch, isNull);
    });
  });

  testWidgets('Stop reading stops the prices only; the links stay', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    await webShops(tester, w);
    final model = w.state(tester).model;
    final gate = Completer<void>();
    w.gated.gate = gate;
    await tester.enterText(find.byKey(const ValueKey('quick-field')), 'Cordoba C9 Crossover');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    for (var i = 0; i < 40 && (model.offerSearch?.reading.isEmpty ?? true); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    await tester.pump();
    expect(find.byKey(const ValueKey('offers-stop-reading')), findsOneWidget);
    final s = model.offerSearch!;
    await tester.tap(find.byKey(const ValueKey('offers-stop-reading')));
    await tester.pump();
    expect(s.read.cancelled, isTrue);
    expect(s.result, isNotNull, reason: 'the search had answered: Stop reading never touches it');
    expect(s.error, isNull);
    expect(model.offerSearch, same(s), reason: 'the links stay');
    w.gated.gate = null;
    gate.complete();
    await done(tester, w);
    expect(model.offerSearch!.result!.cards, isNotEmpty);
    expect(model.offerSearch!.pending, isEmpty);
    expect(find.text('Price not read (open the page to see it)'), findsWidgets);
    model.closeOffers();
  });

  group('Antigravity round 3', () {
    testWidgets('M2: with an "only" list, a pasted page outside it is neither ticked nor pickable', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      final list = w.store.addVendorList('Only QB', mode: 'only');
      w.store.addVendor(list.id, Vendor(name: 'QB', domains: ['qb.example']));
      final set = w.store.defaultParamSet();
      w.store.updateParamSet(ParamSet(id: set.id, name: set.name, isDefault: true, areaId: 1, vendorListId: list.id));
      model.reload();
      await search(tester, w, a);
      expect(model.offerSearch!.picked, isEmpty);
      final box = tester.widget<Checkbox>(find.byKey(const ValueKey('offer-pick-$a')));
      expect((box.value, box.onChanged), (false, null));
      expect(find.textContaining('vendor list'), findsWidgets);
      model.togglePick(a);
      expect(model.offerSearch!.picked, isEmpty);
    });

    testWidgets('M4: a target moves with the default area; the condition chip reads the prices again; the set\'s own country is a normal chip', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      w.store.putRates('2026-11-13', {'USD': 1.08, 'JPY': 165.0});
      final set = w.store.defaultParamSet();
      w.store.updateParamSet(ParamSet(id: set.id, name: set.name, isDefault: true, areaId: 1, dropRule: const DropRule.below(50000)));
      model.reload();
      final japan = model.areas.firstWhere((x) => x.currency == 'JPY');
      model.setDefaultArea(japan.id);
      expect(model.defaultSet.dropRule.value, 82500, reason: '€500.00 → ¥82,500, never ¥50,000');
      model.setDefaultArea(1);
      await search(tester, w, 'Cordoba C9 Crossover in Deutschland');
      expect(find.byKey(const ValueKey('chip-x-area')), findsNothing, reason: 'the set\'s own country: a normal chip with its choices');
      final before = w.transport.urls.where((u) => u == a).length;
      model.setOfferChip('condition', 'used');
      await done(tester, w);
      expect(w.transport.urls.where((u) => u == a).length, before + 1, reason: 'another condition: read again');
    });

    testWidgets('M5: busy for the whole first check, also when the results close; deleting the watch closes its results', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      await search(tester, w, 'Cordoba C9 Crossover');
      model.togglePick(a);
      final gate = Completer<void>();
      w.gated.gate = gate;
      unawaited(model.watchPicked());
      await tester.pump();
      model.closeOffers();
      expect(model.busy, isTrue, reason: 'the first check still runs');
      w.gated.gate = null;
      gate.complete();
      await done(tester, w);
      expect(model.busy, isFalse);
      // Find more open beside a watch that is deleted
      final id = w.store.watches().last.id;
      await model.searchOffers('Cordoba C9 Crossover', watchId: id);
      await done(tester, w);
      expect(model.offerSearch, isNotNull);
      model.removeWatch(id);
      expect(model.offerSearch, isNull);
    });
  });

  group('Antigravity round 4', () {
    testWidgets('M1: × on the target in another currency: the set\'s target converted; a popover choice is no prompt chip', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      w.store.putRates('2026-11-13', {'USD': 1.08, 'JPY': 165.0});
      final set = w.store.defaultParamSet();
      w.store.updateParamSet(ParamSet(id: set.id, name: set.name, isDefault: true, areaId: 1, dropRule: const DropRule.below(50000)));
      model.reload();
      await search(tester, w, 'Cordoba C9 Crossover in Japan');
      final r = model.offerSearch!.result!.quick;
      expect(r.draft.dropRule.value, 82500);
      model.setOfferChip('drop', const DropRule.below(70000).toJson());
      model.revertOfferChip('drop');
      expect(r.draft.dropRule.value, 82500, reason: '€500.00 → ¥82,500, never ¥50,000');
      await search(tester, w, 'Cordoba C9 Crossover in Deutschland');
      model.setOfferChip('area', model.areas.firstWhere((x) => x.currency == 'USD').id);
      await done(tester, w);
      expect(model.offerSearch!.result!.quick.made, isNot(contains('area')));
      expect(find.byKey(const ValueKey('chip-x-area')), findsNothing, reason: 'the user\'s choice, not the prompt\'s');
    });

    testWidgets('M2: an area chip while the exchange rates are still coming: the prices wait for them', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      w.store.putRates('2026-11-13', {'USD': 1.08, 'JPY': 165.0});
      await search(tester, w, 'Cordoba C9 Crossover');
      final slow = Completer<FxRates?>();
      model.offerSearch!
        ..rates = slow.future
        ..fx = null;
      model.setOfferChip('area', model.areas.firstWhere((x) => x.currency == 'USD').id);
      final again = model.offerSearch!;
      expect(identical(again.rates, slow.future), isTrue, reason: 'one fetch per search, kept');
      slow.complete(w.services.core.storedRates());
      await done(tester, w);
      expect(again.fx, isNotNull);
    });

    testWidgets('M3: two first checks at once: busy until both end; Undo closes the watch\'s Find more results', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      await search(tester, w, 'Cordoba C9 Crossover');
      model.togglePick(a);
      final gate = Completer<void>();
      w.gated.gate = gate;
      unawaited(model.watchPicked());
      await tester.pump();
      w.gated.gate = null;
      await model.searchOffers('Cordoba C9 Crossover');
      await settle(tester);
      model.togglePick(b);
      await model.watchPicked();
      await settle(tester);
      expect(model.busy, isTrue, reason: 'the first watch\'s check still runs');
      gate.complete();
      await done(tester, w);
      expect(model.busy, isFalse);
      final id = model.lastCreated!.watchId;
      await model.searchOffers('Cordoba C9 Crossover', watchId: id);
      await done(tester, w);
      expect(model.offerSearch, isNotNull);
      model.undoQuick(id);
      expect(model.offerSearch, isNull);
    });

    testWidgets('L4: the empty watch\'s paste field keeps to its "only" list; L5: no words is said so', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      final list = w.store.addVendorList('Only QB', mode: 'only');
      w.store.addVendor(list.id, Vendor(name: 'QB', domains: ['qb.example']));
      final id = w.store.addWatch(Watch(title: 'Cordoba C9', areaId: 1, vendorListId: list.id)).id;
      model.reload();
      expect(model.pastePage(id, a), isNotNull);
      expect(w.store.watch(id)!.seedUrls, isEmpty);
      expect(model.pastePage(id, b), isNull);
      expect(w.store.watch(id)!.seedUrls, [b]);
      await search(tester, w, 'with PayPal');
      expect(find.text('Type what you are looking for.'), findsOneWidget);
    });
  });

  group('Antigravity round 6', () {
    testWidgets('L3: no engine ready: the empty results say so and point to Settings', (tester) async {
      final w = await openWindow(tester, webSearch: false);
      await webShops(tester, w);
      final model = w.state(tester).model;
      model.setEngine('duckduckgo', false);
      await search(tester, w, 'Cordoba C9 Crossover');
      expect(find.textContaining('No search engine is ready'), findsOneWidget);
      model.setEngine('duckduckgo', true);
      w.pages[ddgAddress('Cordoba C9 Crossover', defaultAreas.first)] = Canned(202, body: 'anomaly');
      await search(tester, w, 'Cordoba C9 Crossover');
      expect(find.textContaining('More search engines with your own free keys'), findsOneWidget);
    });
  });
}
