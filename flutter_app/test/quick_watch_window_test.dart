// Quick watch in the window (fake shops and a fake helper, no network): the field → the Ready
// card → Enter → the watch selected with its chips; × on a chip; an address watched at once
// with Undo; a wish's cards with Watch (the list stays); Ctrl+K, / and the sidebar's Ask AI;
// web search off; the background checks note; screenshots (MAPRISMA_SHOTS).
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide TestWindow;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';

import 'helpers.dart';
import 'page_shots.dart';

String itemList(List<String> urls) =>
    '<html><head><script type="application/ld+json">${jsonEncode({'@context': 'https://schema.org', '@type': 'ItemList', 'itemListElement': [for (final (i, u) in urls.indexed) {'@type': 'ListItem', 'position': i + 1, 'url': u}]})}</script></head><body></body></html>';

const gtin = '4006381333931';
const paypal = ['http://purl.org/goodrelations/v1#PayPal'];

/// Two shops with their own search pages for the Cordoba C9 Crossover, and a product page to
/// paste; the default parameter set searches them.
Future<void> quickShops(WidgetTester tester, TestWindow w) async {
  w.pages.addAll({
    'https://qa.example/s?q=Cordoba+C9+Crossover': Canned(200, body: itemList(['https://qa.example/p/cordoba-c9-crossover-natural'])),
    'https://qa.example/s?q=$gtin': Canned(200, body: itemList(['https://qa.example/p/cordoba-c9-crossover-natural'])),
    'https://qa.example/p/cordoba-c9-crossover-natural': Canned(200, body: productPage('Cordoba C9 Crossover Natural', gtin: gtin, mpn: 'C9 Crossover', price: '899.00', payment: paypal, days: 2)),
    'https://qb.example/s?q=Cordoba+C9+Crossover': Canned(200, body: itemList(['https://qb.example/p/cordoba-c9-crossover'])),
    'https://qb.example/p/cordoba-c9-crossover': Canned(200, body: productPage('Cordoba C9 Crossover', mpn: 'C9 Crossover', price: '879.00', days: 5)),
    'https://qu.example/item/77': Canned(200, body: productPage('Cordoba C9 Crossover Natural', gtin: gtin, price: '920.00', payment: paypal, days: 2)),
  });
  final list = w.store.addVendorList('Quick shops', mode: 'only');
  for (final d in ['qa.example', 'qb.example', 'qu.example']) {
    w.store.addVendor(list.id, Vendor(name: d.substring(0, 2).toUpperCase(), domains: [d], searchUrl: 'https://$d/s?q={q}'));
  }
  final set = w.store.defaultParamSet();
  w.store.updateParamSet(ParamSet(id: set.id, name: set.name, isDefault: true, areaId: 1, vendorListId: list.id));
  w.state(tester).model.reload();
  await settle(tester);
}

/// Lets the prompt's work (fake fetches, the helper) finish.
Future<void> quickDone(WidgetTester tester, TestWindow w) async {
  final model = w.state(tester).model;
  for (var i = 0; i < 400; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
    final background = model.services.quick.background.values.toList();
    if (!model.quickRunning && model.checking.isEmpty && model.findJob == null && model.services.search?.job == null) {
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
  await quickDone(tester, w);
}

void main() {
  setUpAll(loadShotFonts);

  for (final (name, look) in [('dark', darkLook), ('light', lightLook)]) {
    testWidgets('a name: the field → the Ready card → Enter → the watch, selected, with its chips ($name)', (tester) async {
      final w = await openWindow(tester, look: look, size: const Size(1280, 900), webSearch: false);
      await quickShops(tester, w);
      await saveShot(tester, '$name-33-quick-field');
      await prompt(tester, w, 'Cordoba C9 Crossover mit PayPal innerhalb von 3 Tagen');
      expect(find.byKey(const ValueKey('quick-ready')), findsOneWidget);
      expect(find.text('Cordoba C9 Crossover'), findsWidgets);
      expect(find.textContaining('€899.00'), findsOneWidget, reason: 'the best checked delivered price within the parameters (qb takes 5 days)');
      expect(find.text('2 shops checked'), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-delivery')), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-x-payment')), findsOneWidget);
      // web search is off: Find shops alone, and how to switch it on
      expect(find.byKey(const ValueKey('quick-web-off')), findsOneWidget);
      expect(w.asked, isEmpty);
      expect(w.store.watches().length, 3, reason: 'nothing made before Enter');
      await saveShot(tester, '$name-34-quick-ready');
      // Enter again on the same words: Watch
      await tester.showKeyboard(find.byKey(const ValueKey('quick-field')));
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      await quickDone(tester, w);
      final made = w.store.watches().last;
      expect([made.title, made.maxDeliveryDays, made.paymentMethods], ['Cordoba C9 Crossover', 3, ['paypal']]);
      final model = w.state(tester).model;
      expect(model.selected, made.id);
      expect(find.byKey(const ValueKey('quick-created')), findsOneWidget);
      expect(find.textContaining('Watching Cordoba C9 Crossover'), findsOneWidget);
      expect(find.textContaining('checked now'), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-undo')), findsOneWidget);
      // the header's chips: the prompt's first with ×, the set's after
      expect(find.byKey(ValueKey('watch-chips-${made.id}')), findsOneWidget);
      expect(find.descendant(of: find.byKey(ValueKey('watch-chips-${made.id}')), matching: find.byKey(const ValueKey('chip-x-delivery'))), findsOneWidget);
      // the Ready card says Watching · Open now
      expect(find.byKey(ValueKey('quick-open-${made.id}')), findsOneWidget);
      // checks while the app is closed are off (the fake timer is disabled): a way to turn them on
      expect(find.byKey(const ValueKey('quick-background-off')), findsOneWidget);
      await saveShot(tester, '$name-36-quick-watching');
      await tester.tap(find.byKey(const ValueKey('quick-background-on')));
      await settle(tester);
      expect(w.systemctl.calls.any((c) => c.contains('enable')), isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('× on a chip: back to the set’s value at once, the best price follows without a fetch', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    await quickShops(tester, w);
    await prompt(tester, w, 'Cordoba C9 Crossover innerhalb von 3 Tagen');
    await tester.tap(find.byKey(const ValueKey('quick-watch-0')));
    await tester.pump();
    await quickDone(tester, w);
    final id = w.store.watches().last.id;
    expect(w.store.bestPrice(id)!.minor, 89900, reason: 'qb delivers in 5 days');
    final requests = w.transport.requests.length;
    await tester.tap(find.descendant(of: find.byKey(ValueKey('watch-chips-$id')), matching: find.byKey(const ValueKey('chip-x-delivery'))));
    await settle(tester);
    expect(w.store.watch(id)!.maxDeliveryDays, isNull);
    expect(w.store.bestPrice(id)!.minor, 87900);
    expect(w.transport.requests.length, requests);
    expect(find.descendant(of: find.byKey(ValueKey('watch-chips-$id')), matching: find.byKey(const ValueKey('chip-x-delivery'))), findsNothing);
    // a set chip's popover changes it
    await tester.tap(find.descendant(of: find.byKey(ValueKey('watch-chips-$id')), matching: find.byKey(const ValueKey('chip-interval'))));
    await settle(tester);
    await tester.tap(find.text('Every hour').last);
    await settle(tester);
    expect(w.store.watch(id)!.intervalMinutes, 60);
  });

  testWidgets('an address: watched at once, selected, Undo takes it away with its data', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    await quickShops(tester, w);
    await prompt(tester, w, 'https://qu.example/item/77?utm_source=mail#reviews');
    final made = w.store.watches().last;
    expect([made.title, made.gtin, made.seedUrls.first], ['Cordoba C9 Crossover Natural', gtin, 'https://qu.example/item/77']);
    expect(w.state(tester).model.selected, made.id);
    expect(find.byKey(const ValueKey('quick-created')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-ready')), findsNothing, reason: 'no card to confirm: the user named the product exactly');
    // more shops found in the background
    expect(w.store.watch(made.id)!.seedUrls, contains('https://qa.example/p/cordoba-c9-crossover-natural'));
    await tester.tap(find.byKey(const ValueKey('quick-undo')));
    await settle(tester);
    expect(w.store.watch(made.id), isNull);
    expect(w.store.offers(made.id), isEmpty);
    expect(find.byKey(const ValueKey('quick-created')), findsNothing);
    // the Undo stays only a while
    await prompt(tester, w, 'https://qu.example/item/77');
    expect(find.byKey(const ValueKey('quick-undo')), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    expect(find.byKey(const ValueKey('quick-undo')), findsNothing);
    expect(find.byKey(const ValueKey('quick-created')), findsOneWidget);
  });

  for (final (name, look) in [('dark', darkLook), ('light', lightLook)]) {
    testWidgets('a wish: ranked cards, each with Watch; the list stays ($name)', (tester) async {
      final w = await openWindow(tester, look: look, size: const Size(1280, 1100), webSearch: true);
      await prompt(tester, w, 'a good nylon guitar under 1100 €');
      expect(w.asked.single.$3, isTrue, reason: 'web search on: the AI looks');
      expect(find.byKey(const ValueKey('quick-wish-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-wish-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-set-target')), findsOneWidget, reason: 'the budget is offered as a target, not set');
      await saveShot(tester, '$name-35-quick-wish');
      final before = w.store.watches().length;
      await tester.tap(find.byKey(const ValueKey('quick-watch-0')));
      await tester.pump();
      await quickDone(tester, w);
      expect(w.store.watches().length, before + 1);
      final made = w.store.watches().last;
      expect(made.dropRule, const DropRule.any());
      expect(find.byKey(ValueKey('quick-open-${made.id}')), findsOneWidget);
      // the list stays: another one with "Set target ≤ €1,100.00"
      expect(find.byKey(const ValueKey('quick-wish-1')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('quick-set-target')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('quick-watch-1')));
      await tester.pump();
      await quickDone(tester, w);
      expect(w.store.watches().last.dropRule, const DropRule.below(110000));
      expect(w.store.watches().length, before + 2);
      expect(tester.takeException(), isNull);
    });
  }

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
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    w.state(tester).openWords(['--focus-prompt']);
    await settle(tester);
    expect(field().hasFocus, isTrue);
    // a prompt's results close with Esc (after the field lets go)
    await quickShops(tester, w);
    await prompt(tester, w, 'Cordoba C9 Crossover');
    expect(find.byKey(const ValueKey('quick-results')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('quick-results')), findsNothing);
    expect(find.byKey(const ValueKey('watches-page')), findsOneWidget);
  });

  testWidgets('no web search: the shops’ own search pages, browser links, a paste field and the way to switch it on', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    await quickShops(tester, w);
    await prompt(tester, w, 'Cordoba C12 Natural');
    expect(find.text('No verified price yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-watch-anyway-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-browser-links')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-paste')), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-web-off')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('quick-open-ai')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('quick-open-ai')));
    await settle(tester);
    expect(w.opened, contains('maprisma-settings --page ai'));
    // a page pasted there is watched at once
    await tester.enterText(find.byKey(const ValueKey('quick-paste')), 'https://qu.example/item/77');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await quickDone(tester, w);
    expect(w.store.watches().last.seedUrls.first, 'https://qu.example/item/77');
    // Watch anyway on a name nothing confirmed: the watch keeps looking (no pages yet)
    await prompt(tester, w, 'Cordoba C12 Natural');
    await tester.tap(find.byKey(const ValueKey('quick-watch-anyway-0')));
    await tester.pump();
    await quickDone(tester, w);
    expect(w.store.watches().last.seedUrls, isEmpty);
    expect(w.store.watches().last.title, 'Cordoba C12 Natural');
  });

  testWidgets('no watches: the field in the middle; a prompt from there', (tester) async {
    final w = await openWindow(tester, demo: false, webSearch: false);
    expect(find.descendant(of: find.byKey(const ValueKey('no-watches')), matching: find.byKey(const ValueKey('quick-field'))), findsOneWidget);
    expect(find.byKey(const ValueKey('empty-new-watch')), findsOneWidget);
    await saveShot(tester, 'dark-37-quick-empty');
    await quickShops(tester, w);
    await prompt(tester, w, 'https://qu.example/item/77');
    expect(w.store.watches().length, 1);
    expect(find.byKey(const ValueKey('no-watches')), findsNothing);
    expect(find.byKey(const ValueKey('quick-created')), findsOneWidget);
  });

  testWidgets('two destinations named: the user picks one, then it is searched', (tester) async {
    final w = await openWindow(tester, webSearch: false);
    await quickShops(tester, w);
    final before = w.transport.requests.length;
    await prompt(tester, w, 'Cordoba C9 Crossover in Österreich oder in Deutschland');
    expect(find.byKey(const ValueKey('quick-ask-country')), findsOneWidget);
    expect(w.transport.requests.length, before, reason: 'nothing searched yet');
    await tester.tap(find.byKey(const ValueKey('quick-country-DE')));
    await tester.pump();
    await quickDone(tester, w);
    expect(find.byKey(const ValueKey('quick-ready')), findsOneWidget);
    expect(w.state(tester).model.quickResult!.area.id, 1);
  });
}
