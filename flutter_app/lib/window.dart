import 'package:maprisma_ui/window.dart';

/// The native window (linux/runner/my_application.cc, "maprisma-price-watch/window").
///
/// To the runner: `close` (as the close button without the guard: hidden while a check runs,
/// else the app ends), `hide` (Esc on the main page, as `--toggle`; checks go on), `size` (the
/// saved size, rule 5a), `geometry` ({width, height, free}), `busy` (a check runs: the close
/// button hides instead of quitting), `title` and `titlebar` (dark or light). From the runner
/// ([AppWindowEvents]): `open` (a second start's words) and `close-request` (the close button
/// while the guard is on).
final WindowChannelApi appWindow = WindowChannel('maprisma-price-watch/window');
