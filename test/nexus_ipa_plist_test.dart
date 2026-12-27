import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/ipa/ipa_models.dart';
import 'package:obtainium/nexus/ipa/ipa_version_service.dart';
import 'package:obtainium/nexus/ipa/plist.dart';

class _BData {
  final List<int> bytes;

  const _BData(this.bytes);
}

class _BinaryPlistWriter {
  final List<List<int>> _objects = [];

  int _add(dynamic value) {
    final index = _objects.length;
    _objects.add(const []);
    _objects[index] = _encode(value);
    return index;
  }

  List<int> _encodeLengthMarker(int typeMarker, int length) {
    if (length < 15) return [typeMarker | length];
    if (length < 0x100) return [typeMarker | 0x0f, 0x10, length];
    return [typeMarker | 0x0f, 0x11, (length >> 8) & 0xff, length & 0xff];
  }

  List<int> _encode(dynamic value) {
    if (value == null) return [0x00];
    if (value is bool) return [value ? 0x09 : 0x08];
    if (value is int) {
      if (value >= -128 && value <= 127) return [0x10, value & 0xff];
      if (value >= -32768 && value <= 32767) {
        return [0x11, (value >> 8) & 0xff, value & 0xff];
      }
      final bytes = ByteData(4)..setInt32(0, value, Endian.big);
      return [0x12, ...bytes.buffer.asUint8List()];
    }
    if (value is double) {
      final bytes = ByteData(8)..setFloat64(0, value, Endian.big);
      return [0x23, ...bytes.buffer.asUint8List()];
    }
    if (value is DateTime) {
      final seconds = value.toUtc().millisecondsSinceEpoch / 1000 - 978307200;
      final bytes = ByteData(8)..setFloat64(0, seconds, Endian.big);
      return [0x33, ...bytes.buffer.asUint8List()];
    }
    if (value is _BData) {
      return [..._encodeLengthMarker(0x40, value.bytes.length), ...value.bytes];
    }
    if (value is String) {
      final units = value.codeUnits;
      final isAscii = units.every((unit) => unit <= 0x7f);
      if (isAscii) {
        return [..._encodeLengthMarker(0x50, units.length), ...units];
      }
      final out = <int>[..._encodeLengthMarker(0x60, units.length)];
      for (final unit in units) {
        out.add((unit >> 8) & 0xff);
        out.add(unit & 0xff);
      }
      return out;
    }
    if (value is Map) {
      final entries = value.entries.toList();
      final keyRefs = entries.map((e) => _add(e.key)).toList();
      final valueRefs = entries.map((e) => _add(e.value)).toList();
      return [
        ..._encodeLengthMarker(0xd0, entries.length),
        ...keyRefs,
        ...valueRefs,
      ];
    }
    if (value is List) {
      final refs = value.map(_add).toList();
      return [..._encodeLengthMarker(0xa0, value.length), ...refs];
    }
    throw ArgumentError('Unsupported value for test plist: $value');
  }

  Uint8List build(dynamic root) {
    final topObject = _add(root);
    final out = <int>[];
    out.addAll(ascii.encode('bplist00'));
    final offsets = <int>[];
    for (final object in _objects) {
      offsets.add(out.length);
      out.addAll(object);
    }
    final offsetTableOffset = out.length;
    for (final offset in offsets) {
      out.addAll([
        (offset >> 24) & 0xff,
        (offset >> 16) & 0xff,
        (offset >> 8) & 0xff,
        offset & 0xff,
      ]);
    }
    final trailer = List<int>.filled(32, 0);
    trailer[6] = 4;
    trailer[7] = 1;
    void writeUint64(int offset, int value) {
      for (var i = 0; i < 8; i++) {
        trailer[offset + i] = (value >> (8 * (7 - i))) & 0xff;
      }
    }

    writeUint64(8, _objects.length);
    writeUint64(16, topObject);
    writeUint64(24, offsetTableOffset);
    out.addAll(trailer);
    return Uint8List.fromList(out);
  }
}

Uint8List _binaryPlist(dynamic root) => _BinaryPlistWriter().build(root);

const _xmlInfoPlist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.example.iosapp</string>
  <key>CFBundleShortVersionString</key><string>2.4.1</string>
  <key>CFBundleVersion</key><string>241</string>
  <key>MinimumOSVersion</key><string>15.0</string>
  <key>CFBundleDisplayName</key><string>Example iOS App</string>
  <key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
</dict>
</plist>''';

Uint8List _xmlInfoPlistBytes() =>
    Uint8List.fromList(utf8.encode(_xmlInfoPlist));

Uint8List _binaryInfoPlistBytes() => _binaryPlist({
  'CFBundleIdentifier': 'com.example.iosapp',
  'CFBundleShortVersionString': '2.4.1',
  'CFBundleVersion': '241',
  'MinimumOSVersion': '15.0',
  'CFBundleDisplayName': 'Example iOS App',
  'UIDeviceFamily': [1, 2],
});

Uint8List _buildIpa({
  String? plistPath = 'Payload/Test.app/Info.plist',
  List<int>? plistBytes,
}) {
  final archive = Archive();
  if (plistPath != null && plistBytes != null) {
    archive.addFile(ArchiveFile(plistPath, plistBytes.length, plistBytes));
  }
  final payload = [0x7f, 0x45, 0x4c, 0x46];
  archive.addFile(
    ArchiveFile('Payload/Test.app/Test', payload.length, payload),
  );
  return ZipEncoder().encodeBytes(archive);
}

void main() {
  group('PlistParser XML', () {
    test('parses dictionaries, arrays and scalar types', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>name</key><string>Example</string>
  <key>count</key><integer>42</integer>
  <key>ratio</key><real>1.5</real>
  <key>enabled</key><true/>
  <key>disabled</key><false/>
  <key>date</key><date>2026-01-02T03:04:05Z</date>
  <key>bytes</key><data>AQID</data>
  <key>items</key><array><integer>1</integer><string>two</string></array>
</dict>
</plist>''';
      final parsed = PlistParser.parse(utf8.encode(xml)) as Map;
      expect(parsed['name'], 'Example');
      expect(parsed['count'], 42);
      expect(parsed['ratio'], 1.5);
      expect(parsed['enabled'], isTrue);
      expect(parsed['disabled'], isFalse);
      expect(parsed['date'], DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(parsed['bytes'], [1, 2, 3]);
      expect(parsed['items'], [1, 'two']);
    });

    test('reports malformed and unsupported XML plists', () {
      expect(
        () => PlistParser.parse(utf8.encode('not a plist')),
        throwsA(isA<PlistFormatException>()),
      );
      expect(
        () => PlistParser.parse(
          utf8.encode('<plist><dict><key>a</key></dict></plist>'),
        ),
        throwsA(isA<PlistFormatException>()),
      );
      expect(
        () => PlistParser.parse(utf8.encode('<root><string>x</string></root>')),
        throwsA(isA<PlistFormatException>()),
      );
      expect(
        () => PlistParser.parse(utf8.encode('<plist></plist>')),
        throwsA(isA<PlistFormatException>()),
      );
      expect(
        () => PlistParser.parse(utf8.encode('<plist><unknown/></plist>')),
        throwsA(isA<PlistFormatException>()),
      );
      expect(
        () => PlistParser.parse(
          utf8.encode('<plist><integer>abc</integer></plist>'),
        ),
        throwsA(isA<PlistFormatException>()),
      );
    });
  });

  group('PlistParser binary', () {
    test('parses an Info.plist dictionary', () {
      final parsed = PlistParser.parse(_binaryInfoPlistBytes()) as Map;
      expect(parsed['CFBundleIdentifier'], 'com.example.iosapp');
      expect(parsed['CFBundleShortVersionString'], '2.4.1');
      expect(parsed['CFBundleVersion'], '241');
      expect(parsed['MinimumOSVersion'], '15.0');
      expect(parsed['CFBundleDisplayName'], 'Example iOS App');
      expect(parsed['UIDeviceFamily'], [1, 2]);
    });

    test('parses booleans, reals, dates, data, negative ints and UTF-16', () {
      final date = DateTime.utc(2026, 5, 6, 7, 8, 9);
      final parsed =
          PlistParser.parse(
                _binaryPlist({
                  'trueValue': true,
                  'falseValue': false,
                  'intValue': -5,
                  'bigInt': 70000,
                  'realValue': 3.25,
                  'dateValue': date,
                  'dataValue': const _BData([9, 8, 7]),
                  'unicode': '日本語 App',
                  'list': [1, 'two', false],
                }),
              )
              as Map;
      expect(parsed['trueValue'], isTrue);
      expect(parsed['falseValue'], isFalse);
      expect(parsed['intValue'], -5);
      expect(parsed['bigInt'], 70000);
      expect(parsed['realValue'], 3.25);
      expect((parsed['dateValue'] as DateTime).toUtc(), date);
      expect(parsed['dataValue'], [9, 8, 7]);
      expect(parsed['unicode'], '日本語 App');
      expect(parsed['list'], [1, 'two', false]);
    });

    test('reports truncated or corrupted binary plists', () {
      final valid = _binaryInfoPlistBytes();
      expect(
        () => PlistParser.parse(valid.sublist(0, 12)),
        throwsA(isA<PlistFormatException>()),
      );
      final badOffsets = Uint8List.fromList(valid);
      final trailerStart = badOffsets.length - 32;
      for (var i = 0; i < 8; i++) {
        badOffsets[trailerStart + 24 + i] = 0xff;
      }
      expect(
        () => PlistParser.parse(badOffsets),
        throwsA(isA<PlistFormatException>()),
      );
      final badTop = Uint8List.fromList(valid);
      for (var i = 0; i < 8; i++) {
        badTop[trailerStart + 16 + i] = 0xff;
      }
      expect(
        () => PlistParser.parse(badTop),
        throwsA(isA<PlistFormatException>()),
      );
      expect(
        () =>
            PlistParser.parse([0x62, 0x70, 0x6c, 0x69, 0x73, 0x74, 0x30, 0x30]),
        throwsA(isA<PlistFormatException>()),
      );
      expect(
        () => PlistParser.parse([0xff, 0xfe, 0xfd]),
        throwsA(isA<PlistFormatException>()),
      );
    });
  });

  group('IpaVersionService', () {
    const service = IpaVersionService();

    test('reads Info.plist from an XML IPA', () {
      final info = service.readInfoFromBytes(
        _buildIpa(plistBytes: _xmlInfoPlistBytes()),
      );
      expect(info.bundleIdentifier, 'com.example.iosapp');
      expect(info.versionName, '2.4.1');
      expect(info.buildNumber, '241');
      expect(info.minimumOsVersion, '15.0');
      expect(info.displayName, 'Example iOS App');
      expect(info.deviceFamilies, [1, 2]);
      expect(info.supportsIosVersion('15.0'), isTrue);
      expect(info.supportsIosVersion('14.8'), isFalse);
    });

    test('reads Info.plist from a binary IPA', () {
      final info = service.readInfoFromBytes(
        _buildIpa(plistBytes: _binaryInfoPlistBytes()),
      );
      expect(info.bundleIdentifier, 'com.example.iosapp');
      expect(info.versionName, '2.4.1');
      expect(info.buildNumber, '241');
      expect(info.minimumOsVersion, '15.0');
      expect(info.deviceFamilies, [1, 2]);
    });

    test('falls back to CFBundleVersion and allows a missing minimum OS', () {
      final plist = _binaryPlist({
        'CFBundleIdentifier': 'com.example.min',
        'CFBundleVersion': '7',
      });
      final info = service.readInfoFromBytes(_buildIpa(plistBytes: plist));
      expect(info.versionName, '7');
      expect(info.buildNumber, '7');
      expect(info.minimumOsVersion, isNull);
      expect(info.supportsIosVersion('12.0'), isTrue);
    });

    test('rejects empty, malformed and incomplete IPAs', () {
      expect(
        () => service.readInfoFromBytes(Uint8List(0)),
        throwsA(
          isA<IpaVersionException>().having((e) => e.code, 'code', 'EMPTY_IPA'),
        ),
      );
      expect(
        () => service.readInfoFromBytes(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'MALFORMED_ARCHIVE',
          ),
        ),
      );
      expect(
        () => service.readInfoFromBytes(_buildIpa()),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'MISSING_INFO_PLIST',
          ),
        ),
      );
      expect(
        () => service.readInfoFromBytes(
          _buildIpa(
            plistPath: 'Payload/Test.app/Sub/Info.plist',
            plistBytes: _xmlInfoPlistBytes(),
          ),
        ),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'MISSING_INFO_PLIST',
          ),
        ),
      );
      expect(
        () => service.readInfoFromBytes(
          _buildIpa(plistBytes: utf8.encode('not a plist')),
        ),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'MALFORMED_PLIST',
          ),
        ),
      );
      expect(
        () => service.readInfoFromBytes(
          _buildIpa(
            plistBytes: _binaryPlist({'CFBundleIdentifier': 'com.example.x'}),
          ),
        ),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'MALFORMED_PLIST',
          ),
        ),
      );
      expect(
        () => service.readInfoFromBytes(
          _buildIpa(plistBytes: _binaryPlist({'CFBundleVersion': '1'})),
        ),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'MALFORMED_PLIST',
          ),
        ),
      );
    });

    test('rejects ambiguous IPAs with two app Info.plist files', () {
      final archive = Archive();
      final plist = _xmlInfoPlistBytes();
      archive.addFile(
        ArchiveFile('Payload/One.app/Info.plist', plist.length, plist),
      );
      archive.addFile(
        ArchiveFile('Payload/Two.app/Info.plist', plist.length, plist),
      );
      final bytes = ZipEncoder().encodeBytes(archive);
      expect(
        () => service.readInfoFromBytes(bytes),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'AMBIGUOUS_IPA',
          ),
        ),
      );
    });

    test('enforces size limits', () {
      final ipa = _buildIpa(plistBytes: _xmlInfoPlistBytes());
      expect(
        () => const IpaVersionService(maxIpaBytes: 20).readInfoFromBytes(ipa),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'IPA_TOO_LARGE',
          ),
        ),
      );
      expect(
        () => const IpaVersionService(maxPlistBytes: 10).readInfoFromBytes(ipa),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'PLIST_TOO_LARGE',
          ),
        ),
      );
    });

    test('reads from a file and reports a missing file', () {
      final directory = Directory.systemTemp.createTempSync('nexus_ipa_test_');
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/Example.ipa');
      file.writeAsBytesSync(_buildIpa(plistBytes: _xmlInfoPlistBytes()));
      final info = service.readInfoFromFile(file.path);
      expect(info.versionName, '2.4.1');
      expect(
        () => service.readInfoFromFile('${directory.path}/missing.ipa'),
        throwsA(
          isA<IpaVersionException>().having(
            (e) => e.code,
            'code',
            'FILE_NOT_FOUND',
          ),
        ),
      );
      expect(
        () => service.readInfoFromFile(''),
        throwsA(isA<IpaVersionException>()),
      );
    });
  });

  group('iOS version comparison and filtering', () {
    test('compares dotted versions numerically', () {
      expect(compareIosVersions('15.0', '16.4'), lessThan(0));
      expect(compareIosVersions('16.4', '16.4.1'), lessThan(0));
      expect(compareIosVersions('16.4.0', '16.4'), 0);
      expect(compareIosVersions('v17.0', '16.9.9'), greaterThan(0));
      expect(compareIosVersions('17', '17.0.0'), 0);
    });

    test('checks minimum OS support', () {
      expect(isIosVersionSupported(null, '15.0'), isTrue);
      expect(isIosVersionSupported('', '15.0'), isTrue);
      expect(isIosVersionSupported('15.0', '15.0'), isTrue);
      expect(isIosVersionSupported('16.4.1', '16.4'), isFalse);
      expect(isIosVersionSupported('16.4', '16.4.1'), isTrue);
    });

    test('filters IPA releases for the device iOS version', () {
      final releases = <IpaRelease>[
        const IpaRelease(version: '3.0', minOsVersion: '17.0'),
        const IpaRelease(version: '2.0', minOsVersion: '15.0'),
        const IpaRelease(version: '1.0'),
        const IpaRelease(version: '0.9', minOsVersion: '12.0'),
      ];
      expect(
        filterIpaReleasesForIosVersion(releases, '16.4').map((r) => r.version),
        ['2.0', '1.0', '0.9'],
      );
      expect(
        filterIpaReleasesForIosVersion(releases, '17.0').map((r) => r.version),
        ['3.0', '2.0', '1.0', '0.9'],
      );
      expect(
        filterIpaReleasesForIosVersion(releases, '11.0').map((r) => r.version),
        ['1.0'],
      );
    });
  });
}
