/// Ask AI's generic runner & helper discovery, delegated to `maprisma_core_kit/ai.dart`.
library;

import 'package:maprisma_core_kit/ai.dart' as kit;

import '../i18n.dart';

export 'package:maprisma_core_kit/ai.dart'
    show
        AskError,
        Helper,
        LocalModel,
        askTimeout,
        canSearchWeb,
        catalogEnv,
        codexOff,
        folderSize,
        helperEnv,
        jailArgv,
        localHelperId,
        localHosts,
        localJson,
        localKey,
        localModelOf,
        localState,
        maxAnswerBytes,
        ollamaPort,
        portIsTrusted,
        realBinary,
        removeWork,
        unchunk,
        withWebTools;

String _pwFmt(String key, List<Object?> args) => switch (key) {
  '{0} gave no answer: {1}' =>
    args[1] == 'no result' ? trf('no answer', const []) : '${args[1]}',
  _ => trf(key, args),
};

/// Price Watch's [kit.AskRunner] using Price Watch's localized message formatter.
class AskRunner extends kit.AskRunner {
  AskRunner({
    required super.home,
    required super.environment,
    super.tempPrefix = 'maprisma-price-watch-ask-',
    super.appName = 'Maprisma Price Watch',
    super.helpers,
    super.trustPort,
  }) : super(fmt: _pwFmt);
}

/// All supported helpers in catalog order with Price Watch's localized notes.
List<kit.Helper> get helpers => kit.askHelpers(appName: 'Maprisma Price Watch', fmt: trf);

List<kit.Helper> helpersFrom(kit.HelpersCatalog catalog) =>
    kit.askHelpersFrom(catalog, appName: 'Maprisma Price Watch', fmt: trf);

kit.Helper? helperFor(String id) => kit.askHelperFor(id, helpers: helpers);

/// Installed and signed-in helpers for Price Watch.
Future<List<Map<String, dynamic>>> helperStates(String home, Map<String, String> environment) =>
    kit.discoverAskHelpers(
      home: home,
      environment: environment,
      appName: 'Maprisma Price Watch',
      fmt: trf,
      orderAutomatically: false,
    );
