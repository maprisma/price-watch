import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:test/test.dart';

void main() {
  const hints = <String, List<String>>{
    'en': [
      'with PayPal',
      'within 3 days',
      'for two weeks',
      'daily',
      'in Austria',
      'notify me below 300 €',
    ],
    'de': [
      'mit PayPal',
      'innerhalb von 3 Tagen',
      'für zwei Wochen',
      'täglich',
      'in Österreich',
      'melde mich unter 300 €',
    ],
    'es': [
      'con PayPal',
      'en 3 días',
      'durante dos semanas',
      'a diario',
      'en Austria',
      'avísame por debajo de 300 €',
    ],
    'fr': [
      'avec PayPal',
      'sous 3 jours',
      'pendant deux semaines',
      'chaque jour',
      'en Autriche',
      'prévenez-moi sous 300 €',
    ],
    'it': [
      'con PayPal',
      'entro 3 giorni',
      'per due settimane',
      'ogni giorno',
      'in Austria',
      'avvisami sotto i 300 €',
    ],
    'pt': [
      'com PayPal',
      'em 3 dias',
      'durante duas semanas',
      'diariamente',
      'na Áustria',
      'avisa-me abaixo de 300 €',
    ],
    'nl': [
      'met PayPal',
      'binnen 3 dagen',
      'voor twee weken',
      'dagelijks',
      'in Oostenrijk',
      'waarschuw me onder 300 €',
    ],
    'pl': [
      'z PayPal',
      'w 3 dni',
      'przez dwa tygodnie',
      'codziennie',
      'w Austrii',
      'powiadom mnie poniżej 300 €',
    ],
  };
  test(
    'reference hint phrases in all eight languages produce their promised chips',
    () {
      for (final row in hints.entries) {
        final h = row.value;
        for (var i = 0; i < h.length; i++) {
          final input = classifyPrompt('Yamaha CG182C ${h[i]}');
          expect(input.rest, 'Yamaha CG182C', reason: '${row.key}: ${h[i]}');
          final p = input.params;
          switch (i) {
            case 0:
              expect(p.paymentMethods, ['paypal'], reason: row.key);
            case 1:
              expect(p.maxDeliveryDays, 3, reason: row.key);
            case 2:
              expect(p.periodDays, 14, reason: row.key);
            case 3:
              expect(p.intervalMinutes, 1440, reason: row.key);
            case 4:
              expect(p.country, 'AT', reason: row.key);
            case 5:
              expect(p.dropRule?.kind, 'below', reason: row.key);
          }
        }
        final combined = classifyPrompt('Yamaha CG182C ${h[0]} ${h[1]}');
        expect(combined.params.paymentMethods, ['paypal'], reason: row.key);
        expect(combined.params.maxDeliveryDays, 3, reason: row.key);
      }
    },
  );
  test('manual wording variants', () {
    for (final phrase in [
      'in 2 Tagen geliefert',
      'in 2 Tagen geliefert werden',
      'in 2 dagen geleverd',
      'in 2 dagen bezorgd',
      'w 3 dni',
    ]) {
      expect(
        classifyPrompt('Yamaha CG182C $phrase').params.maxDeliveryDays,
        isNotNull,
        reason: phrase,
      );
    }
    for (final phrase in ['z fakturą', 'fakturą', 'op factuur']) {
      expect(classifyPrompt('Yamaha CG182C $phrase').params.paymentMethods, [
        'invoice',
      ], reason: phrase);
    }
    expect(
      classifyPrompt('Yamaha CG182C 10 % in meno').params.dropRule?.value,
      10,
    );
  });
}
