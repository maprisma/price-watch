import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/theme.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'helpers.dart';

const laden = 'https://laden.example/4p';
const shop = 'https://shop.example/p/cg182c';

Finder inCard(String url, Finder f) => find.descendant(of: find.byKey(ValueKey('vendor-$url')), matching: f);

void main() {
  testWidgets('vendor cards carry the shop’s trust badge, coloured by level', (tester) async {
    final w = await openWindow(tester, trust: true, size: const Size(1280, 1100));
    expect(inCard(laden, find.text('Review advised')), findsOneWidget);
    expect(inCard(shop, find.text('Few observed concerns')), findsOneWidget);
    expect(inCard('https://us.example/guitar', find.text('Insufficient evidence')), findsOneWidget);
    // a shop never checked yet (Amazon is link only): still its badge, from its domain
    expect(find.byKey(const ValueKey('trust-https://www.amazon.de/dp/B000')), findsOneWidget);
    final s = w.store.shopByKey('laden.example')!;
    expect(w.store.offers(1).where((o) => o.shopId == s.id).length, 1);
    // the colour is the palette's yellow for "Review advised", its green for "few concerns"
    final context = tester.element(find.byKey(const ValueKey('trust-$laden')));
    expect(tester.widget<Text>(inCard(laden, find.text('Review advised'))).style?.color, markColors(context).fresh);
    expect(tester.widget<Text>(inCard(shop, find.text('Few observed concerns'))).style?.color, markColors(context).running);
  });

  testWidgets('the evidence panel: each signal with source and date, what could not be checked, lookup links', (tester) async {
    final w = await openWindow(tester, trust: true, size: const Size(1280, 1100));
    await tester.tap(find.byKey(const ValueKey('trust-$laden')));
    await settle(tester);
    expect(find.byKey(const ValueKey('evidence-dialog')), findsOneWidget);
    expect(find.text('2 concerns found: look at the evidence before you buy.'), findsOneWidget);
    expect(find.text('The registry says the domain was registered on 2026-10-20, 25 days ago.'), findsOneWidget);
    expect(find.text('The shop’s certificate was not valid when its home page was read.'), findsOneWidget);
    expect(find.text('Impressum: the shop’s certificate is not valid, so its pages were not read.'), findsOneWidget);
    expect(find.textContaining('PayPal, Invoice. The shop’s claim, not checked at the checkout; it earns nothing.'), findsOneWidget);
    expect(find.textContaining('rdap.example · 2026-11-15 · until 2026-11-22'), findsOneWidget);
    expect(find.text('Google Safe Browsing: off (no API key in Settings).'), findsOneWidget);
    expect(find.text('Warning lists are not searched automatically: use the lookup links.'), findsOneWidget);
    // the Fakeshop-Finder takes the address in its own field: copied, then opened
    await tester.ensureVisible(find.byKey(const ValueKey('lookup-fakeshop_finder')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lookup-fakeshop_finder')));
    await settle(tester);
    expect(w.copied, ['laden.example']);
    expect(w.opened.last, fakeshopFinderUrl);
    expect(find.text('laden.example is on the clipboard: paste it into the Fakeshop-Finder.'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('lookup-watchlist_internet')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lookup-watchlist_internet')));
    await settle(tester);
    expect(w.opened.last, 'https://www.watchlist-internet.at/?s=laden.example');
    await tester.ensureVisible(find.byKey(const ValueKey('lookup-web_search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('lookup-web_search')));
    await settle(tester);
    expect(w.opened.last, startsWith('https://duckduckgo.com/?q=%22laden.example%22'));
    // Check again asks the registry once more
    final before = w.transport.urls.where((u) => u.contains('rdap.example/domain/laden.example')).length;
    await tester.ensureVisible(find.byKey(const ValueKey('evidence-refresh')));
    await tester.tap(find.byKey(const ValueKey('evidence-refresh')));
    await settle(tester);
    expect(w.transport.urls.where((u) => u.contains('rdap.example/domain/laden.example')).length, before + 1);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('evidence-dialog')), findsNothing);
  });

  testWidgets('attach a warning: the level becomes "Source warning" with the source named; removed again', (tester) async {
    final w = await openWindow(tester, trust: true, size: const Size(1280, 1100));
    await tester.tap(find.byKey(const ValueKey('trust-$shop')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('attach-warning')));
    await tester.tap(find.byKey(const ValueKey('attach-warning')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('warning-save')));
    await settle(tester);
    expect(find.byKey(const ValueKey('warning-error')), findsOneWidget, reason: 'a source is needed');
    await tester.enterText(find.byKey(const ValueKey('warning-source')), 'Watchlist Internet');
    await tester.enterText(find.byKey(const ValueKey('warning-url')), 'ftp://nope');
    await tester.tap(find.byKey(const ValueKey('warning-save')));
    await settle(tester);
    expect(find.text('The address must start with https://.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('warning-url')), 'https://www.watchlist-internet.at/fake-shops/shop-example/');
    await tester.enterText(find.byKey(const ValueKey('warning-date')), '2026-11-02');
    await tester.tap(find.byKey(const ValueKey('warning-save')));
    await settle(tester);
    final warning = w.store.warnings(w.store.shopByKey('shop.example')!.id).single;
    expect([warning.source, warning.kind, warning.url], ['Watchlist Internet', 'fraud', 'https://www.watchlist-internet.at/fake-shops/shop-example/']);
    expect(find.descendant(of: find.byKey(const ValueKey('evidence-level')), matching: find.text('Watchlist Internet warns about this domain (2026-11-02).')), findsOneWidget);
    expect(find.byKey(ValueKey('warning-${warning.id}')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('evidence-close')));
    await settle(tester);
    expect(inCard(shop, find.text('Source warning')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('nav-shops')), matching: find.text('1 warned')), findsOneWidget);
    // problem reports are worded as such
    await tester.tap(find.byKey(const ValueKey('trust-$shop')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(ValueKey('warning-remove-${warning.id}')));
    await tester.tap(find.byKey(ValueKey('warning-remove-${warning.id}')));
    await settle(tester);
    expect(w.store.warnings(w.store.shopByKey('shop.example')!.id), isEmpty);
    await tester.ensureVisible(find.byKey(const ValueKey('attach-warning')));
    await tester.tap(find.byKey(const ValueKey('attach-warning')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('warning-source')), 'Trustpilot');
    await tester.tap(find.text('Problem reports'));
    await tester.enterText(find.byKey(const ValueKey('warning-date')), '2026-10-01');
    await tester.tap(find.byKey(const ValueKey('warning-save')));
    await settle(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('evidence-level')), matching: find.text('Trustpilot lists problem reports about this domain (2026-10-01).')), findsOneWidget);
  });

  testWidgets('notes: private, saved with the button, no weight', (tester) async {
    final w = await openWindow(tester, trust: true, size: const Size(1280, 1100));
    await tester.tap(find.byKey(const ValueKey('trust-$laden')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('shop-notes')));
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('shop-notes-save'))).onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('shop-notes')), 'Phoned them: nobody answered.');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('shop-notes-save')));
    await settle(tester);
    final s = w.store.shopByKey('laden.example')!;
    expect(s.notes, 'Phoned them: nobody answered.');
    expect(w.services.store.signals(s.id).length, greaterThan(0));
    expect(assessShop(w.store, s.id, now: testNow)!.level, TrustLevel.reviewAdvised);
  });

  testWidgets('Shops page: every shop with level, watches, notes, warnings; worst first; Esc back to the list', (tester) async {
    final w = await openWindow(tester, trust: true, size: const Size(1280, 1100));
    final ladenShop = w.store.shopByKey('laden.example')!;
    w.store.setShopNotes(ladenShop.id, 'Asked about the delivery time');
    w.state(tester).model.reload();
    await tester.tap(find.byKey(const ValueKey('nav-shops')));
    await settle(tester);
    expect(find.byKey(const ValueKey('shops-page')), findsOneWidget);
    final rows = tester.widgetList(find.byWidgetPredicate((x) => x.key is ValueKey && '${(x.key as ValueKey).value}'.startsWith('shop-row-'))).map((x) => (x.key as ValueKey).value).toList();
    expect(rows.first, 'shop-row-${ladenShop.id}', reason: 'Review advised before the rest');
    expect(find.textContaining('In: Yamaha CG182C classical guitar'), findsWidgets);
    expect(find.textContaining('Note: Asked about the delivery time'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('shop-row-${ladenShop.id}')));
    await settle(tester);
    expect(find.byKey(ValueKey('evidence-${ladenShop.id}')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('shops-page')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('watches-page')), findsOneWidget);
  });

  testWidgets('expired evidence is shown apart as older, not current, and doesn’t count (Codex finding 4)', (tester) async {
    final w = await openWindow(tester, trust: true, size: const Size(1280, 1100));
    final s = w.store.shopByKey('laden.example')!;
    for (final kind in ['rdap', 'tls']) {
      final old = w.store.signals(s.id).firstWhere((x) => x.kind == kind);
      w.store.putSignal(ShopSignal(shopId: s.id, kind: kind, state: old.state, detail: old.detail, source: old.source, observedAt: DateTime(2026, 10, 1), expiresAt: DateTime(2026, 10, 8)));
    }
    w.state(tester).model.reload();
    await settle(tester);
    expect(inCard(laden, find.text('Insufficient evidence')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('trust-$laden')));
    await settle(tester);
    expect(find.byKey(const ValueKey('evidence-stale')), findsOneWidget);
    expect(find.byKey(const ValueKey('stale-rdap')), findsOneWidget);
    expect(find.byKey(const ValueKey('reason-rdap')), findsNothing);
    expect(find.text('Domain age: what was found is older and no longer current.'), findsOneWidget);
  });

  testWidgets('Shops page: notes and warnings from before the shop list was corrected are assigned or deleted (Codex round 2)', (tester) async {
    final w = await openWindow(tester, trust: true, size: const Size(1280, 1100));
    for (final d in ['example', 'old.example']) {
      w.store.db.execute("INSERT INTO shops (key, domain, notes, unassigned, created_at, updated_at) VALUES ('unassigned:0:$d', '$d', 'old note $d', 1, '2026-11-01T00:00:00Z', '2026-11-01T00:00:00Z')");
    }
    final first = w.store.shops().firstWhere((s) => s.unassigned && s.domain == 'example');
    final second = w.store.shops().firstWhere((s) => s.unassigned && s.domain == 'old.example');
    w.store.addWarning(ShopWarning(shopId: first.id, source: 'Watchlist Internet', date: DateTime(2026, 11, 2)));
    w.state(tester).model.reload();
    await tester.tap(find.byKey(const ValueKey('nav-shops')));
    await settle(tester);
    expect(find.byKey(const ValueKey('unassigned-section')), findsOneWidget);
    expect(find.byKey(ValueKey('shop-row-${first.id}')), findsNothing, reason: 'not a shop in the list');
    await tester.ensureVisible(find.byKey(ValueKey('unassigned-assign-${first.id}')));
    await tester.tap(find.byKey(ValueKey('unassigned-assign-${first.id}')));
    await settle(tester);
    final laden = w.store.shopByKey('laden.example')!;
    await tester.tap(find.byKey(ValueKey('assign-to-${laden.id}')));
    await settle(tester);
    expect(w.store.shop(first.id), isNull);
    expect(w.store.shop(laden.id)!.notes, 'old note example');
    expect(w.store.warnings(laden.id).single.source, 'Watchlist Internet');
    expect(find.descendant(of: find.byKey(ValueKey('shop-row-${laden.id}')), matching: find.text('Source warning')), findsOneWidget);
    await tester.ensureVisible(find.byKey(ValueKey('unassigned-delete-${second.id}')));
    await tester.tap(find.byKey(ValueKey('unassigned-delete-${second.id}')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('unassigned-delete-ok')));
    await settle(tester);
    expect(w.store.shop(second.id), isNull);
    expect(find.byKey(const ValueKey('unassigned-section')), findsNothing);
  });

  testWidgets('vendor lists show the shop’s level too', (tester) async {
    final w = await openWindow(tester, trust: true);
    await tester.tap(find.byKey(const ValueKey('nav-list-1')));
    await settle(tester);
    final vendor = w.store.vendorList(1)!.vendors.firstWhere((v) => v.name == 'Musikhaus Beispiel');
    expect(find.descendant(of: find.byKey(ValueKey('vendor-trust-${vendor.id}')), matching: find.text('Few observed concerns')), findsOneWidget);
  });

  testWidgets('Settings › Shop trust: lookups on/off, how often, the Safe Browsing key', (tester) async {
    final w = await openWindow(tester, trust: true, size: const Size(1280, 1800));
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    expect(find.textContaining('Google’s free API is for non-commercial use'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-trust-checks')));
    await settle(tester);
    expect(w.services.settings.read()['trust_checks'], isFalse);
    expect(find.descendant(of: find.byKey(const ValueKey('settings-safe-browsing')), matching: find.text('Off')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings-safe-browsing-edit')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('safe-browsing-field')), 'AIzaTestKey1234');
    await tester.tap(find.byKey(const ValueKey('safe-browsing-save')));
    await settle(tester);
    expect(w.store.meta(safeBrowsingMeta), 'AIzaTestKey1234');
    expect(find.text('On: key ending in 1234'), findsOneWidget);
    expect(w.services.settings.read().containsValue('AIzaTestKey1234'), isFalse, reason: 'never in settings.json');
    await tester.tap(find.byKey(const ValueKey('settings-safe-browsing-edit')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('safe-browsing-remove')));
    await settle(tester);
    expect(w.store.meta(safeBrowsingMeta), '');
    await tester.tap(find.descendant(of: find.byKey(const ValueKey('settings-trust-days')), matching: find.byType(DropdownButton<int>)));
    await settle(tester);
    await tester.tap(find.text('14 days').last);
    await settle(tester);
    expect(w.services.settings.read()['trust_refresh_days'], 14);
  });
}
