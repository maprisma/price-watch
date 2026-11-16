import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/home.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'helpers.dart';

/// The window's calls to the runner ("hide", "busy", …).
List<String> recordWindow(WidgetTester tester) {
  final calls = <String>[];
  const window = MethodChannel('maprisma-price-watch/window');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(window, (call) async {
    calls.add(call.method);
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(window, null));
  return calls;
}

/// Opens the drop-down of a SettingsChoice row.
Future<void> tapChoice(WidgetTester tester, String key) async {
  final row = find.byKey(ValueKey(key));
  await tester.ensureVisible(row);
  await tester.tap(find.descendant(of: row, matching: find.byWidgetPredicate((w) => w is DropdownButton)));
}

void main() {
  testWidgets('three parts: sidebar, watch cards, the selected watch\'s vendor cards', (tester) async {
    final w = await openWindow(tester);
    expect(find.byKey(const ValueKey('sidebar')), findsOneWidget);
    expect(find.byKey(const ValueKey('watch-column')), findsOneWidget);
    expect(find.byKey(const ValueKey('watch-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('watch-3')), findsOneWidget);
    // best price with its change (the US shop dropped from $219 to $199)
    expect(find.text('€184.26'), findsWidgets);
    expect(find.byKey(const ValueKey('change-1')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('change-1')), matching: find.byIcon(Icons.arrow_downward)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('change-1')), matching: find.text('€18.52')), findsOneWidget);
    expect(find.byKey(const ValueKey('period-1')), findsOneWidget);
    expect(find.textContaining('Day 11 of 30'), findsOneWidget);
    expect(find.textContaining('Every 6 hours'), findsOneWidget);
    expect(find.text('Paused'), findsOneWidget);
    // vendor cards of watch 1: price, shipping, delivery, payment claims, link
    expect(find.byKey(const ValueKey('vendor-https://shop.example/p/cg182c')), findsOneWidget);
    expect(find.text('Delivery in 1–3 days'), findsOneWidget);
    expect(find.text('PayPal, Card (the shop’s claim)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('vendor-link-https://shop.example/p/cg182c')));
    expect(w.opened, ['https://shop.example/p/cg182c']);
    // a card collapses and opens again
    await tester.tap(find.byKey(const ValueKey('vendor-toggle-https://shop.example/p/cg182c')));
    await settle(tester);
    expect(find.text('Delivery in 1–3 days'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('vendor-toggle-https://shop.example/p/cg182c')));
    await settle(tester);
    expect(find.text('Delivery in 1–3 days'), findsOneWidget);
    // another watch
    await tester.tap(find.text('Capo deluxe'));
    await settle(tester);
    expect(find.byKey(const ValueKey('vendor-https://capo.example/p')), findsOneWidget);
    expect(find.byKey(const ValueKey('vendor-https://shop.example/p/cg182c')), findsNothing);
  });

  testWidgets('the sidebar collapses to a rail and remembers it', (tester) async {
    final w = await openWindow(tester);
    expect(tester.getSize(find.byKey(const ValueKey('sidebar'))).width, PriceSidebar.width + 8);
    expect(find.text('Guitar shops'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
    await settle(tester);
    expect(tester.getSize(find.byKey(const ValueKey('sidebar'))).width, PriceSidebar.railWidth + 8);
    expect(w.services.settings.read()['sidebar_collapsed'], isTrue);
    expect(find.byKey(const ValueKey('nav-list-1')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('sidebar-toggle')));
    await settle(tester);
    expect(tester.getSize(find.byKey(const ValueKey('sidebar'))).width, PriceSidebar.width + 8);
  });

  testWidgets('the divider resizes the watch column; the width is remembered', (tester) async {
    final w = await openWindow(tester);
    final before = tester.getSize(find.byKey(const ValueKey('watch-column'))).width;
    expect(before, defaultWatchColumn);
    await tester.drag(find.byKey(const ValueKey('column-divider')), const Offset(120, 0));
    await settle(tester);
    final after = tester.getSize(find.byKey(const ValueKey('watch-column'))).width;
    expect(after, closeTo(before + 120, 25));
    expect(w.services.settings.read()['watch_column_width'], after.round());
    await tester.drag(find.byKey(const ValueKey('column-divider')), const Offset(-2000, 0));
    await settle(tester);
    expect(tester.getSize(find.byKey(const ValueKey('watch-column'))).width, minWatchColumn);
  });

  testWidgets('the vendor column hides and comes back (button, strip, ]); remembered', (tester) async {
    final w = await openWindow(tester);
    final narrow = tester.getSize(find.byKey(const ValueKey('watch-column'))).width;
    await tester.tap(find.byKey(const ValueKey('vendors-hide')));
    await settle(tester);
    expect(find.byKey(const ValueKey('check-now')), findsNothing);
    expect(find.byKey(const ValueKey('vendor-strip')), findsOneWidget);
    expect(tester.getSize(find.byKey(const ValueKey('watch-column'))).width, greaterThan(narrow + 400));
    expect(w.services.settings.read()['vendors_collapsed'], isTrue);
    // choosing another watch doesn't bring it back
    await tester.tap(find.text('Capo deluxe'));
    await settle(tester);
    expect(find.byKey(const ValueKey('vendor-strip')), findsOneWidget);
    expect(w.state(tester).model.selected, 2);
    await tester.tap(find.byKey(const ValueKey('vendors-show')));
    await settle(tester);
    expect(find.byKey(const ValueKey('vendor-https://capo.example/p')), findsOneWidget);
    expect(w.services.settings.read()['vendors_collapsed'], isFalse);
    // ] hides and shows
    await key(tester, LogicalKeyboardKey.bracketRight, character: ']');
    expect(find.byKey(const ValueKey('vendor-strip')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.bracketRight, character: ']');
    expect(find.byKey(const ValueKey('vendor-strip')), findsNothing);
    expect(find.byKey(const ValueKey('check-now')), findsOneWidget);
  });

  testWidgets('a hidden vendor column stays hidden at the next start', (tester) async {
    await openWindow(tester, settings: {'vendors_collapsed': true});
    expect(find.byKey(const ValueKey('vendor-strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('column-divider')), findsNothing);
  });

  testWidgets('new watch: paste pages, preview, save; it starts from the default set', (tester) async {
    final w = await openWindow(tester);
    w.state(tester).model.makeDefault(2); // Quick look: 7 days, every 3 hours, delivery within 3 days, PayPal
    await tester.tap(find.byKey(const ValueKey('action-new-watch')));
    await settle(tester);
    expect(find.text('Quick look (default)'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('watch-urls')), 'https://laden.example/4p');
    await tester.tap(find.byKey(const ValueKey('watch-preview')));
    await settle(tester);
    expect(find.textContaining('Alhambra 4P · €1,299.00'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('watch-title'))).controller!.text, 'Alhambra 4P');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('watch-gtin'))).controller!.text, '8434000123456');
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    final made = w.store.watches().last;
    expect((made.title, made.periodDays, made.intervalMinutes, made.maxDeliveryDays), ('Alhambra 4P', 7, 180, 3));
    expect(made.paymentMethods, ['paypal']);
    expect(find.byKey(ValueKey('watch-${made.id}')), findsOneWidget);
  });

  testWidgets('the parameter dialog edits every field and refuses broken input', (tester) async {
    final w = await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('watch-params-1')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('watch-urls')), 'http://plain.example/');
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    expect(find.byKey(const ValueKey('dialog-error')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('watch-urls')), 'https://shop.example/p/cg182c');
    await tester.ensureVisible(find.byKey(const ValueKey('pay-card')));
    await tester.tap(find.byKey(const ValueKey('pay-card')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('param-interval')));
    await tapChoice(tester, 'param-interval');
    await settle(tester);
    await tester.tap(find.text('Every hour').last);
    await settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('param-drop')));
    await tapChoice(tester, 'param-drop');
    await settle(tester);
    await tester.tap(find.text('At least some percent lower').last);
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('drop-value')), '12');
    await settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('param-paused')));
    await tester.tap(find.byKey(const ValueKey('param-paused')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    final saved = w.store.watch(1)!;
    expect(saved.seedUrls, ['https://shop.example/p/cg182c']);
    expect(saved.paymentMethods, ['paypal', 'card']);
    expect(saved.intervalMinutes, 60);
    expect(saved.dropRule.toJson(), {'kind': 'percent', 'value': 12});
    expect(saved.paused, isTrue);
    expect(w.store.offers(1).map((o) => o.url), ['https://shop.example/p/cg182c'], reason: 'shops no longer listed are dropped');
  });

  testWidgets('a broken target price disables Save; a parameter set\'s target shows in the field', (tester) async {
    final w = await openWindow(tester);
    w.store.addParamSet(ParamSet(name: 'Target', areaId: 2, dropRule: const DropRule.below(50000)));
    w.state(tester).model.reload();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('watch-params-1')));
    await settle(tester);
    FilledButton save() => tester.widget<FilledButton>(find.byKey(const ValueKey('watch-save')));
    await tapChoice(tester, 'param-drop');
    await settle(tester);
    await tester.tap(find.text('Below a target price').last);
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('drop-value')), 'lots');
    await settle(tester);
    expect(save().onPressed, isNull, reason: 'an unreadable target never saves the old one');
    await tapChoice(tester, 'start-from');
    await settle(tester);
    await tester.tap(find.text('Target').last);
    await settle(tester);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('drop-value'))).controller!.text, '500.00');
    expect(save().onPressed, isNotNull);
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    expect(w.store.watch(1)!.dropRule.toJson(), {'kind': 'below', 'value': 50000});
  });

  testWidgets('changing an amount watch to another currency requires a new target', (tester) async {
    final w = await openWindow(tester);
    w.store.updateWatch(w.store.watch(1)!.copyWith(dropRule: const DropRule.below(50000)));
    w.state(tester).model.reload();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('watch-params-1')));
    await settle(tester);
    await tapChoice(tester, 'param-area');
    await settle(tester);
    await tester.tap(find.text('America').last);
    await settle(tester);
    final save = tester.widget<FilledButton>(find.byKey(const ValueKey('watch-save')));
    expect(save.onPressed, isNull);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('drop-value'))).controller!.text, isEmpty);
    await tester.ensureVisible(find.byKey(const ValueKey('drop-value')));
    await tester.enterText(find.byKey(const ValueKey('drop-value')), '300');
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    expect(w.store.watch(1)!.areaId, 3);
    expect(w.store.watch(1)!.dropRule, const DropRule.below(30000));
  });

  testWidgets('applying a set with the same target as before shows it again and enables Save', (tester) async {
    final w = await openWindow(tester);
    w.store.updateWatch(w.store.watch(1)!.copyWith(dropRule: const DropRule.below(50000)));
    w.store.addParamSet(ParamSet(name: 'Target', areaId: 2, dropRule: const DropRule.below(50000)));
    w.state(tester).model.reload();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('watch-params-1')));
    await settle(tester);
    FilledButton save() => tester.widget<FilledButton>(find.byKey(const ValueKey('watch-save')));
    String shown() => tester.widget<TextField>(find.byKey(const ValueKey('drop-value'))).controller!.text;
    expect(shown(), '500.00');
    await tester.ensureVisible(find.byKey(const ValueKey('drop-value')));
    await tester.enterText(find.byKey(const ValueKey('drop-value')), 'lots');
    await settle(tester);
    expect(save().onPressed, isNull);
    await tapChoice(tester, 'start-from');
    await settle(tester);
    await tester.tap(find.text('Target').last);
    await settle(tester);
    expect(shown(), '500.00', reason: 'the field shows the applied value, not the broken text');
    expect(save().onPressed, isNotNull);
  });

  testWidgets('Esc: menu, then dialog, then a field, then a side page, then the window hides', (tester) async {
    final calls = recordWindow(tester);
    await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('watch-params-1')));
    await settle(tester);
    await tapChoice(tester, 'param-area');
    await settle(tester);
    expect(find.text('Japan'), findsWidgets);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('watch-save')), findsOneWidget, reason: 'the menu closed, the dialog stays');
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('watch-save')), findsNothing);
    expect(calls, isNot(contains('hide')));
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    expect(find.byKey(const ValueKey('settings-page')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('settings-page')), findsNothing);
    expect(find.byKey(const ValueKey('watches-page')), findsOneWidget);
    expect(calls, isNot(contains('hide')));
    await key(tester, LogicalKeyboardKey.escape);
    expect(calls, contains('hide'));
  });

  testWidgets('a guarded close resets the page before the window can reopen', (tester) async {
    final calls = recordWindow(tester);
    final w = await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    expect(find.byKey(const ValueKey('settings-page')), findsOneWidget);
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'maprisma-price-watch/window',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('close-request')),
      (_) {},
    );
    await settle(tester);
    expect(w.state(tester).home.currentState!.section, Section.watches);
    expect(calls, contains('close'));
  });

  testWidgets('Esc in a text field leaves it first', (tester) async {
    final calls = recordWindow(tester);
    await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('nav-list-1')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('add-vendor')));
    await settle(tester);
    await key(tester, LogicalKeyboardKey.escape); // the dialog (focus in its field) closes
    expect(find.byKey(const ValueKey('vendor-save')), findsNothing);
    await key(tester, LogicalKeyboardKey.escape); // side page: back
    expect(find.byKey(const ValueKey('watches-page')), findsOneWidget);
    expect(calls, isNot(contains('hide')));
  });

  testWidgets('pin: a shop goes into a list from its card, and a new list from the menu', (tester) async {
    // the cards are taller with the shops' trust badges (step 3)
    final w = await openWindow(tester, size: const Size(1280, 1200));
    await tester.tap(find.byKey(const ValueKey('pin-https://laden.example/4p')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('pin-list-1')));
    await settle(tester);
    expect(w.store.vendorList(1)!.vendors.map((v) => v.domains.single), contains('laden.example'));
    expect(find.descendant(of: find.byKey(const ValueKey('vendor-https://laden.example/4p')), matching: find.text('Guitar shops')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pin-https://us.example/guitar')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('pin-new-list')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('name-field')), 'America');
    await tester.tap(find.byKey(const ValueKey('name-ok')));
    await settle(tester);
    final made = w.store.vendorLists().firstWhere((l) => l.name == 'America');
    expect(made.vendors.single.domains, ['us.example']);
    // pinned again: out of the list
    await tester.tap(find.byKey(const ValueKey('nav-watches')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('pin-https://laden.example/4p')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('pin-list-1')));
    await settle(tester);
    expect(w.store.vendorList(1)!.vendors.map((v) => v.domains.single), isNot(contains('laden.example')));
  });

  testWidgets('vendor lists in the sidebar: new, rename, mode, add a shop, delete with a confirmation', (tester) async {
    final w = await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('nav-new-list')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('name-field')), 'Strings');
    await tester.tap(find.byKey(const ValueKey('name-ok')));
    await settle(tester);
    final id = w.store.vendorLists().last.id;
    expect(find.byKey(ValueKey('nav-list-$id')), findsOneWidget);
    expect(find.text('Strings'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('list-rename')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('name-field')), 'Guitar strings');
    await tester.tap(find.byKey(const ValueKey('name-ok')));
    await settle(tester);
    expect(w.store.vendorList(id)!.name, 'Guitar strings');
    await tester.tap(find.text('Only'));
    await settle(tester);
    expect(w.store.vendorList(id)!.mode, 'only');
    await tester.tap(find.byKey(const ValueKey('add-vendor')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('vendor-name')), 'Thomann');
    await tester.enterText(find.byKey(const ValueKey('vendor-domains')), 'not a domain!');
    await tester.tap(find.byKey(const ValueKey('vendor-save')));
    await settle(tester);
    expect(find.byKey(const ValueKey('vendor-error')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('vendor-domains')), 'https://www.thomann.de/de/');
    await tester.tap(find.byKey(const ValueKey('vendor-save')));
    await settle(tester);
    expect(w.store.vendorList(id)!.vendors.single.domains, ['thomann.de']);
    await tester.tap(find.byKey(const ValueKey('list-delete')));
    await settle(tester);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(w.store.vendorList(id), isNotNull);
    await tester.tap(find.byKey(const ValueKey('list-delete')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('confirm-delete')));
    await settle(tester);
    expect(w.store.vendorList(id), isNull);
    expect(find.byKey(ValueKey('nav-list-$id')), findsNothing);
  });

  testWidgets('default parameters: a new set, made default; areas: a new one', (tester) async {
    final w = await openWindow(tester);
    await tester.tap(find.byKey(const ValueKey('nav-params')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('set-add')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('set-name')), 'Long and patient');
    await tester.tap(find.byKey(const ValueKey('set-default')));
    await tester.ensureVisible(find.byKey(const ValueKey('param-days')));
    await tapChoice(tester, 'param-days');
    await settle(tester);
    await tester.tap(find.text('90 days').last);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('set-save')));
    await settle(tester);
    expect(w.store.defaultParamSet().name, 'Long and patient');
    expect(w.store.defaultParamSet().periodDays, 90);
    await tester.tap(find.byKey(const ValueKey('set-make-default-1')));
    await settle(tester);
    expect(w.store.defaultParamSet().id, 1);
    await tester.tap(find.byKey(const ValueKey('nav-areas')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('area-add')));
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('area-name')), 'Switzerland');
    await tester.enterText(find.byKey(const ValueKey('area-countries')), 'ch, li');
    await tester.tap(find.byKey(const ValueKey('area-save')));
    await settle(tester);
    expect(w.store.areas().last.countries, ['CH', 'LI']);
    expect(find.descendant(of: find.byKey(const ValueKey('areas-page')), matching: find.text('Switzerland')), findsOneWidget);
    expect(find.byKey(ValueKey('nav-tests-${w.store.areas().last.id}')), findsOneWidget, reason: 'its shop tests in the sidebar');
  });

  testWidgets('appearance: the sun/moon button switches, a long press follows the desktop again', (tester) async {
    final w = await openWindow(tester);
    Brightness shown() => Theme.of(tester.element(find.byKey(const ValueKey('sidebar')))).brightness;
    Color accent() => Theme.of(tester.element(find.byKey(const ValueKey('sidebar')))).colorScheme.primary;
    expect(shown(), Brightness.dark);
    await tester.tap(find.byKey(const ValueKey('appearance-toggle')));
    await settle(tester);
    expect(shown(), Brightness.light);
    expect(accent(), const Color(0xffe78a4e), reason: 'the desktop\'s accent stays');
    expect(w.services.settings.read()['appearance'], 'light');
    await tester.tap(find.byKey(const ValueKey('appearance-toggle')));
    await settle(tester);
    expect(shown(), Brightness.dark);
    expect(w.services.settings.read()['appearance'], 'dark');
    await tester.longPress(find.byKey(const ValueKey('appearance-toggle')));
    await settle(tester);
    expect(w.services.settings.read()['appearance'], 'desktop');
    expect(shown(), Brightness.dark);
    // the setting in Settings
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    await tapChoice(tester, 'settings-appearance');
    await settle(tester);
    await tester.tap(find.text('Light').last);
    await settle(tester);
    expect(shown(), Brightness.light);
  });

  testWidgets('check now: samples written, the card follows; the AI link opens Maprisma Settings', (tester) async {
    final w = await openWindow(tester);
    final before = w.store.samples(1).length;
    await tester.tap(find.byKey(const ValueKey('check-now')));
    await settle(tester);
    expect(w.store.samples(1).length, before + 3);
    expect(find.text('no change'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await settle(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('settings-ai-open')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('settings-ai-open')));
    await settle(tester);
    expect(w.opened, ['maprisma-settings --page ai']);
  });

  testWidgets('first start: an empty state with one action', (tester) async {
    await openWindow(tester, demo: false);
    expect(find.byKey(const ValueKey('no-watches')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('empty-new-watch')));
    await settle(tester);
    expect(find.text('Standard (default)'), findsOneWidget);
  });
}
