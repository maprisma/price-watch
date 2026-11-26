import 'dart:io';

import 'package:maprisma_core_kit/ai.dart';
import 'package:test/test.dart';

void main() {
  test('the built-in helpers catalog is data/helpers.json (tools/gen-helpers)', () {
    expect(shippedHelpersJson, File('data/helpers.json').readAsStringSync());
    expect(shippedHelpersCatalog.helpers.map((h) => h.id), contains('claude'));
  });
}
