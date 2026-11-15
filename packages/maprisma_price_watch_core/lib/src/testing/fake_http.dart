/// Test doubles for the fetcher: no network.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../fetcher.dart';

/// A canned answer: status, headers, body.
final class Canned {
  Canned(this.status, {this.headers = const {}, String body = '', List<int>? bytes}) : bytes = bytes ?? utf8.encode(body);
  final int status;
  final Map<String, String> headers;
  final List<int> bytes;
}

/// Answers from a table (url → answer, or a function), recording every request. No network.
final class FakeTransport implements HttpTransport {
  FakeTransport(this.answers);
  final Map<String, Object> answers;
  final requests = <(Uri, InternetAddress, Map<String, String>)>[];

  @override
  Future<TransportResponse> get(Uri uri, InternetAddress address, Map<String, String> headers, {required int maxBytes, required Duration timeout, Future<void>? abort}) async {
    requests.add((uri, address, headers));
    var a = answers['$uri'] ?? (uri.path == '/robots.txt' ? Canned(404) : Canned(404));
    if (a is Canned Function(Map<String, String>)) a = a(headers);
    final c = a as Canned;
    final truncated = c.bytes.length > maxBytes;
    return TransportResponse(c.status, c.headers, Uint8List.fromList(truncated ? c.bytes.sublist(0, maxBytes) : c.bytes), truncated: truncated);
  }

  /// POST bodies by URL (Safe Browsing lookups); answered from `answers['POST <url>']`.
  final posts = <(Uri, String)>[];

  @override
  Future<TransportResponse> post(Uri uri, InternetAddress address, Map<String, String> headers, List<int> body, {required int maxBytes, required Duration timeout, Future<void>? abort}) async {
    requests.add((uri, address, headers));
    posts.add((uri, utf8.decode(body)));
    var a = answers['POST $uri'] ?? Canned(404);
    if (a is Canned Function(String)) a = a(utf8.decode(body));
    final c = a as Canned;
    return TransportResponse(c.status, c.headers, Uint8List.fromList(c.bytes));
  }

  List<String> get urls => [for (final r in requests) '${r.$1}'];
}

/// Every host is a public documentation-free address unless listed.
Resolver fakeResolver([Map<String, List<String>> table = const {}]) => (host) async {
  final list = table[host] ?? ['93.184.216.34'];
  return [for (final a in list) InternetAddress(a)];
};
