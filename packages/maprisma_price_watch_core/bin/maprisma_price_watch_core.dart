import 'dart:io';

import 'package:maprisma_price_watch_core/src/cli.dart';

Future<void> main(List<String> args) async {
  final code = await runCli(args);
  await stdout.flush();
  exit(code);
}
