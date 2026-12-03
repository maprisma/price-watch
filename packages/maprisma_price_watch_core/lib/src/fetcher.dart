/// Fetching shop pages politely and safely: HTTPS only, public addresses only (every resolved
/// address is checked and the connection goes to a checked one, so DNS can't swap in a private
/// address afterwards), at most 5 redirects and each to an HTTPS public host, a size cap, timeouts,
/// an honest User-Agent, robots.txt for automated checks (cached 24 h), one request per host at a
/// time with a pause between them, and ETag / Last-Modified revalidation.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'robots.dart';

const userAgent = 'MaprismaPriceWatch/0.1 (+desktop)';
const maxPageBytes = 3 * 1024 * 1024;
const maxRobotsBytes = 512 * 1024;
const maxRedirects = 5;
const robotsTtl = Duration(hours: 24);

/// Why a fetch failed; [code] is stable (the CLI prints it, the window translates it):
/// bad_url, not_https, bad_port, private_address, dns_failed, too_many_redirects,
/// redirect_not_https, redirect_refused, http_status, robots_disallowed, timeout, network, tls, too_large.
final class FetchError implements Exception {
  FetchError(this.code, [this.message = '', this.status]);
  final String code, message;
  final int? status;
  @override
  String toString() => 'FetchError($code${message.isEmpty ? '' : ': $message'})';
}

/// What the transport got back: lower-case header names, the body up to the cap.
final class TransportResponse {
  TransportResponse(this.status, this.headers, this.body, {this.truncated = false});
  final int status;
  final Map<String, String> headers;
  final Uint8List body;
  final bool truncated;
}

/// One HTTP GET without following redirects, connected to [address] (already checked) with
/// TLS for [uri]'s host. Tests give a fake one.
/// [abort]: completes when the caller gives up (a budget's cap or Cancel); the transport then
/// ends the request (the real one closes its connection), so nothing keeps running behind it.
abstract interface class HttpTransport {
  Future<TransportResponse> get(Uri uri, InternetAddress address, Map<String, String> headers, {required int maxBytes, required Duration timeout, Future<void>? abort});

  /// One POST of [body] (an API such as Google Safe Browsing's Lookup), never redirected.
  Future<TransportResponse> post(Uri uri, InternetAddress address, Map<String, String> headers, List<int> body, {required int maxBytes, required Duration timeout, Future<void>? abort});
}

/// A limit for a group of fetches (Find shops): a deadline and Cancel. Requests that would start
/// after it don't; a request running when it ends is ended (FetchError `aborted`).
final class FetchBudget {
  FetchBudget(this.deadline, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    final left = deadline.difference(_clock());
    if (left <= Duration.zero) {
      _end();
    } else {
      _timer = Timer(left, _end);
    }
  }
  final DateTime deadline;
  final DateTime Function() _clock;
  final _done = Completer<void>();
  Timer? _timer;
  bool cancelled = false;

  /// Completes when the budget is over (the deadline passed or [cancel]).
  Future<void> get over => _done.future;
  bool get isOver => _done.isCompleted || !_clock().isBefore(deadline);
  Duration get left {
    final l = deadline.difference(_clock());
    return l.isNegative ? Duration.zero : l;
  }

  void cancel() {
    cancelled = true;
    _end();
  }

  void _end() {
    _timer?.cancel();
    if (!_done.isCompleted) _done.complete();
  }

  /// Ends the timer (the work is done).
  void close() => _timer?.cancel();
}

typedef Resolver = Future<List<InternetAddress>> Function(String host);

Future<List<InternetAddress>> systemResolver(String host) => InternetAddress.lookup(host);

/// A page as fetched.
final class FetchResult {
  FetchResult({required this.url, required this.status, required this.body, this.contentType = '', this.fromCache = false, this.truncated = false});

  /// Where it ended after redirects.
  final Uri url;
  final int status;
  final Uint8List body;
  final String contentType;
  final bool fromCache, truncated;

  /// The body as text: the Content-Type's charset, else a `<meta charset>`, else UTF-8.
  String get text => decodeBody(body, contentType);
}

String decodeBody(Uint8List body, String contentType) {
  String? charset = RegExp(r'charset=\s*"?([\w-]+)', caseSensitive: false).firstMatch(contentType)?[1];
  if (charset == null) {
    final head = latin1.decode(body.length > 4096 ? body.sublist(0, 4096) : body, allowInvalid: true);
    charset = RegExp(r'''<meta[^>]+charset\s*=\s*["']?([\w-]+)''', caseSensitive: false).firstMatch(head)?[1];
  }
  switch (charset?.toLowerCase()) {
    case 'iso-8859-1' || 'latin1' || 'windows-1252' || 'cp1252' || 'iso-8859-15':
      return latin1.decode(body, allowInvalid: true);
    default:
      return utf8.decode(body, allowMalformed: true);
  }
}

/// Whether [a] is a public unicast address (not loopback, private, link-local, CGNAT, multicast,
/// documentation, benchmarking, reserved, or IPv6 forms that embed one of those).
bool isPublicAddress(InternetAddress a) {
  if (a.address.contains('%')) return false; // scoped IPv6 is tied to a local interface
  final b = a.rawAddress;
  if (b.length == 4) return _publicV4(b);
  if (b.length != 16) return false;
  bool zero(int from, int to) {
    for (var i = from; i < to; i++) {
      if (b[i] != 0) return false;
    }
    return true;
  }

  if (zero(0, 16)) return false; // ::
  if (zero(0, 15) && b[15] == 1) return false; // ::1
  // ::ffff:a.b.c.d (mapped) and ::a.b.c.d (compatible)
  if (zero(0, 10) && b[10] == 0xff && b[11] == 0xff) return _publicV4(b.sublist(12));
  // ::ffff:0:0/96 embeds IPv4 too (RFC 6052 translated addresses).
  if (zero(0, 8) && b[8] == 0xff && b[9] == 0xff && b[10] == 0 && b[11] == 0) return _publicV4(b.sublist(12));
  if (zero(0, 12)) return false;
  // 64:ff9b::/96 NAT64 embeds an IPv4 address
  if (b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && zero(4, 12)) return _publicV4(b.sublist(12));
  if ((b[0] & 0xfe) == 0xfc) return false; // fc00::/7 unique local
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return false; // fe80::/10 link-local
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0xc0) return false; // fec0::/10 site-local (old)
  if (b[0] == 0xff) return false; // multicast
  if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) return false; // 2001:db8::/32 documentation
  if (b[0] == 0x20 && b[1] == 0x01 && (b[2] & 0xfe) == 0) return false; // 2001::/23 IETF protocol assignments
  if (b[0] == 0x20 && b[1] == 0x01 && (b[2] & 0xf0) == 0x20) return false; // 2001:20::/28 ORCHIDv2
  if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0 && b[3] == 0) return false; // 2001::/32 Teredo
  if (b[0] == 0x20 && b[1] == 0x02) return _publicV4(b.sublist(2, 6)); // 2002::/16 6to4
  if (b[0] == 0x01 && zero(1, 8)) return false; // 100::/64 discard
  return (b[0] & 0xe0) == 0x20; // only global unicast 2000::/3
}

bool _publicV4(List<int> b) {
  final x = b[0], y = b[1];
  if (x == 0 || x == 10 || x == 127) return false;
  if (x == 100 && (y & 0xc0) == 64) return false; // 100.64/10 CGNAT
  if (x == 169 && y == 254) return false;
  if (x == 172 && (y & 0xf0) == 16) return false;
  if (x == 192 && y == 168) return false;
  if (x == 192 && y == 0 && (b[2] == 0 || b[2] == 2)) return false; // 192.0.0/24, 192.0.2/24
  if (x == 192 && y == 88 && b[2] == 99) return false; // 6to4 relay
  if (x == 198 && (y & 0xfe) == 18) return false; // 198.18/15 benchmarking
  if (x == 198 && y == 51 && b[2] == 100) return false;
  if (x == 203 && y == 0 && b[2] == 113) return false;
  if (x >= 224) return false; // multicast, reserved, broadcast
  return true;
}

/// [text] as a URL we may fetch: https, a host, no user info, port 443; throws [FetchError].
Uri checkUrl(String text) {
  final raw = text.trim();
  if (RegExp(r'[\x00-\x20\x7f]').hasMatch(raw)) throw FetchError('bad_url', text);
  final uri = Uri.tryParse(raw);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) throw FetchError('bad_url', text);
  if (uri.scheme.toLowerCase() != 'https') throw FetchError('not_https', text);
  final authority = raw.substring(raw.indexOf('://') + 3).split(RegExp(r'[/?#]')).first;
  if (authority.contains('@')) throw FetchError('bad_url', 'user info in the URL');
  if (uri.hasPort && uri.port != 443) throw FetchError('bad_port', '${uri.port}');
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  if (host == 'localhost' || ['.local', '.localhost', '.test', '.invalid', '.internal', '.arpa', '.onion'].any(host.endsWith)) {
    throw FetchError('bad_url', text);
  }
  // Some resolvers accept shortened, octal or hexadecimal IPv4 notation.
  final numericLast = RegExp(r'^(?:0x[0-9a-f]+|[0-9]+)$').hasMatch(host.split('.').last);
  final canonicalV4 = RegExp(r'^(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)$').hasMatch(host);
  if (!host.contains(':') && numericLast && !canonicalV4) throw FetchError('bad_url', text);
  return uri.replace(fragment: '').removeFragment();
}

/// Cached pages (ETag/Last-Modified) and robots.txt answers. The store keeps them in SQLite;
/// tests use [MemoryFetchCache].
abstract interface class FetchCache {
  CachedPage? page(String url);
  void putPage(String url, CachedPage page);
  CachedRobots? robots(String host);
  void putRobots(String host, CachedRobots robots);
}

final class CachedPage {
  CachedPage({this.etag, this.lastModified, required this.contentType, required this.finalUrl, required this.body, required this.fetchedAt});
  final String? etag, lastModified;
  final String contentType, finalUrl;
  final Uint8List body;
  final DateTime fetchedAt;
}

final class CachedRobots {
  CachedRobots({required this.status, required this.body, required this.fetchedAt});
  final int status;
  final String body;
  final DateTime fetchedAt;
}

final class MemoryFetchCache implements FetchCache {
  final pages = <String, CachedPage>{};
  final robotsByHost = <String, CachedRobots>{};
  @override
  CachedPage? page(String url) => pages[url];
  @override
  void putPage(String url, CachedPage page) => pages[url] = page;
  @override
  CachedRobots? robots(String host) => robotsByHost[host];
  @override
  void putRobots(String host, CachedRobots robots) => robotsByHost[host] = robots;
}

final class Fetcher {
  Fetcher({
    HttpTransport? transport,
    Resolver? resolver,
    FetchCache? cache,
    this.gap = const Duration(seconds: 5),
    this.timeout = const Duration(seconds: 20),
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
  }) : transport = transport ?? IoTransport(),
       resolver = resolver ?? systemResolver,
       cache = cache ?? MemoryFetchCache(),
       _clock = clock ?? DateTime.now,
       _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  final HttpTransport transport;
  final Resolver resolver;
  final FetchCache cache;

  /// The pause between two requests to the same host (Settings › politeness).
  Duration gap;
  final Duration timeout;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _sleep;

  final _hostQueue = <String, Future<void>>{};
  final _hostDone = <String, DateTime>{};

  /// Fetches [url]. [automated] (checks) honours robots.txt; a preview the user asked for
  /// doesn't. [accept] names what we want (HTML; images for the cards). [allow] decides for
  /// every address before it is requested, redirect targets included (a watch's vendor list in
  /// "only" mode, link-only shops): false ends the fetch with `redirect_refused`.
  Future<FetchResult> fetch(
    String url, {
    bool automated = true,
    int maxBytes = maxPageBytes,
    String accept = 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.5',
    bool useCache = true,
    bool Function(Uri uri)? allow,
    FetchBudget? budget,
    Map<String, String> extraHeaders = const {},
  }) async {
    var uri = checkUrl(url);
    // only a search API's key and what to accept; each key goes to its own API and nowhere else
    const keyHosts = {'x-subscription-token': 'api.search.brave.com', 'x-goog-api-key': 'www.googleapis.com'};
    for (final e in extraHeaders.entries) {
      final k = e.key.toLowerCase();
      if (!(k == 'accept' || keyHosts.containsKey(k)) || e.value.isEmpty || e.value.length > 200 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(e.value)) {
        throw FetchError('bad_header', k);
      }
      if (keyHosts.containsKey(k) && uri.host.toLowerCase() != keyHosts[k]) throw FetchError('bad_header', 'a search key goes only to its own service');
    }
    // an API's answer (sent with a key) is never kept
    if (extraHeaders.isNotEmpty) useCache = false;
    if (allow != null && !allow(uri)) throw FetchError('redirect_refused', uri.host);
    final original = uri.toString();
    if (automated && !await _robotsAllow(uri, budget)) throw FetchError('robots_disallowed', uri.host);
    final cached = useCache ? cache.page(original) : null;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      final headers = <String, String>{
        'user-agent': userAgent,
        'accept': accept,
        'accept-language': 'en;q=0.8, *;q=0.5',
        if (hop == 0 && cached?.etag != null) 'if-none-match': cached!.etag!,
        if (hop == 0 && cached?.lastModified != null) 'if-modified-since': cached!.lastModified!,
        for (final e in extraHeaders.entries) e.key.toLowerCase(): e.value,
      };
      final response = await _get(uri, headers, maxBytes, budget: budget, short: !automated && uri.path == '/robots.txt');
      final status = response.status;
      if (status >= 300 && status < 400 && status != 304) {
        final location = response.headers['location'];
        if (location == null || location.isEmpty) throw FetchError('http_status', 'redirect without a location', status);
        final ref = Uri.tryParse(location);
        if (ref == null) throw FetchError('bad_url', location);
        final Uri next;
        try {
          next = uri.resolveUri(ref);
        } on FormatException {
          throw FetchError('bad_url', location);
        }
        if (next.scheme != 'https') throw FetchError('redirect_not_https', '$next');
        if (extraHeaders.isNotEmpty) throw FetchError('redirect_refused', '$next');
        if (hop == maxRedirects) throw FetchError('too_many_redirects', '$next');
        uri = checkUrl('$next');
        if (allow != null && !allow(uri)) throw FetchError('redirect_refused', uri.host);
        if (automated && !await _robotsAllow(uri, budget)) throw FetchError('robots_disallowed', uri.host);
        continue;
      }
      if (status == 304 && cached != null) {
        // the cached page may have come from a redirect: its final address must still be
        // allowed now (a vendor list may have changed since)
        final cachedFinal = Uri.tryParse(cached.finalUrl);
        if (cachedFinal == null) throw FetchError('bad_url', cached.finalUrl);
        if (cachedFinal.host != uri.host) {
          if (allow != null && !allow(cachedFinal)) throw FetchError('redirect_refused', cachedFinal.host);
          if (automated && !await _robotsAllow(cachedFinal, budget)) throw FetchError('robots_disallowed', cachedFinal.host);
        }
        return FetchResult(url: Uri.parse(cached.finalUrl), status: 200, body: cached.body, contentType: cached.contentType, fromCache: true);
      }
      if (status < 200 || status >= 300) throw FetchError('http_status', '$status', status);
      final type = response.headers['content-type'] ?? '';
      final etag = response.headers['etag'], modified = response.headers['last-modified'];
      if (useCache && !response.truncated && (etag != null || modified != null)) {
        cache.putPage(original, CachedPage(etag: etag, lastModified: modified, contentType: type, finalUrl: '$uri', body: response.body, fetchedAt: _clock()));
      }
      return FetchResult(url: uri, status: status, body: response.body, contentType: type, truncated: response.truncated);
    }
    throw FetchError('too_many_redirects', url);
  }

  /// POSTs [body] to [url] (an API: no robots.txt, no cache, no redirects), through the same
  /// address checks and host queue as a page. A non-2xx answer is a [FetchError] http_status.
  Future<FetchResult> post(String url, List<int> body, {String contentType = 'application/json', int maxBytes = 256 * 1024}) async {
    final uri = checkUrl(url);
    final headers = <String, String>{'user-agent': userAgent, 'accept': 'application/json', 'content-type': contentType};
    final response = await _get(uri, headers, maxBytes, body: body);
    if (response.status < 200 || response.status >= 300) throw FetchError('http_status', '${response.status}', response.status);
    return FetchResult(url: uri, status: response.status, body: response.body, contentType: response.headers['content-type'] ?? '', truncated: response.truncated);
  }

  /// One request through the host's queue: resolved, checked, and spaced [gap] from the last.
  /// With a [budget]: no request starts after it is over, waiting (the queue, the pause) ends
  /// with it, and a running request is ended (`aborted`).
  Future<TransportResponse> _get(Uri uri, Map<String, String> headers, int maxBytes, {List<int>? body, FetchBudget? budget, bool short = false}) {
    final host = uri.host.toLowerCase();
    final before = _hostQueue[host] ?? Future.value();
    final done = Completer<void>();
    _hostQueue[host] = done.future;
    void check() {
      if (budget != null && budget.isOver) throw FetchError('aborted', budget.cancelled ? 'cancelled' : 'time');
    }

    Future<void> wait(Future<void> f) => budget == null ? f : Future.any([f, budget.over]);
    var sent = false;
    return () async {
      try {
        await wait(before);
        check();
        final last = _hostDone[host];
        if (last != null) {
          final pause = gap - _clock().difference(last);
          if (pause > Duration.zero) {
            if (budget != null && pause >= budget.left) {
              await wait(budget.over);
              check();
            }
            await wait(_sleep(pause));
            check();
          }
        }
        final hop = Stopwatch()..start();
        final addresses = await _publicAddresses(host);
        check();
        FetchError? lastFailure;
        for (final address in addresses) {
          check();
          final left = timeout - hop.elapsed;
          if (left <= Duration.zero) throw FetchError('timeout', host);
          final t = budget == null || budget.left > left ? left : budget.left;
          try {
            sent = true;
            final request = body == null
                ? transport.get(uri, address, headers, maxBytes: maxBytes, timeout: t, abort: budget?.over)
                : transport.post(uri, address, headers, body, maxBytes: maxBytes, timeout: t, abort: budget?.over);
            final bounded = request.timeout(t + const Duration(seconds: 2));
            if (budget == null) return await bounded;
            // the budget ends a request the transport hasn't ended itself
            final r = await Future.any<TransportResponse?>([bounded, budget.over.then((_) => null)]);
            if (r == null) {
              unawaited(bounded.then((_) {}, onError: (_) {}));
              check();
            }
            return r!;
          } on TimeoutException {
            check();
            lastFailure = FetchError('timeout', host);
          } on FetchError catch (e) {
            if (e.code != 'network' && e.code != 'timeout') rethrow;
            lastFailure = e;
          } on TlsException catch (e) {
            // An invalid certificate is evidence about this host, not one address.
            throw FetchError('tls', 'TLS: ${e.message}');
          } on SocketException catch (e) {
            check();
            lastFailure = FetchError('network', e.message);
          } on HttpException catch (e) {
            check();
            lastFailure = FetchError('network', e.message);
          }
        }
        throw lastFailure ?? FetchError('network', host);
      } finally {
        // robots.txt and the page right after it: one second apart, not the whole pause
        // (only after a request went out: one that ended while waiting leaves the pause as it was)
        final now = _clock();
        if (sent) _hostDone[host] = short && gap > const Duration(seconds: 1) ? now.subtract(gap - const Duration(seconds: 1)) : now;
        if (identical(_hostQueue[host], done.future)) _hostQueue.remove(host);
        done.complete();
      }
    }();
  }

  /// All addresses of [host] when every address it resolves to is public (a name that
  /// also points somewhere private is refused as a whole).
  Future<List<InternetAddress>> _publicAddresses(String host) async {
    final literal = InternetAddress.tryParse(host.replaceAll(RegExp(r'^\[|\]$'), ''));
    final List<InternetAddress> all;
    if (literal != null) {
      all = [literal];
    } else {
      try {
        all = await resolver(host).timeout(const Duration(seconds: 10));
      } on Object {
        throw FetchError('dns_failed', host);
      }
    }
    if (all.isEmpty) throw FetchError('dns_failed', host);
    if (!all.every(isPublicAddress)) throw FetchError('private_address', host);
    return [...all.where((a) => a.type == InternetAddressType.IPv4), ...all.where((a) => a.type != InternetAddressType.IPv4)];
  }

  /// robots.txt of [uri]'s host (cached 24 h; an unreachable one 1 h) allows its path.
  Future<bool> _robotsAllow(Uri uri, [FetchBudget? budget]) async {
    final rules = await robotsFor(uri.host.toLowerCase(), budget: budget);
    final path = '${uri.path.isEmpty ? '/' : uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
    return rules.allows(path);
  }

  Future<RobotsRules> robotsFor(String host, {FetchBudget? budget}) async {
    final now = _clock();
    var entry = cache.robots(host);
    final fresh = entry != null && now.difference(entry.fetchedAt) < (entry.status >= 500 || entry.status == 0 ? const Duration(hours: 1) : robotsTtl);
    if (!fresh) {
      entry = await _fetchRobots(host, budget);
      cache.putRobots(host, entry);
    }
    if (entry.status >= 200 && entry.status < 300) return RobotsRules.parse(entry.body);
    if (entry.status >= 400 && entry.status < 500) return RobotsRules.allowEverything();
    return RobotsRules.disallowEverything();
  }

  Future<CachedRobots> _fetchRobots(String host, [FetchBudget? budget]) async {
    try {
      final r = await fetch('https://$host/robots.txt', automated: false, maxBytes: maxRobotsBytes, accept: 'text/plain,*/*;q=0.5', useCache: false, budget: budget);
      return CachedRobots(status: r.status, body: r.text, fetchedAt: _clock());
    } on FetchError catch (e) {
      final status = e.status;
      if (status != null && status >= 400 && status < 500) return CachedRobots(status: status, body: '', fetchedAt: _clock());
      // a certificate that isn't valid is not "robots.txt unreachable": the caller sees it
      // nor is a budget that ended (it says nothing about the shop): never cached
      if (e.code == 'private_address' || e.code == 'not_https' || e.code == 'bad_url' || e.code == 'tls' || e.code == 'aborted') rethrow;
      return CachedRobots(status: status ?? 0, body: '', fetchedAt: _clock());
    }
  }
}

/// The real transport: dart:io's HttpClient, no proxy, no redirects, connected to the checked
/// address with TLS (and certificate check) for the URL's host name.
final class IoTransport implements HttpTransport {
  @override
  Future<TransportResponse> get(Uri uri, InternetAddress address, Map<String, String> headers, {required int maxBytes, required Duration timeout, Future<void>? abort}) =>
      _send('GET', uri, address, headers, null, maxBytes: maxBytes, timeout: timeout, abort: abort);

  @override
  Future<TransportResponse> post(Uri uri, InternetAddress address, Map<String, String> headers, List<int> body, {required int maxBytes, required Duration timeout, Future<void>? abort}) =>
      _send('POST', uri, address, headers, body, maxBytes: maxBytes, timeout: timeout, abort: abort);

  Future<TransportResponse> _send(String method, Uri uri, InternetAddress address, Map<String, String> headers, List<int>? body, {required int maxBytes, required Duration timeout, Future<void>? abort}) async {
    final client = HttpClient()
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = timeout
      ..idleTimeout = const Duration(seconds: 5)
      ..autoUncompress = true
      ..userAgent = userAgent
      ..connectionFactory = (url, proxyHost, proxyPort) async {
        final task = await Socket.startConnect(address, url.hasPort ? url.port : 443);
        final secure = task.socket.then((s) => SecureSocket.secure(s, host: url.host));
        return ConnectionTask.fromSocket(secure, task.cancel);
      };
    // the caller gave up: the connection is closed at once (no request left running)
    unawaited(abort?.then((_) => client.close(force: true)));
    // one deadline for the whole request (not per chunk): a server that drips a byte now and
    // then is cut off, and its socket closed, when the time is up
    var expired = false;
    final deadline = Timer(timeout, () {
      expired = true;
      client.close(force: true);
    });
    try {
      final request = await client.openUrl(method, uri).timeout(timeout);
      request.followRedirects = false;
      request.persistentConnection = false;
      headers.forEach((k, v) => request.headers.set(k, v));
      if (body != null) {
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close().timeout(timeout);
      final out = BytesBuilder(copy: false);
      var truncated = false;
      await for (final chunk in response.timeout(timeout)) {
        final room = maxBytes - out.length;
        if (chunk.length >= room) {
          out.add(chunk.sublist(0, room));
          truncated = chunk.length > room;
          break;
        }
        out.add(chunk);
      }
      final h = <String, String>{};
      response.headers.forEach((name, values) => h[name.toLowerCase()] = values.join(', '));
      if (expired) throw TimeoutException('request deadline', timeout);
      return TransportResponse(response.statusCode, h, out.takeBytes(), truncated: truncated);
    } on Object {
      if (expired) throw TimeoutException('request deadline', timeout);
      rethrow;
    } finally {
      deadline.cancel();
      client.close(force: true);
    }
  }
}
