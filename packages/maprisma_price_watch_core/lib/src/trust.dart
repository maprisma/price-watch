/// Shop trust as **evidence, never a verdict** (docs/research/codex-round2.md, "Shop trust"):
/// each signal is kept with its value, source, observed date, expiry and confidence, and the
/// level is one of "Insufficient evidence", "Few observed concerns", "Review advised" or
/// "Source warning" (plus a separate security warning from Google Safe Browsing), always with
/// the reasons and what could not be checked.
///
/// Concern points (heuristic weights, not fraud probabilities): domain younger than 90 days
/// (RDAP) +10 · invalid TLS +15 · no Impressum/contact where one is expected +10 · only
/// prepayment +20 (other payment claims are described, never credited) · a price far below several
/// matched peers +15. "Review advised" from 20 points. Too little coverage (fewer than two
/// signals that could be checked) always stays "Insufficient evidence". A warning the user
/// attached from a source makes it "Source warning", with that source named. Valid TLS, an old
/// domain, payment logos and the user's notes earn nothing. The wording is attributed ("X warns
/// about this domain"); Price Watch never calls a shop "fake" or "criminal" itself, and the AI
/// never sets a level.
///
/// Warning lists are never scraped: the user gets lookup links (Verbraucherzentrale's
/// Fakeshop-Finder, Watchlist Internet, a web search) and attaches what they found.
library;

import 'dart:convert';

import 'package:html/dom.dart' as dom;

import 'domains.dart';
import 'extractor.dart' show parsePage;
import 'fetcher.dart';
import 'i18n.dart';
import 'models.dart';
import 'money.dart';
import 'service.dart' show builtinLinkOnly, comparisonSites, hostInAny;
import 'settings.dart';
import 'shops.dart';
import 'store.dart';

/// Concern points per signal state (codex-round2.md). Missing: 0.
const trustWeights = <String, Map<String, int>>{
  'rdap': {'concern': 10},
  'tls': {'concern': 15},
  'impressum': {'concern': 10},
  // payment claims are the shop's own words: only "prepayment only" counts, nothing earns credit
  'payment': {'concern': 20},
  'price': {'concern': 15},
};

/// From this many points: "Review advised".
const reviewPoints = 20;

/// At least this many of [coverageKinds] must have been checked, else "Insufficient evidence".
const minCoverage = 2;
const coverageKinds = <String>['rdap', 'impressum', 'payment', 'price'];

/// A domain younger than this is a concern.
const youngDomainDays = 90;

/// A price below this share of the median of at least [minPeers] matched peers is a concern.
const outlierShare = 0.6;
const minPeers = 3;

/// Prepayment (a claim of only these is a concern; other claims are described, never credited).
const prepaymentMethods = <String>{'bank_transfer'};

const rdapBootstrapUrl = 'https://data.iana.org/rdap/dns.json';
const safeBrowsingUrl = 'https://safebrowsing.googleapis.com/v4/threatMatches:find';
const fakeshopFinderUrl = 'https://www.verbraucherzentrale.de/fakeshopfinder-71560';

/// The level, worst last.
enum TrustLevel {
  insufficient('insufficient'),
  fewConcerns('few_concerns'),
  reviewAdvised('review_advised'),
  sourceWarning('source_warning');

  const TrustLevel(this.code);
  final String code;

  /// The level's name in the current language.
  String get label => switch (this) {
    TrustLevel.insufficient => tr('Insufficient evidence'),
    TrustLevel.fewConcerns => tr('Few observed concerns'),
    TrustLevel.reviewAdvised => tr('Review advised'),
    TrustLevel.sourceWarning => tr('Source warning'),
  };
}

/// One line of evidence: what was found ([state]), in words, with its points, source and date.
final class TrustReason {
  TrustReason({required this.kind, required this.state, required this.text, this.points = 0, this.source = '', this.date, this.url = '', this.expires});
  final String kind, state, text, source, url;
  final int points;
  final DateTime? date, expires;

  Map<String, Object?> toJson() => {
    'kind': kind,
    'state': state,
    'text': text,
    'points': points,
    'source': source,
    if (url.isNotEmpty) 'url': url,
    'date': date?.toUtc().toIso8601String(),
    'expires': expires?.toUtc().toIso8601String(),
  };
}

/// What the evidence comes to: the level, the reasons (concerns first), what could not be
/// checked, and a separate security warning.
final class TrustAssessment {
  TrustAssessment({required this.level, required this.points, required this.coverage, required this.reasons, required this.unchecked, this.security, this.warnings = const [], this.stale = const []});
  final TrustLevel level;
  final int points, coverage;
  final List<TrustReason> reasons;

  /// What was found once but has expired: shown as older, not current; it counts for nothing.
  final List<TrustReason> stale;
  final List<String> unchecked;

  /// Google Safe Browsing listed the site (phishing, malware): shown apart and prominently.
  final TrustReason? security;
  final List<ShopWarning> warnings;

  /// The first line to show with the level ("Watchlist Internet warns about this domain (…)").
  String get summary {
    if (level == TrustLevel.sourceWarning && warnings.isNotEmpty) return warningText(warnings.first);
    final concerns = reasons.where((r) => r.points > 0).length;
    return switch (level) {
      TrustLevel.insufficient => tr('Too little could be checked to say more.'),
      TrustLevel.fewConcerns => concerns == 0 ? tr('Nothing that counts was found; that proves little.') : trf('{0} small concerns found.', [concerns]),
      TrustLevel.reviewAdvised => concerns == 1 ? tr('1 concern found: look at the evidence before you buy.') : trf('{0} concerns found: look at the evidence before you buy.', [concerns]),
      TrustLevel.sourceWarning => tr('A source warns about this shop.'),
    };
  }

  Map<String, Object?> toJson() => {
    'level': level.code,
    'label': level.label,
    'summary': summary,
    'points': points,
    'coverage': coverage,
    'security_warning': security?.toJson(),
    'reasons': [for (final r in reasons) r.toJson()],
    'unchecked': unchecked,
    'stale': [for (final r in stale) r.toJson()],
    'warnings': [for (final w in warnings) w.toJson()],
  };
}

String _day(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// An attached warning in attributed words.
String warningText(ShopWarning w) => w.kind == 'problems'
    ? trf('{0} lists problem reports about this domain ({1}).', [w.source, _day(w.date)])
    : trf('{0} warns about this domain ({1}).', [w.source, _day(w.date)]);

/// Whether a shop must show an Impressum (or the EU's contact details): a German, Austrian or
/// Swiss domain, or a shop seen in an area with an EU country (or Switzerland).
bool impressumExpected(String domain, Set<String> countries) =>
    const {'de', 'at', 'ch'}.contains(topLevel(domain)) || countries.any((c) => euCountries.contains(c) || c == 'CH');

/// The evidence of [shop] as a level with its reasons. [safeBrowsingOn]: a key is set (else
/// "not checked" says so). Pure: tests feed it signals.
///
/// Signals that expired before [now] don't count: they are listed apart ([TrustAssessment.stale],
/// "older, not current") until they are found again.
TrustAssessment assess(Shop shop, List<ShopSignal> signals, List<ShopWarning> warnings, {bool safeBrowsingOn = false, required DateTime now}) {
  final byKind = {for (final s in signals) s.kind: s};
  final reasons = <TrustReason>[], stale = <TrustReason>[];
  final unchecked = <String>[];
  var points = 0, coverage = 0;
  TrustReason? security;

  for (final kind in ['rdap', 'tls', 'impressum', 'payment', 'price', 'safe_browsing']) {
    final s = byKind[kind];
    if (s == null) {
      if (kind == 'tls') continue;
      if (shop.isSeller && (kind == 'rdap' || kind == 'impressum' || kind == 'safe_browsing')) continue;
      if (kind == 'safe_browsing') {
        unchecked.add(safeBrowsingOn ? tr('Google Safe Browsing: not asked yet.') : tr('Google Safe Browsing: off (no API key in Settings).'));
        continue;
      }
      unchecked.add(notCheckedYet(kind));
      continue;
    }
    if (s.state == 'unknown') {
      unchecked.add(unknownText(s));
      continue;
    }
    // a valid certificate proves little: no line, no credit
    if (kind == 'tls' && s.state != 'concern') continue;
    if (s.state == 'not_expected') {
      if (kind == 'impressum') unchecked.add(tr('Impressum: not expected for this shop’s areas.'));
      continue;
    }
    final p = trustWeights[kind]?[s.state] ?? 0;
    final reason = TrustReason(kind: kind, state: s.state, text: signalText(s), points: p, source: sourceLabel(s.source), date: s.observedAt, expires: s.expiresAt, url: '${s.detail['page'] ?? ''}');
    if (s.expired(now)) {
      stale.add(TrustReason(kind: kind, state: 'stale', text: reason.text, source: reason.source, date: reason.date, expires: reason.expires, url: reason.url));
      unchecked.add(notCurrent(kind));
      continue;
    }
    if (kind == 'safe_browsing') {
      if (s.state == 'threat') security = reason;
      reasons.add(reason);
      continue;
    }
    if (coverageKinds.contains(kind)) coverage++;
    points += p;
    reasons.add(reason);
  }
  if (shop.isSeller) unchecked.add(trf('Domain age and Impressum belong to the marketplace ({0}), not to this seller.', [shop.domain]));
  unchecked.add(tr('Warning lists are not searched automatically: use the lookup links.'));

  for (final w in warnings) {
    reasons.insert(0, TrustReason(kind: 'warning', state: 'concern', text: warningText(w), source: w.source, date: w.date, url: w.url));
  }
  // concerns first (most points first), then the rest
  reasons.sort((a, b) {
    int rank(TrustReason r) => r.kind == 'warning' ? 0 : (r.state == 'threat' ? 1 : (r.points > 0 ? 2 : 3));
    final c = rank(a).compareTo(rank(b));
    return c != 0 ? c : b.points.compareTo(a.points);
  });

  final TrustLevel level;
  if (warnings.isNotEmpty) {
    level = TrustLevel.sourceWarning;
  } else if (coverage < minCoverage) {
    level = TrustLevel.insufficient;
  } else if (points >= reviewPoints) {
    level = TrustLevel.reviewAdvised;
  } else {
    level = TrustLevel.fewConcerns;
  }
  return TrustAssessment(level: level, points: points, coverage: coverage, reasons: reasons, unchecked: unchecked, security: security, warnings: warnings, stale: stale);
}

/// A signal's source in words: the codes of local sources are translated when shown (a stored
/// signal keeps the code, so a change of language counts), host names stay as they are.
String sourceLabel(String source) => switch (source) {
  'product_pages' => tr('the shop’s product pages'),
  'peer_offers' => tr('the other shops of the same watches'),
  _ => source,
};

/// An expired signal per kind: found once, to be looked at again.
String notCurrent(String kind) => switch (kind) {
  'rdap' => tr('Domain age: what was found is older and no longer current.'),
  'impressum' => tr('Impressum: what was found is older and no longer current.'),
  'payment' => tr('Payment: what was found is older and no longer current.'),
  'price' => tr('Price: what was found is older and no longer current.'),
  'safe_browsing' => tr('Google Safe Browsing: the answer is older and no longer current.'),
  _ => tr('Older, no longer current.'),
};

/// "Not checked yet" per kind.
String notCheckedYet(String kind) => switch (kind) {
  'rdap' => tr('Domain age: not asked yet.'),
  'impressum' => tr('Impressum: not looked for yet.'),
  'payment' => tr('Payment: no offer of this shop read yet.'),
  'price' => tr('Price: no offer of this shop read yet.'),
  _ => tr('Not checked yet.'),
};

/// Why a signal could not be checked.
String unknownText(ShopSignal s) {
  final why = '${s.detail['reason'] ?? ''}';
  return switch (s.kind) {
    'rdap' => switch (why) {
      'no_server' => tr('Domain age: the registry of this domain offers no RDAP lookup.'),
      'no_date' => tr('Domain age: the registry gives no registration date.'),
      'not_found' => tr('Domain age: the registry does not know this domain.'),
      _ => tr('Domain age: the registry could not be asked.'),
    },
    'impressum' => switch (why) {
      'robots_disallowed' => tr('Impressum: the shop’s robots.txt asks programs not to read its pages.'),
      'redirect_refused' => tr('Impressum: the shop’s page leads to another site.'),
      'tls' => tr('Impressum: the shop’s certificate is not valid, so its pages were not read.'),
      'link_only' => tr('Impressum: this shop is not read automatically.'),
      'script_only' => tr('Impressum: the home page shows its content only with JavaScript.'),
      _ => tr('Impressum: the shop’s pages could not be read.'),
    },
    'payment' => tr('Payment: the shop’s pages name no payment methods.'),
    'price' => tr('Price: too few other shops with the same product to compare.'),
    'safe_browsing' => tr('Google Safe Browsing could not be asked.'),
    _ => tr('Could not be checked.'),
  };
}

String _methods(Object? v) => [for (final m in (v is List ? v : const [])) paymentLabel('$m')].join(', ');

/// A payment method's name (the core's own; the window has the same words).
String paymentLabel(String id) => switch (id) {
  'paypal' => tr('PayPal'),
  'card' => tr('Card'),
  'bank_transfer' => tr('Bank transfer'),
  'invoice' => tr('Invoice'),
  'direct_debit' => tr('Direct debit'),
  'cash_on_delivery' => tr('Cash on delivery'),
  _ => id,
};

/// A checked signal in attributed words.
String signalText(ShopSignal s) {
  final d = s.detail;
  switch (s.kind) {
    case 'rdap':
      final reg = '${d['registered'] ?? '?'}';
      return s.state == 'concern'
          ? trf('The registry says the domain was registered on {0}, {1} days ago.', [reg, d['age_days'] ?? '?'])
          : trf('The registry says the domain was registered on {0}. An old domain proves little.', [reg]);
    case 'tls':
      return tr('The shop’s certificate was not valid when its home page was read.');
    case 'impressum':
      return s.state == 'concern'
          ? tr('No Impressum with a postal address and an e-mail or phone was found on the home page or its legal-notice page.')
          : tr('An Impressum with a postal address and contact details was found. It is not checked for truth.');
    case 'payment':
      return s.state == 'concern'
          ? tr('The shop’s pages name only prepayment by bank transfer.')
          : trf('The shop’s pages name: {0}. The shop’s claim, not checked at the checkout; it earns nothing.', [_methods(d['methods'])]);
    case 'price':
      if (s.state == 'concern') {
        final cur = '${d['currency'] ?? 'EUR'}';
        return trf('{0}: {1} is far below the other shops (median {2} of {3}).', [
          d['watch'] ?? '',
          formatMoney((d['price'] as num?)?.toInt() ?? 0, cur, language: currentLanguage),
          formatMoney((d['median'] as num?)?.toInt() ?? 0, cur, language: currentLanguage),
          d['peers'] ?? '?',
        ]);
      }
      return trf('Its prices are in line with {0} other shops.', [d['peers'] ?? '?']);
    case 'safe_browsing':
      return s.state == 'threat'
          ? trf('Google Safe Browsing lists this site as unsafe ({0}).', [[for (final t in (d['threats'] is List ? d['threats'] as List : const [])) threatName('$t')].join(', ')])
          : tr('Google Safe Browsing has no entry for this site. That is about security, not about honesty.');
  }
  return s.state;
}

String threatName(String t) => switch (t) {
  'MALWARE' => tr('malware'),
  'SOCIAL_ENGINEERING' => tr('phishing'),
  'UNWANTED_SOFTWARE' => tr('unwanted software'),
  'POTENTIALLY_HARMFUL_APPLICATION' => tr('harmful app'),
  _ => t.toLowerCase(),
};

// --- links ---------------------------------------------------------------------------------

/// A lookup the user does in the browser.
final class LookupLink {
  LookupLink(this.id, this.label, this.url, {this.copy = ''});
  final String id, label, url;

  /// Put on the clipboard first (the Fakeshop-Finder takes the address in its own field).
  final String copy;
  Map<String, Object?> toJson() => {'id': id, 'label': label, 'url': url, if (copy.isNotEmpty) 'copy': copy};
}

/// One-click lookups for [domain]: Verbraucherzentrale's Fakeshop-Finder (paste the address
/// there), Watchlist Internet's search, a web search for reports.
List<LookupLink> lookupLinks(String domain) => [
  LookupLink('fakeshop_finder', tr('Fakeshop-Finder (Verbraucherzentrale)'), fakeshopFinderUrl, copy: domain),
  LookupLink('watchlist_internet', tr('Watchlist Internet'), 'https://www.watchlist-internet.at/?s=${Uri.encodeQueryComponent(domain)}'),
  LookupLink('web_search', tr('Web search for reports'), 'https://duckduckgo.com/?q=${Uri.encodeQueryComponent('"$domain" Betrug OR Fake-Shop OR Erfahrungen')}'),
];

// --- RDAP ----------------------------------------------------------------------------------

/// IANA's RDAP bootstrap for DNS (RFC 9224): TLD → base URLs (https ones first).
Map<String, List<String>> parseRdapBootstrap(String json) {
  final out = <String, List<String>>{};
  try {
    final j = jsonDecode(json);
    final services = j is Map ? j['services'] : null;
    if (services is! List) return out;
    for (final s in services) {
      if (s is! List || s.length < 2 || s[0] is! List || s[1] is! List) continue;
      final urls = [for (final u in s[1] as List) if (u is String && u.startsWith('https://')) u];
      if (urls.isEmpty) continue;
      for (final tld in s[0] as List) {
        if (tld is String) out[tld.toLowerCase()] = urls;
      }
    }
  } on FormatException {
    return out;
  }
  return out;
}

/// The RDAP query URL for [domain], by its longest TLD entry in [bootstrap] (null: none).
String? rdapQueryUrl(Map<String, List<String>> bootstrap, String domain) {
  final labels = domain.toLowerCase().split('.');
  for (var n = labels.length - 1; n >= 1; n--) {
    final base = bootstrap[labels.sublist(labels.length - n).join('.')]?.first;
    if (base != null) return '${base.endsWith('/') ? base : '$base/'}domain/${Uri.encodeComponent(domain)}';
  }
  return null;
}

/// The registration date in an RDAP domain answer (events: eventAction "registration").
DateTime? parseRdapRegistration(String json) {
  try {
    final j = jsonDecode(json);
    final events = j is Map ? j['events'] : null;
    if (events is! List) return null;
    for (final e in events) {
      if (e is Map && '${e['eventAction']}'.toLowerCase() == 'registration') {
        final d = DateTime.tryParse('${e['eventDate']}');
        if (d != null) return d;
      }
    }
  } on FormatException {
    return null;
  }
  return null;
}

// --- Impressum -----------------------------------------------------------------------------

/// What a page says about the shop's operator.
final class ImpressumFinding {
  ImpressumFinding({required this.address, required this.email, required this.phone});
  final bool address, email, phone;

  /// A postal address and a way to reach someone.
  bool get complete => address && (email || phone);
}

/// The page's visible text (scripts, styles and templates left out).
String visibleText(dom.Document doc) {
  for (final e in doc.querySelectorAll('script, style, noscript, template, svg')) {
    e.remove();
  }
  // lines break where the page breaks them (an address over several <br> lines)
  for (final e in doc.querySelectorAll('br, p, div, li, tr, td, h1, h2, h3, h4, h5, h6, address, footer, section, header, dd, dt')) {
    e.append(dom.Text('\n'));
  }
  return (doc.body?.text ?? doc.documentElement?.text ?? '').replaceAll(RegExp('[ \t\u00a0]+'), ' ');
}

final _street = RegExp(
  r'(?<![\wäöüß.\-])[A-ZÄÖÜ][\wäöüß.\-]{0,60}(?:straße|strasse|str\.|weg|platz|allee|gasse|ring|damm|ufer|markt|chaussee|steig|berg|hof|park)\s{0,3}\d+[a-z]?\b'
  r'|(?:Straße|Strasse|Str\.|Weg|Platz|Allee|Gasse)\s{1,3}\d+'
  r'|\b\d{1,6}[a-z]?\s{1,3}[A-Z][\w.\-]{0,40}(?:\s{1,3}[A-Z][\w.\-]{0,40})?\s{1,3}(?:Street|St\.|Road|Rd\.|Avenue|Ave\.|Lane|Drive|Way|Place|Square|Boulevard|Blvd\.)'
  r'|\b(?:Street|Road|Avenue|Lane)\b[^\n]{0,30}\d+'
  r'|\b(?:rue|avenue|boulevard|via|calle|avenida|ulica|ul\.|straat|laan|weg)\s{1,3}[^\n\d]{2,40}\d+',
  caseSensitive: true,
);
final _postcodeCity = RegExp(
  r'\b(?:D-|DE-|A-|AT-|CH-)?\d{4,5}\s{1,3}[A-ZÄÖÜ][\wäöüß\-.]{0,60}'
  r'|\b[A-Z]{1,2}\d[A-Z\d]?\s?\d[A-Z]{2}\b'
  r'|\b\d{2}-\d{3}\s{1,3}[A-ZŁŚŻŹ][\wąćęłńóśźż\-]{0,60}'
  r'|\b\d{4}\s?[A-Z]{2}\s{1,3}[A-Z][\w\-]{0,60}'
  r'|\b[AC-FHKNPRTV-Y]\d{2}\s?[AC-FHKNPRTV-Y\d]{4}\b',
);
final _email = RegExp(
  r'(?<![\w.+\-])[\w.+\-]{1,64}@[\w\-]{1,63}(?:\.[\w\-]{1,63}){1,8}'
  r'|(?<![\w.+\-])[\w.+\-]{1,64}\s{0,3}(?:\[at\]|\(at\)|\[ät\])\s{0,3}[\w\-]{1,63}(?:\s{0,3}(?:\.|\[dot\]|\(dot\))\s{0,3}[\w\-]{1,63}){1,8}',
  caseSensitive: false,
);
final _phone = RegExp(r'(?:Tel(?:efon)?|Phone|Fon|Telephone|Hotline|Téléphone|Teléfono|Telefono)\.?\s{0,3}:?\s{0,3}\+?[\d][\d\s/().\-]{5,30}\d|(?<![\d+])\+\d{2}[\s\d/().\-]{7,30}\d', caseSensitive: false);

/// Whether [document] shows an Impressum: a postal address (street with number and postcode +
/// town) and an e-mail address or a phone number (also as mailto:/tel: links).
ImpressumFinding findImpressum(String document) {
  final doc = parsePage(document);
  final links = doc.querySelectorAll('a[href]').map((a) => a.attributes['href'] ?? '').toList();
  // every pattern below is bounded and anchored (no quadratic backtracking); the text is capped too
  final all = visibleText(doc);
  final text = all.length > 256 * 1024 ? all.substring(0, 256 * 1024) : all;
  return ImpressumFinding(
    address: _street.hasMatch(text) && _postcodeCity.hasMatch(text),
    email: _email.hasMatch(text) || links.any((h) => h.toLowerCase().startsWith('mailto:')),
    phone: _phone.hasMatch(text) || links.any((h) => h.toLowerCase().startsWith('tel:')),
  );
}

/// The length of the page's visible text (a page built only by JavaScript has almost none).
int visibleLength(String document) => visibleText(parsePage(document)).trim().length;

final _legalWords = RegExp(r'impressum|imprint|legal[\s_\-]?notice|anbieterkennzeichnung|mentions[\s_\-]?l[ée]gales|aviso[\s_\-]?legal|note[\s_\-]?legali|colofon|kontakt|contact', caseSensitive: false);

/// Links on the home page to its Impressum or contact page, on the shop's own domain (https),
/// Impressum/imprint before contact pages; at most [limit].
List<Uri> legalLinks(String document, Uri base, String domain, {int limit = 2}) {
  final doc = parsePage(document);
  final found = <(int, Uri)>[];
  for (final a in doc.querySelectorAll('a[href]')) {
    final href = (a.attributes['href'] ?? '').trim();
    final words = '${a.text} $href';
    if (!_legalWords.hasMatch(words)) continue;
    final ref = Uri.tryParse(href);
    if (ref == null) continue;
    final Uri u;
    try {
      u = base.resolveUri(ref).removeFragment();
    } on FormatException {
      continue;
    }
    if (u.scheme != 'https' || registrableDomain(u.host) != domain) continue;
    if (found.any((f) => f.$2 == u)) continue;
    final rank = RegExp(r'impressum|imprint|legal|anbieter|mentions|aviso|note|colofon', caseSensitive: false).hasMatch(words) ? 0 : 1;
    found.add((rank, u));
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final f in found.take(limit)) f.$2];
}

// --- payment and price (from the offers, no network) ---------------------------------------

/// The shop's payment claims over all its offers.
ShopSignal paymentSignal(int shopId, List<Offer> offers, DateTime now, Duration ttl) {
  final methods = <String>{
    for (final o in offers)
      if (o.paymentMethods != null) ...o.paymentMethods!,
  };
  final ordered = [for (final m in paymentMethodIds) if (methods.contains(m)) m];
  final state = ordered.isEmpty
      ? 'unknown'
      : ordered.every(prepaymentMethods.contains)
      ? 'concern'
      : 'ok';
  return ShopSignal(
    shopId: shopId,
    kind: 'payment',
    state: state,
    detail: {'methods': ordered, if (ordered.isEmpty) 'reason': 'none_named'},
    source: 'product_pages',
    observedAt: now,
    expiresAt: now.add(ttl),
    confidence: 'low',
  );
}

int _median(List<int> xs) {
  final s = [...xs]..sort();
  final m = s.length ~/ 2;
  return s.length.isOdd ? s[m] : ((s[m - 1] + s[m]) / 2).round();
}

/// An offer's shop as a peer: its linked shop, else its domain and seller identity.
String _peerKey(Offer o) => o.shopId != null ? '#${o.shopId}' : shopKey(registrableDomain(o.domain), shopIdentity(o.domain, o.sellerId).$2);

/// Whether [o]'s compared price is far below its peers (the other shops' matched offers for the
/// same watch, in the same currency; one price per shop, its lowest, so several pages of one
/// shop count once): below [outlierShare] of their median, with at least [minPeers] shops.
/// Null: too few shops to say.
({bool outlier, int median, int peers})? priceOutlier(Offer o, List<Offer> sameWatch) {
  if (o.status != 'ok' || o.comparedMinor == null || o.aggregate) return null;
  final own = _peerKey(o);
  final byShop = <String, int>{};
  for (final p in sameWatch) {
    if (p.id == o.id || p.status != 'ok' || p.comparedMinor == null || p.aggregate || p.comparedCurrency != o.comparedCurrency) continue;
    final key = _peerKey(p);
    if (key == own) continue;
    final price = p.comparedMinor!;
    byShop[key] = byShop[key] == null || price < byShop[key]! ? price : byShop[key]!;
  }
  final others = byShop.values.toList();
  if (others.length < minPeers) return null;
  final median = _median(others);
  return (outlier: o.comparedMinor! < median * outlierShare, median: median, peers: others.length);
}

/// The shop's prices against its peers, over every watch it is in.
ShopSignal priceSignal(int shopId, List<Offer> shopOffers, List<Offer> Function(int watchId) offersOf, String Function(int watchId) titleOf, DateTime now, Duration ttl) {
  Map<String, Object?>? concern;
  var compared = 0, peers = 0;
  for (final o in shopOffers) {
    final r = priceOutlier(o, offersOf(o.watchId));
    if (r == null) continue;
    compared++;
    peers = r.peers > peers ? r.peers : peers;
    if (r.outlier && concern == null) {
      concern = {'watch': titleOf(o.watchId), 'watch_id': o.watchId, 'offer_id': o.id, 'price': o.comparedMinor, 'median': r.median, 'peers': r.peers, 'currency': o.comparedCurrency};
    }
  }
  return ShopSignal(
    shopId: shopId,
    kind: 'price',
    state: concern != null ? 'concern' : (compared > 0 ? 'ok' : 'unknown'),
    detail: concern ?? {'peers': peers, if (compared == 0) 'reason': 'too_few_peers'},
    source: 'peer_offers',
    observedAt: now,
    expiresAt: now.add(ttl),
    confidence: 'medium',
  );
}

// --- the checker ---------------------------------------------------------------------------

/// What [ShopTrust] reads from Settings.
final class TrustOptions {
  const TrustOptions({this.enabled = true, this.refreshDays = 7, this.safeBrowsingKey = ''});
  final bool enabled;
  final int refreshDays;
  final String safeBrowsingKey;
}

/// Where the Safe Browsing key is kept: the private database (0600), never settings.json.
const safeBrowsingMeta = 'safe_browsing_key';

/// Finds a shop's signals (through the polite fetcher; only the domain goes to the registry),
/// stores them, and recomputes the expired ones during checks or when asked.
final class ShopTrust {
  ShopTrust({required this.store, required this.fetcher, DateTime Function()? clock, TrustOptions Function()? options})
    : _clock = clock ?? DateTime.now,
      _options = options ?? (() => TrustOptions(safeBrowsingKey: store.meta(safeBrowsingMeta) ?? ''));

  final PriceStore store;
  final Fetcher fetcher;
  final DateTime Function() _clock;
  final TrustOptions Function() _options;

  TrustOptions get options => _options();

  Duration get _ttl => Duration(days: options.refreshDays.clamp(1, 90));

  /// A failed lookup is tried again after a day.
  static const _retry = Duration(days: 1);

  /// The shops a watch's check saw: payment and price at once; with trust checks on, the
  /// expired network signals too (domain age, Impressum, Safe Browsing).
  Future<void> afterCheck(int watchId) async {
    final ids = {for (final o in store.offers(watchId)) ?o.shopId};
    // the price signal of every shop in the watch changes with its peers
    for (final id in ids) {
      final shop = store.shop(id);
      if (shop == null) continue;
      await refresh(shop, network: options.enabled);
    }
  }

  /// Recomputes [shop]'s signals: payment and price always; with [network] those that expired
  /// (all of them with [force]).
  Future<void> refresh(Shop shop, {bool force = false, bool network = true}) async {
    final now = _clock();
    final offers = store.offersOfShop(shop.id);
    final watchOffers = <int, List<Offer>>{};
    final titles = {for (final w in store.watchesOfShop(shop.id)) w.$1: w.$2};
    store.transaction(() {
      store.putSignal(paymentSignal(shop.id, offers, now, _ttl));
      store.putSignal(priceSignal(shop.id, offers, (id) => watchOffers[id] ??= store.offers(id), (id) => titles[id] ?? '', now, _ttl));
    });
    if (!network || shop.isSeller) return;
    final have = {for (final s in store.signals(shop.id)) s.kind: s};
    bool due(String kind) => force || have[kind] == null || have[kind]!.expired(now);
    if (due('rdap')) store.putSignal(await _rdap(shop));
    if (due('impressum')) {
      for (final s in await _impressum(shop)) {
        store.putSignal(s);
      }
    }
    final key = options.safeBrowsingKey;
    if (key.isNotEmpty && due('safe_browsing')) store.putSignal(await _safeBrowsing(shop, key, offers));
  }

  ShopSignal _signal(Shop shop, String kind, String state, Map<String, Object?> detail, String source, {String confidence = 'medium', Duration? ttl}) {
    final now = _clock();
    return ShopSignal(shopId: shop.id, kind: kind, state: state, detail: detail, source: source, observedAt: now, expiresAt: now.add(ttl ?? (state == 'unknown' ? _retry : _ttl)), confidence: confidence);
  }

  /// IANA's bootstrap, kept a week in the database (a stale one when IANA can't be reached).
  Future<Map<String, List<String>>> bootstrap() async {
    final now = _clock();
    final at = DateTime.tryParse(store.meta('rdap_bootstrap_at') ?? '');
    final cached = store.meta('rdap_bootstrap');
    if (cached != null && at != null && now.difference(at) < const Duration(days: 7)) return parseRdapBootstrap(cached);
    try {
      final r = await fetcher.fetch(rdapBootstrapUrl, automated: false, maxBytes: 1024 * 1024, accept: 'application/json', useCache: false);
      final parsed = parseRdapBootstrap(r.text);
      if (parsed.isNotEmpty) {
        store.setMeta('rdap_bootstrap', r.text);
        store.setMeta('rdap_bootstrap_at', now.toUtc().toIso8601String());
        return parsed;
      }
    } on FetchError {
      // the cached one, if any
    }
    return cached == null ? const {} : parseRdapBootstrap(cached);
  }

  Future<ShopSignal> _rdap(Shop shop) async {
    final boot = await bootstrap();
    final url = rdapQueryUrl(boot, shop.domain);
    if (url == null) return _signal(shop, 'rdap', 'unknown', {'reason': boot.isEmpty ? 'bootstrap' : 'no_server'}, 'IANA RDAP');
    final source = Uri.tryParse(url)?.host;
    if (source == null) return _signal(shop, 'rdap', 'unknown', {'reason': 'no_server'}, 'IANA RDAP');
    try {
      final r = await fetcher.fetch(url, automated: false, maxBytes: 512 * 1024, accept: 'application/rdap+json, application/json;q=0.9', useCache: false);
      final reg = parseRdapRegistration(r.text);
      if (reg == null) return _signal(shop, 'rdap', 'unknown', {'reason': 'no_date'}, source);
      final age = _clock().difference(reg).inDays;
      return _signal(shop, 'rdap', age < youngDomainDays ? 'concern' : 'ok', {'registered': _day(reg.toLocal()), 'age_days': age}, source, confidence: 'high');
    } on FetchError catch (e) {
      return _signal(shop, 'rdap', 'unknown', {'reason': e.status == 404 ? 'not_found' : e.code}, source);
    }
  }

  /// The home page and, through its links, the Impressum or contact page (at most two more
  /// pages, robots.txt respected). Not expected for shops outside the EU and DACH; a page that
  /// can't be read is "unknown", never a concern. A certificate that isn't valid is its own
  /// signal.
  Future<List<ShopSignal>> _impressum(Shop shop) async {
    final countries = store.shopCountries(shop.id);
    if (!impressumExpected(shop.domain, countries)) return [_signal(shop, 'impressum', 'not_expected', {}, '')];
    if (builtinLinkOnlyDomain(shop.domain) || store.vendorsOfShop(shop.id).any((v) => v.linkOnly)) {
      return [_signal(shop, 'impressum', 'unknown', {'reason': 'link_only'}, shop.domain)];
    }
    // every address, redirects included, must stay on the shop's own registrable domain: another
    // site's contact details are never the shop's
    bool own(Uri u) => registrableDomain(u.host) == shop.domain;
    FetchResult? home;
    FetchError? failed;
    for (final url in ['https://${shop.domain}/', 'https://www.${shop.domain}/']) {
      try {
        home = await fetcher.fetch(url, automated: true, allow: own);
        break;
      } on FetchError catch (e) {
        failed = e;
        if (e.code == 'robots_disallowed' || e.code == 'tls' || e.code == 'redirect_refused') break;
      }
    }
    final tlsFailed = failed != null && failed.code == 'tls';
    ShopSignal tls() => tlsFailed
        ? _signal(shop, 'tls', 'concern', {'error': failed!.message}, shop.domain, confidence: 'high')
        : _tlsOk(shop);
    if (home == null) {
      return [
        _signal(shop, 'impressum', 'unknown', {'reason': failed?.code ?? 'network'}, shop.domain),
        if (tlsFailed) tls(),
      ];
    }
    if (!own(home.url)) return [_signal(shop, 'impressum', 'unknown', {'reason': 'redirect_refused'}, shop.domain), tls()];
    final page = '${home.url}';
    final text = home.text;
    if (findImpressum(text).complete) return [_signal(shop, 'impressum', 'ok', {'page': page}, home.url.host), tls()];
    final links = legalLinks(text, home.url, shop.domain);
    FetchError? unread;
    String? unreadPage;
    for (final link in links) {
      try {
        final r = await fetcher.fetch('$link', automated: true, allow: own);
        if (!own(r.url)) throw FetchError('redirect_refused', r.url.host);
        if (findImpressum(r.text).complete) return [_signal(shop, 'impressum', 'ok', {'page': '${r.url}'}, r.url.host), tls()];
      } on FetchError catch (e) {
        unread ??= e;
        unreadPage ??= '$link';
      }
    }
    // a legal page that couldn't be read may hold what is missing: no verdict from absence
    if (unread != null) return [_signal(shop, 'impressum', 'unknown', {'reason': unread.code, 'page': unreadPage}, home.url.host), tls()];
    // nothing on the home page and no legal page: a page drawn by scripts can't tell
    if (links.isEmpty && visibleLength(text) < 200) return [_signal(shop, 'impressum', 'unknown', {'reason': 'script_only', 'page': page}, home.url.host), tls()];
    return [_signal(shop, 'impressum', 'concern', {'page': links.isEmpty ? page : '${links.first}', 'links': links.length}, home.url.host), tls()];
  }

  /// The certificate was fine (no credit: it proves little).
  ShopSignal _tlsOk(Shop shop) => _signal(shop, 'tls', 'ok', {}, shop.domain, confidence: 'high');

  /// Google Safe Browsing's Lookup API (v4) for the shop's home and product pages; Google gets
  /// those URLs.
  Future<ShopSignal> _safeBrowsing(Shop shop, String key, List<Offer> offers) async {
    final urls = <String>{'https://${shop.domain}/', for (final o in offers.take(10)) o.finalUrl.isEmpty ? o.url : o.finalUrl}.toList();
    final body = jsonEncode({
      'client': {'clientId': 'maprisma-price-watch', 'clientVersion': '0.1'},
      'threatInfo': {
        'threatTypes': ['MALWARE', 'SOCIAL_ENGINEERING', 'UNWANTED_SOFTWARE', 'POTENTIALLY_HARMFUL_APPLICATION'],
        'platformTypes': ['ANY_PLATFORM'],
        'threatEntryTypes': ['URL'],
        'threatEntries': [for (final u in urls) {'url': u}],
      },
    });
    const source = 'Google Safe Browsing';
    try {
      final r = await fetcher.post('$safeBrowsingUrl?key=${Uri.encodeQueryComponent(key)}', utf8.encode(body));
      final j = jsonDecode(r.text);
      final matches = j is Map && j['matches'] is List ? j['matches'] as List : const [];
      final threats = <String>{for (final m in matches) if (m is Map && m['threatType'] is String) m['threatType'] as String};
      return _signal(shop, 'safe_browsing', threats.isEmpty ? 'ok' : 'threat', {'threats': threats.toList(), 'urls': urls.length}, source, confidence: 'high');
    } on FetchError catch (e) {
      return _signal(shop, 'safe_browsing', 'unknown', {'reason': e.code, if (e.status != null) 'status': e.status}, source);
    } on FormatException {
      return _signal(shop, 'safe_browsing', 'unknown', {'reason': 'bad_answer'}, source);
    }
  }
}

/// Amazon and others that don't want bots are never read (service.dart's builtinLinkOnly).
bool builtinLinkOnlyDomain(String domain) => hostInAny(domain, builtinLinkOnly) || hostInAny(domain, comparisonSites);

/// The level of shop [shopId] from what the store has (null: no such shop).
TrustAssessment? assessShop(PriceStore store, int shopId, {required DateTime now}) {
  final shop = store.shop(shopId);
  if (shop == null) return null;
  return assess(shop, store.signals(shopId), store.warnings(shopId), safeBrowsingOn: (store.meta(safeBrowsingMeta) ?? '').isNotEmpty, now: now);
}

/// The options as Settings and the database have them now (read at each use, so a change in
/// the window counts for the next shop).
TrustOptions Function() trustOptionsFrom(SettingsStore settings, PriceStore store) => () {
  final s = settings.read();
  return TrustOptions(enabled: s['trust_checks'] != false, refreshDays: s['trust_refresh_days'] as int, safeBrowsingKey: store.meta(safeBrowsingMeta) ?? '');
};

/// Whether a drop's notification must say something about its shop: "Review advised",
/// "Source warning", or a Safe Browsing match.
bool trustWorthMentioning(TrustAssessment? a) =>
    a != null && (a.security != null || a.level == TrustLevel.reviewAdvised || a.level == TrustLevel.sourceWarning);

/// The words a notification adds for its shop (empty: nothing to say).
String trustNotice(TrustAssessment? a) {
  if (!trustWorthMentioning(a)) return '';
  if (a!.security != null) return tr('Google Safe Browsing lists this site as unsafe.');
  if (a.level == TrustLevel.sourceWarning) return warningText(a.warnings.first);
  return tr('Review advised for this shop: look at its evidence before you buy.');
}
