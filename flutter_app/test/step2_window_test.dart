import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/home.dart';
import 'package:maprisma_price_watch/services.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/testing.dart';

import 'helpers.dart';

const shop = 'https://shop.example/p/cg182c';

void main() {
  testWidgets('a drop: unread on the sidebar and the card, the shop marked, read with one click', (tester) async {
    final w = await openWindow(tester);
    // the demo's second check: Musikhaus Beispiel €999 → €949 (the cheaper US offer is only an
    // AggregateOffer's lowPrice, flagged: it raises no alert)
    final e = w.store.alerts().single;
    expect([e.watchId, e.oldMinor, e.newMinor, e.shop], [1, 99900, 94900, 'Musikhaus Beispiel']);
    expect(find.descendant(of: find.byKey(const ValueKey('nav-watches')), matching: find.text('1 new')), findsOneWidget);
    expect(find.byKey(const ValueKey('unread-1')), findsOneWidget);
    expect(find.text('Dropped €999.00 → €949.00 at Musikhaus Beispiel'), findsOneWidget);
    expect(find.byKey(const ValueKey('dropped-$shop')), findsOneWidget);
    expect(find.text('Dropped from €999.00'), findsOneWidget);
    expect(find.byKey(const ValueKey('dropped-https://laden.example/4p')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('mark-read-1')));
    await settle(tester);
    expect(w.store.unreadCounts(), isEmpty);
    expect(find.byKey(const ValueKey('unread-1')), findsNothing);
    expect(find.byKey(const ValueKey('dropped-$shop')), findsNothing);
    expect(find.byKey(const ValueKey('nav-watches-alert')), findsNothing);
    // a drop found by the window's own Check now is shown here, not queued for a notification
    w.pages[shop] = Canned(200, body: fixture('jsonld_graph.html').replaceAll('"949.00"', '"899.00"'));
    await tester.tap(find.byKey(const ValueKey('check-now')));
    await settle(tester);
    final mine = w.store.alerts().first;
    expect([mine.newMinor, mine.notified], [89900, true]);
    expect(w.store.pendingAlerts().map((e) => e.id), isNot(contains(mine.id)));
  });

  testWidgets('collapsed sidebar: a dot on the Watches icon while drops are unread', (tester) async {
    await openWindow(tester, settings: {'sidebar_collapsed': true});
    expect(find.byKey(const ValueKey('nav-watches-alert')), findsOneWidget);
  });

  testWidgets('Runs: each batch with what it checked and found; a batch opens to its watches', (tester) async {
    final w = await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('nav-runs')));
    await settle(tester);
    expect(find.byKey(const ValueKey('runs-page')), findsOneWidget);
    final batches = w.store.batches();
    expect(batches.length, 3);
    expect(find.text('1 watch · 1 drop · 1 page blocked'), findsOneWidget);
    final drop = batches.firstWhere((b) => b.drops == 1);
    await tester.tap(find.byKey(ValueKey('batch-${drop.id}')));
    await settle(tester);
    final run = w.store.runs(batchId: drop.id).single;
    expect(find.byKey(ValueKey('run-${run['id']}')), findsOneWidget);
    expect(find.textContaining('dropped €999.00 → €949.00'), findsOneWidget);
    // a run's watch opens on the Watches page
    await tester.tap(find.byKey(ValueKey('run-${run['id']}')));
    await settle(tester);
    expect(find.byKey(const ValueKey('watches-page')), findsOneWidget);
  });

  testWidgets('Check all now is one batch under the core (paused watches left out)', (tester) async {
    final w = await openWindow(tester);
    final before = w.store.batches().length;
    await tester.tap(find.byKey(const ValueKey('action-check-all')));
    await settle(tester);
    expect(w.store.batches().length, before + 1);
    final b = w.store.batches().first;
    expect([b.trigger, b.watches], ['manual', 1], reason: 'the capo watch is paused, the strings have no pages');
  });

  testWidgets('Settings › Background checks: the timer on and off through systemctl --user, its state, Pause all', (tester) async {
    final w = await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    final toggle = find.byKey(const ValueKey('settings-background'));
    await tester.ensureVisible(toggle);
    await settle(tester);
    expect(find.textContaining('Off: checks run only when you press'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('settings-last-run')), matching: find.textContaining('1 watch')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('settings-next-due')), matching: find.text('Only when you check')), findsOneWidget);
    await tester.tap(find.descendant(of: toggle, matching: find.byType(Switch)));
    await settle(tester);
    expect(w.systemctl.calls.where((c) => c.contains('enable')).single, ['--user', 'enable', '--now', 'maprisma-price-watch.timer']);
    expect(find.textContaining('On: every minute'), findsOneWidget);
    expect(w.services.settings.read()['background_checks'], isTrue);
    // the guitar is due in 6 h after its last check (10:00): 16:00
    expect(find.descendant(of: find.byKey(const ValueKey('settings-next-due')), matching: find.text('2026-11-15 16:00 (in 6 h)')), findsOneWidget);
    await tester.tap(find.descendant(of: toggle, matching: find.byType(Switch)));
    await settle(tester);
    expect(w.systemctl.calls.where((c) => c.contains('disable')).single, ['--user', 'disable', '--now', 'maprisma-price-watch.timer']);
    expect(w.services.settings.read()['background_checks'], isFalse);
    // Pause all
    final pause = find.byKey(const ValueKey('settings-pause-all'));
    await tester.ensureVisible(pause);
    await tester.tap(find.descendant(of: pause, matching: find.byType(Switch)));
    await settle(tester);
    expect(w.services.settings.read()['checks_paused'], isTrue);
    expect(find.byKey(const ValueKey('settings-bar-icon')), findsOneWidget);
    expect(w.systemctl.calls.every((c) => c.first == '--user'), isTrue, reason: 'never system-wide');
  });

  testWidgets('not installed: the switch is off and says how to install', (tester) async {
    final w = await openWindow(tester);
    w.systemctl.installed = false;
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    final toggle = find.byKey(const ValueKey('settings-background'));
    await tester.ensureVisible(toggle);
    expect(find.text('The timer is not installed: run tools/install-local.'), findsOneWidget);
    expect(tester.widget<Switch>(find.descendant(of: toggle, matching: find.byType(Switch))).onChanged, isNull);
  });

  testWidgets('--show-watch and --page: a notification\'s Open selects the watch', (tester) async {
    final w = await openWindow(tester);
    final home = tester.state<PriceHomeState>(find.byType(PriceHome));
    await tester.tap(find.byKey(const ValueKey('nav-areas')));
    await settle(tester);
    w.state(tester).openWords(['--show-watch', '2']);
    await settle(tester);
    expect(home.section, Section.watches);
    expect(w.state(tester).model.selected, 2);
    expect(find.byKey(const ValueKey('vendor-https://capo.example/p')), findsOneWidget);
    w.state(tester).openWords(['--page', 'runs']);
    await settle(tester);
    expect(home.section, Section.runs);
    w.state(tester).openWords(['--show-watch', '99', '--page', 'nope']);
    await settle(tester);
    expect(home.section, Section.watches);
    expect(w.state(tester).model.selected, 2, reason: 'an unknown watch changes nothing');
  });

  testWidgets('Pause all from the bar (settings.json written by another process) shows in the open window', (tester) async {
    final w = await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    final pause = find.byKey(const ValueKey('settings-pause-all'));
    await tester.ensureVisible(pause);
    await settle(tester);
    expect(tester.widget<Switch>(find.descendant(of: pause, matching: find.byType(Switch))).value, isFalse);
    final asked = w.systemctl.calls.length;
    // `maprisma-price-watch-core pause-all on` from the tray: another writer of the same file
    SettingsStore(w.services.settings.file).set('checks_paused', true);
    w.state(tester).pollExternal();
    await settle(tester);
    expect(tester.widget<Switch>(find.descendant(of: pause, matching: find.byType(Switch))).value, isTrue);
    expect(find.descendant(of: find.byKey(const ValueKey('settings-next-due')), matching: find.text('Paused')), findsOneWidget);
    expect(w.systemctl.calls.length, greaterThan(asked), reason: 'the timer state is asked again');
    // nothing changed: nothing happens
    final again = w.systemctl.calls.length;
    w.state(tester).pollExternal();
    await settle(tester);
    expect(w.systemctl.calls.length, again);
  });

  test('the window reads what another process wrote (the timer\'s run)', () async {
    final dir = Directory.systemTemp.createTempSync('pw-poll-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = PriceStore.open('${dir.path}/watch.db');
    final other = PriceStore.open('${dir.path}/watch.db');
    addTearDown(store.close);
    addTearDown(other.close);
    final fetcher = Fetcher(transport: FakeTransport({}), resolver: fakeResolver(), gap: Duration.zero);
    final model = PriceModel(PriceServices(store: store, core: PriceWatchCore(store: store, fetcher: fetcher), settings: SettingsStore('${dir.path}/s.json'), readLook: () async => {}));
    expect(model.pollExternal(), isFalse);
    other.addWatch(Watch(title: 'From the CLI', areaId: 1));
    expect(model.pollExternal(), isTrue);
    expect(model.watches.single.title, 'From the CLI');
    expect(model.pollExternal(), isFalse);
  });
}
