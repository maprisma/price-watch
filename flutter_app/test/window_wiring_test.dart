import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/home.dart';
import 'package:maprisma_ui/testing.dart';
import 'package:maprisma_ui/window.dart' show tiledByMaprismaTiling;

import 'helpers.dart';

/// Maprisma Tiling on this KDE (the real kwinrc) keeps the app from saving a size of its own.
final tiled = tiledByMaprismaTiling('com.maprisma.PriceWatch');

/// The window's wiring to the runner over the kit's AppWindowEvents and window controllers
/// (kit 0.6.0), with an in-memory channel.
void main() {
  testWidgets('start: the title bar follows the palette (dark look: titlebar(true)), nothing else', (tester) async {
    final window = FakeWindowChannel();
    await openWindow(tester, window: window);
    expect(window.hasHandler, isTrue);
    expect(window.argumentsOf('titlebar'), contains(true));
    expect(window.methods.toSet(), {'titlebar'});
  });

  testWidgets('a light look: titlebar(false); a new look and a new appearance send it again', (tester) async {
    final window = FakeWindowChannel();
    final w = await openWindow(tester, window: window, look: const {'colors': {'background': '#fbf1c7', 'foreground': '#3c3836', 'accent': '#af3a03'}});
    expect(window.argumentsOf('titlebar').last, isFalse);
    window.clear();
    w.state(tester).setSetting('appearance', 'dark');
    await settle(tester);
    expect(window.argumentsOf('titlebar'), [true]);
  });

  testWidgets('open: a second start\'s words go to the window (--page settings)', (tester) async {
    final window = FakeWindowChannel();
    final w = await openWindow(tester, window: window);
    expect(await window.send('open', ['--page', 'settings']), isNull);
    await settle(tester);
    expect(w.state(tester).home.currentState!.section, Section.settings);
  });

  testWidgets('close-request: the pending size is saved, the page reset, then close', (tester) async {
    final window = FakeWindowChannel(geometryAnswer: {'width': 1111, 'height': 777, 'free': true});
    final w = await openWindow(tester, window: window);
    await window.send('open', ['--page', 'settings']);
    await settle(tester);
    window.clear();
    tester.view.physicalSize = const Size(1300, 820);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pump();
    await tester.runAsync(() => window.send('close-request'));
    await tester.pump();
    // the resize was sampled (geometry) before the window closed, and saved unless tiled
    expect(window.methods, ['geometry', 'close']);
    expect(w.services.settings.read()['window_size'], tiled ? isNull : [1111, 777]);
    expect(w.state(tester).home.currentState!.section, Section.watches);
  });

  testWidgets('Esc on the main page hides the window', (tester) async {
    final window = FakeWindowChannel();
    await openWindow(tester, window: window);
    window.clear();
    await key(tester, LogicalKeyboardKey.escape);
    expect(window.methods, contains('hide'));
    expect(window.methods, isNot(contains('close')));
  });

  testWidgets('a resize is saved as window_size half a second later (only a free size)', (tester) async {
    final window = FakeWindowChannel(geometryAnswer: {'width': 1200, 'height': 760, 'free': true});
    final w = await openWindow(tester, window: window);
    tester.view.physicalSize = const Size(1200, 760);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 650)));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(window.methods, contains('geometry'));
    expect(w.services.settings.read()['window_size'], tiled ? isNull : [1200, 760]);
  });

  testWidgets('unknown runner methods are not swallowed', (tester) async {
    final window = FakeWindowChannel();
    await openWindow(tester, window: window);
    await expectLater(window.send('check'), throwsA(isA<MissingPluginException>()));
  });

  testWidgets('the app gone: the handler is removed', (tester) async {
    final window = FakeWindowChannel();
    await openWindow(tester, window: window);
    await tester.pumpWidget(const SizedBox());
    expect(window.hasHandler, isFalse);
  });

  testWidgets('a check running: busy(true) to the runner, busy(false) after', (tester) async {
    final window = FakeWindowChannel();
    await openWindow(tester, window: window);
    window.clear();
    await tester.tap(find.byKey(const ValueKey('check-now')));
    await settle(tester);
    expect(window.argumentsOf('busy'), [true, false]);
  });
}
