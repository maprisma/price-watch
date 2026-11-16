import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late PriceStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pw-store');
    store = PriceStore.open('${dir.path}/state/watch.db');
  });
  tearDown(() {
    store.close();
    dir.deleteSync(recursive: true);
  });

  test('a new database: schema version, the four areas, a Standard parameter set, private file', () {
    expect(store.db.userVersion, schemaVersion);
    expect(store.areas().map((a) => (a.name, a.currency)), [('Germany', 'EUR'), ('EU', 'EUR'), ('America', 'USD'), ('Japan', 'JPY')]);
    expect(store.areas()[1].countries, hasLength(27));
    expect(store.paramSets().single.name, 'Standard');
    expect(store.defaultParamSet().isDefault, isTrue);
    expect(File('${dir.path}/state/watch.db').statSync().modeString(), 'rw-------');
    expect(store.db.select('PRAGMA journal_mode').first.values.first, 'wal');
    expect(store.db.select('PRAGMA busy_timeout').first.values.first, 5000);
  });

  test('reopening migrates nothing again; a newer schema is refused', () {
    store.addArea(Area(name: 'Swiss', countries: ['CH'], currency: 'CHF'));
    store.close();
    store = PriceStore.open('${dir.path}/state/watch.db');
    expect(store.areas(), hasLength(5));
    store.db.userVersion = schemaVersion + 1;
    store.close();
    expect(() => PriceStore.open('${dir.path}/state/watch.db'), throwsA(isA<StoreError>().having((e) => e.code, 'code', 'newer_schema')));
    final raw = sqlite3.open('${dir.path}/state/watch.db')..userVersion = schemaVersion;
    raw.dispose();
    store = PriceStore.open('${dir.path}/state/watch.db');
  });

  test('a failed migration step leaves nothing behind', () {
    final path = '${dir.path}/clash.db';
    sqlite3.open(path)
      ..execute('CREATE TABLE watches (x)') // clashes with migration 1, after its first tables
      ..dispose();
    expect(() => PriceStore.open(path), throwsA(isA<SqliteException>()));
    final raw = sqlite3.open(path);
    expect(raw.userVersion, 0);
    expect(raw.select("SELECT name FROM sqlite_master WHERE type = 'table'").map((r) => r['name']), ['watches']);
    raw.dispose();
  });

  test('a failed transaction leaves nothing behind', () {
    final s = PriceStore.memory();
    expect(() => s.transaction(() {
          s.db.execute("INSERT INTO meta (key, value) VALUES ('a', 'b')");
          throw StateError('boom');
        }), throwsStateError);
    expect(s.meta('a'), isNull);
    s.close();
  });

  test('watches: add, read, edit, remove with offers and samples', () {
    final w = store.addWatch(Watch(
      title: 'Yamaha CG182C',
      gtin: '4957812345678',
      seedUrls: ['https://shop.example/p'],
      areaId: 1,
      intervalMinutes: 360,
      maxDeliveryDays: 3,
      paymentMethods: ['paypal'],
      dropRule: const DropRule.percent(5),
    ));
    expect(w.id, greaterThan(0));
    final read = store.watch(w.id)!;
    expect(read.title, 'Yamaha CG182C');
    expect(read.paymentMethods, ['paypal']);
    expect(read.dropRule, const DropRule.percent(5));
    expect(read.maxDeliveryDays, 3);
    final edited = store.updateWatch(read.copyWith(title: 'CG182C', paused: true, maxDeliveryDays: () => null));
    expect(edited.paused, isTrue);
    expect(edited.maxDeliveryDays, isNull);
    final offerId = store.upsertOffer(Offer(watchId: w.id, url: 'https://shop.example/p', domain: 'shop.example', priceMinor: 94900, currency: 'EUR', status: 'ok', comparedMinor: 94900, comparedCurrency: 'EUR'));
    expect(store.upsertOffer(Offer(watchId: w.id, url: 'https://shop.example/p', domain: 'shop.example', priceMinor: 89900, currency: 'EUR', status: 'ok')), offerId);
    expect(store.offers(w.id).single.priceMinor, 89900);
    final run = store.startRun(w.id);
    store.addSample(PriceSample(offerId: offerId, watchId: w.id, runId: run, at: DateTime(2026, 11, 15), priceMinor: 89900, currency: 'EUR', comparedMinor: 89900, comparedCurrency: 'EUR'));
    store.finishRun(run, 'ok');
    expect(store.samples(w.id).single.priceMinor, 89900);
    expect(store.runs(watchId: w.id).single['status'], 'ok');
    store.removeWatch(w.id);
    expect(store.watch(w.id), isNull);
    expect(store.db.select('SELECT COUNT(*) AS n FROM samples').first['n'], 0);
    expect(store.db.select('SELECT COUNT(*) AS n FROM offers').first['n'], 0);
    expect(() => store.removeWatch(w.id), throwsA(isA<StoreError>()));
  });

  test('watches are checked: title, area, https URLs, period order', () {
    expect(() => store.addWatch(Watch(title: ' ', areaId: 1)), throwsA(isA<StoreError>()));
    expect(() => store.addWatch(Watch(title: 'x', areaId: 99)), throwsA(isA<StoreError>()));
    expect(() => store.addWatch(Watch(title: 'x', areaId: 1, seedUrls: ['http://shop.example/'])), throwsA(isA<StoreError>()));
    expect(() => store.addWatch(Watch(title: 'x', areaId: 1, periodFrom: DateTime(2026, 12, 2), periodTo: DateTime(2026, 12, 1))), throwsA(isA<StoreError>()));
    expect(() => store.addWatch(Watch(title: 'x', areaId: 1, createdAt: DateTime(2026, 11, 15), periodTo: DateTime(2020, 1, 1))), throwsA(isA<StoreError>()));
    expect(() => store.addWatch(Watch(title: 'x', areaId: 1, seedUrls: ['https://localhost./item'])), throwsA(isA<StoreError>()));
  });

  test('best price and its change over the last two runs, eligible samples only', () {
    final w = store.addWatch(Watch(title: 'x', areaId: 1));
    final a = store.upsertOffer(Offer(watchId: w.id, url: 'https://a.example/', domain: 'a.example'));
    final b = store.upsertOffer(Offer(watchId: w.id, url: 'https://b.example/', domain: 'b.example'));
    void sample(int run, int offer, int price, {bool eligible = true}) => store.addSample(PriceSample(offerId: offer, watchId: w.id, runId: run, at: DateTime.now(), priceMinor: price, currency: 'EUR', comparedMinor: price, comparedCurrency: 'EUR', eligible: eligible));
    final r1 = store.startRun(w.id);
    sample(r1, a, 1000);
    sample(r1, b, 1100);
    expect(store.bestPrice(w.id)!.change, isNull);
    final r2 = store.startRun(w.id);
    sample(r2, a, 1050);
    sample(r2, b, 950);
    sample(r2, b, 500, eligible: false);
    final best = store.bestPrice(w.id)!;
    expect((best.minor, best.previousMinor, best.change), (950, 1000, -50));
  });

  test('areas: add, edit, remove (not when used, never the last)', () {
    final a = store.addArea(Area(name: 'UK', countries: ['GB'], currency: 'GBP'));
    expect(store.updateArea(a.copyWith(name: 'United Kingdom')).name, 'United Kingdom');
    expect(() => store.addArea(Area(name: 'Bad', countries: ['germany'], currency: 'EUR')), throwsA(isA<StoreError>()));
    expect(() => store.addArea(Area(name: 'Bad', countries: ['DE'], currency: 'euro')), throwsA(isA<StoreError>()));
    store.addWatch(Watch(title: 'x', areaId: a.id));
    expect(() => store.removeArea(a.id), throwsA(isA<StoreError>().having((e) => e.code, 'code', 'in_use')));
    store.removeArea(4);
    expect(store.areas().map((x) => x.name), isNot(contains('Japan')));
  });

  test('vendor lists: ordered vendors, prefer/only, link-only, move, cascade', () {
    final l = store.addVendorList('Guitars', mode: 'only');
    final t = store.addVendor(l.id, Vendor(name: 'Thomann', domains: ['https://www.thomann.de/de/']));
    final m = store.addVendor(l.id, Vendor(name: 'Music Store', domains: ['musicstore.de']));
    final a = store.addVendor(l.id, Vendor(name: 'Amazon', domains: ['amazon.de'], linkOnly: true, note: 'links only'));
    expect(t.domains, ['thomann.de']);
    expect(store.vendorList(l.id)!.vendors.map((v) => v.name), ['Thomann', 'Music Store', 'Amazon']);
    store.moveVendor(a.id, 0);
    expect(store.vendorList(l.id)!.vendors.map((v) => v.name), ['Amazon', 'Thomann', 'Music Store']);
    expect(store.vendorList(l.id)!.vendorFor('www.thomann.de')!.name, 'Thomann');
    expect(store.vendorList(l.id)!.vendorFor('evilthomann.de'), isNull);
    expect(store.updateVendorList(l.id, mode: 'prefer', name: 'Gitarren').mode, 'prefer');
    expect(store.updateVendor(m.copyWith(note: 'Köln')).note, 'Köln');
    expect(() => store.addVendor(l.id, Vendor(name: 'x', domains: ['not a domain'])), throwsA(isA<StoreError>()));
    final w = store.addWatch(Watch(title: 'x', areaId: 1, vendorListId: l.id));
    store.removeVendorList(l.id);
    expect(store.vendorLists(), isEmpty);
    expect(store.db.select('SELECT COUNT(*) AS n FROM vendors').first['n'], 0);
    expect(store.watch(w.id)!.vendorListId, isNull);
  });

  test('parameter sets: one default, apply to a watch, the last stays', () {
    final l = store.addVendorList('Shops');
    final quick = store.addParamSet(ParamSet(name: 'Quick', areaId: 2, intervalMinutes: 60, periodDays: 7, maxDeliveryDays: 3, paymentMethods: ['paypal'], vendorListId: l.id, dropRule: const DropRule.below(90000), isDefault: true));
    expect(store.defaultParamSet().id, quick.id);
    expect(store.paramSets().where((s) => s.isDefault), hasLength(1));
    final w = quick.applyTo(Watch(title: 'Guitar', areaId: 1, gtin: '123', seedUrls: ['https://a.example/']));
    expect((w.title, w.gtin, w.areaId, w.intervalMinutes, w.periodDays, w.maxDeliveryDays, w.vendorListId), ('Guitar', '123', 2, 60, 7, 3, l.id));
    expect(w.dropRule, const DropRule.below(90000));
    store.setDefaultParamSet(1);
    expect(store.defaultParamSet().name, 'Standard');
    store.removeParamSet(1);
    expect(store.defaultParamSet().name, 'Quick');
    expect(() => store.removeParamSet(quick.id), throwsA(isA<StoreError>().having((e) => e.code, 'code', 'in_use')));
    final renamed = store.updateParamSet(ParamSet.fromWatch(w, id: quick.id, name: 'Fast', isDefault: true));
    expect(renamed.name, 'Fast');
    // broken stored params fall back to the standard values
    store.db.execute("UPDATE param_sets SET params = '{\"seller_limit\": \"lots\"}'");
    expect(store.paramSets().single.sellerLimit, 50);
  });

  test('watch period, progress and next check', () {
    final made = DateTime(2026, 11, 1, 9);
    final w = Watch(title: 'x', areaId: 1, periodDays: 10, intervalMinutes: 360, createdAt: made);
    expect(w.periodEnd, DateTime(2026, 11, 11));
    expect(w.periodUsed(DateTime(2026, 11, 6)), closeTo(.5, .001));
    expect(w.nextCheck(DateTime(2026, 11, 2)), DateTime(2026, 11, 2), reason: 'never checked: due now');
    final checked = w.copyWith(lastCheckAt: DateTime(2026, 11, 2, 8));
    expect(checked.nextCheck(DateTime(2026, 11, 2, 9)), DateTime(2026, 11, 2, 14));
    expect(checked.nextCheck(DateTime(2026, 11, 12)), isNull, reason: 'over');
    final finalDay = w.copyWith(lastCheckAt: DateTime(2026, 11, 10, 22));
    expect(finalDay.nextCheck(DateTime(2026, 11, 10, 23)), isNull, reason: 'next interval falls after the period');
    expect(checked.copyWith(paused: true).nextCheck(DateTime(2026, 11, 2, 9)), isNull);
    final dated = Watch(title: 'x', areaId: 1, periodFrom: DateTime(2026, 12, 1), periodTo: DateTime(2026, 12, 3));
    expect(dated.periodEnd, DateTime(2026, 12, 4));
    expect(dated.started(DateTime(2026, 11, 30)), isFalse);
    expect(dated.nextCheck(DateTime(2026, 11, 30)), DateTime(2026, 12, 1));
  });

  test('Watch.fromJson refuses broken values', () {
    expect(() => Watch.fromJson({'payment_methods': ['bitcoin']}), throwsFormatException);
    expect(() => Watch.fromJson({'seller_limit': 0}), throwsFormatException);
    expect(() => Watch.fromJson({'period_from': 'soon'}), throwsFormatException);
    expect(Watch.fromJson({'title': ' x ', 'drop_rule': {'kind': 'percent', 'value': 500}}).dropRule, const DropRule.any());
  });
}
