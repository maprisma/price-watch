import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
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
  const PriceWatchApp({super.key, required this.services, this.look = const {}, this.relook = const Duration(seconds: 5), this.screenshots, this.words = const [], this.updater});
  final PriceServices services;
  final Updater? updater;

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
  late Map<String, dynamic> settings = widget.services.settings.read();
  late Map<String, dynamic> look = widget.look;
  late final PriceModel model = PriceModel(widget.services);
  late final Updater _updater;
  late final bool _ownsUpdater;
  final _navigator = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final home = GlobalKey<PriceHomeState>();
  Timer? _relook, _lookCooling, _poll;
  /// Maprisma Settings › App windows: see-through windows for all Maprisma apps (window_style.dart).
  WindowStyleWatcher? _windowStyle;
  bool _busy = false;

  /// Esc that nothing took (rule 5a): leave a field, then Back (a side page to the watches),
  /// then hide the window as `--toggle` does.
  late final esc = EscFallback(
    onClose: () {
      home.currentState?.resetForClose();
      unawaited(AppWindow.hide());
    },
    sidePage: () => home.currentState?.hasSidePage ?? false,
    onBack: () => home.currentState?.back(),
  );

  late final _windowSize = WindowSizeKeeper(
    saved: parseWindowSize(settings['window_size']),
    geometry: AppWindow.geometry,
    save: (w, h) async => widget.services.settings.set('window_size', [w, h]),
    // Maprisma Tiling on KDE sizes the window without GTK knowing (window_size.dart)
    tiled: () => tiledByMaprismaTiling('com.maprisma.PriceWatch'),
  );

  /// Hyprland: the window's place, kept and put back each time it shows (window_size.dart).
  late final _windowPlace = WindowPlaceKeeper(
    saved: parseWindowPosition(settings['window_position']),
    save: (x, y) async => widget.services.settings.set('window_position', [x, y]),
  );

  @override
  void initState() {
    super.initState();
    configureLanguage(settings['language'] as String?);
    _ownsUpdater = widget.updater == null;
    _updater = widget.updater ??
        Updater(
          UpdateApp(
            id: 'pricewatch',
            repo: 'maprisma/price-watch',
            assetPrefix: 'Maprisma-Price-Watch',
            version: '0.1.10',
          ),
          language: currentLanguage,
        );
    if (_ownsUpdater && widget.relook != null && !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_updater.start());
    }
    WidgetsBinding.instance.addObserver(this);
    esc.attach();
    AppWindow.listen(onOpen: openWords, onCloseRequest: () async {
      // a resize right before closing is saved first (the process may end)
      await _windowSize.flush();
      home.currentState?.resetForClose();
      await AppWindow.close();
    });
    _shots.attach();
    _windowPlace.start();
    model.addListener(_modelChanged);
    if (widget.relook case final every?) {
      _relook = Timer.periodic(every, (_) => _reloadLook());
      _windowStyle = WindowStyleWatcher();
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
    if (_ownsUpdater) _updater.dispose();
    _windowSize.dispose();
    _windowPlace.dispose();
    _relook?.cancel();
    _poll?.cancel();
    _windowStyle?.dispose();
    _lookCooling?.cancel();
    super.dispose();
  }

  /// While a check runs the close button hides instead of quitting (rule 6).
  void _modelChanged() {
    if (model.busy != _busy) {
      _busy = model.busy;
      unawaited(AppWindow.busy(_busy));
    }
  }

  @override
  void didChangeMetrics() => _windowSize.resized();

  @override
  void didChangePlatformBrightness() => _reloadLook();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _windowPlace.lifecycle(AppLifecycleStateName.values.byName(state.name));
    // hidden (the close button while a check runs, the bar's --toggle) or gone: a search under
    // the field stops; nothing is fetched for a window nobody sees
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused || state == AppLifecycleState.detached) model.closeOffers();
    if (state == AppLifecycleState.resumed && _lookCooling?.isActive != true) _reloadLook();
  }

  Future<void> _reloadLook() async {
    _lookCooling?.cancel();
    _lookCooling = Timer(const Duration(seconds: 2), () {});
    try {
      final fresh = await widget.services.readLook();
      if (!mounted || jsonEncode(fresh) == jsonEncode(look)) return;
      setState(() => look = fresh);
      _titlebar();
    } on Object {
      // the old look stays
    }
  }

  ThemeData theme(Brightness platform, double radius) => appearanceTheme(
    platform,
    look['colors'] as Map? ?? {},
    radius,
    settings['appearance'] as String? ?? 'desktop',
    fonts: look['fonts'] as Map?,
    skin: settings[skinKey] as String?,
  );

  void _titlebar() {
    final platform = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    AppWindow.titlebar(theme(platform, 12).brightness == Brightness.dark);
  }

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
    final style = _windowStyle;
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
        updater: _updater,
      ),
    );
  }
}
