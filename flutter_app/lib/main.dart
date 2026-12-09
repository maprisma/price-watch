import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/errors.dart' show installMaprismaErrorHandlers;
import 'package:maprisma_ui/voice.dart';
import 'package:maprisma_ui/window.dart' show WindowSizeController;

import 'app.dart';
import 'services.dart';
import 'window.dart';

/// `maprisma-price-watch [--show-watch <id>] [--page settings|runs]`: the window (`--toggle`
/// is the runner's). Check now runs in it; background checks are the systemd timer's
/// (`maprisma-price-watch-core run --due`). The database is
/// ~/.local/state/maprisma-price-watch/watch.db, the settings ~/.config/maprisma-price-watch.
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  installMaprismaErrorHandlers(appId: 'maprisma-price-watch');
  final paths = PricePaths.fromEnvironment();
  final settings = SettingsStore(paths.settingsFile).read();
  configureLanguage(settings['language'] as String?);
  privateFilesMessageFormatter = trf;
  VoiceInput.formatMessage = trf;
  // Rule 5a: the window opens at the size the user left it, before the first frame shows it.
  unawaited(WindowSizeController.restore(appWindow, settings['window_size']));
  final look = await readDesktopLook(
    desktop: detectDesktop(Platform.environment, 'MAPRISMA_PRICE_WATCH_DESKTOP'),
  ).catchError((_) => <String, dynamic>{});
  runApp(PriceWatchApp(services: PriceServices.start(paths: paths), look: look, words: args, startUpdater: true));
}
