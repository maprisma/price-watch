import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/app.dart';
import 'package:maprisma_price_watch/appearance.dart';
import 'package:maprisma_price_watch/skin.dart';
import 'package:maprisma_price_watch/theme.dart';
import 'package:maprisma_ui/window_style.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'helpers.dart';

void main() {
  // The skins themselves (ids, colours, recipes) are tested in maprisma-kit; here only the
  // app's wrapper: the kit's classic recipe with the app's corner radius.
  group('App Skins wrapper', () {
    const colors = {'background': '#202020', 'foreground': '#eeeeee', 'accent': '#3584e4'};

    test('applySkinToTheme is the kit applySkin with the app corners', () {
      final base = appTheme(Brightness.dark, colors, 10);
      expect(identical(applySkinToTheme(base, 'native'), base), isTrue);
      expect(identical(applySkinToTheme(base, null), base), isTrue);
      for (final id in appSkins.skip(1)) {
        expect(applySkinToTheme(base, id) == applySkin(base, id, radius: 10), isTrue, reason: id);
        expect(applySkinToTheme(base, id, radius: 4) == applySkin(base, id, radius: 4), isTrue, reason: id);
      }
      final card = applySkinToTheme(base, 'zen').cardTheme.shape! as RoundedRectangleBorder;
      expect(card.borderRadius, BorderRadius.circular(10));
      final plain = ThemeData();
      expect((applySkinToTheme(plain, 'zen').cardTheme.shape! as RoundedRectangleBorder).borderRadius, BorderRadius.circular(12));
      expect(applySkinToTheme(base, 'disco').extension<AppSkin>()!.skin, 'disco');
    });

    test('appTheme takes the skin colours over the desktop palette', () {
      for (final id in appSkins.skip(1)) {
        final style = skinStyle(id)!;
        final theme = appTheme(Brightness.light, colors, 10, skin: id);
        expect(theme.colorScheme.primary, style.accent, reason: id);
        // Parts the skin itself leaves alone come from the merged palette, not the desktop's.
        expect(theme.cardColor, style.windowBg, reason: id);
      }
      expect(appTheme(Brightness.light, colors, 10, skin: 'native').colorScheme.primary, const Color(0xff3584e4));
    });

    test('skin labels go through the app catalog', () {
      configureLanguage('de');
      addTearDown(() => configureLanguage('en'));
      expect(skinLabel('native', tr), 'Nativ');
      expect(skinLabel('zen', tr), 'Zen');
    });
  });

  test('applySkinToTheme and appearanceTheme compose cleanly with withWindowAlpha', () {
    final base = appTheme(Brightness.light, const {'background': '#f5f5f5', 'foreground': '#111111', 'accent': '#3584e4'}, 12);
    expect(identical(applySkinToTheme(base, 'native'), base), isTrue);

    final skinned = appearanceTheme(Brightness.light, const {'background': '#f5f5f5', 'foreground': '#111111', 'accent': '#3584e4'}, 10, 'light', skin: 'zen');
    expect(skinned.brightness, Brightness.dark);
    expect(skinned.colorScheme.primary, const Color(0xff52b798));
    expect(skinned.scaffoldBackgroundColor, const Color(0xff141d1c));
    expect(skinned.colorScheme.onSurface, const Color(0xffe2f0ec));
    final shape = skinned.cardTheme.shape! as RoundedRectangleBorder;
    expect(shape.side.width, 1.0);
    expect(shape.side.color.toARGB32(), const Color(0xff64c2a4).withValues(alpha: 0.48).toARGB32());

    final glassy = withWindowAlpha(skinned, glassyAlpha);
    expect(glassy.scaffoldBackgroundColor.a, closeTo(glassyAlpha, 0.01));
    expect(glassy.cardTheme.color!.a, closeTo((1 + glassyAlpha) / 2, 0.01));
    expect(glassy.dialogTheme.backgroundColor!.a, closeTo(1.0, 0.01));
    expect((glassy.cardTheme.shape! as RoundedRectangleBorder).side.width, 1.0);
  });

  test('SettingsStore persists non-native skin and omits skin key when saving native', () {
    final dir = Directory.systemTemp.createTempSync('price-watch-skin-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/settings.json');
    final store = SettingsStore(file.path);

    expect(store.read()[skinKey], 'native');
    store.set(skinKey, 'cozy');
    expect(store.read()[skinKey], 'cozy');
    expect((jsonDecode(file.readAsStringSync()) as Map)[skinKey], 'cozy');

    store.set(skinKey, 'native');
    expect(store.read()[skinKey], 'native');
    expect((jsonDecode(file.readAsStringSync()) as Map).containsKey(skinKey), isFalse);

    file.writeAsStringSync('{"skin": "invalid"}');
    expect(store.read()[skinKey], 'native');
    expect(() => store.set(skinKey, 'invalid'), throwsArgumentError);
  });

  testWidgets('Settings page changes skin live and persists it', (tester) async {
    final w = await openWindow(tester);
    tester.state<PriceWatchAppState>(find.byType(PriceWatchApp)).openWords(const ['--page', 'settings']);
    await settle(tester);

    final skinControl = find.byKey(const ValueKey('settings-skin'));
    expect(skinControl, findsOneWidget);
    expect(find.text('App skin'), findsOneWidget);

    await tester.tap(find.descendant(of: skinControl, matching: find.byType(DropdownButton<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Terminal').last);
    await tester.pumpAndSettle();

    expect(w.services.settings.read()[skinKey], 'terminal');
    final theme = Theme.of(tester.element(find.byKey(const ValueKey('settings-skin'))));
    expect(theme.colorScheme.primary, const Color(0xff2ce868));
    expect(theme.scaffoldBackgroundColor, const Color(0xff09130b));
  });
}
