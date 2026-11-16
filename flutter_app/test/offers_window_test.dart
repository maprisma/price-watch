// The field's search in the window (simple first; fake DuckDuckGo page and shops, no network):
// Enter → the web search's cards at once → prices card by card with hints → select → Watch
// selected (the prices read are the first check); Find more offers on a watch; DuckDuckGo
// refusing → the browser search; Ctrl+K, / and Esc; the field alone when there are no watches;
// Settings › Web search (Brave key, the area). Screenshots with MAPRISMA_SHOTS.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide TestWindow;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';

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
      expect(w.transport.urls.length, before, reason: 'the prices read are the first check');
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

  testWidgets('Settings › Web search: the Brave key (kept private, checked) and the area', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    final model = w.state(tester).model;
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    await tapOn(tester, find.byKey(const ValueKey('settings-brave-edit')));
    await tester.enterText(find.byKey(const ValueKey('brave-field')), 'short');
    await tester.tap(find.byKey(const ValueKey('brave-save')));
    await settle(tester);
    expect(model.braveKey, '');
    await tapOn(tester, find.byKey(const ValueKey('settings-brave-edit')));
    await tester.enterText(find.byKey(const ValueKey('brave-field')), 'BSA0123456789abcdefXYZ');
    await tester.tap(find.byKey(const ValueKey('brave-save')));
    await settle(tester);
    expect(w.store.meta(braveKeyMeta), 'BSA0123456789abcdefXYZ');
    expect(w.services.settings.read().values.whereType<String>().any((v) => v.contains('BSA0')), isFalse);
    model.setDefaultArea(3);
    expect(model.defaultSet.areaId, 3);
  });
}
