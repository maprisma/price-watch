// Codex's review of step 4 in the window: each fails on da9035e.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide TestWindow;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';

import 'helpers.dart';
import 'step4_window_test.dart' show ask;

void main() {
  testWidgets('3: a catalog-only helper with web search off is named, with the way out', (tester) async {
    await openWindow(tester, webSearch: false, helper: 'gemini', helperStates: [
      {'id': 'gemini', 'name': 'Gemini CLI', 'installed': true, 'signed_in': true, 'local': false},
    ]);
    await tester.tap(find.byKey(const ValueKey('nav-ask')));
    await settle(tester);
    expect(find.byKey(const ValueKey('ask-helper-issue')), findsOneWidget);
    expect(find.textContaining('can’t be limited to no web search'), findsWidgets);
  });

  testWidgets('5: a malformed budget is refused in the dialog, nothing thrown', (tester) async {
    await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('nav-ask')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('chip-budget')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('budget-amount')), '1,2,3');
    await tester.tap(find.byKey(const ValueKey('budget-ok')));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('budget-dialog')), findsOneWidget);
    expect(find.textContaining('Type an amount'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('budget-amount')), "1'200");
    await tester.tap(find.byKey(const ValueKey('budget-ok')));
    await settle(tester);
    expect(find.text('≈ €1,200.00 ± 15 %'), findsOneWidget);
  });

  testWidgets('6: unknown shipping: "+ shipping unknown", no budget verdict', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1000), askAnswer: jsonEncode({
      'products': [
        {'title': 'Yamaha C40II', 'model': 'C40II', 'offers': [{'url': 'https://noship.example/c40'}]},
      ],
    }));
    w.pages['https://noship.example/c40'] = Canned(200, body: productPage('Yamaha C40II', mpn: 'C40II', price: '990.00', shipping: null));
    await ask(tester, w, 'guitar under 1000 euro');
    expect(find.text('from €990.00 + shipping unknown · noship.example'), findsOneWidget);
    expect(find.textContaining('within your budget'), findsNothing);
  });

  testWidgets('7: a session left running is interrupted; Continue checking reads the rest', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1000));
    final c = readRequest('guitar', area: w.store.areas().first);
    final id = w.store.createSession('guitar', c, mode: 'web', now: testNow);
    w.store.addProposed(id, [
      ProposedProduct(title: 'Yamaha C40 II', model: 'C40II', offers: [(url: 'https://musik.example/yamaha-c40ii', shop: '', linkOnly: false)]),
    ]);
    w.store.db.execute("UPDATE search_sessions SET status = 'checking', owner_pid = 999999999, owner_start = '1' WHERE id = ?", [id]);
    w.state(tester).model.reload();
    await tester.tap(find.byKey(const ValueKey('nav-ask')));
    await settle(tester);
    expect(find.textContaining('interrupted'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('session-$id')));
    await settle(tester);
    expect(find.byKey(const ValueKey('ask-interrupted')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ask-continue')));
    for (var i = 0; i < 40 && w.search.job != null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    await settle(tester);
    expect(w.store.searchSession(id)!.status, 'done');
    expect(find.textContaining('from €993.90'), findsOneWidget);
    expect(w.asked, isEmpty);
  });
}
