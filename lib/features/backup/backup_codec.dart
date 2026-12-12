import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart'
    show Archive, ArchiveFile, CompressionType, ZipEncoder, getCrc32;
import 'package:crypto/crypto.dart';

const maxBackupZip = 50 * 1024 * 1024;
const maxBackupExpanded = 100 * 1024 * 1024;
const maxBackupRatio = 200;
const backupLimits = {
  'manifest.json': 64 * 1024,
  'data.json': 90 * 1024 * 1024,
  'checksum.sha256': 4 * 1024,
};

class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

const invalidZip = BackupException(
  'ملف ZIP غير صالح أو يحتوي على ملفات غير مسموح بها.',
);
const backupTooLarge = BackupException(
  'النسخة تتجاوز حدود الحجم أو نسبة الضغط المسموح بها.',
);
const invalidChecksum = BackupException(
  'بصمة النسخة لا تطابق محتواها؛ لن تُستعاد البيانات.',
);
const invalidData = BackupException(
  'بيانات النسخة أو إصدارها غير صالح للاستعادة.',
);

/// SHA-256 over the fixed sequence of the two content files (§20.6):
/// UTF-8 file name, one 0x00 separator, 64-bit big-endian content length,
/// then the original bytes, in the order manifest.json, data.json.
String backupDigest(List<int> manifest, List<int> data) {
  final output = _DigestSink();
  final sink = sha256.startChunkedConversion(output);
  for (final (name, bytes) in [
    ('manifest.json', manifest),
    ('data.json', data),
  ]) {
    final length = ByteData(8)..setUint64(0, bytes.length, Endian.big);
    sink
      ..add([...utf8.encode(name), 0])
      ..add(length.buffer.asUint8List())
      ..add(bytes);
  }
  sink.close();
  return output.events.single.toString();
}

class _DigestSink implements Sink<Digest> {
  final events = <Digest>[];
  @override
  void add(Digest value) => events.add(value);
  @override
  void close() {}
}

Future<Uint8List> encodeBackup(Map<String, Object?> data, DateTime time) =>
    Isolate.run(() => encodeBackupBytes(data, time));

Uint8List encodeBackupBytes(Map<String, Object?> data, DateTime time) {
  final manifest = utf8.encode(
    jsonEncode({
      'app_version': '0.1.0',
      'schema_version': 1,
      'backup_date': time.toUtc().toIso8601String(),
      'format_version': 1,
    }),
  );
  final body = utf8.encode(jsonEncode(data));
  if (body.length > backupLimits['data.json']!) throw backupTooLarge;
  final checksum = ascii.encode('${backupDigest(manifest, body)}\n');
  final archive = Archive();
  for (final (name, bytes) in [
    ('manifest.json', manifest),
    ('data.json', body),
    ('checksum.sha256', checksum),
  ]) {
    // Stored entries keep our own repetitive data from tripping the ratio cap.
    archive.addFile(
      ArchiveFile(name, bytes.length, bytes)
        ..compression = CompressionType.none,
    );
  }
  final result = Uint8List.fromList(ZipEncoder().encode(archive));
  _entries(result);
  return result;
}

Future<Map<String, Object?>> decodeBackup(Uint8List bytes) =>
    Isolate.run(() => decodeBackupBytes(bytes));

Map<String, Object?> decodeBackupBytes(Uint8List bytes) {
  final entries = _entries(bytes);
  final manifest = entries['manifest.json']!;
  final data = entries['data.json']!;
  final actual = ascii.decode(entries['checksum.sha256']!, allowInvalid: true);
  if (actual != '${backupDigest(manifest, data)}\n') throw invalidChecksum;
  try {
    final m = decodeUniqueJson(utf8.decode(manifest));
    if (m is! Map<String, Object?> ||
        m.length != 4 ||
        m['format_version'] is! int ||
        m['schema_version'] is! int ||
        m['format_version'] != 1 ||
        m['schema_version'] != 1 ||
        m['app_version'] is! String ||
        (m['app_version'] as String).isEmpty ||
        m['backup_date'] is! String) {
      throw invalidData;
    }
    final date = m['backup_date'] as String;
    final parsed = DateTime.tryParse(date);
    if (parsed == null || !parsed.isUtc || parsed.toIso8601String() != date) {
      throw invalidData;
    }
    final parsedData = decodeUniqueJson(utf8.decode(data));
    if (parsedData is! Map<String, Object?>) throw invalidData;
    return parsedData;
  } on FormatException {
    throw invalidData;
  }
}

/// Reads the three allowed entries of a backup ZIP, refusing every shape §20.7
/// rejects before any content is decompressed.
Map<String, Uint8List> _entries(Uint8List zip) {
  if (zip.length > maxBackupZip) throw backupTooLarge;
  if (zip.length < 22) throw invalidZip;
  final d = ByteData.sublistView(zip);
  int u16(int p) => d.getUint16(p, Endian.little);
  int u32(int p) => d.getUint32(p, Endian.little);
  final end = zip.length - 22;
  if (u32(end) != 0x06054b50 ||
      u16(end + 4) != 0 ||
      u16(end + 6) != 0 ||
      u16(end + 8) != 3 ||
      u16(end + 10) != 3 ||
      u16(end + 20) != 0) {
    throw invalidZip;
  }
  final start = u32(end + 16);
  if (start + u32(end + 12) != end) throw invalidZip;
  final meta =
      <
        ({
          String name,
          int start,
          int compressed,
          int size,
          int method,
          int crc,
          int offset,
        })
      >[];
  final names = <String>{};
  var position = start;
  var expanded = 0;
  for (var i = 0; i < 3; i++) {
    if (position + 46 > end || u32(position) != 0x02014b50) throw invalidZip;
    final flags = u16(position + 8);
    final method = u16(position + 10);
    final crc = u32(position + 16);
    final compressed = u32(position + 20);
    final size = u32(position + 24);
    final nl = u16(position + 28);
    final xl = u16(position + 30);
    final cl = u16(position + 32);
    final offset = u32(position + 42);
    final next = position + 46 + nl + xl + cl;
    if (next > end ||
        u16(position + 34) != 0 ||
        (flags & ~0x800) != 0 ||
        (method != 0 && method != 8) ||
        cl != 0 ||
        xl != 0) {
      throw invalidZip;
    }
    final name = ascii.decode(
      zip.sublist(position + 46, position + 46 + nl),
      allowInvalid: true,
    );
    final limit = backupLimits[name];
    if (limit == null || !names.add(name)) throw invalidZip;
    if (size > limit ||
        size > maxBackupRatio * compressed ||
        expanded + size > maxBackupExpanded) {
      throw backupTooLarge;
    }
    expanded += size;
    if (offset + 30 > start ||
        u32(offset) != 0x04034b50 ||
        u16(offset + 6) != flags ||
        u16(offset + 8) != method ||
        u32(offset + 14) != crc ||
        u32(offset + 18) != compressed ||
        u32(offset + 22) != size ||
        u16(offset + 26) != nl ||
        u16(offset + 28) != 0) {
      throw invalidZip;
    }
    final content = offset + 30 + nl;
    if (content + compressed > start ||
        ascii.decode(zip.sublist(offset + 30, content), allowInvalid: true) !=
            name) {
      throw invalidZip;
    }
    meta.add((
      name: name,
      start: content,
      compressed: compressed,
      size: size,
      method: method,
      crc: crc,
      offset: offset,
    ));
    position = next;
  }
  if (position != end) throw invalidZip;
  meta.sort((a, b) => a.offset.compareTo(b.offset));
  var next = 0;
  for (final file in meta) {
    if (file.offset != next) throw invalidZip;
    next = file.start + file.compressed;
  }
  if (next != start) throw invalidZip;
  final files = <String, Uint8List>{};
  for (final file in meta) {
    try {
      final raw = Uint8List.sublistView(
        zip,
        file.start,
        file.start + file.compressed,
      );
      final bytes = file.method == 0
          ? raw
          : _inflateBounded(raw, min(file.size, backupLimits[file.name]!));
      if (bytes.length != file.size || getCrc32(bytes) != file.crc) {
        throw invalidZip;
      }
      files[file.name] = bytes;
    } on BackupException {
      rethrow;
    } catch (_) {
      throw invalidZip;
    }
  }
  return files;
}

/// Inflates raw deflate input while refusing to buffer more than [limit] bytes,
/// so a forged size in the ZIP header cannot exhaust memory.
Uint8List _inflateBounded(Uint8List compressed, int limit) {
  final filter = RawZLibFilter.inflateFilter(raw: true);
  final builder = BytesBuilder(copy: false);
  void collect(List<int>? chunk) {
    if (chunk == null || chunk.isEmpty) return;
    if (builder.length + chunk.length > limit) throw backupTooLarge;
    builder.add(chunk);
  }

  for (var i = 0; i < compressed.length; i += 8192) {
    filter.process(compressed, i, min(i + 8192, compressed.length));
    collect(filter.processed(flush: false));
  }
  for (var guard = 0; guard < 1000000; guard++) {
    final tail = filter.processed(end: true);
    if (tail == null || tail.isEmpty) break;
    collect(tail);
  }
  return builder.takeBytes();
}

/// Dart's jsonDecode accepts duplicate keys. Scan every object first, including
/// names written as JSON escapes, and bound nesting depth.
Object? decodeUniqueJson(String text) {
  var i = 0;
  void ws() {
    while (i < text.length && ' \r\n\t'.contains(text[i])) {
      i++;
    }
  }

  String string() {
    final start = i++;
    while (i < text.length) {
      final char = text[i++];
      if (char == r'\') {
        i++;
      } else if (char == '"') {
        return jsonDecode(text.substring(start, i)) as String;
      }
    }
    throw invalidData;
  }

  void value(int depth) {
    if (depth > 24) throw invalidData;
    ws();
    if (i >= text.length) throw invalidData;
    final char = text[i];
    if (char == '"') {
      string();
      return;
    }
    if (char == '{' || char == '[') {
      i++;
      ws();
      final end = char == '{' ? '}' : ']';
      final keys = <String>{};
      if (i < text.length && text[i] == end) {
        i++;
        return;
      }
      while (i < text.length) {
        ws();
        if (char == '{') {
          if (text[i] != '"' || !keys.add(string())) throw invalidData;
          ws();
          if (i >= text.length || text[i++] != ':') throw invalidData;
        }
        value(depth + 1);
        ws();
        if (i >= text.length) throw invalidData;
        final sep = text[i++];
        if (sep == end) return;
        if (sep != ',') throw invalidData;
      }
      throw invalidData;
    }
    while (i < text.length && !'},] \r\n\t'.contains(text[i])) {
      i++;
    }
  }

  value(0);
  ws();
  if (i != text.length) throw invalidData;
  return jsonDecode(text);
}
