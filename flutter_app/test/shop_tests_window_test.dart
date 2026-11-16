// Shop tests in the window (as Shop Watch 0.3): the sidebar entry and its areas, the schedule,
// a shop switched off, Test now with fake shops (no network). MAPRISMA_SHOTS=<dir> saves pictures.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide TestWindow;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'helpers.dart';
import 'page_shots.dart';

/// Until the window's shop test is over.
Future<void> testsDone(WidgetTester tester, TestWindow w) async {
  final model = w.state(tester).model;
  for (var i = 0; i < 400 && model.shopTests.isNotEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  await settle(tester);
}

void main() {
  setUpAll(loadShotFonts);

  testWidgets('sidebar: Shop tests with one entry per area; schedule, a shop off, Test now', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1000));
    final model = w.state(tester).model;
    final area = model.areas.first;
    expect(find.byKey(const ValueKey('nav-shopTests')), findsOneWidget);
    expect(find.byKey(ValueKey('nav-tests-${area.id}')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('nav-tests-${area.id}')));
    await settle(tester);
    expect(find.textContaining(area.name), findsWidgets);
    expect(find.byKey(const ValueKey('shop-test-schedule')), findsOneWidget);
    expect(find.textContaining('not tested yet'), findsOneWidget);
    expect(find.byKey(const ValueKey('shop-test-thomann.de')), findsOneWidget);
    await saveShot(tester, 'shop-tests-area');

    // the schedule: weekly, saved in the core; the sidebar's badge follows
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('shop-test-schedule')), matching: find.byType(DropdownButton<String>)));
    await settle(tester);
    await tester.tap(find.text('Weekly').last);
    await settle(tester);
    expect(model.shopList(area.id)!['schedule'], 'weekly');
    expect(find.text('weekly'), findsWidgets);

    // a shop switched off: never searched
    await tester.tap(find.byKey(const ValueKey('shop-use-thomann.de')));
    await settle(tester);
    final thomann = (model.shopList(area.id)!['shops'] as List).cast<Map<String, Object?>>().firstWhere((s) => s['domain'] == 'thomann.de');
    expect([thomann['use'], thomann['searched']], ['off', false]);

    // a test running (the built-in shops are real domains the gate can't hold): Stop cancels it
    final cancel = ShopRefreshCancel();
    model.shopTests[area.id] = (done: 5, total: 14, shop: 'Thomann', cancel: cancel);
    model.notifyListeners();
    await tester.pump();
    expect(find.text('Stop'), findsOneWidget);
    expect(find.textContaining('Testing shops… 5 of 14'), findsOneWidget);
    expect(find.byKey(ValueKey('nav-tests-${area.id}')), findsOneWidget);
    await saveShot(tester, 'shop-tests-testing');
    await tester.tap(find.byKey(const ValueKey('shop-test-now')));
    await tester.pump();
    expect(cancel.cancelled, isTrue);
    model.shopTests.remove(area.id);
    model.notifyListeners();
    await settle(tester);

    // Test now: the fake shops answer nothing usable; the area counts as tested afterwards
    await tester.tap(find.byKey(const ValueKey('shop-test-now')));
    await testsDone(tester, w);
    expect(model.shopList(area.id)!['refreshed_at'], isNotNull);
    expect(find.textContaining('not tested yet'), findsNothing);
    expect(find.text('Test now'), findsOneWidget);
    await saveShot(tester, 'shop-tests-tested');
  });
}
