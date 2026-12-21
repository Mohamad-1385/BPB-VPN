import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'proxy_uri.dart';

/// A live TCP ping: host → milliseconds, or null when the server doesn't answer in time.
typedef TcpPinger = Future<int?> Function(String host, int port, Duration timeout);

/// The Realtime subscription: fetch and decode the share-link list, ping every server
/// live and rank them, so each connect can pick the fastest one.
class Subscription {
  /// The ping used to rank servers. Tests swap this for a fake.
  static TcpPinger pinger = socketPing;

  /// A plain TCP connect timed end to end — the app's cheapest live RTT sample.
  static Future<int?> socketPing(
    String host,
    int port,
    Duration timeout,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final socket = await Socket.connect(host, port, timeout: timeout);
      watch.stop();
      socket.destroy();
      return watch.elapsedMilliseconds;
    } on SocketException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  /// Decodes a subscription body: base64 (the common wrapping) or plain text lines.
  /// Unparsable lines are dropped; an undecodable body yields an empty list.
  static List<String> decodeLinks(String body) {
    var text = body.trim();
    if (text.isEmpty) return const [];
    if (!text.contains('://')) {
      final normalized = text.replaceAll(RegExp(r'\s'), '');
      try {
        final padded = normalized + '=' * ((4 - normalized.length % 4) % 4);
        text = utf8.decode(base64.decode(padded));
      } catch (_) {
        return const [];
      }
    }
    final links = <String>[];
    for (final line in text.split('\n')) {
      final link = line.trim();
      if (link.isEmpty) continue;
      try {
        ProxyUri.parse(link);
        links.add(link);
      } on FormatException {
        // Not a proxy link (remarks, blank rows, other formats): skip.
      }
    }
    return links;
  }

  /// Fetches [url] and decodes it; throws when the server doesn't answer with links.
  static Future<List<String>> fetch(
    String url, {
    http.Client? client,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final own = client == null;
    final c = client ?? http.Client();
    try {
      final response = await c.get(Uri.parse(url)).timeout(timeout);
      if (response.statusCode != 200) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final links = decodeLinks(response.body);
      if (links.isEmpty) {
        throw StateError('No usable servers in the subscription');
      }
      return links;
    } finally {
      if (own) c.close();
    }
  }

  /// The link's dial endpoint, or null when it doesn't parse.
  static (String, int)? endpointOf(String link) {
    try {
      final p = ProxyUri.parse(link);
      return (p.server, p.port);
    } on FormatException {
      return null;
    }
  }

  /// Pings every link (in concurrent chunks) and returns link → milliseconds for the
  /// servers that answered. Failures are simply absent from the map.
  static Future<Map<String, int>> pingAll(
    List<String> links, {
    Duration timeout = const Duration(milliseconds: 1200),
    int concurrency = 128,
  }) async {
    final results = <String, int>{};
    for (var i = 0; i < links.length; i += concurrency) {
      final chunk = links.sublist(i, min(i + concurrency, links.length));
      await Future.wait(chunk.map((link) async {
        final endpoint = endpointOf(link);
        if (endpoint == null) return;
        // A hard deadline around the whole attempt: Socket.connect's own
        // timeout does not cover DNS resolution, and a hung lookup would
        // otherwise stall the sweep - and the connect - forever.
        final ms = await pinger(endpoint.$1, endpoint.$2, timeout).timeout(
          timeout + const Duration(seconds: 2),
          onTimeout: () => null,
        );
        if (ms != null) results[link] = ms;
      }));
    }
    return results;
  }

  /// The lowest-rtt link of a pingAll result; null when nothing answered.
  static String? fastest(Map<String, int> roundTrips) {
    if (roundTrips.isEmpty) return null;
    final ranked = roundTrips.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return ranked.first.key;
  }

  /// The fastest of [links] in one shot (see [pingAll] / [fastest]).
  static Future<String?> fastestLink(
    List<String> links, {
    Duration timeout = const Duration(milliseconds: 1200),
    int concurrency = 64,
  }) async =>
      fastest(await pingAll(links, timeout: timeout, concurrency: concurrency));
}
