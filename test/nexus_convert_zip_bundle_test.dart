import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/zip_bundle.dart';

Uint8List _rawZip(Map<String, List<int>> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    archive.add(ArchiveFile.bytes(entry.key, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  group('SafeZip.normalizeEntryName', () {
    test('accepts and normalizes safe paths', () {
      expect(
        SafeZip.normalizeEntryName('AndroidManifest.xml'),
        'AndroidManifest.xml',
      );
      expect(
        SafeZip.normalizeEntryName('res\\layout\\main.xml'),
        'res/layout/main.xml',
      );
      expect(SafeZip.normalizeEntryName('assets/'), 'assets/');
    });

    test('rejects unsafe paths', () {
      for (final name in [
        '',
        '/absolute.txt',
        'C:/evil.txt',
        'c:\\evil.txt',
        '../evil.txt',
        'a/../../evil.txt',
        'a/./b.txt',
        'a//b.txt',
        'a\u0000b.txt',
        '..\\evil.txt',
      ]) {
        expect(
          () => SafeZip.normalizeEntryName(name),
          throwsA(
            isA<ConversionException>().having(
              (e) => e.code,
              'code',
              ConversionErrorCode.unsafeArchivePath,
            ),
          ),
          reason: name,
        );
      }
    });
  });

  group('SafeZip.encode/decode', () {
    test('round-trips entries and skips directories', () {
      final bytes = SafeZip.encode([
        ZipEntryData('a.txt', Uint8List.fromList([1, 2, 3])),
        ZipEntryData('dir/b.bin', Uint8List.fromList([4, 5])),
      ]);
      final decoded = SafeZip.decode(bytes);
      expect(decoded.map((e) => e.name), ['a.txt', 'dir/b.bin']);
      expect(decoded.first.bytes, [1, 2, 3]);
      expect(decoded.last.bytes, [4, 5]);
    });

    test('rejects duplicate and trailing-slash entries on encode', () {
      expect(
        () => SafeZip.encode([
          ZipEntryData('a.txt', Uint8List(1)),
          ZipEntryData('a.txt', Uint8List(1)),
        ]),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.invalidArchive,
          ),
        ),
      );
      expect(
        () => SafeZip.encode([ZipEntryData('dir/', Uint8List(0))]),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.invalidArchive,
          ),
        ),
      );
    });

    test('rejects invalid archive bytes', () {
      expect(
        () => SafeZip.decode(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.invalidArchive,
          ),
        ),
      );
    });

    test('rejects path traversal entries in decoded archives', () {
      final bytes = _rawZip({
        '../evil.txt': [1, 2, 3],
        'ok.txt': [4],
      });
      expect(
        () => SafeZip.decode(bytes),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.unsafeArchivePath,
          ),
        ),
      );
    });

    test('enforces archive limits', () {
      final base = _rawZip({
        'a.txt': List.filled(10, 1),
        'b.txt': List.filled(10, 2),
      });
      expect(
        () => SafeZip.decode(base, limits: const ZipLimits(maxEntries: 1)),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.archiveTooLarge,
          ),
        ),
      );
      expect(
        () => SafeZip.decode(base, limits: const ZipLimits(maxEntryBytes: 5)),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.archiveTooLarge,
          ),
        ),
      );
      expect(
        () => SafeZip.decode(base, limits: const ZipLimits(maxTotalBytes: 15)),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.archiveTooLarge,
          ),
        ),
      );
      expect(
        SafeZip.decode(
          base,
          limits: const ZipLimits(
            maxEntries: 2,
            maxEntryBytes: 10,
            maxTotalBytes: 20,
          ),
        ),
        hasLength(2),
      );
    });
  });
}
