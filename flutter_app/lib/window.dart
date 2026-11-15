import 'package:flutter/services.dart';

/// The native window (linux/runner/my_application.cc, "maprisma-price-watch/window").
abstract final class AppWindow {
  static const _channel = MethodChannel('maprisma-price-watch/window');

  /// Calls from the runner: a second start's words ("open") and the close
  /// button while [guard] is on ("close-request").
  static void listen({void Function(List<String> words)? onOpen, Future<void> Function()? onCloseRequest}) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open' && call.arguments is List) onOpen?.call([for (final w in call.arguments as List) '$w']);
      if (call.method == 'close-request') {
        final handler = onCloseRequest;
        if (handler == null) {
          await close();
        } else {
          await handler();
        }
      }
      return null;
    });
  }

  /// The close button asks Dart first ("close-request") instead of ending the app.
  static Future<void> guard(bool value) => _call('guard', value);

  /// Closes the window as its close button would without the guard: hidden while a check runs,
  /// else the app ends.
  static Future<void> close() => _call('close');

  /// Esc on the main page: hidden as by `--toggle` (checks go on).
  static Future<void> hide() => _call('hide');

  /// The saved size (rule 5a); the runner keeps it within the screen.
  static Future<void> resize(int width, int height) => _call('size', [width, height]);

  /// {width, height, free}: GTK's size; free = shown and neither maximized, fullscreen nor tiled.
  static Future<Object?> geometry() async {
    try {
      return await _channel.invokeMethod<Object?>('geometry');
    } on MissingPluginException {
      return null;
    }
  }

  /// A check runs: the close button hides instead of quitting.
  static Future<void> busy(bool value) => _call('busy', value);

  /// The window title.
  static Future<void> title(String text) => _call('title', text);

  /// The title bar follows the palette (dark or light).
  static Future<void> titlebar(bool dark) => _call('titlebar', dark);

  static Future<void> _call(String method, [Object? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // tests
    } on PlatformException {
      // ignore
    }
  }
}
