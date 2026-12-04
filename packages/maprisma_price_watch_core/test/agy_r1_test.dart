// agy's reviews 1–3 (0a2f4b2, 22fe0f7, 3356092): one regression test per finding that has
// one here.
import 'dart:convert';
import 'dart:io';

import 'package:maprisma_core_kit/ai.dart' show isLocalServerHelperId;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_price_watch_core/src/ai/ask_ai.dart' show ollamaPort;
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

    test('Automatic: llama.cpp / LM Studio first, then Ollama (not local), agents last', () async {
      final states = [ready('claude', 'Claude Code'), ready('pi', 'pi · qwen'), ready('ollama:qwen', 'Ollama · qwen')];
      final withLlama = [...states, ready('llama:gemma', 'llama.cpp · gemma')];
      expect((await searchWith(w, withLlama, {'helper': 'auto', 'web_search': true}).helper()).id, 'llama:gemma');
      expect((await searchWith(w, states, {'helper': 'auto', 'web_search': true}).helper()).id, 'ollama:qwen');
      expect((await searchWith(w, states.take(2).toList(), {'helper': 'auto', 'web_search': true}).helper()).id, 'claude');
      expect(isLocalServerHelperId('ollama:qwen'), isFalse, reason: 'Ollama can forward to a cloud model');
      // a chosen Ollama model that is not ready is an error, never llama.cpp or an agent
      await expectLater(
        searchWith(w, [ready('claude', 'Claude Code'), ready('llama:gemma', 'llama.cpp · gemma')], {'helper': 'ollama:qwen', 'web_search': true}).helper(),
        throwsA(isA<SearchUnavailable>()),
      );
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

  test('round 2: deeply nested JSON-LD or HTML in a product page never overflows the stack', () {
    final base = Uri.parse('https://shop.example/p');
    const n = 100000;
    final jsonLd = '{"@type":"Product","name":${'[' * n}"Deep"${']' * n},"offers":{"@type":"Offer","price":"10.00","priceCurrency":"EUR"}}';
    expect(() => extractProducts('<html><head><script type="application/ld+json">$jsonLd</script></head><body></body></html>', base: base), returnsNormally);
    const d = 20000;
    final microdata = '<html><body><div itemscope itemtype="https://schema.org/Product">${'<div>' * d}<span itemprop="name">Deep guitar</span>${'</div>' * d}'
        '<div itemprop="offers" itemscope itemtype="https://schema.org/Offer"><meta itemprop="price" content="12.50"><meta itemprop="priceCurrency" content="EUR"></div></div></body></html>';
    expect(() => extractProducts(microdata, base: base), returnsNormally);
    // a real page's depth is kept
    final shallow = microdata.replaceAll('<div>' * d, '<div>' * 20).replaceAll('</div>' * d, '</div>' * 20);
    expect(extractProducts(shallow, base: base).products.map((p) => p.name), contains('Deep guitar'));
    final deepPage = '<html><body>${'<div>' * d}<a href="/impressum">Impressum</a>${'</div>' * d}</body></html>';
    expect(() => visibleLength(deepPage), returnsNormally);
    expect(() => legalLinks(deepPage, Uri.parse('https://shop.example/'), 'shop.example'), returnsNormally);
  });

  test('round 2: settings are written 0600 under a lock, never read through a link', () {
    final dir = Directory.systemTemp.createTempSync('pw-settings-r2-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = '${dir.path}/c/settings.json';
    final s = SettingsStore(file);
    s.set('language', 'de');
    expect(File(file).statSync().modeString(), 'rw-------');
    expect(Directory('${dir.path}/c').statSync().modeString(), 'rwx------');
    final real = File('${dir.path}/real.json')..writeAsStringSync('{"language": "fr"}');
    File(file).deleteSync();
    Link(file).createSync(real.path);
    expect(s.read()['language'], 'auto', reason: 'a link is not followed');
    final paths = PricePaths.fromEnvironment({'HOME': dir.path});
    Directory(paths.config).createSync(recursive: true);
    Process.runSync('chmod', ['755', paths.config]);
    paths.ensure();
    expect(Directory(paths.config).statSync().modeString(), 'rwx------');
  });

  test('round 3: a hostile Impressum page is read in linear time', () {
    final watch = Stopwatch()..start();
    for (final run in ['A' * 1000000, 'a' * 1000000, '1' * 1000000, '+${'1' * 1000000}']) {
      final f = findImpressum('<html><body>$run</body></html>');
      // a "+" and digits looks like a phone number; the point is that it ends quickly
      if (!run.startsWith('+')) expect(f.address || f.email || f.phone, isFalse, reason: run.substring(0, 3));
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
    // a real one is still found
    final real = findImpressum('<html><body><p>Muster GmbH<br>Hauptstraße 5<br>12345 Berlin</p><p>E-Mail: info@muster.de</p><p>Tel.: +49 30 1234567</p></body></html>');
    expect([real.address, real.email, real.phone], [true, true, true]);
    final obfuscated = findImpressum('<html><body>Kontakt: info [at] muster [dot] de</body></html>');
    expect(obfuscated.email, isTrue);
  });

  group('every send names its destination, with the forwarding warning', () {
    late World w;
    setUp(() => w = World());
    tearDown(() => w.close());

    test('sendNote: the helper, a model server with its address, the warning; no locality claim', () async {
      final s = searchWith(w, [ready('claude', 'Claude Code')], {'helper': 'auto', 'web_search': true});
      final h = await s.helper();
      const warning = 'may pass your request on to other services (for example a cloud model); Maprisma Price Watch cannot check this.';
      expect(s.sendNote(h), 'Sent to Claude Code. Claude Code $warning');
      expect(s.sendNote(null), 'The AI helper $warning', reason: 'shown before a helper is known');
      // pi on a model of a loopback server: the server's address is named too
      File('${w.dir.path}/.pi/agent/models.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'providers': {
            'llama-local': {
              'baseUrl': 'http://127.0.0.1:8080/v1',
              'models': [
                {'id': 'gemma'},
              ],
            },
          },
        }));
      final pi = (id: 'pi:llama-local/gemma', name: 'pi · gemma', web: false, webAllowed: false, webCapable: false);
      expect(s.destinationOf(pi), 'pi · gemma, with the model server at 127.0.0.1:8080');
      for (final text in [s.sendNote(h), s.sendNote(null), s.sendNote(pi)]) {
        expect(text, isNot(matches(RegExp('this PC|this computer|private|offline|local', caseSensitive: false))));
      }
    });

    test('a helper other than the one named on the page is not asked; onSend hears the note first', () async {
      final notes = <String>[];
      var asked = 0;
      final s = PriceSearch(
        store: w.store,
        core: w.core,
        home: w.dir.path,
        environment: {'HOME': w.dir.path},
        sharedSettingsFile: w.shared,
        stateDir: '${w.dir.path}/state',
        statesOverride: () async => [ready('codex', 'Codex')],
        askOverride: (id, prompt, web) async {
          asked++;
          expect(notes, hasLength(1), reason: 'named before the send');
          return '{"products": []}';
        },
        onSend: notes.add,
      );
      File(w.shared).writeAsStringSync(jsonEncode({'helper': 'auto', 'web_search': false}));
      final c = SearchConstraints(category: 'guitar', areaId: w.store.areas().first.id);
      await expectLater(
        s.search('guitar', c, expectedHelper: 'claude'),
        throwsA(isA<SearchUnavailable>().having((e) => e.message, 'message', contains('now Codex'))),
      );
      await expectLater(
        s.search('guitar', c, expectedHelper: ''),
        throwsA(isA<SearchUnavailable>()),
        reason: 'empty expectedHelper fails closed',
      );
      expect(asked, 0);
      expect(notes, isEmpty);
      await s.search('guitar', c, expectedHelper: 'codex', expectedDestination: 'Codex');
      expect(asked, 1);
      expect(notes.single, startsWith('Sent to Codex. Codex may pass your request on'));
    });

    test('expectedDestination catches pi/Hermes config and port changes with the same helper id', () async {
      final notes = <String>[];
      var asked = 0;
      void writePi(String baseUrl) {
        File('${w.dir.path}/.pi/agent/settings.json')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(jsonEncode({'defaultProvider': 'llama-local', 'defaultModel': 'gemma'}));
        File('${w.dir.path}/.pi/agent/models.json')
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(jsonEncode({
            'providers': {
              'llama-local': {
                'baseUrl': baseUrl,
                'models': [
                  {'id': 'gemma'},
                ],
              },
            },
          }));
      }

      writePi('http://127.0.0.1:8080/v1');
      final s = PriceSearch(
        store: w.store,
        core: w.core,
        home: w.dir.path,
        environment: {'HOME': w.dir.path},
        sharedSettingsFile: w.shared,
        stateDir: '${w.dir.path}/state',
        statesOverride: () async => [ready('pi', 'pi · gemma')],
        askOverride: (id, prompt, web) async {
          asked++;
          return '{"products": []}';
        },
        onSend: notes.add,
      );
      File(w.shared).writeAsStringSync(jsonEncode({'helper': 'pi', 'web_search': false}));
      final h = await s.helper();
      final before = s.destinationOf(h);
      expect(before, 'pi · gemma, with the model server at 127.0.0.1:8080');
      final c = SearchConstraints(category: 'guitar', areaId: w.store.areas().first.id);

      // port changes while helper id stays "pi"
      writePi('http://127.0.0.1:9090/v1');
      await expectLater(
        s.search('guitar', c, expectedHelper: h.id, expectedDestination: before),
        throwsA(isA<SearchUnavailable>().having((e) => e.message, 'message', contains('127.0.0.1:9090'))),
      );
      expect(asked, 0);
      expect(notes, isEmpty);

      // switching from loopback to an online provider also fails closed
      writePi('https://api.example/v1');
      await expectLater(
        s.search('guitar', c, expectedHelper: h.id, expectedDestination: before),
        throwsA(isA<SearchUnavailable>().having((e) => e.message, 'message', contains('now pi · gemma:'))),
      );
      expect(asked, 0);
      expect(notes, isEmpty);

      // matches once the caller passes the refreshed destination
      await s.search('guitar', c, expectedHelper: h.id, expectedDestination: s.destinationOf(h));
      expect(asked, 1);
      expect(notes.single, startsWith('Sent to pi · gemma.'));
    });
  });

  test('ensureLocalServer never invokes systemctl for llama-server, Ollama, or any other model server; brackets IPv6', () async {
    final dir = Directory.systemTemp.createTempSync('price-watch-server-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final calls = File('${dir.path}/calls');
    final systemctl = File('${dir.path}/systemctl')..writeAsStringSync('#!/bin/sh\necho "\$@" >> "${calls.path}"\n');
    Process.runSync('/bin/chmod', ['700', systemctl.path]);
    final runner = AskRunner(home: dir.path, environment: {'HOME': dir.path, 'PATH': dir.path});

    // Ollama by provider name (even on another port)
    await expectLater(
      runner.ensureLocalServer((provider: 'ollama-local', model: 'qwen3:8b', host: '127.0.0.1', port: 1)),
      throwsA(isA<AskError>().having((e) => '$e', 'message', 'Ollama is not running')),
    );
    // llama-server / other loopback servers: IPv4 and bracketed IPv6
    await expectLater(
      runner.ensureLocalServer((provider: 'llama-local', model: 'gemma', host: '127.0.0.1', port: 1)),
      throwsA(isA<AskError>().having((e) => '$e', 'message', 'the model server at 127.0.0.1:1 is not running')),
    );
    await expectLater(
      runner.ensureLocalServer((provider: 'llama-local', model: 'gemma', host: '::1', port: 1)),
      throwsA(isA<AskError>().having((e) => '$e', 'message', 'the model server at [::1]:1 is not running')),
    );

    // Ephemeral loopback server: passes while listening, fails cleanly once closed (never calls systemctl)
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final ephemeralPort = srv.port;
    try {
      await runner.ensureLocalServer((provider: 'llama-local', model: 'gemma', host: '127.0.0.1', port: ephemeralPort));
    } finally {
      await srv.close();
    }
    await expectLater(
      runner.ensureLocalServer((provider: 'llama-local', model: 'gemma', host: '127.0.0.1', port: ephemeralPort)),
      throwsA(isA<AskError>().having((e) => '$e', 'message', 'the model server at 127.0.0.1:$ephemeralPort is not running')),
    );

    // Former llama-server default port 8080: never starts llama-server.service when down
    var port8080Open = false;
    try {
      (await Socket.connect('127.0.0.1', 8080, timeout: const Duration(milliseconds: 200))).destroy();
      port8080Open = true;
    } on Object {
      port8080Open = false;
    }
    if (!port8080Open) {
      await expectLater(
        runner.ensureLocalServer((provider: 'llama-local', model: 'gemma', host: '127.0.0.1', port: 8080)),
        throwsA(isA<AskError>().having((e) => '$e', 'message', 'the model server at 127.0.0.1:8080 is not running')),
      );
    }
    var port8080V6Open = false;
    try {
      (await Socket.connect('::1', 8080, timeout: const Duration(milliseconds: 200))).destroy();
      port8080V6Open = true;
    } on Object {
      port8080V6Open = false;
    }
    if (!port8080V6Open) {
      await expectLater(
        runner.ensureLocalServer((provider: 'llama-local', model: 'gemma', host: '::1', port: 8080)),
        throwsA(isA<AskError>().having((e) => '$e', 'message', 'the model server at [::1]:8080 is not running')),
      );
    }

    expect(calls.existsSync(), isFalse, reason: 'systemctl is never called to start any model server');
  });

  test('Ollama that is not running is never started for a question ("Ollama is not running")', () async {
    final dir = Directory.systemTemp.createTempSync('price-watch-ollama-');
    addTearDown(() => dir.deleteSync(recursive: true));
    try {
      (await Socket.connect('::1', ollamaPort, timeout: const Duration(milliseconds: 500))).destroy();
      markTestSkipped('something listens on [::1]:$ollamaPort');
      return;
    } on Object {
      // not running: the case under test
    }
    final calls = File('${dir.path}/calls');
    final systemctl = File('${dir.path}/systemctl')..writeAsStringSync('#!/bin/sh\necho "\$@" >> "${calls.path}"\n');
    Process.runSync('/bin/chmod', ['700', systemctl.path]);
    final runner = AskRunner(home: dir.path, environment: {'HOME': dir.path, 'PATH': dir.path});
    await expectLater(
      runner.ensureLocalServer((provider: 'ollama', model: 'qwen3:8b', host: '::1', port: ollamaPort)),
      throwsA(isA<AskError>().having((e) => '$e', 'message', contains('Ollama is not running'))),
    );
    expect(calls.existsSync(), isFalse, reason: 'systemctl is never asked to start ollama.service');
  });
}

