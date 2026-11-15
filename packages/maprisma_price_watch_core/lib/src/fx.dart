/// The ECB's daily euro reference rates: prices stay in the shop's currency and are compared in
/// the area's, converted at the day's rate whose date is stored with each conversion (so an
/// exchange-rate move can be told apart from a shop's price change).
library;

import 'dart:math';

import 'money.dart';

const ecbDailyUrl = 'https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml';

/// One day's rates: units of each currency per euro (EUR itself is 1).
final class FxRates {
  FxRates(this.date, Map<String, double> rates) : rates = {...rates, 'EUR': 1.0};

  /// The ECB's reference date (yyyy-mm-dd), not the day it was fetched.
  final String date;
  final Map<String, double> rates;

  bool knows(String currency) => rates.containsKey(currency);

  /// [minor] units of [from] in minor units of [to] (rounded half away from zero), or null when
  /// either currency has no rate.
  int? convert(int minor, String from, String to) {
    if (from == to) return minor;
    final r = rate(from, to);
    if (r == null) return null;
    final major = minor / pow(10, currencyExponent(from));
    return (major * r * pow(10, currencyExponent(to))).round();
  }

  /// How many units of [to] one unit of [from] is.
  double? rate(String from, String to) {
    final a = rates[from], b = rates[to];
    if (a == null || b == null || a <= 0 || b <= 0) return null;
    return b / a;
  }
}

/// Reads eurofxref-daily.xml: `<Cube time='2026-11-14'>` with `<Cube currency='USD' rate='1.0812'/>`
/// lines. Null when there is no date or no valid rate (the page changed, an error page).
FxRates? parseEcbDaily(String xml) {
  final date = RegExp(r'''<Cube\s+time\s*=\s*["'](\d{4}-\d{2}-\d{2})["']''').firstMatch(xml)?[1];
  if (date == null) return null;
  final rates = <String, double>{};
  final line = RegExp(r'''<Cube\s+currency\s*=\s*["']([A-Z]{3})["']\s+rate\s*=\s*["']([0-9]+(?:\.[0-9]+)?)["']''');
  for (final m in line.allMatches(xml)) {
    final v = double.tryParse(m[2]!);
    if (v != null && v.isFinite && v > 0) rates[m[1]!] = v;
  }
  if (rates.isEmpty) return null;
  return FxRates(date, rates);
}
