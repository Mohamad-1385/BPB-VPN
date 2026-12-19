import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Psiphon's live egress regions — the same remote server list the Psiphon core
/// downloads at runtime. Each packed entry carries a two-letter `region`, so the
/// Location menu can offer only countries Psiphon actually holds servers for: a
/// region outside the live set never brings a tunnel up (the core keeps waiting
/// for a server list that has one).
class PsiphonRegions {
  PsiphonRegions._();

  /// What clients actually saw working when the live list couldn't be fetched —
  /// a subset of the full menu, better than offering countries that hang.
  static const fallback = {
    'AT', 'AU', 'BE', 'BR', 'CA', 'CH', 'CZ', 'DE', 'DK', 'ES', 'FI', 'FR',
    'GB', 'ID', 'IE', 'IN', 'IT', 'JP', 'KR', 'LT', 'NL', 'NO', 'PL', 'RO',
    'RS', 'SE', 'SG', 'US',
  };

  /// The exact URL from the app's psiphon_config.json (double slash included).
  static const url =
      'https://s3.amazonaws.com//psiphon/web/mjr4-p23r-puwl/server_list_compressed';

  /// Fetches and parses the live region set; an empty set on any failure (the
  /// caller then keeps [fallback]).
  static Future<Set<String>> fetch({Duration timeout = const Duration(seconds: 10)}) async {
    try {
      final resp = await http.get(Uri.parse(url)).timeout(timeout);
      if (resp.statusCode != 200) return {};
      return parse(resp.bodyBytes);
    } catch (_) {
      return {};
    }
  }

  /// The distinct region codes in a downloaded list (gzip or plain, packed hex
  /// entries or raw JSON lines — every shape the list has shipped in).
  static Set<String> parse(List<int> bytes) {
    var text = _gunzip(bytes) ?? utf8.decode(bytes, allowMalformed: true);
    // Wrapped forms: {"data": "hex\nhex…"} (the classic dictionary file).
    if (text.trimLeft().startsWith('{')) {
      try {
        final j = jsonDecode(text);
        if (j is Map && j['data'] is String) text = j['data'] as String;
      } catch (_) {
        // A single JSON entry — fall through to the line parser.
      }
    }
    final regions = <String>{};
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      Map<Object?, Object?>? entry;
      if (line.startsWith('{')) {
        try {
          final j = jsonDecode(line);
          if (j is Map) entry = j;
        } catch (_) {}
      } else if (line.length.isEven && _hexRe.hasMatch(line)) {
        // Packed entry: hex("ip port tag base64 {json}").
        try {
          final decoded = utf8.decode(_hex(line));
          final fields = decoded.split(' ');
          if (fields.length >= 5) {
            final j = jsonDecode(fields[4]);
            if (j is Map) entry = j;
          }
        } catch (_) {}
      }
      final region = entry?['region'];
      if (region is String && region.length == 2) {
        regions.add(region.toUpperCase());
      }
    }
    return regions;
  }

  static final _hexRe = RegExp(r'^[0-9a-fA-F]+$');

  static String? _gunzip(List<int> bytes) {
    try {
      return utf8.decode(gzip.decode(bytes));
    } catch (_) {
      return null;
    }
  }

  static List<int> _hex(String s) {
    final out = List<int>.filled(s.length ~/ 2, 0);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}
