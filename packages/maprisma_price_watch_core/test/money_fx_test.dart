import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

void main() {
  test('ISO 4217 exponents', () {
    expect(currencyExponent('EUR'), 2);
    expect(currencyExponent('JPY'), 0);
    expect(currencyExponent('KWD'), 3);
    expect(currencyExponent('usd'), 2);
  });

  test('amounts to minor units', () {
    expect(parseAmount(949, 2), 94900);
    expect(parseAmount(12.9, 2), 1290);
    expect(parseAmount(0.1 + 0.2, 2), 30);
    expect(parseAmount('949.00', 2), 94900);
    expect(parseAmount('1,299.00', 2), 129900);
    expect(parseAmount('1.299,00', 2), 129900);
    expect(parseAmount('12,99', 2), 1299);
    expect(parseAmount('1.299', 2), 130, reason: 'strict: schema.org decimal point, rounded');
    expect(parseAmount('1.299', 2, strict: false), 129900);
    expect(parseAmount('1,299', 2), 129900);
    expect(parseAmount('1.299,-', 2), 129900);
    expect(parseAmount('€ 19.995', 2), 2000, reason: 'half up');
    expect(parseAmount('12800', 0), 12800);
    expect(parseAmount('12800.4', 0), 12800);
    expect(parseAmount('1.234', 3), 1234);
    expect(parseAmount('-5', 2), isNull);
    expect(parseAmount('', 2), isNull);
    expect(parseAmount('free', 2), isNull);
    expect(parseAmount(null, 2), isNull);
    expect(parseAmount(double.nan, 2), isNull);
    expect(parseAmount('99999999999999', 2), isNull);
  });

  test('formatting per language', () {
    expect(formatMoney(94900, 'EUR'), '€949.00');
    expect(formatMoney(129900, 'EUR', language: 'de'), '1.299,00 €');
    expect(formatMoney(1280000, 'JPY'), '¥1,280,000');
    expect(formatMoney(-500, 'EUR', language: 'nl'), '−€ 5,00');
    expect(formatMoney(150, 'CHF'), 'CHF 1.50');
    expect(normalizeCurrency('€'), 'EUR');
    expect(normalizeCurrency('eur'), 'EUR');
    expect(normalizeCurrency(r'$'), isNull, reason: r'$ is ambiguous');
  });

  test('ECB daily XML and conversions', () {
    final r = parseEcbDaily(fixture('ecb.xml'))!;
    expect(r.date, '2026-11-13');
    expect(r.rates['USD'], 1.08);
    expect(r.rates['EUR'], 1.0);
    expect(r.convert(10000, 'EUR', 'USD'), 10800);
    expect(r.convert(10800, 'USD', 'EUR'), 10000);
    expect(r.convert(10000, 'EUR', 'JPY'), 16250, reason: 'JPY has no minor unit');
    expect(r.convert(16250, 'JPY', 'EUR'), 10000);
    expect(r.convert(100, 'EUR', 'CHF'), isNull);
    expect(r.rate('USD', 'JPY'), closeTo(150.46, 0.01));
    expect(parseEcbDaily('<html>error</html>'), isNull);
    expect(parseEcbDaily("<Cube time='2026-11-13'></Cube>"), isNull);
  });
}
