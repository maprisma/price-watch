import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:test/test.dart';

import 'support/fake_http.dart';

void main() {
  test('public addresses only', () {
    bool pub(String a) => isPublicAddress(InternetAddress(a));
    for (final a in ['93.184.216.34', '8.8.8.8', '2a00:1450:4001:82a::2004', '2606:4700::6810:84e5']) {
      expect(pub(a), isTrue, reason: a);
    }
    for (final a in [
      '127.0.0.1', '10.1.2.3', '172.16.0.1', '172.31.255.255', '192.168.1.1', '169.254.169.254', '100.64.0.1',
      '0.0.0.0', '224.0.0.1', '255.255.255.255', '192.0.2.10', '198.18.0.1', '203.0.113.5',
      '::', '::1', 'fe80::1', 'fc00::1', 'fd12:3456::1', 'ff02::1', '::ffff:127.0.0.1', '::ffff:10.0.0.1',
      '64:ff9b::a00:1', '2001:db8::1', '2002:7f00:1::', '2001:0:4136:e378::1',
      '::ffff:0:127.0.0.1', '::ffff:0:10.0.0.1', '2001:20::1', '2001:2::1', '2001:10::1',
    ]) {
      expect(pub(a), isFalse, reason: a);
    }
    expect(pub('::ffff:8.8.8.8'), isTrue);
    expect(pub('172.32.0.1'), isTrue);
  });

  test('URLs: https on 443 only, no user info', () {
    expect(checkUrl('https://shop.example/p?x=1#top').toString(), 'https://shop.example/p?x=1');
    for (final (u, code) in [
      ('http://shop.example/p', 'not_https'),
      ('ftp://shop.example/p', 'not_https'),
      ('https://user:pw@shop.example/', 'bad_url'),
      ('https://shop.example:8080/', 'bad_port'),
      ('not a url', 'bad_url'),
      ('/relative', 'bad_url'),
      ('https://localhost./a', 'bad_url'),
      ('https://nas.local./a', 'bad_url'),
      ('https://127.1/a', 'bad_url'),
      ('https://0177.0.0.1/a', 'bad_url'),
      ('https://0x7f.0.0.1/a', 'bad_url'),
      ('https://@shop.example/a', 'bad_url'),
      ('https://shop.example/a b', 'bad_url'),
    ]) {
      expect(() => checkUrl(u), throwsA(isA<FetchError>().having((e) => e.code, 'code', code)), reason: u);
    }
  });

  Fetcher fetcher(FakeTransport t, {Map<String, List<String>> dns = const {}, List<Duration>? slept, DateTime Function()? clock}) =>
      Fetcher(transport: t, resolver: fakeResolver(dns), gap: const Duration(seconds: 3), clock: clock, sleep: (d) async => slept?.add(d));

  test('a name resolving to a private address is refused before any request', () async {
    final t = FakeTransport({});
    final f = fetcher(t, dns: {'evil.example': ['93.184.216.34', '127.0.0.1'], 'lan.example': ['192.168.0.10']});
    await expectLater(f.fetch('https://evil.example/', automated: false), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'private_address')));
    await expectLater(f.fetch('https://lan.example/', automated: false), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'private_address')));
    await expectLater(f.fetch('https://[::1]/', automated: false), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'private_address')));
    expect(t.requests, isEmpty);
  });

  test('the connection goes to the checked address with an honest User-Agent', () async {
    final t = FakeTransport({'https://shop.example/p': Canned(200, body: 'ok')});
    final r = await fetcher(t, dns: {'shop.example': ['93.184.216.34']}).fetch('https://shop.example/p', automated: false);
    expect(r.text, 'ok');
    expect(t.requests.single.$2.address, '93.184.216.34');
    expect(t.requests.single.$3['user-agent'], 'MaprismaPriceWatch/0.1 (+desktop)');
  });

  test('a second verified public address is tried after a connection failure', () async {
    final transport = _FallbackTransport();
    final f = Fetcher(transport: transport, resolver: fakeResolver({'shop.example': ['8.8.8.8', '1.1.1.1']}), gap: Duration.zero);
    final r = await f.fetch('https://shop.example/item', automated: false);
    expect(r.text, 'ok');
    expect(transport.addresses, ['8.8.8.8', '1.1.1.1']);
  });

  test('redirects: only to https public hosts, at most 5', () async {
    final t = FakeTransport({
      'https://a.example/1': Canned(301, headers: {'location': '/2'}),
      'https://a.example/2': Canned(302, headers: {'location': 'https://b.example/3'}),
      'https://b.example/3': Canned(200, body: 'here'),
      'https://a.example/plain': Canned(301, headers: {'location': 'http://a.example/x'}),
      'https://a.example/inside': Canned(302, headers: {'location': 'https://router.example/'}),
      for (var i = 0; i < 7; i++) 'https://a.example/loop$i': Canned(302, headers: {'location': '/loop${i + 1}'}),
    });
    final f = fetcher(t, dns: {'router.example': ['192.168.1.1']});
    final r = await f.fetch('https://a.example/1', automated: false);
    expect(r.url.toString(), 'https://b.example/3');
    expect(r.text, 'here');
    await expectLater(f.fetch('https://a.example/plain', automated: false), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'redirect_not_https')));
    await expectLater(f.fetch('https://a.example/inside', automated: false), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'private_address')));
    await expectLater(f.fetch('https://a.example/loop0', automated: false), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'too_many_redirects')));
    expect(t.urls.where((u) => u.contains('loop')), hasLength(6));
  });

  test('the size cap truncates; HTTP errors are named', () async {
    final t = FakeTransport({
      'https://a.example/big': Canned(200, bytes: List.filled(maxPageBytes + 10, 65)),
      'https://a.example/gone': Canned(410),
    });
    final f = fetcher(t);
    final r = await f.fetch('https://a.example/big', automated: false);
    expect(r.body.length, maxPageBytes);
    expect(r.truncated, isTrue);
    await expectLater(f.fetch('https://a.example/gone', automated: false), throwsA(isA<FetchError>().having((e) => e.status, 'status', 410)));
  });

  test('robots.txt: checked for automated fetches, cached 24 h, missing = allowed, 5xx = refused', () async {
    var now = DateTime(2026, 11, 15, 10);
    final t = FakeTransport({
      'https://a.example/robots.txt': Canned(200, body: 'User-agent: *\nDisallow: /cart\n'),
      'https://a.example/p': Canned(200, body: 'page'),
      'https://b.example/robots.txt': Canned(503),
      'https://c.example/p': Canned(200, body: 'c'),
    });
    final f = fetcher(t, clock: () => now);
    expect((await f.fetch('https://a.example/p')).text, 'page');
    await expectLater(f.fetch('https://a.example/cart'), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'robots_disallowed')));
    expect(t.urls.where((u) => u.endsWith('robots.txt')), hasLength(1));
    now = now.add(const Duration(hours: 25));
    await f.fetch('https://a.example/p');
    expect(t.urls.where((u) => u == 'https://a.example/robots.txt'), hasLength(2));
    await expectLater(f.fetch('https://b.example/p'), throwsA(isA<FetchError>().having((e) => e.code, 'code', 'robots_disallowed')));
    expect((await f.fetch('https://c.example/p')).text, 'c', reason: 'no robots.txt (404): allowed');
    // a preview the user asked for does not consult robots.txt
    final t2 = FakeTransport({'https://a.example/cart': Canned(200, body: 'cart')});
    expect((await fetcher(t2).fetch('https://a.example/cart', automated: false)).text, 'cart');
    expect(t2.urls, ['https://a.example/cart']);
  });

  test('robots redirects and ordinary 4xx responses allow a check', () async {
    final t = FakeTransport({
      'https://a.example/robots.txt': Canned(301, headers: {'location': 'https://www.a.example/robots.txt'}),
      'https://www.a.example/robots.txt': Canned(200, body: 'User-agent: *\nAllow: /\n'),
      'https://a.example/item': Canned(200, body: 'a'),
      'https://b.example/robots.txt': Canned(403),
      'https://b.example/item': Canned(200, body: 'b'),
    });
    final f = fetcher(t);
    expect((await f.fetch('https://a.example/item')).text, 'a');
    expect((await f.fetch('https://b.example/item')).text, 'b');
  });

  test('ETag and Last-Modified: a 304 answers from the cache', () async {
    final t = FakeTransport({
      'https://a.example/p': (Map<String, String> h) =>
          h['if-none-match'] == '"v1"' ? Canned(304) : Canned(200, headers: {'etag': '"v1"', 'content-type': 'text/html; charset=utf-8'}, body: 'first'),
    });
    final f = fetcher(t);
    expect((await f.fetch('https://a.example/p', automated: false)).fromCache, isFalse);
    final again = await f.fetch('https://a.example/p', automated: false);
    expect(again.fromCache, isTrue);
    expect(again.text, 'first');
    expect(t.requests[1].$3['if-none-match'], '"v1"');
  });

  test('one request per host at a time, a pause between them', () async {
    final slept = <Duration>[];
    var now = DateTime(2026, 11, 15);
    final t = FakeTransport({'https://a.example/1': Canned(200), 'https://a.example/2': Canned(200), 'https://b.example/1': Canned(200)});
    final f = fetcher(t, slept: slept, clock: () => now);
    await Future.wait([f.fetch('https://a.example/1', automated: false), f.fetch('https://a.example/2', automated: false), f.fetch('https://b.example/1', automated: false)]);
    expect(slept, [const Duration(seconds: 3)], reason: 'only the second a.example request waits');
    expect(t.urls, hasLength(3));
  });

  test('charset: header, meta, latin-1', () {
    expect(decodeBody(latin1.encode('Preis: 9 €'.replaceAll('€', 'E')), 'text/html; charset=ISO-8859-1'), 'Preis: 9 E');
    expect(decodeBody(latin1.encode('<meta charset="windows-1252"><p>Grün</p>'), ''), contains('Grün'));
    expect(decodeBody(Uint8List.fromList(utf8.encode('Grün')), 'text/html'), 'Grün');
  });
}

final class _FallbackTransport implements HttpTransport {
  final addresses = <String>[];

  @override
  Future<TransportResponse> get(Uri uri, InternetAddress address, Map<String, String> headers, {required int maxBytes, required Duration timeout, Future<void>? abort}) async {
    addresses.add(address.address);
    if (addresses.length == 1) throw SocketException('unreachable');
    return TransportResponse(200, const {}, Uint8List.fromList(utf8.encode('ok')));
  }

  @override
  Future<TransportResponse> post(Uri uri, InternetAddress address, Map<String, String> headers, List<int> body, {required int maxBytes, required Duration timeout, Future<void>? abort}) =>
      throw UnimplementedError();
}
