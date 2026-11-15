// The words the window shows for the core's codes (intervals, payment methods, states, errors).
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

String money(int minor, String currency) => formatMoney(minor, currency, language: currentLanguage);

String intervalName(int minutes) => switch (minutes) {
  60 => tr('Every hour'),
  1440 => tr('Daily'),
  10080 => tr('Weekly'),
  _ when minutes % 60 == 0 => trf('Every {0} hours', [minutes ~/ 60]),
  _ => trf('Every {0} minutes', [minutes]),
};

String paymentName(String id) => switch (id) {
  'paypal' => tr('PayPal'),
  'card' => tr('Card'),
  'bank_transfer' => tr('Bank transfer'),
  'invoice' => tr('Invoice'),
  'direct_debit' => tr('Direct debit'),
  'cash_on_delivery' => tr('Cash on delivery'),
  _ => id,
};

String conditionName(String id) => switch (id) {
  'new' => tr('New'),
  'used' => tr('Used'),
  'refurbished' => tr('Refurbished'),
  _ => tr('Any condition'),
};

String unknownName(String id) => switch (id) {
  'exclude' => tr('Leave them out'),
  'accept' => tr('Count them as fine'),
  _ => tr('Show them flagged'),
};

String availabilityName(String? id) => switch (id) {
  'in_stock' => tr('In stock'),
  'out_of_stock' => tr('Out of stock'),
  'pre_order' => tr('Pre-order'),
  'back_order' => tr('Back order'),
  'limited' => tr('Limited availability'),
  'discontinued' => tr('Discontinued'),
  'in_store_only' => tr('In store only'),
  'made_to_order' => tr('Made to order'),
  _ => tr('Availability unknown'),
};

String dropName(DropRule r, String currency) => switch (r.kind) {
  'below' => trf('Below {0}', [money(r.value!, currency)]),
  'percent' => trf('At least {0} % lower', [r.value]),
  _ => tr('Any drop'),
};

String deliveryText(int? min, int? max) {
  if (max == null) return tr('Delivery time unknown');
  if (min != null && min != max) return trf('Delivery in {0}–{1} days', [min, max]);
  return max == 1 ? tr('Delivery in 1 day') : trf('Delivery in {0} days', [max]);
}

/// A fetch or check problem in words.
String problemText(String code) => switch (code) {
  'robots_disallowed' => tr('The shop’s robots.txt asks programs not to read this page: check it in the browser.'),
  'not_https' => tr('Only https:// pages are read.'),
  'bad_url' => tr('This is not a web address.'),
  'bad_port' => tr('Only the normal https port (443) is used.'),
  'private_address' => tr('This address points into a private network: it is not read.'),
  'dns_failed' => tr('The shop’s name could not be found.'),
  'too_many_redirects' => tr('The page sends on too often.'),
  'redirect_not_https' => tr('The page sends on to an address without https.'),
  'redirect_refused' => tr('The page sends on to a shop this watch doesn’t read (link only, or not in its vendor list).'),
  'mismatch' => tr('The page shows another product than the watch’s (GTIN, model or variant).'),
  'http_status' => tr('The shop answered with an error.'),
  'timeout' => tr('The shop took too long to answer.'),
  'network' => tr('No connection to the shop.'),
  'tls' => tr('The shop’s certificate is not valid: the page was not read.'),
  'no_product' => tr('The page has no product data that can be read.'),
  'no_price' => tr('The page names no price.'),
  'no_rate' => tr('No exchange rate for this currency yet.'),
  _ => tr('Something went wrong.'),
};

String twoDigits(int n) => n.toString().padLeft(2, '0');

/// "2026-11-15 10:12".
String stamp(DateTime t) => '${t.year}-${twoDigits(t.month)}-${twoDigits(t.day)} ${twoDigits(t.hour)}:${twoDigits(t.minute)}';

String day(DateTime t) => '${t.year}-${twoDigits(t.month)}-${twoDigits(t.day)}';

/// "in 3 h", "in 25 min", "now".
String fromNow(DateTime t, DateTime now) {
  final d = t.difference(now);
  if (d.inMinutes < 1) return tr('now');
  if (d.inMinutes < 60) return trf('in {0} min', [d.inMinutes]);
  if (d.inHours < 48) return trf('in {0} h', [d.inHours]);
  return trf('in {0} days', [d.inDays]);
}
