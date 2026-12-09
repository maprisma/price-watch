import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:maprisma_core_kit/process.dart' as kit show ProcessRunner;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/screenshot.dart';
import 'package:maprisma_ui/update.dart';
import 'package:maprisma_ui/window.dart';
import 'package:maprisma_ui/window_style.dart';

import 'appearance.dart';
import 'home.dart';
import 'services.dart';
import 'skin.dart';
import 'theme.dart';
import 'window.dart';

/// The whole window, dialogs included, for F12's picture (MaterialApp.builder).
final windowShot = GlobalKey(debugLabel: 'window');

/// Maprisma Price Watch's window in the desktop's colours and corners (re-read while it runs),
/// with the family's Esc, F12, Language, Corners, Appearance and remembered size.
class PriceWatchApp extends StatefulWidget {
  const PriceWatchApp({super.key, required this.services, this.look = const {}, this.relook = const Duration(seconds: 5), this.screenshots, this.words = const [], this.updater, this.startUpdater = false, this.window, this.windowEnvironment, this.windowProcessRunner});
  final PriceServices services;
  final Updater? updater;

  /// Whether the app's own updater checks for updates (main: true; tests: false).
  final bool startUpdater;

  /// The runner's window channel (tests: a FakeWindowChannel); null: [appWindow].
  final WindowChannelApi? window;

  /// The desktop the window's size and place follow (Maprisma Tiling's kwinrc, Hyprland) and
  /// how hyprctl runs; null: this process's environment and the real hyprctl (tests: a
  /// private home and a fake).
  final Map<String, String>? windowEnvironment;
  final kit.ProcessRunner? windowProcessRunner;

  /// The start's words (`--show-watch 3`, `--page settings`); a second start's come through
  /// the runner's "open".
  final List<String> words;
  final Map<String, dynamic> look;

  /// How often the look is read again; null: only on focus and a light/dark change.
  final Duration? relook;

  /// Where F12 saves its pictures (tests); null: ~/Pictures/Maprisma Price Watch.
  final String? screenshots;
  @override
  State<PriceWatchApp> createState() => PriceWatchAppState();
}

class PriceWatchAppState extends State<PriceWatchApp> with WidgetsBindingObserver {
  late final WindowChannelApi window = widget.window ?? appWindow;
  late Map<String, dynamic> settings = widget.services.settings.read();
  late final PriceModel model = PriceModel(widget.services);
  late final UpdaterStarter _updates;
  late final AppWindowEvents _events;
  final _navigator = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final home = GlobalKey<PriceHomeState>();
  Timer? _poll;
  bool _busy = false;

  /// The desktop's look (colours, fonts, corners), read again while the app runs, and
  /// Maprisma Settings › App windows (see-through windows for all Maprisma apps).
  late final _looks = LookRefresher(
    read: widget.services.readLook,
    initial: widget.look,
    every: widget.relook,
    onChanged: (_) {
      if (!mounted) return;
      setState(() {});
      _titlebar();
    },
  );
  Map<String, dynamic> get look => _looks.look;

  /// Esc that nothing took (rule 5a): leave a field, then Back (a side page to the watches),
  /// then hide the window as `--toggle` does.
  late final esc = EscFallback(
    onClose: () {
      home.currentState?.resetForClose();
      unawaited(window.hide());
    },
    sidePage: () => home.currentState?.hasSidePage ?? false,
    onBack: () => home.currentState?.back(),
  );

  /// The window's size (rule 5a) in settings.json's window_size; Maprisma Tiling on KDE sizes
  /// the window without GTK knowing.
  late final _windowSize = WindowSizeController(
    window: window,
    read: (key) => settings[key],
    write: widget.services.settings.set,
    tilingAppId: 'com.maprisma.PriceWatch',
    environment: widget.windowEnvironment,
    processRunner: widget.windowProcessRunner,
  );

  /// Hyprland: the window's place (window_position), kept and put back each time it shows.
  late final _windowPlace = WindowPlaceController(
    read: (key) => settings[key],
    write: widget.services.settings.set,
    environment: widget.windowEnvironment,
    processRunner: widget.windowProcessRunner,
  );

  /// The title bar follows the palette (dark or light).
  late final _titlebarSync = TitlebarSync(window: window, theme: (platform) => theme(platform, 12));

  @override
  void initState() {
    super.initState();
    configureLanguage(settings['language'] as String?);
    _updates = UpdaterStarter(
      given: widget.updater,
      create: () => Updater(
        UpdateApp(
          id: 'pricewatch',
          repo: 'maprisma/price-watch',
          assetPrefix: 'Maprisma-Price-Watch',
          version: '0.1.11',
        ),
        language: currentLanguage,
      ),
      startUpdater: widget.startUpdater,
    )..start();
    WidgetsBinding.instance.addObserver(this);
    esc.attach();
    _events = AppWindowEvents(window, onCloseRequest: () async {
      // a resize right before closing is saved first (the process may end)
      await _windowSize.flush();
      home.currentState?.resetForClose();
      await window.close();
    });
    _events.open.listen(openWords);
    _shots.attach();
    _windowPlace.start();
    _windowSize.start();
    model.addListener(_modelChanged);
    _looks.start();
    if (widget.relook != null) {
      // the timer's runs, the tray's Check all now and the CLI write the database too
      _poll = Timer.periodic(const Duration(seconds: 3), (_) => pollExternal());
    }
    if (widget.words.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => openWords(widget.words));
    _titlebar();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    esc.detach();
    _shots.detach();
    model.removeListener(_modelChanged);
    model.dispose();
    _updates.dispose();
    _windowSize.dispose();
    _windowPlace.dispose();
    _looks.dispose();
    _poll?.cancel();
    _events.dispose();
    super.dispose();
  }

  /// While a check runs the close button hides instead of quitting (rule 6).
  void _modelChanged() {
    if (model.busy != _busy) {
      _busy = model.busy;
      unawaited(window.busy(_busy));
    }
  }

  // The window's size, place and look follow metrics, lifecycle and brightness themselves
  // (WindowSizeController, WindowPlaceController, LookRefresher).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // hidden (the close button while a check runs, the bar's --toggle) or gone: a search under
    // the field stops; nothing is fetched for a window nobody sees
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused || state == AppLifecycleState.detached) model.closeOffers();
  }

  ThemeData theme(Brightness platform, double radius) => appearanceTheme(
    platform,
    look['colors'] as Map? ?? {},
    radius,
    settings['appearance'] as String? ?? 'desktop',
    fonts: look['fonts'] as Map?,
    skin: settings[skinKey] as String?,
  );

  void _titlebar() => unawaited(_titlebarSync.sync());

  /// What other processes changed: the database (the timer's run, the CLI) and settings.json
  /// (the bar's Pause all, the CLI's background on/off): read again, and the timer's state with
  /// the settings.
  void pollExternal() {
    model.pollExternal();
    final fresh = widget.services.settings.read();
    if (jsonEncode(fresh) == jsonEncode(settings)) return;
    final language = fresh['language'] != settings['language'];
    final themeChanged = fresh['appearance'] != settings['appearance'] || fresh[skinKey] != settings[skinKey];
    setState(() {
      settings = fresh;
      if (language) configureLanguage(settings['language'] as String?);
    });
    if (themeChanged) _titlebar();
    unawaited(model.refreshTimer());
  }

  /// `--show-watch <id>` (a notification's Open) or `--page <name>`: the window shows it.
  void openWords(List<String> words) {
    model.pollExternal();
    home.currentState?.openWords(words);
  }

  /// Settings › Language, Corners, F12 and the rest: saved, then shown at once.
  void setSetting(String key, Object? value) {
    try {
      widget.services.settings.set(key, value);
    } on Object {
      _toast(tr('Could not save the setting.'));
      return;
    }
    setState(() {
      settings = widget.services.settings.read();
      if (key == 'language') configureLanguage(settings['language'] as String?);
      if (key == 'politeness_seconds') widget.services.core.fetcher.gap = Duration(seconds: settings['politeness_seconds'] as int);
    });
    if (key == 'appearance' || key == skinKey) _titlebar();
  }

  // --- F12 ----------------------------------------------------------------------------------
  late final _shots = F12Screenshots(
    windowShot: windowShot,
    navigator: _navigator,
    messenger: _messenger,
    appName: 'Maprisma Price Watch',
    filePrefix: 'maprisma-price-watch',
    folder: () => widget.screenshots,
    enabled: () => settings['screenshot_key'] != false,
    language: () => currentLanguage,
  );

  /// F12's picture of the whole window with the note dialog (the kit's [F12Screenshots]).
  Future<void> takeScreenshot() => _shots.take();

  void _toast(String text) => _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));

  @override
  Widget build(BuildContext context) {
    final radius = cornerRadius(settings['corners'] as String? ?? 'desktop', look['rounding'] as int?);
    final style = _looks.windowStyle;
    if (style == null) return _app(context, radius, 1);
    return ValueListenableBuilder<double>(valueListenable: style, builder: (context, alpha, _) => _app(context, radius, alpha));
  }

  Widget _app(BuildContext context, double radius, double alpha) {
    return MaterialApp(
      title: tr('Maprisma Price Watch'),
      navigatorKey: _navigator,
      scaffoldMessengerKey: _messenger,
      navigatorObservers: [esc],
      builder: (context, child) => RepaintBoundary(key: windowShot, child: esc.wrap(child!)),
      locale: Locale(currentLanguage),
      supportedLocales: [for (final code in languageNames.keys) Locale(code)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      debugShowCheckedModeBanner: false,
      theme: withWindowAlpha(theme(MediaQuery.platformBrightnessOf(context), radius), alpha),
      home: PriceHome(
        key: home,
        model: model,
        settings: settings,
        onSetting: setSetting,
        updater: _updates.updater,
      ),
    );
  }
}
