/// Maprisma Price Watch's core: the SQLite store, the polite fetcher, the schema.org extractor,
/// ECB exchange rates and checks, plus the family's shared parts (desktop look, settings,
/// languages, screenshots). Pure Dart: no Flutter.
library;

export 'src/background.dart';
export 'src/desktop_look.dart';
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
export 'src/screenshot.dart';
export 'src/search.dart';
export 'src/search_service.dart';
export 'src/search_store.dart';
export 'src/ai/ask_ai.dart' show AskError, AskRunner, canSearchWeb;
export 'src/ai/sanitize.dart' show clipLine, dropInvisible, frameTag;
export 'src/ai/shared_ai.dart' show readSharedHelper, readSharedWebSearch, sharedAiSettingsFile;
export 'src/service.dart';
export 'src/settings.dart';
export 'src/shop_finder.dart';
export 'src/shop_lists.dart';
export 'src/shop_search.dart';
export 'src/shops.dart';
export 'src/starter_shops.dart' show starterShops, starterShopsVersion;
export 'src/status.dart';
export 'src/store.dart';
export 'src/trust.dart';
export 'src/web_search.dart';
