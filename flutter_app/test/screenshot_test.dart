// Offscreen pictures of the window for the look check (MAPRISMA_SHOTS=<folder>), on an
// in-memory store with demo watches; without MAPRISMA_SHOTS they only check the states draw.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'helpers.dart';
import 'page_shots.dart';

void main() {
  setUpAll(loadShotFonts);

  for (final (name, look) in [('dark', darkLook), ('light', lightLook)]) {
    testWidgets('shots: watches, dialog, lists, params, areas, settings ($name)', (tester) async {
      await openWindow(tester, look: look);
      await saveShot(tester, '$name-1-watches');
      await tester.tap(find.byKey(const ValueKey('watch-params-1')));
      await settle(tester);
      await saveShot(tester, '$name-2-parameters');
      await key(tester, LogicalKeyboardKey.escape);
      await tester.tap(find.byKey(const ValueKey('nav-list-1')));
      await settle(tester);
      await saveShot(tester, '$name-3-vendor-list');
      await tester.tap(find.byKey(const ValueKey('nav-params')));
      await settle(tester);
      await saveShot(tester, '$name-4-default-parameters');
      await tester.tap(find.byKey(const ValueKey('nav-areas')));
      await settle(tester);
      await saveShot(tester, '$name-5-areas');
      await tester.tap(find.byKey(const ValueKey('nav-settings')));
      await settle(tester);
      await saveShot(tester, '$name-6-settings');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shots: collapsed sidebar, new watch with preview, empty, German, light mode', (tester) async {
    final w = await openWindow(tester, settings: {'sidebar_collapsed': true, 'watch_column_width': 460});
    await tester.tap(find.byKey(const ValueKey('vendor-toggle-https://laden.example/4p')));
    await settle(tester);
    await saveShot(tester, 'dark-7-collapsed');
    await tester.tap(find.byKey(const ValueKey('column-new-watch')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('watch-urls')), 'https://laden.example/4p\nhttps://www.amazon.de/dp/B0\nhttp://old.example/');
    await tester.tap(find.byKey(const ValueKey('watch-preview')));
    await settle(tester);
    await saveShot(tester, 'dark-8-new-watch-preview');
    await key(tester, LogicalKeyboardKey.escape);
    w.state(tester).setSetting('language', 'de');
    await settle(tester);
    await saveShot(tester, 'dark-9-german');
    w.state(tester).setSetting('appearance', 'light');
    await settle(tester);
    await saveShot(tester, 'dark-10-forced-light');
    configureLanguage('en');
  });

  testWidgets('shots: the whole parameter dialog', (tester) async {
    await openWindow(tester, size: const Size(1280, 2000));
    await tester.tap(find.byKey(const ValueKey('watch-params-1')));
    await settle(tester);
    await saveShot(tester, 'dark-12-parameters-whole');
  });

  testWidgets('shots: vendor column hidden', (tester) async {
    await openWindow(tester, settings: {'vendors_collapsed': true});
    await saveShot(tester, 'dark-13-vendors-hidden');
  });

  testWidgets('shots: runs, background checks', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1400));
    await tester.tap(find.byKey(const ValueKey('nav-runs')));
    await settle(tester);
    await tester.tap(find.byKey(ValueKey('batch-${w.store.batches().firstWhere((b) => b.drops > 0).id}')));
    await settle(tester);
    await saveShot(tester, 'dark-14-runs');
    w.systemctl.enabled = true;
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    await saveShot(tester, 'dark-15-settings-background');
  });

  for (final (name, look) in [('dark', darkLook), ('light', lightLook)]) {
    testWidgets('shots: shop trust ($name)', (tester) async {
      final w = await openWindow(tester, look: look, trust: true, size: const Size(1280, 900));
      // a warning someone attached, and a note
      final us = w.store.shopByKey('us.example')!;
      w.store.addWarning(ShopWarning(shopId: us.id, source: 'Watchlist Internet', url: 'https://www.watchlist-internet.at/fake-shops/us-example/', date: DateTime(2026, 11, 2)));
      w.store.setShopNotes(w.store.shopByKey('laden.example')!.id, 'Phoned them on Monday: nobody answered.');
      // evidence from before the shop list was corrected (migration 5)
      w.store.db.execute("INSERT INTO shops (key, domain, notes, unassigned, created_at, updated_at) VALUES ('unassigned:0:duckdns.org', 'duckdns.org', 'Paid in advance, nothing came', 1, '2026-11-01T00:00:00Z', '2026-11-01T00:00:00Z')");
      w.state(tester).model.reload();
      await settle(tester);
      await saveShot(tester, '$name-16-vendor-badges');
      await tester.tap(find.byKey(const ValueKey('trust-https://laden.example/4p')));
      await settle(tester);
      await saveShot(tester, '$name-17-evidence');
      await tester.drag(find.byKey(const ValueKey('evidence-dialog')), const Offset(0, -600));
      await settle(tester);
      await saveShot(tester, '$name-18-evidence-lookups');
      await tester.tap(find.byKey(const ValueKey('evidence-close')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('nav-shops')));
      await settle(tester);
      await saveShot(tester, '$name-19-shops');
      await tester.tap(find.byKey(ValueKey('shop-row-${us.id}')));
      await settle(tester);
      await saveShot(tester, '$name-20-shop-source-warning');
      await tester.tap(find.byKey(const ValueKey('shop-back')));
      await tester.tap(find.byKey(const ValueKey('nav-list-1')));
      await settle(tester);
      await saveShot(tester, '$name-21-vendor-list-levels');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shots: first start', (tester) async {
    await openWindow(tester, demo: false, size: const Size(1000, 640));
    await saveShot(tester, 'dark-11-first-start');
  });

  for (final (name, look) in [('dark', darkLook), ('light', lightLook)]) {
    testWidgets('shots: Ask AI ($name)', (tester) async {
      final w = await openWindow(tester, look: look, size: const Size(1280, 1000));
      // an earlier search, so the prompt lists one
      await w.search.search('Kopfhörer unter 300 €', readRequest('Kopfhörer unter 300 €', area: w.store.areas().first));
      await tester.tap(find.byKey(const ValueKey('nav-ask')));
      await settle(tester);
      await tester.enterText(find.byKey(const ValueKey('ask-request')), 'Look for a nylon string guitar for around 1000 euro');
      await tester.pump();
      await settle(tester);
      await saveShot(tester, '$name-22-ask-prompt');
      // checking: the pages wait
      final gate = w.gated.gate = Completer<void>();
      await tester.tap(find.byKey(const ValueKey('ask-search')));
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await saveShot(tester, '$name-23-ask-checking');
      gate.complete();
      w.gated.gate = null;
      for (var i = 0; i < 60 && w.search.job != null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await settle(tester);
      await saveShot(tester, '$name-24-ask-results');
      final s = w.store.searchSession(w.store.searchSessions().first.id)!;
      final yamaha = s.products.firstWhere((p) => p.model == 'C40II');
      await tester.tap(find.byKey(ValueKey('product-define-${yamaha.id}')));
      await settle(tester);
      await saveShot(tester, '$name-25-ask-define-watch');
      await tester.tap(find.byKey(const ValueKey('watch-save')));
      await settle(tester);
      final cordoba = s.products.firstWhere((p) => p.model == 'C10');
      await tester.tap(find.byKey(ValueKey('product-define-${cordoba.id}')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('watch-save')));
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      await saveShot(tester, '$name-26-ask-watching');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('shots: Ask AI without web search', (tester) async {
    final w = await openWindow(tester, webSearch: false, size: const Size(1280, 1000));
    await tester.tap(find.byKey(const ValueKey('nav-ask')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('ask-request')), 'Suche eine Konzertgitarre um die 1000 €');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ask-search')));
    for (var i = 0; i < 30 && (w.search.job != null || w.store.searchSessions().isEmpty); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await settle(tester);
    await saveShot(tester, 'dark-27-ask-suggestions');
  });
}
