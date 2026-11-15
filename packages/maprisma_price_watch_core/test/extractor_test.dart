import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

void main() {
  final base = Uri.parse('https://shop.example/p/cg182c');

  test('JSON-LD @graph: product, offer by @id, seller payment, shipping per country', () {
    final x = extractProducts(fixture('jsonld_graph.html'), base: base);
    expect(x.source, 'jsonld');
    expect(x.siteName, 'Musikhaus Beispiel');
    final p = x.product()!;
    expect(p.name, 'Yamaha CG182C');
    expect(p.brand, 'Yamaha');
    expect(p.gtin, '4957812345678');
    expect(p.mpn, 'CG182C-NAT');
    expect(p.image, 'https://shop.example/img/cg182c.jpg');
    final o = p.offers.single;
    expect(o.priceMinor, 94900);
    expect(o.currency, 'EUR');
    expect(o.availability, 'in_stock');
    expect(o.condition, 'new');
    expect(o.seller, 'Musikhaus Beispiel GmbH');
    expect(o.paymentMethods, ['paypal', 'card']);
    expect(o.aggregate, isFalse);
    final de = o.shipping.firstWhere((s) => s.reaches(['DE']));
    expect(de.rateMinor, 0);
    expect((de.deliveryMin, de.deliveryMax), (1, 3));
    final at = o.shipping.firstWhere((s) => s.countries.contains('AT'));
    expect(at.rateMinor, 1290);
    expect((at.deliveryMin, at.deliveryMax), (4, 6));
    expect(o.shipping.where((s) => s.reaches(['JP'])), isEmpty);
  });

  test('JSON-LD arrays, a broken block, comments, AggregateOffer and price specifications', () {
    final x = extractProducts(fixture('jsonld_aggregate.html'));
    expect(x.source, 'jsonld');
    expect(x.products, hasLength(2));
    final guitar = x.products.first;
    expect(guitar.gtin, '0012345678905');
    final agg = guitar.offers.single;
    expect(agg.aggregate, isTrue);
    expect(agg.priceMinor, 19900);
    expect(agg.currency, 'USD');
    expect(agg.offerCount, 3);
    expect(agg.toJson()['note'], contains('another variant'));
    final bag = x.products[1].offers.single;
    expect(bag.priceMinor, 3990, reason: 'the list price is not what you pay');
    expect(bag.availability, 'out_of_stock');
    expect(bag.paymentMethods, ['bank_transfer']);
    expect(bag.shipping, isEmpty);
    // the product matching a GTIN without leading zeros
    expect(x.product(gtin: '12345678905')!.name, startsWith('Nylon'));
  });

  test('microdata: itemprop values, nested offer, seller and shipping', () {
    final x = extractProducts(fixture('microdata.html'), base: Uri.parse('https://laden.example/4p'));
    expect(x.source, 'microdata');
    final p = x.products.single;
    expect(p.name, 'Alhambra 4P');
    expect(p.brand, 'Alhambra');
    expect(p.gtin, '8434000123456');
    expect(p.sku, 'ALH-4P');
    expect(p.image, 'https://laden.example/media/4p.jpg');
    final o = p.offers.single;
    expect(o.priceMinor, 129900);
    expect(o.currency, 'EUR');
    expect(o.availability, 'in_stock');
    expect(o.paymentMethods, ['paypal', 'invoice']);
    expect(o.seller, 'Gitarrenladen');
    expect(o.shipping.single.rateMinor, 590);
    expect(o.shipping.single.countries, ['DE']);
    expect(o.shipping.single.deliveryMax, isNull, reason: 'no delivery time: unknown');
  });

  test('OpenGraph product:price when there is no structured data', () {
    final x = extractProducts(fixture('opengraph.html'));
    expect(x.source, 'opengraph');
    final p = x.products.single;
    expect(p.name, 'Capo deluxe');
    expect(p.image, 'https://cdn.example/capo.jpg');
    expect(p.sku, 'CAPO-1');
    expect(p.offers.single.priceMinor, 1999);
    expect(p.offers.single.availability, 'in_stock');
    expect(p.offers.single.shipping, isEmpty);
    expect(p.offers.single.paymentMethods, isNull);
  });

  test('missing fields stay unknown; text prices are never read', () {
    final x = extractProducts(fixture('missing.html'));
    expect(x.source, 'jsonld');
    final o = x.products.single.offers.single;
    expect(o.priceMinor, isNull, reason: 'no currency: no price');
    expect(o.availability, isNull);
    expect(o.paymentMethods, isNull);
    expect(x.found, isFalse);
    final none = extractProducts(fixture('none.html'));
    expect(none.source, 'none');
    expect(none.products, isEmpty);
    expect(none.product(), isNull);
  });

  test('ProductGroup: each variant a product, the group offer as fallback', () {
    final x = extractProducts(fixture('productgroup.html'));
    expect(x.products.map((p) => p.name), ['Strings normal tension', 'Strings high tension']);
    expect(x.products.first.offers.single.priceMinor, 1290);
    expect(x.products.first.brand, 'Savarez');
    expect(x.products[1].offers.single.priceMinor, 1450);
    expect(x.product(gtin: '76543210')!.name, 'Strings high tension');
  });

  test('ProductGroup inherits fields when a variant precedes its group in a graph', () {
    final x = extractProducts('''<script type="application/ld+json">{"@graph":[{"@type":"Product","@id":"#v","name":"Variant","offers":{"@type":"Offer","price":"12","priceCurrency":"EUR"}},{"@type":"ProductGroup","name":"Family","brand":{"name":"Maker"},"hasVariant":{"@id":"#v"}}]}</script>''');
    expect(x.products, hasLength(1));
    expect(x.products.single.brand, 'Maker');
  });
}
