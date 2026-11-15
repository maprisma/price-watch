import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maprisma_price_watch/theme.dart';

import 'helpers.dart';

void main() {
  test('tooltips look like Maprisma’s: dark card tone on dark, inverted surface on light', () {
    for (final (look, dark) in [(darkLook, true), (lightLook, false)]) {
      final t = appTheme(Brightness.dark, look['colors']! as Map, 10, fonts: {'ui': 'Inter'});
      final s = t.colorScheme;
      final d = t.tooltipTheme.decoration! as BoxDecoration;
      expect(d.color, dark ? s.surfaceContainerHighest : s.inverseSurface.withValues(alpha: .92));
      expect(d.borderRadius, BorderRadius.circular(t.extension<Corners>()!.control));
      expect(d.border, Border.all(color: s.outlineVariant));
      final text = t.tooltipTheme.textStyle!;
      expect([text.color, text.fontSize, text.fontFamily], [dark ? s.onSurface : s.onInverseSurface, 13, 'Inter']);
    }
  });
}
