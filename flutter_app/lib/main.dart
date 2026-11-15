import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'app.dart';
import 'services.dart';
import 'window.dart';
import 'window_size.dart';

/// `maprisma-price-watch`: the window. Checks run in it (step 1: when asked); the database is
/// ~/.local/state/maprisma-price-watch/watch.db, the settings ~/.config/maprisma-price-watch.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final paths = PricePaths.fromEnvironment();
  final settings = SettingsStore(paths.settingsFile).read();
  configureLanguage(settings['language'] as String?);
  // Rule 5a: the window opens at the size the user left it, before the first frame shows it.
  final size = parseWindowSize(settings['window_size']);
  if (size != null) unawaited(AppWindow.resize(size.$1, size.$2));
  final look = await desktopLook(LookContext()).catchError((_) => <String, dynamic>{});
  runApp(PriceWatchApp(services: PriceServices.start(paths: paths), look: look));
}
