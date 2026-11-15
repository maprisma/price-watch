// Offscreen pictures of the window for the look check (MAPRISMA_SHOTS=<folder>), on an
// in-memory store with demo watches; without MAPRISMA_SHOTS they only check the states draw.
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

  testWidgets('shots: first start', (tester) async {
    await openWindow(tester, demo: false, size: const Size(1000, 640));
    await saveShot(tester, 'dark-11-first-start');
  });
}
