/// Money as integer minor units of an ISO 4217 currency (cents, yen, fils), never doubles.
library;

/// Currencies whose minor unit is not 1/100 (ISO 4217 exponent); every other is 2.
const _exponents = <String, int>{
  'BIF': 0, 'CLP': 0, 'DJF': 0, 'GNF': 0, 'ISK': 0, 'JPY': 0, 'KMF': 0, 'KRW': 0,
  'PYG': 0, 'RWF': 0, 'UGX': 0, 'UYI': 0, 'VND': 0, 'VUV': 0, 'XAF': 0, 'XOF': 0, 'XPF': 0,
  'BHD': 3, 'IQD': 3, 'JOD': 3, 'KWD': 3, 'LYD': 3, 'OMR': 3, 'TND': 3,
  'CLF': 4, 'UYW': 4,
};

/// The ISO 4217 exponent of [currency] (2 for any code not listed as different).
int currencyExponent(String currency) => _exponents[currency.toUpperCase()] ?? 2;

/// A currency code as schema.org and the ECB write it: three letters A–Z.
bool validCurrency(String? code) => code != null && RegExp(r'^[A-Z]{3}$').hasMatch(code);

/// Common symbols shops use instead of the code (only unambiguous ones).
const _symbols = <String, String>{'€': 'EUR', '£': 'GBP', '¥': 'JPY', '円': 'JPY', 'zł': 'PLN'};

/// The code for what a page wrote as currency: a code, or one of the unambiguous symbols.
String? normalizeCurrency(Object? value) {
  if (value is! String) return null;
  final t = value.trim();
  final upper = t.toUpperCase();
  if (validCurrency(upper)) return upper;
  return _symbols[t];
}

int _pow10(int n) {
  var v = 1;
  for (var i = 0; i < n; i++) {
    v *= 10;
  }
  return v;
}

/// [value] (a JSON number or a page's text) as minor units of a currency with [exponent].
///
/// Schema.org says prices use "." as the decimal mark, so in [strict] mode (JSON-LD, microdata
/// content) a single "." is always decimal. Otherwise, and for text with both marks, the last of
/// "." and "," is the decimal mark and a lone "," followed by exactly three digits groups
/// thousands. Extra fraction digits are rounded half up. Null when it is no complete amount
/// (negative, empty, a range, an exponent, other words) or over a trillion.
int? parseAmount(Object? value, int exponent, {bool strict = true}) {
  String text;
  if (value is num) {
    if (!value.isFinite) return null;
    text = value is int ? '$value' : value.toStringAsFixed(6);
  } else if (value is String) {
    text = value;
  } else {
    return null;
  }
  text = text.trim().replaceAll(RegExp(r'[\s   ]'), '');
  // "1.299,-" and "12,–" (German no-cents)
  final noCents = RegExp(r'[,.][-–—]+$');
  if (noCents.hasMatch(text)) {
    text = text.replaceAll(noCents, '');
    strict = false; // "1.299,-": the dot groups thousands
  }
  // the whole text must be one amount, at most with a currency sign or code before or after it:
  // no ranges ("99-129"), exponents ("1e3"), signs or other words
  final m = RegExp(r'^(?:[A-Z]{3}|€|\$|£|¥|円|zł)?([0-9]+(?:[.,][0-9]+)*)[.,]?(?:[A-Z]{3}|€|\$|£|¥|円|zł)?$').firstMatch(text);
  if (m == null) return null;
  final digits = m[1]!;
  final dots = '.'.allMatches(digits).length, commas = ','.allMatches(digits).length;
  String whole, fraction;
  if (dots > 0 && commas > 0) {
    final decimal = digits.lastIndexOf('.') > digits.lastIndexOf(',') ? '.' : ',';
    final i = digits.lastIndexOf(decimal);
    whole = digits.substring(0, i).replaceAll(RegExp(r'[.,]'), '');
    fraction = digits.substring(i + 1);
    if (fraction.contains(RegExp(r'[.,]'))) return null;
  } else if (dots + commas == 0) {
    whole = digits;
    fraction = '';
  } else {
    final mark = dots > 0 ? '.' : ',';
    final count = dots > 0 ? dots : commas;
    final i = digits.lastIndexOf(mark);
    final after = digits.substring(i + 1);
    final decimal = count == 1 && (mark == '.' ? (strict || after.length != 3) : after.length != 3);
    if (decimal) {
      whole = digits.substring(0, i);
      fraction = after;
    } else {
      // "1.299.000" or "1,299": thousands only, each group three digits
      final groups = digits.split(mark);
      if (groups.skip(1).any((g) => g.length != 3)) return null;
      whole = groups.join();
      fraction = '';
    }
  }
  if (whole.isEmpty) whole = '0';
  if (whole.length > 13) return null;
  var minor = int.parse(whole) * _pow10(exponent);
  if (fraction.isNotEmpty) {
    final kept = fraction.length > exponent ? fraction.substring(0, exponent) : fraction.padRight(exponent, '0');
    if (kept.isNotEmpty) minor += int.parse(kept);
    if (fraction.length > exponent && fraction.codeUnitAt(exponent) >= 0x35) minor += 1;
  }
  if (minor > 1000000000000 * _pow10(exponent)) return null;
  return minor;
}

/// Language-dependent formatting of [minor] units of [currency] ("€949.00", "949,00 €",
/// "¥12,800", "12.800 ¥").
String formatMoney(int minor, String currency, {String language = 'en'}) {
  final exponent = currencyExponent(currency);
  final negative = minor < 0;
  final abs = minor.abs();
  final unit = _pow10(exponent);
  final whole = (abs ~/ unit).toString();
  final fraction = exponent == 0 ? '' : (abs % unit).toString().padLeft(exponent, '0');
  final (thousands, decimal) = switch (language) {
    'en' => (',', '.'),
    'fr' || 'pl' => (' ', ','),
    _ => ('.', ','),
  };
  final grouped = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) grouped.write(thousands);
    grouped.write(whole[i]);
  }
  final number = fraction.isEmpty ? '$grouped' : '$grouped$decimal$fraction';
  final symbol = switch (currency) {
    'EUR' => '€',
    'USD' => r'$',
    'JPY' => '¥',
    'GBP' => '£',
    _ => currency,
  };
  final sign = negative ? '−' : '';
  if (language == 'en') return symbol.length == 1 ? '$sign$symbol$number' : '$sign$symbol $number';
  if (language == 'nl') return '$sign$symbol $number';
  return '$sign$number $symbol';
}
