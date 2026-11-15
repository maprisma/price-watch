/// Maprisma Price Watch's core: the SQLite store, the polite fetcher, the schema.org extractor,
/// ECB exchange rates and checks, plus the family's shared parts (desktop look, settings,
/// languages, screenshots). Pure Dart: no Flutter.
library;

export 'src/background.dart';
export 'src/desktop_look.dart';
export 'src/domains.dart';
export 'src/psl_generated.dart' show pslVersion;
export 'src/drops.dart';
export 'src/extractor.dart';
export 'src/fetcher.dart';
export 'src/fx.dart';
export 'src/i18n.dart';
export 'src/models.dart';
export 'src/notify.dart';
export 'src/money.dart';
export 'src/paths.dart';
export 'src/robots.dart';
export 'src/runner_lock.dart';
export 'src/schedule.dart';
export 'src/screenshot.dart';
export 'src/service.dart';
export 'src/settings.dart';
export 'src/shops.dart';
export 'src/status.dart';
export 'src/store.dart';
export 'src/trust.dart';
