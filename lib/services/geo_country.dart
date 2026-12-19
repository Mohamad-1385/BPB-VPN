import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

/// IP → country lookup for the Location filter, from `assets/geo/countries49.bin`:
/// a GeoLite2 snapshot merged into ranges of the 49 [exitRegions] countries
/// (format: "GEO4", u16 count, count × 2-byte codes, then sorted
/// (start u32 BE, end u32 BE, cc-index u8) records).
///
/// Only the menu's countries are stored, so a server outside them reads as null
/// (it just can't be chosen by region) — everything runs in memory after load.
class GeoCountry {
  GeoCountry._();

  static Uint32List? _starts;
  static Uint32List? _ends;
  static Uint8List? _cc;
  static List<String> _codes = const [];
  static Future<void>? _loading;

  /// Loads the table once (idempotent, safe to await repeatedly).
  static Future<void> ensureLoaded() =>
      _loading ??= _load().catchError((Object e) {
        // A missing asset must not break connecting: lookups then read as null.
        _loading = null;
        throw e;
      });

  static Future<void> _load() async {
    final data = await rootBundle.load('assets/geo/countries49.bin');
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    if (bytes.length < 6 || _u32(bytes, 0) != 0x47454f34 /* GEO4 */) {
      throw const FormatException('geo table: bad header');
    }
    // The count is little-endian (see the writer: struct '<H').
    final count = bytes[4] | bytes[5] << 8;
    var offset = 6;
    final codes = <String>[];
    for (var i = 0; i < count; i++) {
      codes.add(String.fromCharCodes([bytes[offset], bytes[offset + 1]]));
      offset += 2;
    }
    final records = (bytes.length - offset) ~/ 9;
    final starts = Uint32List(records);
    final ends = Uint32List(records);
    final cc = Uint8List(records);
    for (var i = 0; i < records; i++) {
      starts[i] = _u32(bytes, offset);
      ends[i] = _u32(bytes, offset + 4);
      cc[i] = bytes[offset + 8];
      offset += 9;
    }
    _starts = starts;
    _ends = ends;
    _cc = cc;
    _codes = codes;
  }

  static int _u32(Uint8List b, int i) =>
      b[i] << 24 | b[i + 1] << 16 | b[i + 2] << 8 | b[i + 3];

  /// Test hook: (country count, range count) of the loaded table, or null.
  static (int, int)? get tableSize =>
      _starts == null ? null : (_codes.length, _starts!.length);

  /// The country code of an IPv4 literal, or null (hostname / not in the table).
  static String? of(String host) {
    final starts = _starts;
    if (starts == null) return null;
    final parts = host.split('.');
    if (parts.length != 4) return null;
    var ip = 0;
    for (final part in parts) {
      if (part.isEmpty) return null;
      final n = int.tryParse(part);
      if (n == null || n < 0 || n > 255) return null;
      ip = ip << 8 | n;
    }
    // Binary search over the sorted, non-overlapping ranges.
    var lo = 0;
    var hi = starts.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (ip < starts[mid]) {
        hi = mid - 1;
      } else if (ip > _ends![mid]) {
        lo = mid + 1;
      } else {
        final code = _cc![mid];
        return code < _codes.length ? _codes[code] : null;
      }
    }
    return null;
  }

  /// The distinct menu countries of [hosts] (IPv4 literals only), in menu order.
  static Set<String> countriesOf(Iterable<String> hosts) {
    final found = <String>{};
    for (final host in hosts) {
      final code = of(host);
      if (code != null) found.add(code);
    }
    return found;
  }
}
