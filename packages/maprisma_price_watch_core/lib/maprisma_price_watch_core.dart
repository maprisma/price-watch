/// Maprisma Price Watch's core: the SQLite store, the polite fetcher, the schema.org extractor,
/// ECB exchange rates and checks, plus the family's shared parts (desktop look, settings,
/// languages, screenshots). Pure Dart: no Flutter.
library;

export 'package:maprisma_core_kit/ai.dart' show readSharedHelper, sharedAiSettingsFile;
export 'package:maprisma_core_kit/desktop.dart';
export 'package:maprisma_core_kit/files.dart';
export 'package:maprisma_core_kit/screenshot.dart';

export 'src/background.dart';
export 'src/domains.dart';
export 'src/psl_generated.dart' show pslVersion;
export 'src/quick_prompt.dart';
export 'src/quick_watch.dart';
export 'src/drops.dart';
export 'src/extractor.dart';
export 'src/fetcher.dart';
export 'src/fx.dart';
export 'src/i18n.dart';
export 'src/models.dart';
export 'src/notify.dart';
export 'src/offer_search.dart';
export 'src/money.dart';
export 'src/paths.dart';
export 'src/robots.dart';
export 'src/runner_lock.dart';
export 'src/schedule.dart';
export 'src/search.dart';
export 'src/search_service.dart';
export 'src/search_store.dart';
export 'src/ai/ask_ai.dart' show AskError, AskRunner, canSearchWeb;
export 'src/ai/sanitize.dart' show clipLine, dropInvisible, frameTag;
export 'src/service.dart';
export 'src/settings.dart';
export 'src/shop_search.dart';
export 'src/shops.dart';
export 'src/status.dart';
export 'src/store.dart';
export 'src/trust.dart';
export 'src/web_search.dart';
