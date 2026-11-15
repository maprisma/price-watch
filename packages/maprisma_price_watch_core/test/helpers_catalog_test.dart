import 'dart:io';

import 'package:maprisma_price_watch_core/src/ai/helpers_catalog.dart';
import 'package:maprisma_price_watch_core/src/ai/helpers_shipped.g.dart';
import 'package:test/test.dart';

void main() {
  test('the built-in helpers catalog is data/helpers.json (tools/gen-helpers)', () {
    expect(shippedHelpersJson, File('data/helpers.json').readAsStringSync());
    expect(shippedHelpersCatalog.helpers.map((h) => h.id), contains('claude'));
  });
}
