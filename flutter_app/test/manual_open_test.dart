// Settings › Manual opens only the app's own PDF (the window's language, else English).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/services.dart';

void main() {
  test('manualPath: the language, else English; nothing from elsewhere, no links', () {
    final root = Directory.systemTemp.createTempSync('pw-manual-');
    addTearDown(() => root.deleteSync(recursive: true));
    final dir = Directory('${root.path}/assets/manual')..createSync(recursive: true);
    expect(PriceServices.manualPath('de', assetsRoot: root.path), isNull);
    File('${dir.path}/price-watch-manual.pdf').writeAsStringSync('%PDF');
    expect(PriceServices.manualPath('de', assetsRoot: root.path), '${dir.path}/price-watch-manual.pdf');
    File('${dir.path}/price-watch-manual.de.pdf').writeAsStringSync('%PDF');
    expect(PriceServices.manualPath('de', assetsRoot: root.path), '${dir.path}/price-watch-manual.de.pdf');
    expect(PriceServices.manualPath('../x', assetsRoot: root.path), '${dir.path}/price-watch-manual.pdf');
    Link('${dir.path}/price-watch-manual.fr.pdf').createSync('/etc/hostname');
    expect(PriceServices.manualPath('fr', assetsRoot: root.path), '${dir.path}/price-watch-manual.pdf');
  });
}
