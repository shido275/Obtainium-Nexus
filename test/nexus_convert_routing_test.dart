import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/conversion_routing.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';

ConversionResult _result(ConversionDirection direction) {
  return ConversionResult(
    direction: direction,
    outputs: const [ConversionOutput(path: '/tmp/out.apk', sizeBytes: 10)],
  );
}

void main() {
  group('ConversionRoutePlanner', () {
    test('routes converted APKs to the Android installer on Android', () {
      for (final os in [NexusOs.android]) {
        final route = ConversionRoutePlanner.plan(
          result: _result(ConversionDirection.aabToApk),
          os: os,
        );
        expect(route.target, ConversionInstallTarget.androidInstaller);
        expect(route.requiresUserConfirmation, isTrue);
        expect(route.outputPaths, ['/tmp/out.apk']);
      }
    });

    test('routes converted APKs to ADB on desktop', () {
      for (final os in [NexusOs.windows, NexusOs.macos, NexusOs.linux]) {
        final route = ConversionRoutePlanner.plan(
          result: _result(ConversionDirection.aabToApk),
          os: os,
        );
        expect(route.target, ConversionInstallTarget.adbInstaller);
        expect(route.requiresUserConfirmation, isTrue);
      }
    });

    test('saves and shares converted APKs on iOS', () {
      final route = ConversionRoutePlanner.plan(
        result: _result(ConversionDirection.aabToApk),
        os: NexusOs.ios,
      );
      expect(route.target, ConversionInstallTarget.saveAndShare);
    });

    test('saves and shares AAB output on every platform', () {
      for (final os in NexusOs.values) {
        final route = ConversionRoutePlanner.plan(
          result: _result(ConversionDirection.apkToAab),
          os: os,
        );
        expect(route.target, ConversionInstallTarget.saveAndShare);
        expect(route.outputPaths, ['/tmp/out.apk']);
      }
    });

    test('defaults to the host platform', () {
      final defaultRoute = ConversionRoutePlanner.plan(
        result: _result(ConversionDirection.aabToApk),
      );
      final hostRoute = ConversionRoutePlanner.plan(
        result: _result(ConversionDirection.aabToApk),
        os: NexusPlatform.os,
      );
      expect(defaultRoute.target, hostRoute.target);
    });
  });
}
