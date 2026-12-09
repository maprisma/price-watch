import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_core_kit/process.dart' show RunOutput;
import 'package:maprisma_core_kit/testing.dart' show FakeProcessRunner;
import 'package:maprisma_price_watch/home.dart';
import 'package:maprisma_ui/testing.dart';

import 'helpers.dart';

const lightLook = {
  'colors': {'background': '#fbf1c7', 'foreground': '#3c3836', 'accent': '#af3a03'},
};

const tilingOn = '[Plugins]\nmaprisma-tilingEnabled=true\n';
const tilingOff = '[Plugins]\nmaprisma-tilingEnabled=false\n';

/// `hyprctl -j clients` / `-j monitors` for this process's window at (300, 200), [floating] or tiled.
FakeProcessRunner fakeHyprctl({bool floating = true}) {
  final clients = '[{"pid": $pid, "floating": $floating, "fullscreen": 0, "at": [300, 200], "size": [1200, 760]}]';
  const monitors = '[{"x": 0, "y": 0, "width": 2560, "height": 1440, "scale": 1.0}]';
  return FakeProcessRunner(fallback: const RunOutput(exitCode: 0, stdout: '', stderr: ''))
    ..on(['hyprctl', '-j', 'clients'], RunOutput(exitCode: 0, stdout: clients, stderr: ''))
    ..on(['hyprctl', '-j', 'monitors'], const RunOutput(exitCode: 0, stdout: monitors, stderr: ''));
}

Directory tempDir() {
  final dir = Directory.systemTemp.createTempSync('pw-desktop-');
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// Resizes the view (didChangeMetrics → the size controller samples geometry at once).
Future<void> resizeView(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  await tester.pump();
}

/// The window's wiring to the runner over the kit's AppWindowEvents and window controllers
/// (kit 0.6.0), with an in-memory channel and a private desktop (never the real config).
void main() {
  testWidgets('start: the title bar follows the palette (dark look: titlebar(true)), nothing else', (tester) async {
    final window = FakeWindowChannel();
    await openWindow(tester, window: window);
    expect(window.hasHandler, isTrue);
    expect(window.argumentsOf('titlebar'), contains(true));
    expect(window.methods.toSet(), {'titlebar'});
  });

  testWidgets('a light look: titlebar(false); a new appearance sends it again', (tester) async {
    final window = FakeWindowChannel();
    final w = await openWindow(tester, window: window, look: lightLook);
    expect(window.argumentsOf('titlebar').last, isFalse);
    window.clear();
    w.state(tester).setSetting('appearance', 'dark');
    await settle(tester);
    expect(window.argumentsOf('titlebar'), [true]);
  });

  testWidgets('a new desktop look (read again on a light/dark change): the window and the title bar follow', (tester) async {
    final window = FakeWindowChannel();
    Map<String, dynamic> current = lightLook;
    var reads = 0;
    final w = await openWindow(
      tester,
      window: window,
      look: lightLook,
      readLook: () async {
        reads++;
        return current;
      },
    );
    expect(window.argumentsOf('titlebar').last, isFalse);
    expect(Theme.of(tester.element(find.byType(PriceHome))).brightness, Brightness.light);
    window.clear();
    current = darkLook;
    tester.binding.handlePlatformBrightnessChanged();
    await tester.pump();
    await tester.pump();
    expect(reads, 1);
    expect(window.argumentsOf('titlebar'), [true]);
    expect(w.state(tester).look, darkLook);
    await tester.pump(const Duration(milliseconds: 400)); // the theme cross-fades
    expect(Theme.of(tester.element(find.byType(PriceHome))).brightness, Brightness.dark, reason: 'the window is built again');
    // the same look again: nothing new is sent
    await tester.pump(const Duration(seconds: 3));
    tester.binding.handlePlatformBrightnessChanged();
    await tester.pump();
    expect(reads, 2);
    expect(window.argumentsOf('titlebar'), [true]);
  });

  testWidgets('open: a second start\'s words go to the window (--page settings)', (tester) async {
    final window = FakeWindowChannel();
    final w = await openWindow(tester, window: window);
    expect(await window.send('open', ['--page', 'settings']), isNull);
    await settle(tester);
    expect(w.state(tester).home.currentState!.section, Section.settings);
  });

  testWidgets('close-request right after a resize: saved at once (before the 500 ms), page reset, then close', (tester) async {
    final window = FakeWindowChannel(geometryAnswer: {'width': 1111, 'height': 777, 'free': true});
    final w = await openWindow(tester, window: window);
    await window.send('open', ['--page', 'settings']);
    await settle(tester);
    window.clear();
    await resizeView(tester, const Size(1300, 820));
    await tester.pump(const Duration(milliseconds: 100));
    expect(w.services.settings.read()['window_size'], isNull, reason: 'not yet: the 500 ms run');
    await window.send('close-request');
    expect(w.services.settings.read()['window_size'], [1111, 777]);
    expect(window.methods, ['geometry', 'close']);
    expect(w.state(tester).home.currentState!.section, Section.watches);
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('a resize is saved as window_size 500 ms later, a size that is not free never', (tester) async {
    final window = FakeWindowChannel(geometryAnswer: {'width': 1200, 'height': 760, 'free': true});
    final w = await openWindow(tester, window: window);
    await resizeView(tester, const Size(1200, 760));
    await tester.pump(const Duration(milliseconds: 400));
    expect(w.services.settings.read()['window_size'], isNull);
    await tester.pump(const Duration(milliseconds: 150));
    expect(w.services.settings.read()['window_size'], [1200, 760]);
    // maximized / tiled by GTK: not the user's size
    window.geometryAnswer = {'width': 2560, 'height': 1440, 'free': false};
    await resizeView(tester, const Size(1400, 900));
    await tester.pump(const Duration(milliseconds: 600));
    expect(w.services.settings.read()['window_size'], [1200, 760]);
  });

  testWidgets('the saved window_size counts: the same size is not saved again', (tester) async {
    final window = FakeWindowChannel(geometryAnswer: {'width': 1200, 'height': 760, 'free': true});
    final w = await openWindow(
      tester,
      window: window,
      settings: const {
        'window_size': [1200, 760],
      },
    );
    // a marker behind the app's back: only a new save would overwrite it
    w.services.settings.set('window_size', [999, 555]);
    await resizeView(tester, const Size(1200, 760));
    await tester.pump(const Duration(milliseconds: 600));
    expect(w.services.settings.read()['window_size'], [999, 555]);
  });

  for (final (name, desktop, kwinrc, floating, saves) in [
    ('KDE, Maprisma Tiling off: saved', 'KDE', tilingOff, true, true),
    ('KDE, Maprisma Tiling on: not saved (the script sizes the window)', 'KDE', tilingOn, true, false),
    ('COSMIC: saved', 'COSMIC', tilingOn, true, true),
    ('Hyprland, floating: saved', 'Hyprland', null, true, true),
    ('Hyprland, tiled: not saved', 'Hyprland', null, false, false),
  ]) {
    testWidgets('size per desktop — $name', (tester) async {
      final runner = fakeHyprctl(floating: floating);
      final window = FakeWindowChannel(geometryAnswer: {'width': 1200, 'height': 760, 'free': true});
      final w = await openWindow(
        tester,
        window: window,
        windowEnvironment: privateDesktop(tempDir(), desktop, kwinrc: kwinrc),
        windowProcessRunner: runner,
      );
      await resizeView(tester, const Size(1200, 760));
      await tester.pump(const Duration(milliseconds: 600));
      expect(w.services.settings.read()['window_size'], saves ? [1200, 760] : isNull);
      final asked = runner.argvs.any((a) => a.join(' ') == 'hyprctl -j clients');
      expect(asked, desktop == 'Hyprland', reason: 'hyprctl (faked) only on Hyprland');
    });
  }

  testWidgets('Hyprland: the saved place is restored on start and the place is kept on hiding', (tester) async {
    final runner = fakeHyprctl();
    final w = await openWindow(
      tester,
      window: FakeWindowChannel(),
      settings: const {
        'window_position': [10, 20],
      },
      windowEnvironment: privateDesktop(tempDir(), 'Hyprland', live: true),
      windowProcessRunner: runner,
    );
    await tester.pump(const Duration(milliseconds: 100));
    final moves = [
      for (final a in runner.argvs)
        if (a.length == 3 && a[1] == 'eval') a[2],
    ];
    expect(moves.length, 1);
    expect(moves.single, contains('x = 10, y = 20'));
    expect(w.services.settings.read()['window_position'], [10, 20]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(w.services.settings.read()['window_position'], [300, 200]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Esc on the main page hides the window', (tester) async {
    final window = FakeWindowChannel();
    await openWindow(tester, window: window);
    window.clear();
    await key(tester, LogicalKeyboardKey.escape);
    expect(window.methods, contains('hide'));
    expect(window.methods, isNot(contains('close')));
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
