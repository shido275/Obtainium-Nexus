import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/app_json_migration.dart';

App _app({PackageFormat? packageFormat}) => App(
  id: 'com.example.app',
  url: 'https://github.com/example/app',
  author: 'Author',
  name: 'App',
  latestVersion: '2.0.0',
  packageFormat: packageFormat ?? PackageFormat.apk,
  preferredApkIndex: 0,
  additionalSettings: const {},
);

Map<String, dynamic> _storedJson({Object? packageFormat}) => {
  'id': 'com.example.app',
  'url': 'https://github.com/example/app',
  'author': 'Author',
  'name': 'App',
  'latestVersion': '2.0.0',
  'packageFormat': ?packageFormat,
  'apkUrls': jsonEncode([
    ['app.apk', 'https://example.com/app.apk'],
  ]),
  'otherAssetUrls': '[]',
  'preferredApkIndex': 0,
  'additionalSettings': '{}',
};

void main() {
  group('PackageFormat', () {
    test('defaults to apk and round-trips through JSON', () {
      final app = _app();
      expect(app.packageFormat, PackageFormat.apk);
      expect(app.toJson()['packageFormat'], 'apk');
      expect(App.fromJson(app.toJson()).packageFormat, PackageFormat.apk);
    });

    test('ipa round-trips through JSON', () {
      final app = _app(packageFormat: PackageFormat.ipa);
      expect(app.toJson()['packageFormat'], 'ipa');
      expect(App.fromJson(app.toJson()).packageFormat, PackageFormat.ipa);
    });

    test('desktop and host package formats round-trip through JSON', () {
      for (final format in [
        PackageFormat.exe,
        PackageFormat.msi,
        PackageFormat.msix,
        PackageFormat.dmg,
        PackageFormat.pkg,
        PackageFormat.deb,
        PackageFormat.rpm,
        PackageFormat.appImage,
        PackageFormat.flatpak,
      ]) {
        expect(PackageFormat.fromJson(format.name), format);
        expect(
          _app(packageFormat: format).toJson()['packageFormat'],
          format.name,
        );
        expect(
          App.fromJson(_app(packageFormat: format).toJson()).packageFormat,
          format,
        );
      }
    });

    test('missing JSON field defaults to apk', () {
      final json = _app().toJson()..remove('packageFormat');
      expect(App.fromJson(json).packageFormat, PackageFormat.apk);
    });

    test('null, empty and unknown JSON values default to apk', () {
      final base = _app().toJson();
      expect(
        App.fromJson({...base, 'packageFormat': null}).packageFormat,
        PackageFormat.apk,
      );
      expect(
        App.fromJson({...base, 'packageFormat': ''}).packageFormat,
        PackageFormat.apk,
      );
      expect(
        App.fromJson({...base, 'packageFormat': 'future-format'}).packageFormat,
        PackageFormat.apk,
      );
    });

    test('copyWith keeps the format and changes it', () {
      final apk = _app();
      expect(apk.copyWith(name: 'Other').packageFormat, PackageFormat.apk);
      expect(
        apk.copyWith(packageFormat: PackageFormat.ipa).packageFormat,
        PackageFormat.ipa,
      );
      expect(
        _app(
          packageFormat: PackageFormat.ipa,
        ).copyWith(name: 'Other').packageFormat,
        PackageFormat.ipa,
      );
    });
  });

  group('packageFormat migration', () {
    test('adds apk for stored app JSON without the field', () {
      final migrated = appJSONCompatibilityModifiers(_storedJson());
      expect(migrated['packageFormat'], 'apk');
      expect(appFromStoredJson(_storedJson()).packageFormat, PackageFormat.apk);
    });

    test('keeps ipa from stored app JSON', () {
      final migrated = appJSONCompatibilityModifiers(
        _storedJson(packageFormat: 'ipa'),
      );
      expect(migrated['packageFormat'], 'ipa');
      expect(
        appFromStoredJson(_storedJson(packageFormat: 'ipa')).packageFormat,
        PackageFormat.ipa,
      );
    });

    test('normalises an unknown stored value to apk', () {
      final migrated = appJSONCompatibilityModifiers(
        _storedJson(packageFormat: 'future-format'),
      );
      expect(migrated['packageFormat'], 'apk');
      expect(migrated['packageFormat'], isNot('future-format'));
    });
  });
}
