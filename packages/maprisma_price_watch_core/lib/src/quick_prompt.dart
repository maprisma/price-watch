/// Quick watch: the one field "What would you like to watch?" is read **locally first**, without
/// any AI: what the input is (a product page's address, an EAN/GTIN, a product's name or a vague
/// wish) and which watch parameters its words name, in the 8 languages: delivery within N days,
/// payment methods, a period (for N days/weeks/months, until a date), an interval (daily, hourly,
/// every N hours), a country (a single-country area), an explicit alert ("notify me below N",
/// "N % off") and "under N" (a target for a specific product, a search budget for a wish).
///
/// The parameters go over the default parameter set (which goes over the watch's fallbacks);
/// [QuickParams.applyTo] says which fields the prompt made, so the window can show them as chips
/// that go back to the set's value.
library;

import 'models.dart';
import 'search.dart';

/// What the field's input is.
enum QuickKind {
  /// An https product page: the user named the product exactly.
  url,

  /// A valid EAN/GTIN (check digit): the product exactly too.
  gtin,

  /// A product's name ("Cordoba C9 Crossover"): one product to find, maybe in several variants.
  name,

  /// A vague wish ("a good nylon guitar around 1000 €"): products to choose from.
  wish,
}

/// The parameters the words of a prompt name; null: not named.
final class QuickParams {
  QuickParams({
    this.maxDeliveryDays,
    this.paymentMethods,
    this.periodDays,
    this.periodTo,
    this.intervalMinutes,
    this.country,
    this.dropRule,
    this.underMinor,
    this.underCurrency,
    this.targetCurrency,
    this.condition,
    this.countryChoices = const [],
  });

  final int? maxDeliveryDays;
  final List<String>? paymentMethods;

  /// "for two weeks" → 14; "until 24.12." → [periodTo].
  final int? periodDays;
  final DateTime? periodTo;
  final int? intervalMinutes;

  /// An ISO country ("AT"), or 'EU' for Europe.
  final String? country;

  /// An explicit alert: "notify me below 900 €" (below) or "10 % off" (percent).
  final DropRule? dropRule;

  /// "under/below N" without an alert word: a target for a specific product, a budget for a wish.
  final int? underMinor;
  final String? underCurrency;

  /// The currency of a below-[dropRule]'s amount as written ("under \$300": USD; no currency:
  /// the area's). Quick watch converts it to the area's currency (ECB) before it is a target.
  final String? targetCurrency;

  /// Two or more different destinations named ("in Austria … in Germany"): none is taken, the
  /// user picks one ([country] is null then).
  final List<String> countryChoices;

  /// new · used · refurbished (named in the words).
  final String? condition;

  bool get isEmpty =>
      maxDeliveryDays == null && paymentMethods == null && periodDays == null && periodTo == null && intervalMinutes == null && country == null && dropRule == null && underMinor == null && condition == null;

  Map<String, Object?> toJson() => {
    'max_delivery_days': maxDeliveryDays,
    'payment_methods': paymentMethods,
    'period_days': periodDays,
    'period_to': periodTo == null ? null : _day(periodTo!),
    'interval_minutes': intervalMinutes,
    'country': country,
    'drop_rule': dropRule?.toJson(),
    'under_minor': underMinor,
    'under_currency': underCurrency,
    'target_currency': targetCurrency,
    'condition': condition,
    if (countryChoices.isNotEmpty) 'country_choices': countryChoices,
  };
}

String _day(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The field's input as the app read it.
final class QuickInput {
  QuickInput({required this.kind, required this.prompt, required this.rest, this.url = '', this.gtin = '', this.badGtin = '', this.urlReject, required this.params, this.brand = '', this.model = ''});
  final QuickKind kind;

  /// What was typed.
  final String prompt;

  /// The product's words without the parameters ("Cordoba C9 Crossover").
  final String rest;

  /// [QuickKind.url]: the address without its fragment and tracking parameters.
  final String url;

  /// Why the address can't be read (not_https, ip_address, search_page, …), null: it can.
  final String? urlReject;

  /// [QuickKind.gtin]: the EAN/GTIN.
  final String gtin;

  /// A number that looks like an EAN but whose check digit is wrong ('' = none).
  final String badGtin;
  final QuickParams params;

  /// [QuickKind.name]: the maker (the first word) and the model (the words after it) when the
  /// name holds a model number ("C9 Crossover"); '' otherwise.
  final String brand, model;

  /// The words of a specific product make "under N" a target; a wish's only a budget.
  bool get specific => kind != QuickKind.wish;

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'prompt': prompt,
    'rest': rest,
    if (url.isNotEmpty) 'url': url,
    if (urlReject != null) 'url_reject': urlReject,
    if (gtin.isNotEmpty) 'gtin': gtin,
    if (badGtin.isNotEmpty) 'bad_gtin': badGtin,
    if (brand.isNotEmpty) 'brand': brand,
    if (model.isNotEmpty) 'model': model,
    'params': params.toJson(),
  };
}

// --- numbers and units in the 8 languages -------------------------------------------------------

const _numberWords = <String, int>{
  'a': 1, 'an': 1, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11, 'twelve': 12,
  'ein': 1, 'eine': 1, 'einen': 1, 'einem': 1, 'zwei': 2, 'drei': 3, 'vier': 4, 'fünf': 5, 'sechs': 6, 'sieben': 7, 'acht': 8, 'neun': 9, 'zehn': 10, 'elf': 11, 'zwölf': 12,
  'un': 1, 'une': 1, 'deux': 2, 'trois': 3, 'quatre': 4, 'cinq': 5, 'sept': 7, 'huit': 8, 'neuf': 9, 'dix': 10, 'onze': 11, 'douze': 12,
  'uno': 1, 'una': 1, 'dos': 2, 'tres': 3, 'cuatro': 4, 'cinco': 5, 'seis': 6, 'siete': 7, 'ocho': 8, 'nueve': 9, 'diez': 10, 'doce': 12,
  'due': 2, 'tre': 3, 'quattro': 4, 'cinque': 5, 'sei': 6, 'sette': 7, 'otto': 8, 'nove': 9, 'dieci': 10, 'undici': 11, 'dodici': 12,
  'um': 1, 'uma': 1, 'dois': 2, 'duas': 2, 'três': 3, 'sete': 7, 'oito': 8, 'dez': 10,
  'een': 1, 'één': 1, 'twee': 2, 'drie': 3, 'vijf': 5, 'zes': 6, 'zeven': 7, 'negen': 9, 'tien': 10, 'twaalf': 12,
  'jeden': 1, 'jedna': 1, 'jedno': 1, 'dwa': 2, 'dwie': 2, 'dwóch': 2, 'trzy': 3, 'cztery': 4, 'pięć': 5, 'sześć': 6, 'siedem': 7, 'osiem': 8, 'dziewięć': 9, 'dziesięć': 10,
};

final _numberAlt = (_numberWords.keys.toList()..sort((a, b) => b.length.compareTo(a.length))).map(RegExp.escape).join('|');

/// A number as digits or a word ("3", "drei", "two").
final _n = '(\\d{1,3}|$_numberAlt)';

int? _number(String? s) {
  if (s == null) return null;
  return int.tryParse(s) ?? _numberWords[s.toLowerCase()];
}

const _dayUnits = r'days?|tag(?:en|e)?|werktag(?:en|e)?|jours?|días?|dias?|giorn[oi]|dag(?:en)?|werkdag(?:en)?|dni|dzień|doby';
const _weekUnits = r'weeks?|wochen?|semaines?|semanas?|settiman[ae]|weken|tydzień|tygodni[e]?';
const _monthUnits = r'months?|monat(?:e|en)?|mois|mes(?:es)?|mes[ei]|maand(?:en)?|miesiąc(?:e|a)?|miesięcy';

int _unitDays(String unit) {
  final u = unit.toLowerCase();
  if (RegExp('^(?:$_weekUnits)\$', unicode: true).hasMatch(u)) return 7;
  if (RegExp('^(?:$_monthUnits)\$', unicode: true).hasMatch(u)) return 30;
  return 1;
}

// --- months for "until <date>" ------------------------------------------------------------------

const _monthStems = <(String, int)>[
  ('january', 1), ('januar', 1), ('janvier', 1), ('janv', 1), ('enero', 1), ('ene', 1), ('gennaio', 1), ('gen', 1), ('janeiro', 1), ('januari', 1), ('styczeń', 1), ('stycznia', 1), ('sty', 1), ('jan', 1), ('jän', 1), ('jänner', 1),
  ('february', 2), ('februar', 2), ('février', 2), ('févr', 2), ('febrero', 2), ('febbraio', 2), ('fevereiro', 2), ('fev', 2), ('februari', 2), ('luty', 2), ('lutego', 2), ('lut', 2), ('feb', 2),
  ('march', 3), ('märz', 3), ('mär', 3), ('mars', 3), ('marzo', 3), ('março', 3), ('maart', 3), ('mrt', 3), ('marzec', 3), ('marca', 3), ('mar', 3),
  ('april', 4), ('avril', 4), ('avr', 4), ('abril', 4), ('abr', 4), ('aprile', 4), ('kwiecień', 4), ('kwietnia', 4), ('kwi', 4), ('apr', 4),
  ('may', 5), ('mai', 5), ('mayo', 5), ('maggio', 5), ('mag', 5), ('maio', 5), ('mei', 5), ('maj', 5), ('maja', 5),
  ('june', 6), ('juni', 6), ('juin', 6), ('junio', 6), ('giugno', 6), ('giu', 6), ('junho', 6), ('czerwiec', 6), ('czerwca', 6), ('cze', 6), ('jun', 6),
  ('july', 7), ('juli', 7), ('juillet', 7), ('juil', 7), ('julio', 7), ('luglio', 7), ('lug', 7), ('julho', 7), ('lipiec', 7), ('lipca', 7), ('lip', 7), ('jul', 7),
  ('august', 8), ('août', 8), ('agosto', 8), ('ago', 8), ('augustus', 8), ('sierpień', 8), ('sierpnia', 8), ('sie', 8), ('aug', 8),
  ('september', 9), ('septembre', 9), ('septiembre', 9), ('settembre', 9), ('set', 9), ('setembro', 9), ('wrzesień', 9), ('września', 9), ('wrz', 9), ('sept', 9), ('sep', 9),
  ('october', 10), ('oktober', 10), ('octobre', 10), ('octubre', 10), ('ottobre', 10), ('ott', 10), ('outubro', 10), ('out', 10), ('październik', 10), ('października', 10), ('paź', 10), ('okt', 10), ('oct', 10),
  ('november', 11), ('novembre', 11), ('noviembre', 11), ('novembro', 11), ('listopad', 11), ('listopada', 11), ('lis', 11), ('nov', 11),
  ('december', 12), ('dezember', 12), ('décembre', 12), ('déc', 12), ('diciembre', 12), ('dicembre', 12), ('dic', 12), ('dezembro', 12), ('dez', 12), ('grudzień', 12), ('grudnia', 12), ('gru', 12), ('dec', 12),
];

final _monthAlt = (_monthStems.map((e) => e.$1).toList()..sort((a, b) => b.length.compareTo(a.length))).map(RegExp.escape).join('|');

int? _month(String word) {
  final w = word.toLowerCase().replaceAll('.', '');
  for (final (stem, m) in _monthStems) {
    if (w == stem) return m;
  }
  return null;
}

/// A date as people write it: 24.12. · 24.12.2026 · 2026-12-24 · 24/12/2026 · 24 December ·
/// 24. Dezember · Dec 24 · 24 de diciembre. Group names: d, m, y, mw (a month word).
final _date =
    '(?:(?<iy>\\d{4})-(?<im>\\d{1,2})-(?<id>\\d{1,2})'
    '|(?<d>\\d{1,2})\\.(?<m>\\d{1,2})\\.(?<y>\\d{2,4})?'
    '|(?<sd>\\d{1,2})/(?<sm>\\d{1,2})(?:/(?<sy>\\d{2,4}))?'
    '|(?<wd>\\d{1,2})\\.?\\s+(?:de\\s+)?(?<mw>$_monthAlt)\\.?(?:\\s+(?:de\\s+)?(?<wy>\\d{4}))?'
    '|(?<mw2>$_monthAlt)\\.?\\s+(?<wd2>\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s+(?<wy2>\\d{4}))?)';

DateTime? _dateOf(RegExpMatch m, DateTime now) {
  String? g(String name) {
    try {
      return m.namedGroup(name);
    } on ArgumentError {
      return null;
    }
  }

  int? d, mo, y;
  if (g('iy') != null) {
    y = int.parse(g('iy')!);
    mo = int.parse(g('im')!);
    d = int.parse(g('id')!);
  } else if (g('d') != null) {
    d = int.parse(g('d')!);
    mo = int.parse(g('m')!);
    y = g('y') == null ? null : int.parse(g('y')!);
  } else if (g('sd') != null) {
    d = int.parse(g('sd')!);
    mo = int.parse(g('sm')!);
    y = g('sy') == null ? null : int.parse(g('sy')!);
  } else if (g('mw') != null) {
    d = int.parse(g('wd')!);
    mo = _month(g('mw')!);
    y = g('wy') == null ? null : int.parse(g('wy')!);
  } else if (g('mw2') != null) {
    d = int.parse(g('wd2')!);
    mo = _month(g('mw2')!);
    y = g('wy2') == null ? null : int.parse(g('wy2')!);
  }
  if (d == null || mo == null || mo < 1 || mo > 12 || d < 1 || d > 31) return null;
  if (y != null && y < 100) y += 2000;
  final today = DateTime(now.year, now.month, now.day);
  var out = DateTime(y ?? now.year, mo, d);
  if (out.month != mo) return null; // 31 February
  // a date without a year that is already past means next year's
  if (y == null && out.isBefore(today)) out = DateTime(now.year + 1, mo, d);
  return out;
}

// --- the phrases ----------------------------------------------------------------------------------

/// Delivery within N days.
final _deliveryPatterns = [
  // en
  '(?:(?:delivered|delivery|deliver|shipped|shipping|arrives?|arriving)\\s+)?within\\s+$_n\\s+(?:business\\s+|working\\s+)?(?:$_dayUnits)',
  '(?:delivered|delivery|shipped|shipping|arrives?)\\s+in\\s+(?:max\\.?\\s+|at\\s+most\\s+)?$_n\\s+(?:business\\s+|working\\s+)?(?:$_dayUnits)',
  '$_n[- ](?:$_dayUnits)\\s+(?:delivery|shipping)',
  // de
  '(?:(?:lieferung|lieferbar|geliefert|versand|lieferzeit)\\s+)?innerhalb\\s+(?:von\\s+)?$_n\\s+(?:$_dayUnits)',
  '(?:lieferung|lieferzeit|lieferbar|geliefert)\\s+(?:in\\s+)?(?:max\\.?\\s+|maximal\\s+|höchstens\\s+|bis\\s+)?$_n\\s+(?:$_dayUnits)',
  'in\\s+$_n\\s+(?:$_dayUnits)\\s+(?:geliefert(?:\\s+werden)?|lieferbar|da)',
  // fr
  '(?:(?:livré|livrée|livraison|expédié)\\s+)?(?:sous|en\\s+moins\\s+de|d\'ici)\\s+$_n\\s+(?:$_dayUnits)',
  'livraison\\s+(?:en\\s+)?$_n\\s+(?:$_dayUnits)',
  'sous\\s+$_n\\s+(?:$_dayUnits)',
  // es
  '(?:entrega|envío|envio|entregado|recibir(?:lo)?)\\s+en\\s+(?:menos\\s+de\\s+|un\\s+máximo\\s+de\\s+)?$_n\\s+(?:$_dayUnits)',
  'en\\s+menos\\s+de\\s+$_n\\s+(?:$_dayUnits)',
  'en\\s+$_n\\s+(?:$_dayUnits)',
  // it
  '(?:(?:consegna|consegnato|spedizione)\\s+)?entro\\s+$_n\\s+(?:$_dayUnits)',
  'consegna\\s+in\\s+$_n\\s+(?:$_dayUnits)',
  'entro\\s+$_n\\s+(?:$_dayUnits)',
  // pt
  '(?:(?:entrega|entregue|envio)\\s+)?(?:em\\s+até|em\\s+no\\s+máximo|dentro\\s+de)\\s+$_n\\s+(?:$_dayUnits)',
  'em\\s+$_n\\s+(?:$_dayUnits)',
  // nl
  '(?:(?:geleverd|levering|bezorgd|bezorging)\\s+)?binnen\\s+$_n\\s+(?:$_dayUnits)',
  'in\\s+$_n\\s+(?:$_dayUnits)\\s+(?:geleverd|bezorgd)',
  // pl
  '(?:(?:dostawa|dostawą|dostarczenie|wysyłka)\\s+)?w\\s+ciągu\\s+$_n\\s+(?:$_dayUnits)',
  '(?:dostawa|dostawą|dostarczenie)\\s+(?:do\\s+)?$_n\\s+(?:$_dayUnits)',
  'w\\s+$_n\\s+(?:$_dayUnits)',
];

/// For N days/weeks/months.
final _periodPatterns = [
  '(?:for|für|fuer|pendant|durant|durante|per|voor|gedurende|przez|na)\\s+(?:the\\s+next\\s+|die\\s+nächsten\\s+|les\\s+|los\\s+próximos\\s+|las\\s+próximas\\s+|i\\s+prossimi\\s+|le\\s+prossime\\s+|os\\s+próximos\\s+|as\\s+próximas\\s+|de\\s+komende\\s+|następne\\s+)?$_n\\s+($_dayUnits|$_weekUnits|$_monthUnits)',
  '(?:por|durante)\\s+$_n\\s+($_dayUnits|$_weekUnits|$_monthUnits)',
];

/// Until a date.
final _untilPattern = "(?:until|till|up\\s+to|bis\\s+(?:zum\\s+|zu\\s+|am\\s+)?|jusqu['’](?:au|à)|hasta\\s+(?:el\\s+)?|fino\\s+al?|até\\s+(?:ao\\s+|o\\s+|dia\\s+)?|tot\\s+(?:en\\s+met\\s+)?|do\\s+)\\s*$_date";

/// Every N hours, daily, hourly, weekly.
final _intervalPatterns = <(String, int?)>[
  ('every\\s+$_n\\s+hours?|alle\\s+$_n\\s+stunden|toutes\\s+les\\s+$_n\\s+heures|cada\\s+$_n\\s+horas|ogni\\s+$_n\\s+ore|a\\s+cada\\s+$_n\\s+horas|elke\\s+$_n\\s+uur|iedere\\s+$_n\\s+uur|co\\s+$_n\\s+godzin[y]?', null),
  ('twice\\s+a\\s+day|zweimal\\s+(?:am|pro|täglich|am\\s+tag)(?:\\s+tag)?|deux\\s+fois\\s+par\\s+jour|dos\\s+veces\\s+al\\s+día|due\\s+volte\\s+al\\s+giorno|duas\\s+vezes\\s+por\\s+dia|twee\\s+keer\\s+per\\s+dag|dwa\\s+razy\\s+dziennie', 720),
  ('hourly|every\\s+hour|once\\s+an\\s+hour|stündlich|jede\\s+stunde|toutes\\s+les\\s+heures|chaque\\s+heure|cada\\s+hora|ogni\\s+ora|a\\s+cada\\s+hora|de\\s+hora\\s+em\\s+hora|elk\\s+uur|ieder\\s+uur|co\\s+godzinę', 60),
  ('weekly|every\\s+week|once\\s+a\\s+week|wöchentlich|jede\\s+woche|einmal\\s+(?:pro|die)\\s+woche|chaque\\s+semaine|toutes\\s+les\\s+semaines|hebdomadaire(?:ment)?|semanalmente|cada\\s+semana|ogni\\s+settimana|settimanalmente|toda\\s+semana|wekelijks|elke\\s+week|co\\s+tydzień|tygodniowo', 10080),
  ('daily|every\\s+day|once\\s+a\\s+day|täglich|jeden\\s+tag|einmal\\s+(?:am|pro)\\s+tag|quotidien(?:nement)?|chaque\\s+jour|tous\\s+les\\s+jours|a\\s+diario|diariamente|cada\\s+día|todos\\s+los\\s+días|ogni\\s+giorno|giornalmente|quotidianamente|todos\\s+os\\s+dias|cada\\s+dia|dagelijks|elke\\s+dag|iedere\\s+dag|codziennie|każdego\\s+dnia', 1440),
];

/// Payment words → ids. [strong]: named alone they mean the payment; the others ("card", "Karte")
/// only after "with/mit/per/pay by…" (a graphics card is no payment).
const _paymentWords = <(String, String, bool)>[
  ('paypal', 'paypal', true), ('pay pal', 'paypal', true),
  ('credit card', 'card', true), ('debit card', 'card', true), ('kreditkarte', 'card', true), ('carte bancaire', 'card', true), ('carte de crédit', 'card', true), ('carte bleue', 'card', true),
  ('tarjeta de crédito', 'card', true), ('carta di credito', 'card', true), ('cartão de crédito', 'card', true), ('creditcard', 'card', true), ('karta kredytowa', 'card', true), ('kartą kredytową', 'card', true),
  ('visa', 'card', false), ('mastercard', 'card', true), ('card', 'card', false), ('karte', 'card', false), ('carte', 'card', false), ('tarjeta', 'card', false), ('carta', 'card', false), ('cartão', 'card', false), ('kaart', 'card', false), ('karta', 'card', false), ('kartą', 'card', false),
  ('auf rechnung', 'invoice', true), ('kauf auf rechnung', 'invoice', true), ('on invoice', 'invoice', true), ('invoice', 'invoice', true), ('rechnung', 'invoice', false), ('facture', 'invoice', false), ('factura', 'invoice', false), ('fattura', 'invoice', false),
  ('fatura', 'invoice', false), ('op rekening', 'invoice', true), ('op factuur', 'invoice', true), ('factuur', 'invoice', false), ('achteraf betalen', 'invoice', true), ('przelewem po', 'invoice', true), ('faktura', 'invoice', false), ('fakturę', 'invoice', false), ('fakturą', 'invoice', true),
  ('bank transfer', 'bank_transfer', true), ('wire transfer', 'bank_transfer', true), ('überweisung', 'bank_transfer', true), ('virement', 'bank_transfer', true), ('transferencia', 'bank_transfer', true), ('bonifico', 'bank_transfer', true),
  ('transferência', 'bank_transfer', true), ('overschrijving', 'bank_transfer', true), ('przelew', 'bank_transfer', true), ('przelewem', 'bank_transfer', true),
  ('direct debit', 'direct_debit', true), ('lastschrift', 'direct_debit', true), ('sepa-lastschrift', 'direct_debit', true), ('prélèvement', 'direct_debit', true), ('domiciliación', 'direct_debit', true), ('addebito diretto', 'direct_debit', true),
  ('débito direto', 'direct_debit', true), ('automatische incasso', 'direct_debit', true), ('incasso', 'direct_debit', true), ('polecenie zapłaty', 'direct_debit', true),
  ('cash on delivery', 'cash_on_delivery', true), ('nachnahme', 'cash_on_delivery', true), ('contre-remboursement', 'cash_on_delivery', true), ('contra reembolso', 'cash_on_delivery', true), ('contrarreembolso', 'cash_on_delivery', true),
  ('contrassegno', 'cash_on_delivery', true), ('à cobrança', 'cash_on_delivery', true), ('rembours', 'cash_on_delivery', true), ('za pobraniem', 'cash_on_delivery', true),
];

const _payConnector = r'(?:with|by|via|per|using|paying\s+(?:with|by)|pay\s+(?:with|by)|mit|über|zahlbar\s+(?:mit|per)|bezahlen\s+(?:mit|per)|zahlen\s+(?:mit|per)|avec|par|payer\s+(?:avec|par)|con|pagar\s+con|pagando\s+con|pagare\s+con|com|pagar\s+com|met|betalen\s+met|kartą|płatność|płacę|z)';

/// "notify me (when it falls) below N", "Alarm unter N", "préviens-moi sous N" …
const _alertLead =
    r'(?:notify(?:\s+me)?|alert(?:\s+me)?|tell\s+me|let\s+me\s+know|ping\s+me|benachrichtig(?:e|en|ung)?(?:\s+mich)?|melde?\s+(?:dich|mich|es)?|sag\s+(?:mir\s+)?bescheid|alarm|informier(?:e|en)?(?:\s+mich)?|préviens(?:-moi)?|prévenez(?:-moi)?|alerte(?:-moi)?|avertis(?:-moi)?|avísame|avisame|avisa(?:-me|me)?|alerta(?:me)?|avvisami|avvisa(?:mi)?|avise(?:-me)?|waarschuw(?:\s+(?:me|mij))?|laat\s+(?:me|mij)\s+weten|powiadom(?:\s+mnie)?|daj\s+(?:mi\s+)?znać)';
const _belowWord =
    r'(?:below|under|less\s+than|beneath|unter|unterhalb\s+von|weniger\s+als|sous|en\s+dessous\s+de|moins\s+de|por\s+debajo\s+de|bajo|menos\s+de|sotto(?:\s+(?:i|ai|a))?|meno\s+di|abaixo\s+de|menos\s+de|onder|minder\s+dan|poniżej|mniej\s+niż|<)';
const _percentWords =
    r'(?:off|lower|cheaper|less|drop|discount|billiger|günstiger|weniger|reduziert|rabatt|nachlass|moins\s+cher|de\s+réduction|de\s+remise|de\s+moins|más\s+barato|de\s+descuento|menos|di\s+sconto|in\s+meno|più\s+economico|mais\s+barato|de\s+desconto|a\s+menos|korting|goedkoper|minder|taniej|zniżki|rabatu|mniej)';
const _atLeast = r'(?:at\s+least|mindestens|wenigstens|au\s+moins|al\s+menos|por\s+lo\s+menos|almeno|pelo\s+menos|minstens|co\s+najmniej)';

/// Country words for "in `<country>`" (the 8 languages) → ISO code; 'EU' for Europe.
const quickCountryWords = <String, String>{
  'germany': 'DE', 'deutschland': 'DE', 'allemagne': 'DE', 'alemania': 'DE', 'germania': 'DE', 'alemanha': 'DE', 'duitsland': 'DE', 'niemcy': 'DE', 'niemczech': 'DE', 'niemiec': 'DE',
  'austria': 'AT', 'österreich': 'AT', 'oesterreich': 'AT', 'autriche': 'AT', 'áustria': 'AT', 'oostenrijk': 'AT', 'austrii': 'AT',
  'switzerland': 'CH', 'schweiz': 'CH', 'suisse': 'CH', 'suiza': 'CH', 'svizzera': 'CH', 'suíça': 'CH', 'zwitserland': 'CH', 'szwajcarii': 'CH', 'szwajcaria': 'CH',
  'france': 'FR', 'frankreich': 'FR', 'francia': 'FR', 'frança': 'FR', 'frankrijk': 'FR', 'francji': 'FR', 'francja': 'FR',
  'italy': 'IT', 'italien': 'IT', 'italie': 'IT', 'italia': 'IT', 'itália': 'IT', 'italië': 'IT', 'włoszech': 'IT', 'włochy': 'IT',
  'spain': 'ES', 'spanien': 'ES', 'espagne': 'ES', 'españa': 'ES', 'spagna': 'ES', 'espanha': 'ES', 'spanje': 'ES', 'hiszpanii': 'ES', 'hiszpania': 'ES',
  'portugal': 'PT', 'portogallo': 'PT', 'portugalii': 'PT', 'portugalia': 'PT',
  'netherlands': 'NL', 'the netherlands': 'NL', 'holland': 'NL', 'niederlande': 'NL', 'den niederlanden': 'NL', 'pays-bas': 'NL', 'países bajos': 'NL', 'paesi bassi': 'NL', 'países baixos': 'NL', 'nederland': 'NL', 'holandii': 'NL', 'holandia': 'NL',
  'belgium': 'BE', 'belgien': 'BE', 'belgique': 'BE', 'bélgica': 'BE', 'belgio': 'BE', 'belgië': 'BE', 'belgii': 'BE', 'belgia': 'BE',
  'poland': 'PL', 'polen': 'PL', 'pologne': 'PL', 'polonia': 'PL', 'polónia': 'PL', 'polsce': 'PL', 'polska': 'PL',
  'luxembourg': 'LU', 'luxemburg': 'LU', 'luxemburgo': 'LU', 'lussemburgo': 'LU',
  'denmark': 'DK', 'dänemark': 'DK', 'danemark': 'DK', 'dinamarca': 'DK', 'danimarca': 'DK', 'denemarken': 'DK',
  'sweden': 'SE', 'schweden': 'SE', 'suède': 'SE', 'suecia': 'SE', 'svezia': 'SE', 'suécia': 'SE', 'zweden': 'SE',
  'czechia': 'CZ', 'czech republic': 'CZ', 'tschechien': 'CZ', 'tchéquie': 'CZ',
  'united kingdom': 'GB', 'the uk': 'GB', 'uk': 'GB', 'england': 'GB', 'großbritannien': 'GB', 'royaume-uni': 'GB', 'reino unido': 'GB', 'regno unito': 'GB', 'verenigd koninkrijk': 'GB', 'wielkiej brytanii': 'GB',
  'europe': 'EU', 'europa': 'EU', 'the eu': 'EU', 'eu': 'EU',
  'usa': 'US', 'the us': 'US', 'the usa': 'US', 'america': 'US', 'the united states': 'US', 'united states': 'US', 'amerika': 'US', 'den usa': 'US', 'états-unis': 'US', 'estados unidos': 'US', 'stati uniti': 'US', 'verenigde staten': 'US', 'stanach zjednoczonych': 'US',
  'japan': 'JP', 'japon': 'JP', 'japón': 'JP', 'giappone': 'JP', 'japão': 'JP', 'japonii': 'JP', 'japonia': 'JP',
};

/// The currency and English name of a country a prompt may name (for a new single-country area).
const quickCountries = <String, (String, String)>{
  'DE': ('Germany', 'EUR'), 'AT': ('Austria', 'EUR'), 'CH': ('Switzerland', 'CHF'), 'FR': ('France', 'EUR'), 'IT': ('Italy', 'EUR'),
  'ES': ('Spain', 'EUR'), 'PT': ('Portugal', 'EUR'), 'NL': ('Netherlands', 'EUR'), 'BE': ('Belgium', 'EUR'), 'PL': ('Poland', 'PLN'),
  'LU': ('Luxembourg', 'EUR'), 'DK': ('Denmark', 'DKK'), 'SE': ('Sweden', 'SEK'), 'CZ': ('Czechia', 'CZK'), 'GB': ('United Kingdom', 'GBP'),
  'US': ('America', 'USD'), 'JP': ('Japan', 'JPY'),
};

/// Words that make a request a wish rather than one product's name (8 languages).
const _wishWords = {
  'good', 'great', 'cheap', 'cheapest', 'best', 'nice', 'decent', 'quality', 'affordable', 'budget', 'beginner', 'beginners', 'something', 'any', 'recommend', 'suitable', 'solid',
  'gut', 'gute', 'guter', 'gutes', 'guten', 'günstig', 'günstige', 'günstigen', 'günstiger', 'billig', 'billige', 'beste', 'besten', 'schöne', 'schönen', 'anfänger', 'einsteiger', 'irgendein', 'irgendeine', 'empfehlung', 'preiswert', 'preiswerte', 'ordentliche', 'solide',
  'bon', 'bonne', 'meilleur', 'meilleure', 'débutant', 'débutants', 'abordable', 'quelque',
  'bueno', 'buena', 'barato', 'barata', 'mejor', 'principiante', 'principiantes', 'económico', 'económica', 'algún', 'alguna',
  'buono', 'buona', 'economico', 'economica', 'migliore', 'principianti', 'qualche',
  'bom', 'boa', 'melhor', 'iniciante', 'iniciantes', 'algum', 'alguma',
  'goed', 'goede', 'goedkoop', 'goedkope', 'beginnende',
  'dobry', 'dobra', 'dobre', 'tani', 'tania', 'tanie', 'najlepszy', 'najlepsza', 'początkujących', 'jakiś', 'jakąś',
};

const _leadWords = {'a', 'an', 'some', 'ein', 'eine', 'einen', 'un', 'une', 'des', 'uno', 'una', 'unos', 'unas', 'um', 'uma', 'een', 'jakiś', 'jakąś'};

final _space = RegExp(r'\s+');

String _squash(String s) => s.replaceAll(_space, ' ').trim();

/// Takes the first match of [pattern] out of [text]; returns the match (or null) and the rest.
(RegExpMatch?, String) _take(String text, String pattern) {
  final re = RegExp('(?<![\\p{L}\\p{N}])(?:$pattern)(?![\\p{L}\\p{N}])', caseSensitive: false, unicode: true);
  final m = re.firstMatch(text);
  if (m == null) return (null, text);
  return (m, '${text.substring(0, m.start)} ${text.substring(m.end)}');
}

/// Words that name where the goods go: "in Austria", "nach Österreich", "to Austria",
/// "delivered to Austria", "livraison en France", "en España", "em Portugal", "na Alemanha",
/// "w Polsce", "do Polski", "naar Nederland" (the 8 languages).
const _destinationLead =
    r"(?:(?:delivered|delivery|deliver|shipped|shipping|ship|sent|geliefert|lieferung|versand|liefern|livré|livrée|livraison|envío|envio|enviado|entregado|entrega|consegna|consegnato|spedizione|entregue|geleverd|levering|verzending|dostawa|wysyłka)\s+)?"
    r"(?:in|to|into|nach|innerhalb|en|em|no|na|nos|nas|au|aux|dans|vers|para|naar|w|we|do)\s+(?:the\s+|die\s+|der\s+|den\s+|la\s+|le\s+|l'|el\s+|il\s+|o\s+|a\s+)?";

/// An origin in front: "made in", "hergestellt in", "fabriqué en", … (no destination then).
final _originBefore = RegExp(
  r'(?:made|built|designed|manufactured|produced|hergestellt|gefertigt|produziert|gebaut|fabriqué|fabriquée|conçu|fabricado|fabricada|hecho|hecha|prodotto|prodotta|fatto|fatta|feito|feita|gemaakt|geproduceerd|wyprodukowany|wyprodukowana|wyprodukowane|zrobiony)\s*$',
  caseSensitive: false,
  unicode: true,
);

/// The first "destination word + country" in [t] that is no origin.
RegExpMatch? _destination(String t, String word) {
  final re = RegExp('(?<![\\p{L}\\p{N}])$_destinationLead$word(?![\\p{L}\\p{N}])', caseSensitive: false, unicode: true);
  for (final m in re.allMatches(t)) {
    if (_originBefore.hasMatch(t.substring(0, m.start))) continue;
    return m;
  }
  return null;
}

/// The parameters in [text] and what is left of it. [specific]: the words name one product
/// (an address, an EAN, a name), so "under N" is a target; else it is a budget.
(QuickParams, String) readQuickParams(String text, {required bool specific, DateTime? now, String currency = 'EUR'}) {
  final at = now ?? DateTime.now();
  var t = ' ${text.replaceAll(RegExp(r'[  ]'), ' ')} ';
  int? delivery, periodDays, interval, under;
  DateTime? periodTo;
  String? underCurrency, targetCurrency, country, condition;
  var countryChoices = <String>[];
  DropRule? drop;
  List<String>? payment;

  // until a date (before anything reads its numbers as an amount)
  {
    final (m, rest) = _take(t, _untilPattern);
    if (m != null) {
      final d = _dateOf(m, at);
      if (d != null) {
        periodTo = d;
        t = rest;
      }
    }
  }
  // delivery within N days (before the period: "within 3 days" is a delivery)
  for (final p in _deliveryPatterns) {
    final (m, rest) = _take(t, p);
    if (m == null) continue;
    final n = _number(m.groups(List.generate(m.groupCount, (i) => i + 1)).nonNulls.firstOrNull);
    if (n != null && n >= 0 && n <= 90) {
      delivery = n;
      t = rest;
      break;
    }
  }
  // for N days / weeks / months
  for (final p in _periodPatterns) {
    final (m, rest) = _take(t, p);
    if (m == null) continue;
    final n = _number(m[1]);
    if (n != null && n > 0) {
      final days = n * _unitDays(m[2]!);
      if (days >= 1 && days <= 365) {
        periodDays = days;
        t = rest;
        break;
      }
    }
  }
  // the interval
  for (final (p, minutes) in _intervalPatterns) {
    final (m, rest) = _take(t, p);
    if (m == null) continue;
    var v = minutes;
    if (v == null) {
      final n = _number(m.groups(List.generate(m.groupCount, (i) => i + 1)).nonNulls.firstOrNull);
      v = n == null ? null : n * 60;
    }
    if (v != null && v >= 15 && v <= 10080) {
      interval = v;
      t = rest;
      break;
    }
  }
  // an explicit alert: "notify me below 900 €", "Alarm unter 900", "10 % off"
  {
    final amount = r"(?:(€|\$|£|¥)\s*)?(\d{1,3}(?:[.,'’ ]\d{3})+(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)(?:\s*(€|euros?|eur|\$|usd|dollars?|£|gbp|¥|yen|jpy|chf|zł|pln))?";
    final (m, rest) = _take(t, '$_alertLead(?:\\s+(?:me|mich|moi|mi|mij|mnie))?(?:[\\s,]+[\\p{L}\']+){0,6}?[\\s,]+$_belowWord\\s*$amount(?:\\s+(?:fällt|sinkt|ist|kostet|falls|drops|goes|is|baisse|tombe|baja|scende|cai|daalt|spadnie))?');
    if (m != null) {
      final cur = _currencyCode(m[1] ?? m[3]) ?? currency;
      final v = budgetAmount(m[2]!, cur);
      if (v != null && v > 0) {
        drop = DropRule.below(v);
        targetCurrency = cur;
        t = rest;
      }
    }
    if (drop == null) {
      for (final p in ['(?:$_atLeast\\s+)?(\\d{1,2})\\s*%\\s*$_percentWords', '$_atLeast\\s+(\\d{1,2})\\s*%', '$_alertLead(?:\\s+[\\p{L}\']+){0,6}?\\s+(\\d{1,2})\\s*%']) {
        final (pm, prest) = _take(t, p);
        if (pm == null) continue;
        final n = int.tryParse(pm[1]!);
        if (n != null && n >= 1 && n <= 90) {
          drop = DropRule.percent(n);
          t = prest;
          break;
        }
      }
    }
  }
  // payment methods
  {
    final found = <String>[];
    for (final (word, id, strong) in [..._paymentWords]..sort((a, b) => b.$1.length.compareTo(a.$1.length))) {
      final w = RegExp.escape(word).replaceAll(' ', '\\s+');
      final pattern = strong ? '(?:$_payConnector\\s+)?$w' : '$_payConnector\\s+$w';
      while (true) {
        final (m, rest) = _take(t, pattern);
        if (m == null) break;
        if (!found.contains(id)) found.add(id);
        t = rest;
      }
    }
    // "PayPal oder Karte": the second word joined by "or/oder/ou/o/of/lub" after a payment
    if (found.isNotEmpty) {
      for (final (word, id, _) in _paymentWords) {
        final (m, rest) = _take(t, '(?:or|oder|ou|o|of|lub|and|und|et|y|e|en|i|,)\\s+${RegExp.escape(word).replaceAll(' ', '\\s+')}');
        if (m == null) continue;
        if (!found.contains(id)) found.add(id);
        t = rest;
      }
      payment = [for (final id in paymentMethodIds) if (found.contains(id)) id];
    }
  }
  // the destination: "in Österreich", "nach Österreich", "to Austria", "delivered to Austria" —
  // only with a destination word in front; never an origin ("made in Japan", "from Germany",
  // "aus Deutschland"), which stays with the product's words. Two different ones: the user picks.
  {
    final entries = quickCountryWords.entries.toList()..sort((a, b) => b.key.length.compareTo(a.key.length));
    final found = <String>[];
    for (final e in entries) {
      final word = RegExp.escape(e.key).replaceAll(' ', '\\s+');
      while (true) {
        final m = _destination(t, word);
        if (m == null) break;
        if (!found.contains(e.value)) found.add(e.value);
        t = '${t.substring(0, m.start)} ${t.substring(m.end)}';
      }
    }
    // an origin is a description, not the product's name or model: it leaves the words
    for (final e in entries) {
      final word = RegExp.escape(e.key).replaceAll(' ', '\\s+');
      t = t.replaceAll(RegExp('(?<![\\p{L}])${_originBefore.pattern.replaceAll(r'\s*$', '')}\\s+(?:in|en|em|w|aus|from|de|da|uit|z|au|na|no)\\s+(?:the\\s+)?$word(?![\\p{L}])', caseSensitive: false, unicode: true), ' ');
    }
    if (found.length == 1) {
      country = found.single;
    } else if (found.length > 1) {
      countryChoices = found;
    }
  }
  // "under N" and the condition: the existing reading (step 4's budget words in 8 languages)
  final reading = readRequest(_squash(t), area: Area(id: 0, name: '', countries: const [], currency: currency), countries: false);
  final rest0 = reading.category;
  var rest = rest0;
  if (reading.hasBudget && reading.budgetKind == 'under') {
    under = reading.budgetMinor;
    underCurrency = reading.budgetCurrency;
    if (drop == null && specific) targetCurrency = reading.budgetCurrency;
  } else if (reading.hasBudget && specific) {
    // "around/over/between" names no parameter of a specific product's watch: no target
    rest = rest0;
  }
  final cond = RegExp(r'(?<![\p{L}])(used|gebraucht\w*|occasion|usad[oa]|usat[oa]|gebruikt\w*|używan\w*|refurbished|generalüberholt\w*|reconditionné|reacondicionado|ricondizionato|recondicionado|odnowiony)(?![\p{L}])', caseSensitive: false, unicode: true);
  if (reading.condition != 'new' || cond.hasMatch(t)) condition = reading.condition;
  // with an alert target named, a separate "under N" is that target too, not a second one
  if (drop != null && under != null && specific) under = null;
  rest = _squash(rest.replaceAll(RegExp(r'^[\s,.;:!?-]+|[\s,.;:!?-]+$'), ''));
  // a dangling "and/und/," left between the parameters
  rest = _squash(rest.replaceAll(RegExp(r'(?<![\p{L}])(?:and|und|et|y|e|en|i|or|oder|mit|with)\s*$', caseSensitive: false, unicode: true), ''));
  return (
    QuickParams(
      maxDeliveryDays: delivery,
      paymentMethods: payment,
      periodDays: periodDays,
      periodTo: periodTo,
      intervalMinutes: interval,
      country: country,
      dropRule: drop ?? (specific && under != null ? DropRule.below(under) : null),
      underMinor: under,
      underCurrency: under == null ? underCurrency : (underCurrency ?? currency),
      targetCurrency: drop != null || (specific && under != null) ? (targetCurrency ?? currency) : null,
      condition: condition,
      countryChoices: countryChoices,
    ),
    rest,
  );
}

String? _currencyCode(String? word) {
  if (word == null) return null;
  final w = word.toLowerCase();
  if (w == '€' || w.startsWith('euro') || w == 'eur') return 'EUR';
  if (w == r'$' || w.contains('dollar') || w == 'usd') return 'USD';
  if (w == '£' || w == 'gbp') return 'GBP';
  if (w == '¥' || w == 'yen' || w == 'jpy') return 'JPY';
  if (w == 'chf') return 'CHF';
  if (w == 'zł' || w == 'pln') return 'PLN';
  return null;
}

/// An address of any scheme (`https://`, `http://`, `ftp://`, `javascript:` …): only https is read,
/// every other one is refused as an address (never read as words).
final _urlIn = RegExp(r'(?<![\p{L}\p{N}])(?:[a-z][a-z0-9+.-]*://|(?:javascript|data|file|mailto|vbscript):)[^\s<>"]+', caseSensitive: false, unicode: true);
final _gtinIn = RegExp(r'(?<![\d\p{L}])(\d[\d \-]{6,18}\d)(?![\d\p{L}])', unicode: true);

/// A token that holds a model number: letters and digits ("C9", "CG182C", "WH-1000XM5").
bool _modelToken(String t) => RegExp(r'\p{L}', unicode: true).hasMatch(t) && RegExp(r'\d').hasMatch(t) && !RegExp(r'^\d+(?:[.,]\d+)?(?:€|\$|£|¥|%)?$').hasMatch(t);

/// What the field's input is and which parameters it names, without any AI.
/// - An address (`https://…`, tracking parameters dropped) → [QuickKind.url].
/// - A number with a valid EAN/GTIN check digit (8, 12, 13 or 14 digits) → [QuickKind.gtin]; one
///   whose check digit is wrong is kept as [QuickInput.badGtin] and the input read as words.
/// - Words: a product's **name** when they hold a model number (letters and digits; it beats
///   preference words) or a known brand followed by a distinguishing word (no preference words);
///   else a **wish**. The brand is the word before the model (or the known brand), the model the
///   words from it on.
///
/// [asTyped] (the field's offers search, simple first): words are the product's words as typed,
/// parameter phrases taken out — no name/wish classifier, no brand/model cut, every "below/under
/// N" a target; a number with a wrong check digit is said so only when it is all that was typed.
QuickInput classifyPrompt(String prompt, {DateTime? now, String currency = 'EUR', bool asTyped = false}) {
  final text = _squash(prompt);
  final url = _urlIn.firstMatch(text);
  if (url != null) {
    final raw = url[0]!.replaceAll(RegExp(r'[).,;:!?]+$'), '');
    final c = checkCandidateUrl(raw);
    final (params, rest) = readQuickParams('${text.substring(0, url.start)} ${text.substring(url.end)}', specific: true, now: now, currency: currency);
    return QuickInput(kind: QuickKind.url, prompt: text, rest: rest, url: c.url ?? raw, urlReject: c.reject, params: params);
  }
  var badGtin = '';
  for (final m in _gtinIn.allMatches(text)) {
    final digits = m[1]!.replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^(\d{8}|\d{12}|\d{13}|\d{14})$').hasMatch(digits)) continue;
    final g = cleanGtin(digits);
    if (g.isEmpty) {
      badGtin = digits;
      continue;
    }
    final (params, rest) = readQuickParams('${text.substring(0, m.start)} ${text.substring(m.end)}', specific: true, now: now, currency: currency);
    return QuickInput(kind: QuickKind.gtin, prompt: text, rest: rest, gtin: g, params: params);
  }
  if (asTyped) {
    final (params, rest) = readQuickParams(text, specific: true, now: now, currency: currency);
    final only = badGtin.isNotEmpty && _squash(rest.replaceAll(RegExp(r'[\s-]'), '')) == badGtin;
    return QuickInput(kind: QuickKind.name, prompt: text, rest: rest, badGtin: only ? badGtin : '', params: params);
  }
  // words: first how they read as a wish (budget only), then as a name if they are one. The
  // reading has already dropped "I am looking for / ich suche / je cherche …" and articles.
  final (wishParams, wishRest) = readQuickParams(text, specific: false, now: now, currency: currency);
  final words = wishRest.split(' ').where((w) => w.isNotEmpty).toList();
  final lower = [for (final w in words) _bare(w)];
  // a number that only looks like an EAN (a wrong check digit) is no wish: it is said so
  if (badGtin.isNotEmpty && _squash(wishRest.replaceAll(RegExp(r'[\s-]'), '')) == badGtin) {
    return QuickInput(kind: QuickKind.name, prompt: text, rest: wishRest, badGtin: badGtin, params: wishParams);
  }
  // A name needs a plausible model: a token of letters and digits ("C9", "WH-1000XM5"), which
  // beats preference words ("a good Sony WH-1000XM5" is one product); or a known brand followed
  // by a word that tells the product apart ("Fender Stratocaster"), without preference words.
  // Capital letters alone never make a name ("Klassische Gitarre" is a category).
  final modelAt = words.indexWhere(_modelToken);
  final brandAt = lower.indexWhere(quickBrands.contains);
  final vague = lower.any(_wishWords.contains) || lower.join(' ').contains('pas cher');
  final brandModel = brandAt >= 0 && !vague && lower.skip(brandAt + 1).any((w) => w.isNotEmpty && !_genericNouns.contains(w) && !_wishWords.contains(w));
  if (words.isEmpty || (modelAt < 0 && !brandModel)) {
    return QuickInput(kind: QuickKind.wish, prompt: text, rest: wishRest, badGtin: badGtin, params: wishParams);
  }
  final (params, rest0) = readQuickParams(text, specific: true, now: now, currency: currency);
  final tokens = rest0.split(' ').where((w) => w.isNotEmpty).toList();
  final low = [for (final w in tokens) _bare(w)];
  var brand = '', model = '';
  var start = 0;
  final m = tokens.indexWhere(_modelToken);
  if (m >= 0) {
    // the brand: the word right before the model when it is no preference word
    final b = m - 1;
    if (b >= 0 && !_wishWords.contains(low[b]) && !_leadWords.contains(low[b])) {
      brand = tokens[b];
      start = b;
    } else {
      start = m;
    }
    model = tokens.sublist(m).join(' ');
  } else {
    final b = low.indexWhere(quickBrands.contains);
    if (b >= 0) {
      brand = tokens[b];
      model = tokens.sublist(b + 1).join(' ');
      start = b;
    }
  }
  // the title: from the brand (or the model) on, without the preference words before it
  final rest = tokens.sublist(start).join(' ');
  return QuickInput(kind: QuickKind.name, prompt: text, rest: rest.isEmpty ? rest0 : rest, badGtin: badGtin, params: params, brand: brand, model: model);
}

String _bare(String w) => w.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}-]', unicode: true), '');

/// Makers whose name followed by a model name is one product ("Fender Stratocaster"): a small
/// built-in list of brands in the starter shops' trades (instruments, audio, electronics,
/// household); lower case.
const quickBrands = {
  'yamaha', 'cordoba', 'fender', 'gibson', 'epiphone', 'squier', 'ibanez', 'martin', 'taylor', 'gretsch', 'prs', 'esp', 'jackson', 'schecter', 'alhambra', 'admira', 'hohner',
  'roland', 'korg', 'casio', 'nord', 'kawai', 'behringer', 'boss', 'marshall', 'vox', 'orange', 'line6', 'shure', 'sennheiser', 'beyerdynamic', 'akg', 'rode', 'neumann', 'audio-technica',
  'sony', 'apple', 'samsung', 'lg', 'philips', 'panasonic', 'bose', 'jabra', 'sonos', 'jbl', 'canon', 'nikon', 'fujifilm', 'olympus', 'leica', 'gopro', 'dji', 'garmin',
  'lenovo', 'dell', 'hp', 'asus', 'acer', 'msi', 'logitech', 'razer', 'corsair', 'nintendo', 'microsoft', 'google', 'xiaomi', 'huawei', 'oneplus', 'nokia', 'motorola', 'amd', 'intel', 'nvidia',
  'bosch', 'siemens', 'miele', 'makita', 'dewalt', 'metabo', 'festool', 'dyson', 'delonghi', 'jura', 'krups', 'kitchenaid', 'braun', 'rowenta', 'tefal', 'aeg', 'kärcher', 'karcher',
};

/// Words that say what kind of thing, not which one ("Yamaha guitar" is no model).
const _genericNouns = {
  'guitar', 'guitars', 'gitarre', 'gitarren', 'konzertgitarre', 'guitare', 'guitarra', 'chitarra', 'gitaar', 'gitara', 'piano', 'keyboard', 'bass', 'amp', 'amplifier', 'verstärker',
  'headphones', 'kopfhörer', 'casque', 'auriculares', 'cuffie', 'fones', 'koptelefoon', 'słuchawki', 'phone', 'smartphone', 'handy', 'téléphone', 'teléfono', 'telefono', 'telefoon', 'telefon',
  'laptop', 'notebook', 'tablet', 'tv', 'fernseher', 'camera', 'kamera', 'caméra', 'cámara', 'câmera', 'fotocamera', 'speaker', 'lautsprecher', 'enceinte', 'altavoz', 'altoparlante', 'mouse', 'maus',
  'drill', 'bohrmaschine', 'vacuum', 'staubsauger', 'coffee', 'kaffeemaschine', 'machine', 'something', 'one', 'model', 'modell',
};

/// The watch fields a prompt may set (also the chips' names).
const quickFields = ['area', 'period', 'interval', 'delivery', 'payment', 'drop', 'condition'];

/// The values of [quickFields] on [w], as JSON (the chips compare them; × puts back the set's).
Map<String, Object?> quickValues(Watch w) => {
  'area': w.areaId,
  'period': {'days': w.periodDays, 'to': w.periodTo == null ? null : _day(w.periodTo!), 'from': w.periodFrom == null ? null : _day(w.periodFrom!)},
  'interval': w.intervalMinutes,
  'delivery': w.maxDeliveryDays,
  'payment': w.paymentMethods,
  'drop': w.dropRule.toJson(),
  'condition': w.condition,
};

/// [w] with [field] set to the stored [value] (as [quickValues] wrote it).
Watch withQuickValue(Watch w, String field, Object? value) {
  switch (field) {
    case 'area':
      return value is int ? w.copyWith(areaId: value) : w;
    case 'period':
      final v = value is Map ? value : const {};
      final to = v['to'] is String ? DateTime.tryParse(v['to'] as String) : null;
      final from = v['from'] is String ? DateTime.tryParse(v['from'] as String) : null;
      return w.copyWith(periodDays: v['days'] is int ? v['days'] as int : w.periodDays, periodTo: () => to, periodFrom: () => from);
    case 'interval':
      return value is int ? w.copyWith(intervalMinutes: value) : w;
    case 'delivery':
      return w.copyWith(maxDeliveryDays: () => value is int ? value : null);
    case 'payment':
      return w.copyWith(paymentMethods: value is List ? [for (final p in value) if (p is String) p] : const []);
    case 'drop':
      return w.copyWith(dropRule: DropRule.fromJson(value));
    case 'condition':
      return value is String && conditionIds.contains(value) ? w.copyWith(condition: value) : w;
  }
  return w;
}

/// The values equal (JSON-wise).
bool sameQuickValue(Object? a, Object? b) {
  if (a is Map && b is Map) return a.length == b.length && a.keys.every((k) => sameQuickValue(a[k], b[k]));
  if (a is List && b is List) return a.length == b.length && [for (var i = 0; i < a.length; i++) sameQuickValue(a[i], b[i])].every((x) => x);
  return a == b;
}

/// A watch from [set] (copied: later changes of the set don't change it) with the prompt's
/// [params] over it; [area] is the area the prompt's country picked (null: the set's). Returns
/// the watch and the fields the prompt named.
(Watch, List<String>) quickDraft(Watch base, ParamSet set, QuickParams params, {Area? area, DateTime? now}) {
  var w = set.applyTo(base.copyWith(areaId: set.areaId));
  final made = <String>[];
  if (area != null) {
    w = w.copyWith(areaId: area.id);
    made.add('area');
  }
  if (params.periodTo != null) {
    final today = now ?? DateTime.now();
    w = w.copyWith(periodTo: () => params.periodTo, periodFrom: () => DateTime(today.year, today.month, today.day));
    made.add('period');
  } else if (params.periodDays != null) {
    w = w.copyWith(periodDays: params.periodDays);
    made.add('period');
  }
  if (params.intervalMinutes != null) {
    w = w.copyWith(intervalMinutes: params.intervalMinutes);
    made.add('interval');
  }
  if (params.maxDeliveryDays != null) {
    w = w.copyWith(maxDeliveryDays: () => params.maxDeliveryDays);
    made.add('delivery');
  }
  if (params.paymentMethods != null && params.paymentMethods!.isNotEmpty) {
    w = w.copyWith(paymentMethods: params.paymentMethods);
    made.add('payment');
  }
  if (params.dropRule != null) {
    w = w.copyWith(dropRule: params.dropRule);
    made.add('drop');
  }
  if (params.condition != null) {
    w = w.copyWith(condition: params.condition);
    made.add('condition');
  }
  return (w, made);
}
