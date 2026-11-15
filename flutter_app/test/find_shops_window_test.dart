// Find shops in the window: the empty vendor view, the search while it runs (Cancel), the
// results (pages added, pages offered with Add, each shop's reason, browser links), the watch
// dialog's Find shops, Remove from this watch, the vendor editor's search page; with fake shops
// (no network). MAPRISMA_SHOTS=<dir> saves pictures of the states.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide TestWindow;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';

import 'helpers.dart';
import 'page_shots.dart';

String stringsPage(String name, {String mpn = '540J', String price = '12.90'}) {
  final p = {
    '@context': 'https://schema.org',
    '@type': 'Product',
    'name': name,
    'mpn': mpn,
    'offers': {
      '@type': 'Offer',
      'price': price,
      'priceCurrency': 'EUR',
      'availability': 'https://schema.org/InStock',
      'shippingDetails': {
        '@type': 'OfferShippingDetails',
        'shippingRate': {'@type': 'MonetaryAmount', 'value': '3.90', 'currency': 'EUR'},
        'shippingDestination': {'@type': 'DefinedRegion', 'addressCountry': 'DE'},
      },
    },
  };
  return '<html><head><script type="application/ld+json">${jsonEncode(p)}</script></head><body><h1>$name</h1></body></html>';
}

/// Four string shops: one with the product (confirmed), one without the variant (offered), one
/// whose robots.txt forbids its search, one without a search page.
void addStringShops(TestWindow w) {
  w.pages.addAll({
    'https://s1.example/search?q=Savarez+540J+High+tension': Canned(200, body: '<html><body><a href="/p/savarez-540j-high">Savarez Alliance 540J High tension</a></body></html>'),
    'https://s1.example/p/savarez-540j-high': Canned(200, body: stringsPage('Savarez Alliance 540J High tension')),
    'https://s2.example/suche?text=Savarez+540J+High+tension': Canned(200, body: '<html><body><a href="/saiten/savarez-540j">Savarez 540J</a></body></html>'),
    'https://s2.example/saiten/savarez-540j': Canned(200, body: stringsPage('Savarez 540J Konzertgitarrensaiten', price: '11.50')),
    'https://s3.example/robots.txt': Canned(200, body: 'User-agent: *\nDisallow: /search\n'),
    'https://s4.example/': Canned(200, body: '<html><body><h1>Shop</h1></body></html>'),
    'https://www.s4.example/': Canned(200, body: '<html><body><h1>Shop</h1></body></html>'),
  });
}

Future<(Watch, VendorList)> stringsWatch(TestWindow w, WidgetTester tester, {String variant = 'High tension', String model = '540J'}) async {
  addStringShops(w);
  final list = w.store.addVendorList('String shops', mode: 'only');
  w.store.addVendor(list.id, Vendor(name: 'Saitenhaus', domains: ['s1.example'], searchUrl: 'https://s1.example/search?q={q}'));
  w.store.addVendor(list.id, Vendor(name: 'Gitarrenladen', domains: ['s2.example'], searchUrl: 'https://s2.example/suche?text={q}'));
  w.store.addVendor(list.id, Vendor(name: 'Musik Drei', domains: ['s3.example'], searchUrl: 'https://s3.example/search?q={q}'));
  w.store.addVendor(list.id, Vendor(name: 'Vierter Laden', domains: ['s4.example']));
  w.store.addVendor(list.id, Vendor(name: 'Amazon', domains: ['amazon.de'], linkOnly: true, searchUrl: 'https://www.amazon.de/s?k={q}'));
  final watch = w.store.addWatch(Watch(title: 'Savarez Alliance strings', model: model, variant: variant, areaId: 1, vendorListId: list.id, createdAt: testNow), now: testNow);
  final state = w.state(tester);
  state.model.reload();
  state.model.select(watch.id);
  await settle(tester);
  return (watch, list);
}

/// Until Find shops (and the check after it) is over.
Future<void> findDone(WidgetTester tester, TestWindow w) async {
  for (var i = 0; i < 100 && (w.services.finder!.job != null || w.state(tester).model.busy); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  await settle(tester);
}

void main() {
  setUpAll(loadShotFonts);

  for (final (name, look) in [('dark', darkLook), ('light', lightLook)]) {
    testWidgets('the empty view, searching, results: added, offered with Add, reasons ($name)', (tester) async {
      final w = await openWindow(tester, look: look, size: const Size(1280, 1000));
      final (watch, _) = await stringsWatch(w, tester);
      // the empty vendor view: Find shops, the paste field
      expect(find.byKey(const ValueKey('find-shops-view')), findsOneWidget);
      expect(find.byKey(const ValueKey('find-shops')), findsOneWidget);
      expect(find.byKey(const ValueKey('find-title-only')), findsNothing);
      await saveShot(tester, '$name-28-find-shops-empty');

      // searching: the shops' pages wait; progress, Cancel, the card's badge
      final gate = Completer<void>();
      w.gated.gate = gate;
      await tester.tap(find.byKey(const ValueKey('find-shops')));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump();
      }
      expect(find.byKey(const ValueKey('finding')), findsOneWidget);
      expect(find.byKey(const ValueKey('find-cancel')), findsOneWidget);
      expect(find.byKey(ValueKey('finding-${watch.id}')), findsOneWidget);
      expect(find.textContaining('of 5 shops'), findsOneWidget);
      await saveShot(tester, '$name-29-find-shops-searching');
      w.gated.gate = null;
      gate.complete();
      await findDone(tester, w);

      // results: s1's page added (and checked at once), s2's offered
      final saved = w.store.watch(watch.id)!;
      expect(saved.seedUrls, ['https://s1.example/p/savarez-540j-high']);
      expect(find.byKey(const ValueKey('vendor-https://s1.example/p/savarez-540j-high')), findsOneWidget);
      expect(find.byKey(ValueKey('shops-found-${watch.id}')), findsOneWidget);
      expect(find.text('1 shop found automatically on 2026-11-15'), findsOneWidget);
      expect(find.byKey(const ValueKey('vendor-price-https://s1.example/p/savarez-540j-high')), findsOneWidget);
      expect(find.text('€16.80'), findsWidgets);
      expect(find.byKey(const ValueKey('offered-https://s2.example/saiten/savarez-540j')), findsOneWidget);
      expect(find.textContaining('doesn’t name the variant'), findsOneWidget);
      await saveShot(tester, '$name-30-find-shops-added');
      await tester.tap(find.byKey(const ValueKey('offered-add-https://s2.example/saiten/savarez-540j')));
      await settle(tester);
      expect(w.store.watch(watch.id)!.seedUrls.length, 2);
      expect(w.store.watch(watch.id)!.shopsFound, 1);
      expect(find.byKey(const ValueKey('offered-https://s2.example/saiten/savarez-540j')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('nothing confirmed: what was searched, each shop’s reason, browser links, paste a page', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1300));
    // only a title: nothing is added by itself
    final (watch, _) = await stringsWatch(w, tester, model: '', variant: '');
    w.store.updateWatch(w.store.watch(watch.id)!.copyWith(title: 'Savarez 540J High tension'));
    w.state(tester).model.reload();
    await settle(tester);
    expect(find.byKey(const ValueKey('find-title-only')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('find-shops')));
    await findDone(tester, w);
    expect(w.store.watch(watch.id)!.seedUrls, isEmpty);
    expect(find.byKey(const ValueKey('find-result')), findsOneWidget);
    expect(find.text('Nothing confirmed: pages that may be the product are below.'), findsOneWidget);
    expect(find.textContaining('“Savarez 540J High tension”'), findsOneWidget);
    Finder shop(String d, String text) => find.descendant(of: find.byKey(ValueKey('find-shop-$d')), matching: find.text(text));
    expect(shop('s3.example', 'The shop asks not to be searched automatically.'), findsOneWidget);
    expect(shop('s4.example', 'No search page known: add one in the vendor list.'), findsOneWidget);
    expect(shop('amazon.de', 'Link only: search there in the browser.'), findsOneWidget);
    expect(shop('s1.example', 'Found pages that may be the product: not confirmed.'), findsOneWidget);
    expect(find.text('The AI’s web search is off (Maprisma Settings › AI).'), findsNothing);
    await saveShot(tester, 'dark-31-find-shops-nothing-confirmed');
    // browser links open the shops' own searches
    await tester.ensureVisible(find.byKey(const ValueKey('find-link-Amazon')));
    await tester.tap(find.byKey(const ValueKey('find-link-Amazon')));
    await settle(tester);
    expect(w.opened.last, 'https://www.amazon.de/s?k=Savarez+540J+High+tension');
    expect(find.byKey(const ValueKey('find-link-Musik Drei')), findsOneWidget);
    // paste: a bad address is refused, a page is added
    await tester.ensureVisible(find.byKey(const ValueKey('find-paste')));
    await tester.enterText(find.byKey(const ValueKey('find-paste')), 'http://s9.example/p');
    await tester.tap(find.byKey(const ValueKey('find-paste-add')));
    await settle(tester);
    expect(find.text('Only https:// addresses can be read.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('find-paste')), 'https://s1.example/p/savarez-540j-high');
    await tester.tap(find.byKey(const ValueKey('find-paste-add')));
    await settle(tester);
    expect(w.store.watch(watch.id)!.seedUrls, ['https://s1.example/p/savarez-540j-high']);
    expect(find.byKey(const ValueKey('find-shops-view')), findsNothing);
    // Remove from this watch (the card's menu): the empty view again, with the last result
    await tester.tap(find.byKey(const ValueKey('pin-https://s1.example/p/savarez-540j-high')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('vendor-remove-https://s1.example/p/savarez-540j-high')));
    await settle(tester);
    expect(w.store.watch(watch.id)!.seedUrls, isEmpty);
    expect(w.store.removedPages(watch.id).single['why'], 'user');
    expect(find.byKey(const ValueKey('removed-https://s1.example/p/savarez-540j-high')), findsOneWidget);
    expect(find.textContaining('Removed by you'), findsOneWidget);   // "Removed by you · <date>"
    expect(find.byKey(const ValueKey('find-result')), findsOneWidget);
  });

  testWidgets('Cancel stops it; what was searched stays', (tester) async {
    final w = await openWindow(tester);
    final (watch, _) = await stringsWatch(w, tester);
    final gate = Completer<void>();
    w.gated.gate = gate;
    await tester.tap(find.byKey(const ValueKey('find-shops')));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('find-cancel')));
    await tester.pump();
    w.gated.gate = null;
    gate.complete();
    await findDone(tester, w);
    expect(w.services.finder!.lastResult(watch.id)!.status, 'cancelled');
    expect(find.text('stopped', findRichText: true), findsNothing);
    expect(find.textContaining('stopped'), findsOneWidget);
  });

  testWidgets('the watch dialog’s Find shops fills in the product pages; offered ones with Add', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1400));
    final (watch, _) = await stringsWatch(w, tester);
    await tester.tap(find.byKey(ValueKey('watch-params-${watch.id}')));
    await settle(tester);
    expect(find.byKey(const ValueKey('dialog-find-shops')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dialog-find-shops')));
    await findDone(tester, w);
    final urls = tester.widget<TextField>(find.byKey(const ValueKey('watch-urls'))).controller!;
    expect(urls.text, 'https://s1.example/p/savarez-540j-high');
    expect(find.text('1 pages added above.'), findsOneWidget);
    expect(find.byKey(const ValueKey('dialog-offered-https://s2.example/saiten/savarez-540j')), findsOneWidget);
    await saveShot(tester, 'dark-32-dialog-find-shops');
    await tester.tap(find.byKey(const ValueKey('dialog-offered-add-https://s2.example/saiten/savarez-540j')));
    await tester.pump();
    expect(urls.text.split('\n'), ['https://s1.example/p/savarez-540j-high', 'https://s2.example/saiten/savarez-540j']);
    // nothing is saved before Save
    expect(w.store.watch(watch.id)!.seedUrls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    expect(w.store.watch(watch.id)!.seedUrls.length, 2);
  });

  testWidgets('review 3: changing the product in the dialog during Find shops stops it; nothing is filled in', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1400));
    final (watch, _) = await stringsWatch(w, tester);
    await tester.tap(find.byKey(ValueKey('watch-params-${watch.id}')));
    await settle(tester);
    final gate = Completer<void>();
    w.gated.gate = gate;
    await tester.tap(find.byKey(const ValueKey('dialog-find-shops')));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('dialog-find-cancel')), findsOneWidget);
    // another model while the shops are asked
    await tester.enterText(find.byKey(const ValueKey('watch-model')), '510AJ');
    await tester.pump();
    w.gated.gate = null;
    gate.complete();
    await findDone(tester, w);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('watch-urls'))).controller!.text, isEmpty);
    expect(find.byKey(const ValueKey('dialog-offered-https://s2.example/saiten/savarez-540j')), findsNothing);
    expect(find.byKey(const ValueKey('dialog-find-shops')), findsOneWidget);
    // results of a finished search go too when the product changes afterwards
    await tester.enterText(find.byKey(const ValueKey('watch-model')), '540J');
    await tester.tap(find.byKey(const ValueKey('dialog-find-shops')));
    await findDone(tester, w);
    expect(find.byKey(const ValueKey('dialog-offered-https://s2.example/saiten/savarez-540j')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('watch-variant')), 'Normal tension');
    await tester.pump();
    expect(find.byKey(const ValueKey('dialog-offered-https://s2.example/saiten/savarez-540j')), findsNothing);
  });

  testWidgets('a check of a watch without pages looks for shops first', (tester) async {
    final w = await openWindow(tester);
    final (watch, _) = await stringsWatch(w, tester);
    await tester.tap(find.byKey(const ValueKey('check-now')));
    await findDone(tester, w);
    expect(w.store.watch(watch.id)!.seedUrls, ['https://s1.example/p/savarez-540j-high']);
    expect(w.store.lastShopSearch(watch.id)!['trigger'], 'auto');
    expect(find.byKey(const ValueKey('vendor-https://s1.example/p/savarez-540j-high')), findsOneWidget);
  });

  testWidgets('the vendor editor: Detect fills in the search page, countries are kept', (tester) async {
    final w = await openWindow(tester);
    w.pages['https://shop5.example/'] = Canned(200, body: '<form action="/finden" method="get"><input type="search" name="begriff"></form>');
    final list = w.store.addVendorList('More');
    w.state(tester).model.reload();
    await settle(tester);
    await tester.tap(find.byKey(ValueKey('nav-list-${list.id}')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('add-vendor')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('vendor-name')), 'Shop Fünf');
    await tester.enterText(find.byKey(const ValueKey('vendor-domains')), 'shop5.example');
    await tester.enterText(find.byKey(const ValueKey('vendor-countries')), 'de, at');
    await tester.tap(find.byKey(const ValueKey('vendor-detect')));
    await settle(tester);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('vendor-search'))).controller!.text, 'https://shop5.example/finden?begriff={q}');
    expect(find.text('Found on the shop’s home page.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vendor-save')));
    await settle(tester);
    final v = w.store.vendorList(list.id)!.vendors.single;
    expect([v.searchUrl, v.searchSource, v.countries], ['https://shop5.example/finden?begriff={q}', 'user', ['DE', 'AT']]);
    expect(find.textContaining('search page known'), findsOneWidget);
    // a template on another domain is refused
    await tester.tap(find.byKey(ValueKey('vendor-edit-${v.id}')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('vendor-search')), 'https://evil.example/?q={q}');
    await tester.tap(find.byKey(const ValueKey('vendor-save')));
    await settle(tester);
    expect(find.byKey(const ValueKey('vendor-error')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    // the starter shops can be added from the overview
    await tester.tap(find.byKey(const ValueKey('nav-vendorLists')));
    await settle(tester);
    expect(find.byKey(const ValueKey('restore-starter')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('restore-starter')));
    await settle(tester);
    expect(w.store.vendorLists().where((l) => l.starter).single.vendors.length, starterShops().length);
    expect(find.byKey(const ValueKey('restore-starter')), findsNothing);
  });
}
