import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/convert/apk_to_aab.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/zip_bundle.dart';

ZipEntryData _entry(String name, [String value = 'x']) =>
    ZipEntryData(name, Uint8List.fromList(utf8.encode(value)));

Uint8List _protoApkBytes({bool withSignature = true}) {
  return SafeZip.encode([
    _entry('AndroidManifest.xml', 'proto-manifest'),
    _entry('resources.pb', 'proto-resources'),
    _entry('classes.dex', 'dex1'),
    _entry('classes2.dex', 'dex2'),
    _entry('res/layout/main.xml', 'layout'),
    _entry('assets/data.txt', 'asset'),
    _entry('lib/arm64-v8a/libfoo.so', 'native'),
    _entry('root/keep.txt', 'keep'),
    _entry('weird.txt', 'weird'),
    if (withSignature) ...[
      _entry('META-INF/CERT.RSA', 'sig'),
      _entry('META-INF/CERT.SF', 'sf'),
      _entry('META-INF/MANIFEST.MF', 'mf'),
    ],
  ]);
}

Map<String, Uint8List> _map(List<ZipEntryData> entries) => {
  for (final entry in entries) entry.name: entry.bytes,
};

void main() {
  group('bundleConfigPb', () {
    test('encodes the bundletool version as a 10 byte protobuf', () {
      final bytes = ApkToAabBuilder.bundleConfigPb();
      expect(bytes, [
        0x0a,
        0x08,
        0x0a,
        0x06,
        0x31,
        0x2e,
        0x31,
        0x38,
        0x2e,
        0x33,
      ]);
      expect(bytes.length, 10);
    });

    test('handles longer version strings', () {
      final bytes = ApkToAabBuilder.bundleConfigPb(
        bundletoolVersion: '1.18.3-rc1',
      );
      expect(bytes.sublist(0, 4), [0x0a, 0x0c, 0x0a, 0x0a]);
      expect(utf8.decode(bytes.sublist(4)), '1.18.3-rc1');
    });
  });

  group('ApkToAabBuilder.buildBaseModule', () {
    test('maps proto APK entries to a base module and reports lost parts', () {
      const builder = ApkToAabBuilder();
      final result = builder.buildBaseModule(_protoApkBytes());
      final entries = _map(SafeZip.decode(result.baseModuleZip));
      expect(
        entries.keys,
        containsAll([
          'manifest/AndroidManifest.xml',
          'resources.pb',
          'dex/classes.dex',
          'dex/classes2.dex',
          'res/layout/main.xml',
          'assets/data.txt',
          'lib/arm64-v8a/libfoo.so',
          'root/keep.txt',
          'root/weird.txt',
        ]),
      );
      expect(entries.keys.where((k) => k.startsWith('META-INF/')), isEmpty);
      expect(
        utf8.decode(entries['manifest/AndroidManifest.xml']!),
        'proto-manifest',
      );
      expect(utf8.decode(entries['dex/classes2.dex']!), 'dex2');
      expect(utf8.decode(entries['root/weird.txt']!), 'weird');
      expect(result.lostParts.map((p) => p.path).toSet(), {
        'META-INF/CERT.RSA',
        'META-INF/CERT.SF',
        'META-INF/MANIFEST.MF',
      });
      expect(
        result.lostParts.every((p) => p.type == LostPartType.signature),
        isTrue,
      );
      final warningTypes = result.warnings.map((w) => w.type).toList();
      expect(warningTypes, contains(ConversionWarningType.signatureDropped));
      expect(
        warningTypes,
        contains(ConversionWarningType.unknownFilesKeptUnderRoot),
      );
      final unknown = result.warnings.firstWhere(
        (w) => w.type == ConversionWarningType.unknownFilesKeptUnderRoot,
      );
      expect(unknown.detail, 'weird.txt');
    });

    test('does not report signatures when none exist', () {
      final result = const ApkToAabBuilder().buildBaseModule(
        _protoApkBytes(withSignature: false),
      );
      expect(result.lostParts, isEmpty);
      expect(
        result.warnings.map((w) => w.type),
        isNot(contains(ConversionWarningType.signatureDropped)),
      );
    });

    test('rejects a binary APK', () {
      final binaryApk = SafeZip.encode([
        _entry('AndroidManifest.xml'),
        _entry('resources.arsc'),
        _entry('classes.dex'),
      ]);
      expect(
        () => const ApkToAabBuilder().buildBaseModule(binaryApk),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.notProtoApk,
          ),
        ),
      );
    });

    test('rejects archives that are not APKs', () {
      expect(
        () => const ApkToAabBuilder().buildBaseModule(
          SafeZip.encode([_entry('resources.pb')]),
        ),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.unsupportedInput,
          ),
        ),
      );
      expect(
        () => const ApkToAabBuilder().buildBaseModule(
          SafeZip.encode([_entry('AndroidManifest.xml')]),
        ),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.unsupportedInput,
          ),
        ),
      );
    });

    test('rejects duplicate mapped module entries', () {
      final apk = SafeZip.encode([
        _entry('AndroidManifest.xml'),
        _entry('resources.pb'),
        _entry('classes.dex', 'a'),
        _entry('dex/classes.dex', 'b'),
      ]);
      expect(
        () => const ApkToAabBuilder().buildBaseModule(apk),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.invalidArchive,
          ),
        ),
      );
    });
  });

  group('ApkToAabBuilder.buildAab', () {
    test('builds an AAB with BundleConfig and base module entries', () {
      final result = const ApkToAabBuilder().buildAab(
        _protoApkBytes(),
        bundletoolVersion: '1.18.3',
      );
      final entries = _map(SafeZip.decode(result.aabBytes));
      expect(
        entries.keys,
        containsAll([
          'BundleConfig.pb',
          'base/manifest/AndroidManifest.xml',
          'base/resources.pb',
          'base/dex/classes.dex',
          'base/dex/classes2.dex',
          'base/res/layout/main.xml',
          'base/assets/data.txt',
          'base/lib/arm64-v8a/libfoo.so',
          'base/root/keep.txt',
          'base/root/weird.txt',
        ]),
      );
      expect(entries.keys.where((k) => k.contains('META-INF')), isEmpty);
      expect(entries['BundleConfig.pb'], ApkToAabBuilder.bundleConfigPb());
      expect(result.lostParts, hasLength(3));
      expect(
        _map(SafeZip.decode(result.baseModuleZip)).keys,
        isNot(contains('BundleConfig.pb')),
      );
    });

    test('converts base.apk from an APK set and lists split APKs as lost', () {
      final inner = _protoApkBytes(withSignature: false);
      final apkSet = SafeZip.encode([
        ZipEntryData('splits/base-master.apk', inner),
        ZipEntryData('splits/base-arm64_v8a.apk', inner),
        ZipEntryData('splits/base-en.apk', inner),
      ]);
      final result = const ApkToAabBuilder().buildAab(apkSet);
      final entries = _map(SafeZip.decode(result.aabBytes));
      expect(entries.keys, containsAll(['base/manifest/AndroidManifest.xml']));
      expect(result.lostParts.map((p) => p.path).toSet(), {
        'splits/base-arm64_v8a.apk',
        'splits/base-en.apk',
      });
      expect(
        result.lostParts.every((p) => p.type == LostPartType.splitApk),
        isTrue,
      );
      expect(
        result.warnings.map((w) => w.type),
        contains(ConversionWarningType.splitApksDropped),
      );
    });

    test('prefers universal.apk when selecting from an APK set', () {
      final inner = _protoApkBytes(withSignature: false);
      final apkSet = SafeZip.encode([
        ZipEntryData('base.apk', inner),
        ZipEntryData('universal.apk', inner),
      ]);
      final result = const ApkToAabBuilder().buildAab(apkSet);
      expect(result.lostParts.map((p) => p.path).toList(), ['base.apk']);
    });

    test('rejects an APK set without a base APK', () {
      final inner = _protoApkBytes(withSignature: false);
      final apkSet = SafeZip.encode([
        ZipEntryData('split_config.arm64_v8a.apk', inner),
        ZipEntryData('split_config.en.apk', inner),
      ]);
      expect(
        () => const ApkToAabBuilder().buildAab(apkSet),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.unsupportedApkSet,
          ),
        ),
      );
    });
  });
}
