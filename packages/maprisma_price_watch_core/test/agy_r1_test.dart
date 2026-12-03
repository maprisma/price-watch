// agy's first review (0a2f4b2): one regression test per finding that has one here.
import 'dart:io';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:test/test.dart';

import 'review4_test.dart' show ready, searchWith;
import 'search_test.dart' show World;
import 'support/fake_http.dart';

void main() {
  group('AI helper: never silently another one', () {
    late World w;
    setUp(() => w = World());
    tearDown(() => w.close());

    test('settings that cannot be read or name an unknown helper are not Automatic', () async {
      final claude = ready('claude', 'Claude Code');
      for (final broken in ['not json', '[1]']) {
        final s = searchWith(w, [claude], {});
        File(w.shared).writeAsStringSync(broken);
        await expectLater(s.helper(), throwsA(isA<SearchUnavailable>().having((e) => e.message, 'message', contains('can’t be read')).having((e) => e.settings, 'settings', isTrue)), reason: broken);
      }
      final real = '${w.dir.path}/real.json';
      File(real).writeAsStringSync('{"helper": "auto"}');
      final s = searchWith(w, [claude], {});
      File(w.shared).deleteSync();
      Link(w.shared).createSync(real);
      await expectLater(s.helper(), throwsA(isA<SearchUnavailable>()), reason: 'a link is not followed');
      Link(w.shared).deleteSync();
      for (final odd in <Object>['a b', 3, ['claude']]) {
        await expectLater(
          searchWith(w, [claude], {'helper': odd}).helper(),
          throwsA(isA<SearchUnavailable>().having((e) => e.message, 'message', contains('not one Maprisma Price Watch knows'))),
          reason: '$odd',
        );
      }
      // Missing file, no helper, "" and "auto" are Automatic.
      expect((await searchWith(w, [claude], {}).helper()).id, 'claude');
      expect((await searchWith(w, [claude], {'helper': ''}).helper()).id, 'claude');
      expect((await searchWith(w, [claude], {'helper': 'auto'}).helper()).id, 'claude');
      final s2 = searchWith(w, [claude], {});
      File(w.shared).deleteSync();
      expect((await s2.helper()).id, 'claude');
    });

    test('Automatic takes a local model server first; agents are not local', () async {
      final states = [ready('claude', 'Claude Code'), ready('pi', 'pi · qwen'), ready('ollama:qwen', 'Ollama · qwen')];
      expect((await searchWith(w, states, {'helper': 'auto', 'web_search': true}).helper()).id, 'ollama:qwen');
      expect((await searchWith(w, states.take(2).toList(), {'helper': 'auto', 'web_search': true}).helper()).id, 'claude');
    });
  });

  test('notifications: names from web pages are plain text, capped', () {
    final evil = 'Guitar <img src="https://track.example/x.png"> & <a href="https://x.example">win</a>\nline\u0007';
    final n = notificationFor([
      NamedDrop(AlertEvent(watchId: 1, at: DateTime(2026), oldMinor: 1000, newMinor: 800, currency: 'EUR', shop: 'Shop <b>${'x' * 5000}</b>'), evil),
    ])!;
    for (final text in [n.summary, n.body]) {
      expect(text, isNot(matches(RegExp('[<>&]'))));
    }
    expect(n.summary, contains('Guitar ‹img'));
    expect(n.summary, isNot(contains('\n')));
    expect(n.summary.length, lessThan(500));
    final many = notificationFor([
      for (var i = 0; i < 5; i++) NamedDrop(AlertEvent(watchId: i, at: DateTime(2026), oldMinor: 1000, newMinor: 900 - i, currency: 'EUR', shop: '<i>s</i>'), '<b>p$i</b>'),
    ])!;
    expect(many.body, isNot(matches(RegExp('[<>&]'))));
    expect(many.body.split('\n'), hasLength(4), reason: 'three drops and "and 2 more"');
    expect(plainText('a\nb', 10, lines: true), 'a\nb');
    expect(plainText('abcdef', 3), 'abc…');
  });

  test('a malformed redirect or link is a FetchError or skipped, never a FormatException', () async {
    final t = FakeTransport({'https://a.example/bad': Canned(302, headers: {'location': 'http://[bad'})});
    final f = Fetcher(transport: t, resolver: fakeResolver(const {}), gap: Duration.zero, sleep: (_) async {});
    await expectLater(f.fetch('https://a.example/bad', automated: false), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'bad_url')));
    final links = legalLinks('<a href="http://[bad">Impressum</a><a href="/impressum">Impressum</a>', Uri.parse('https://shop.example/'), 'shop.example');
    expect(links, [Uri.parse('https://shop.example/impressum')]);
  });
}
