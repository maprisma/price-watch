import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a picture is decoded only when its header claims a sane size', () async {
    // 2×2 grey PNG, and a 20000×20000 one (a few bytes that claim 400 megapixels)
    final small = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAAAAABX3VL4AAAAC0lEQVR4nGNgAAEAAAYAAf6MZ8gAAAAASUVORK5CYII=');
    final bomb = base64Decode('iVBORw0KGgoAAAANSUhEUgAATiAAAE4gCAAAAADGGxnlAAAAC0lEQVR4nGNgwAQAABQAAX3+Hu4AAAAASUVORK5CYII=');
    expect(await pictureSizeOk(small), isTrue);
    expect(await pictureSizeOk(bomb), isFalse);
    expect(await pictureSizeOk(utf8.encode('<html>not a picture</html>')), isFalse);
  });
}
