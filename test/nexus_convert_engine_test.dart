import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/convert/bundletool_engine.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/conversion_process.dart';
import 'package:obtainium/nexus/convert/keystore_service.dart';
import 'package:obtainium/nexus/convert/zip_bundle.dart';

class _ToolCall {
  final String executable;
  final List<String> args;

  const _ToolCall(this.executable, this.args);

  String? argValue(String prefix) {
    for (final arg in args) {
      if (arg.startsWith(prefix)) return arg.substring(prefix.length);
    }
    return null;
  }

  String? argAfter(String flag) {
    final index = args.indexOf(flag);
    if (index < 0 || index + 1 >= args.length) return null;
    return args[index + 1];
  }
}

class _FakeTools {
  final List<_ToolCall> calls = [];
  List<ZipEntryData> apksEntries = [
    ZipEntryData('universal.apk', Uint8List.fromList([1, 2, 3, 4])),
  ];
  Uint8List aabBytes = Uint8List.fromList([7, 7, 7, 7]);
  Uint8List protoApkBytes = _protoApkBytes();
  bool createApks = true;
  int bundletoolExit = 0;
  String bundletoolStderr = 'bundletool failed';
  int aapt2Exit = 0;
  int validateExit = 0;
  int apksignerExit = 0;
  int keytoolExit = 0;
  int keytoolRuns = 0;

  Future<ConversionProcessResult> run(
    String executable,
    List<String> args,
  ) async {
    final call = _ToolCall(executable, List.of(args));
    calls.add(call);
    if (args.contains('-genkeypair')) {
      keytoolRuns++;
      if (keytoolExit != 0) {
        return const ConversionProcessResult(
          exitCode: 1,
          stdout: '',
          stderr: 'keytool failed',
        );
      }
      final path = call.argAfter('-keystore')!;
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      return const ConversionProcessResult(exitCode: 0, stdout: '', stderr: '');
    }
    if (args.isNotEmpty && args.first == 'convert') {
      if (aapt2Exit != 0) {
        return const ConversionProcessResult(
          exitCode: 1,
          stdout: '',
          stderr: 'aapt2 failed',
        );
      }
      File(call.argAfter('-o')!).writeAsBytesSync(protoApkBytes);
      return const ConversionProcessResult(exitCode: 0, stdout: '', stderr: '');
    }
    if (args.contains('build-apks')) {
      if (bundletoolExit != 0) {
        return ConversionProcessResult(
          exitCode: bundletoolExit,
          stdout: '',
          stderr: bundletoolStderr,
        );
      }
      if (createApks) {
        File(
          call.argValue('--output=')!,
        ).writeAsBytesSync(SafeZip.encode(apksEntries));
      }
      return const ConversionProcessResult(exitCode: 0, stdout: '', stderr: '');
    }
    if (args.contains('build-bundle')) {
      if (bundletoolExit != 0) {
        return ConversionProcessResult(
          exitCode: bundletoolExit,
          stdout: '',
          stderr: bundletoolStderr,
        );
      }
      File(call.argValue('--output=')!).writeAsBytesSync(aabBytes);
      return const ConversionProcessResult(exitCode: 0, stdout: '', stderr: '');
    }
    if (args.contains('validate')) {
      return ConversionProcessResult(
        exitCode: validateExit,
        stdout: '',
        stderr: validateExit == 0 ? '' : 'invalid bundle',
      );
    }
    if (args.contains('verify')) {
      return ConversionProcessResult(
        exitCode: apksignerExit,
        stdout: '',
        stderr: apksignerExit == 0 ? '' : 'bad signature',
      );
    }
    throw StateError('Unexpected tool call: $executable $args');
  }
}

Uint8List _protoApkBytes() {
  return SafeZip.encode([
    ZipEntryData(
      'AndroidManifest.xml',
      Uint8List.fromList(utf8.encode('manifest')),
    ),
    ZipEntryData('resources.pb', Uint8List.fromList(utf8.encode('res'))),
    ZipEntryData('classes.dex', Uint8List.fromList(utf8.encode('dex'))),
    ZipEntryData('META-INF/CERT.RSA', Uint8List.fromList([1])),
    ZipEntryData('META-INF/CERT.SF', Uint8List.fromList([2])),
  ]);
}

ConversionToolLocator _locator({
  bool java = true,
  bool bundletool = true,
  bool aapt2 = true,
  bool apksigner = true,
}) {
  return ConversionToolLocator(
    environment: const {},
    operatingSystem: 'linux',
    explicitJavaPath: java ? '/tools/java' : null,
    explicitBundletoolJar: bundletool ? '/tools/bundletool.jar' : null,
    explicitAapt2Path: aapt2 ? '/tools/aapt2' : null,
    explicitApksignerPath: apksigner ? '/tools/apksigner' : null,
    fileExists: (path) => path.startsWith('/tools/') || File(path).existsSync(),
    listDirectories: (path) => const [],
  );
}

void _expectMonotonicProgress(List<ConversionProgress> progress) {
  expect(progress, isNotEmpty);
  expect(progress.last.stage, ConversionStage.completed);
  expect(progress.last.fraction, 1);
  for (var i = 1; i < progress.length; i++) {
    expect(
      progress[i].fraction >= progress[i - 1].fraction,
      isTrue,
      reason: 'progress must not go backwards',
    );
  }
}

void main() {
  late Directory root;
  late _FakeTools fake;
  late File aabFile;
  late File apkFile;

  setUp(() {
    root = Directory.systemTemp.createTempSync('nexus_convert_engine_test_');
    fake = _FakeTools();
    aabFile = File('${root.path}/app.aab')..writeAsBytesSync([0]);
    apkFile = File('${root.path}/sample.apk')..writeAsBytesSync([0]);
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  DesktopConversionEngine engine({
    ConversionToolLocator? locator,
    KeystoreService? keystoreService,
  }) {
    return DesktopConversionEngine(
      toolLocator: locator ?? _locator(),
      runner: fake.run,
      keystoreService: keystoreService,
    );
  }

  group('supported', () {
    test('requires java and bundletool', () {
      expect(engine().supported, isTrue);
      expect(engine(locator: _locator(java: false)).supported, isFalse);
      expect(engine(locator: _locator(bundletool: false)).supported, isFalse);
    });
  });

  group('aabToApk', () {
    test('converts a universal APK signed with a supplied keystore', () async {
      final keystore = File('${root.path}/release.jks')..writeAsBytesSync([1]);
      final progress = <ConversionProgress>[];
      final result = await engine().aabToApk(
        aabFile.path,
        keystore: KeystoreCredentials(
          path: keystore.path,
          alias: 'release',
          storePassword: 'storepass123',
          keyPassword: 'keypass456',
        ),
        onProgress: progress.add,
      );
      expect(result.direction, ConversionDirection.aabToApk);
      expect(result.signed, isTrue);
      expect(result.validated, isFalse);
      expect(result.bestEffort, isFalse);
      expect(result.warnings, isEmpty);
      expect(result.outputs, hasLength(1));
      final output = result.outputs.single;
      expect(output.path, '${root.path}/app-universal.apk');
      expect(output.label, 'universal');
      expect(output.sizeBytes, 4);
      expect(File(output.path).readAsBytesSync(), [1, 2, 3, 4]);

      final buildCall = fake.calls.firstWhere(
        (call) => call.args.contains('build-apks'),
      );
      expect(buildCall.executable, '/tools/java');
      expect(
        buildCall.args,
        containsAllInOrder(['-jar', '/tools/bundletool.jar', 'build-apks']),
      );
      expect(
        buildCall.args,
        containsAll([
          '--bundle=${aabFile.path}',
          '--mode=universal',
          '--overwrite',
          '--aapt2=/tools/aapt2',
          '--ks=${keystore.path}',
          '--ks-key-alias=release',
          '--ks-pass=pass:storepass123',
          '--key-pass=pass:keypass456',
        ]),
      );
      final verifyCall = fake.calls.firstWhere(
        (call) => call.args.contains('verify'),
      );
      expect(verifyCall.executable, '/tools/apksigner');
      expect(verifyCall.args, [
        'verify',
        '--verbose',
        '--print-certs',
        output.path,
      ]);
      _expectMonotonicProgress(progress);
      expect(
        progress.map((p) => p.stage).toSet(),
        containsAll([
          ConversionStage.preparing,
          ConversionStage.converting,
          ConversionStage.signing,
          ConversionStage.verifying,
          ConversionStage.completed,
        ]),
      );
    });

    test(
      'uses custom output location and can produce an unsigned APK',
      () async {
        final result = await engine().aabToApk(
          aabFile.path,
          options: ConversionOptions(
            outputDirectory: '${root.path}/out',
            outputFileName: 'converted',
            signApk: false,
          ),
        );
        expect(result.signed, isFalse);
        expect(result.warnings.map((w) => w.type), [
          ConversionWarningType.unsignedOutput,
        ]);
        final output = result.outputs.single;
        expect(output.path, '${root.path}/out/converted.apk');
        expect(File(output.path).existsSync(), isTrue);
        final buildCall = fake.calls.firstWhere(
          (call) => call.args.contains('build-apks'),
        );
        expect(buildCall.args.where((a) => a.startsWith('--ks')), isEmpty);
        expect(
          fake.calls.where((call) => call.args.contains('verify')),
          isEmpty,
        );
      },
    );

    test('warns when no keystore or keystore service is available', () async {
      final result = await engine().aabToApk(aabFile.path);
      expect(result.signed, isFalse);
      expect(
        result.warnings.map((w) => w.type),
        contains(ConversionWarningType.unsignedOutput),
      );
    });

    test('extracts a split set in default mode', () async {
      fake.apksEntries = [
        ZipEntryData('toc.pb', Uint8List.fromList([0])),
        ZipEntryData('splits/base-master.apk', Uint8List.fromList([1])),
        ZipEntryData('splits/base-arm64_v8a.apk', Uint8List.fromList([2, 2])),
        ZipEntryData(
          'standalones/standalone-arm64.apk',
          Uint8List.fromList([3]),
        ),
      ];
      final result = await engine().aabToApk(
        aabFile.path,
        options: const ConversionOptions(
          apkOutputMode: ApkOutputMode.splitSet,
          signApk: false,
        ),
      );
      expect(result.outputs.map((o) => o.path).toList(), [
        '${root.path}/app-base-arm64_v8a.apk',
        '${root.path}/app-base-master.apk',
      ]);
      expect(result.outputs.map((o) => o.label).toList(), [
        'base-arm64_v8a',
        'base-master',
      ]);
      expect(File(result.outputs.first.path).readAsBytesSync(), [2, 2]);
      final buildCall = fake.calls.firstWhere(
        (call) => call.args.contains('build-apks'),
      );
      expect(buildCall.args, contains('--mode=default'));
    });

    test('generates a debug keystore once and reuses it', () async {
      var id = 0;
      final keystoreService = KeystoreService(
        directory: Directory('${root.path}/keystores'),
        runner: fake.run,
        keytoolPath: '/tools/keytool',
        idGenerator: () => 'id${++id}',
      );
      final converter = engine(keystoreService: keystoreService);
      final first = await converter.aabToApk(aabFile.path);
      expect(first.signed, isTrue);
      expect(
        first.warnings.map((w) => w.type),
        contains(ConversionWarningType.debugKeyGenerated),
      );
      expect(fake.keytoolRuns, 1);
      final firstBuild = fake.calls.firstWhere(
        (call) => call.args.contains('build-apks'),
      );
      expect(firstBuild.args, contains('--ks-key-alias=androiddebugkey'));
      expect(firstBuild.args, contains('--ks-pass=pass:android'));
      final second = await converter.aabToApk(
        aabFile.path,
        options: const ConversionOptions(outputFileName: 'second'),
      );
      expect(second.signed, isTrue);
      expect(
        second.warnings.map((w) => w.type),
        isNot(contains(ConversionWarningType.debugKeyGenerated)),
      );
      expect(fake.keytoolRuns, 1);
      expect((await keystoreService.listKeystores()).length, 1);
      final metadata = File(
        '${root.path}/keystores/${KeystoreService.metadataFileName}',
      ).readAsStringSync();
      expect(metadata.toLowerCase(), isNot(contains('password')));
    });

    test('redacts keystore passwords from tool failures', () async {
      final keystore = File('${root.path}/release.jks')..writeAsBytesSync([1]);
      fake.bundletoolExit = 1;
      fake.bundletoolStderr =
          'Signing failed: --ks-pass=pass:storepass123 '
          '--key-pass=pass:keypass456';
      ConversionException? caught;
      try {
        await engine().aabToApk(
          aabFile.path,
          keystore: KeystoreCredentials(
            path: keystore.path,
            alias: 'release',
            storePassword: 'storepass123',
            keyPassword: 'keypass456',
          ),
        );
      } on ConversionException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(caught!.code, ConversionErrorCode.toolFailed);
      expect(caught.toString(), isNot(contains('storepass123')));
      expect(caught.toString(), isNot(contains('keypass456')));
      expect(caught.detail, contains('***'));
      expect(caught.detail, isNot(contains('storepass123')));
    });

    test('fails when the APK set has no usable APK', () async {
      fake.createApks = false;
      await expectLater(
        engine().aabToApk(aabFile.path),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.noOutputProduced,
          ),
        ),
      );
      fake.createApks = true;
      fake.apksEntries = [
        ZipEntryData('toc.pb', Uint8List.fromList([0])),
      ];
      await expectLater(
        engine().aabToApk(aabFile.path),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.noOutputProduced,
          ),
        ),
      );
      fake.apksEntries = [ZipEntryData('universal.apk', Uint8List(0))];
      await expectLater(
        engine().aabToApk(aabFile.path),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.noOutputProduced,
          ),
        ),
      );
    });

    test('fails verification when apksigner rejects the APK', () async {
      final keystore = File('${root.path}/release.jks')..writeAsBytesSync([1]);
      fake.apksignerExit = 1;
      await expectLater(
        engine().aabToApk(
          aabFile.path,
          keystore: KeystoreCredentials(
            path: keystore.path,
            alias: 'release',
            storePassword: 'storepass123',
          ),
        ),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.verificationFailed,
          ),
        ),
      );
    });

    test('warns when apksigner is not available', () async {
      final keystore = File('${root.path}/release.jks')..writeAsBytesSync([1]);
      final result = await engine(locator: _locator(apksigner: false)).aabToApk(
        aabFile.path,
        keystore: KeystoreCredentials(
          path: keystore.path,
          alias: 'release',
          storePassword: 'storepass123',
        ),
      );
      expect(result.signed, isTrue);
      expect(result.warnings.map((w) => w.type), [
        ConversionWarningType.unverifiedSignature,
      ]);
    });

    test('validates input paths and options', () async {
      await expectLater(
        engine().aabToApk('${root.path}/missing.aab'),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.inputNotFound,
          ),
        ),
      );
      await expectLater(
        engine().aabToApk(apkFile.path),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.unsupportedInput,
          ),
        ),
      );
      await expectLater(
        engine().aabToApk(
          aabFile.path,
          options: const ConversionOptions(
            outputFileName: '../evil',
            signApk: false,
          ),
        ),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.invalidOptions,
          ),
        ),
      );
      await expectLater(
        engine().aabToApk(
          aabFile.path,
          options: const ConversionOptions(
            signApk: false,
            zipLimits: ZipLimits(maxEntries: 0),
          ),
        ),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.invalidOptions,
          ),
        ),
      );
    });

    test('reports missing tools', () async {
      await expectLater(
        engine(
          locator: _locator(java: false, bundletool: false),
        ).aabToApk(aabFile.path),
        throwsA(
          isA<ToolNotFoundException>().having(
            (e) => e.missingTools,
            'missingTools',
            containsAll(['java', 'bundletool']),
          ),
        ),
      );
    });

    test('rejects a keystore file that does not exist', () async {
      await expectLater(
        engine().aabToApk(
          aabFile.path,
          keystore: const KeystoreCredentials(
            path: '/missing/keystore.jks',
            alias: 'release',
            storePassword: 'storepass123',
          ),
        ),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.keystoreInvalid,
          ),
        ),
      );
    });
  });

  group('apkToAab', () {
    test('converts with aapt2 and bundletool and validates', () async {
      final progress = <ConversionProgress>[];
      final result = await engine().apkToAab(
        apkFile.path,
        onProgress: progress.add,
      );
      expect(result.direction, ConversionDirection.apkToAab);
      expect(result.signed, isFalse);
      expect(result.validated, isTrue);
      expect(result.bestEffort, isTrue);
      expect(result.outputs.single.path, '${root.path}/sample.aab');
      expect(result.outputs.single.sizeBytes, 4);
      expect(File(result.outputs.single.path).readAsBytesSync(), [7, 7, 7, 7]);
      expect(result.lostParts.map((p) => p.path).toSet(), {
        'META-INF/CERT.RSA',
        'META-INF/CERT.SF',
      });
      final warningTypes = result.warnings.map((w) => w.type).toList();
      expect(warningTypes, contains(ConversionWarningType.apkToAabBestEffort));
      expect(warningTypes, contains(ConversionWarningType.signatureDropped));
      expect(
        warningTypes,
        isNot(contains(ConversionWarningType.bundleNotValidated)),
      );

      final aapt2Call = fake.calls.firstWhere(
        (call) => call.args.isNotEmpty && call.args.first == 'convert',
      );
      expect(aapt2Call.executable, '/tools/aapt2');
      expect(aapt2Call.args.sublist(0, 3), [
        'convert',
        '--output-format',
        'proto',
      ]);
      expect(aapt2Call.args.last, apkFile.path);
      final protoPath = aapt2Call.argAfter('-o')!;
      expect(File(protoPath).existsSync(), isFalse);

      final buildCall = fake.calls.firstWhere(
        (call) => call.args.contains('build-bundle'),
      );
      expect(buildCall.executable, '/tools/java');
      final baseZipPath = buildCall.argValue('--modules=')!;
      expect(baseZipPath, endsWith('base.zip'));
      expect(buildCall.args, contains('--overwrite'));
      expect(File(baseZipPath).existsSync(), isFalse);

      final validateCall = fake.calls.firstWhere(
        (call) => call.args.contains('validate'),
      );
      final builtPath = validateCall.argValue('--bundle=')!;
      expect(validateCall.args, contains('--bundle=$builtPath'));
      _expectMonotonicProgress(progress);
      expect(
        progress.map((p) => p.stage).toSet(),
        containsAll([
          ConversionStage.preparing,
          ConversionStage.converting,
          ConversionStage.assembling,
          ConversionStage.verifying,
          ConversionStage.completed,
        ]),
      );
    });

    test('skips validation when disabled', () async {
      final result = await engine().apkToAab(
        apkFile.path,
        options: const ConversionOptions(validateBundle: false),
      );
      expect(result.validated, isFalse);
      expect(
        result.warnings.map((w) => w.type),
        contains(ConversionWarningType.bundleNotValidated),
      );
      expect(
        fake.calls.where((call) => call.args.contains('validate')),
        isEmpty,
      );
      expect(
        fake.calls.where((call) => call.args.contains('build-bundle')),
        hasLength(1),
      );
    });

    test(
      'falls back to the pure Dart bundle builder without bundletool',
      () async {
        final result = await engine(
          locator: _locator(java: false, bundletool: false),
        ).apkToAab(apkFile.path);
        expect(result.validated, isFalse);
        expect(result.bestEffort, isTrue);
        expect(
          result.warnings.map((w) => w.type),
          containsAll([
            ConversionWarningType.apkToAabBestEffort,
            ConversionWarningType.bundleNotValidated,
          ]),
        );
        expect(
          fake.calls.where(
            (call) =>
                call.args.contains('build-bundle') ||
                call.args.contains('validate'),
          ),
          isEmpty,
        );
        final entries = SafeZip.decode(
          File(result.outputs.single.path).readAsBytesSync(),
        );
        final names = entries.map((e) => e.name).toSet();
        expect(names, contains('BundleConfig.pb'));
        expect(names, contains('base/manifest/AndroidManifest.xml'));
        expect(names, contains('base/resources.pb'));
        expect(names, contains('base/dex/classes.dex'));
        expect(names.where((n) => n.contains('META-INF')), isEmpty);
      },
    );

    test('fails when bundletool is required but missing', () async {
      await expectLater(
        engine(locator: _locator(java: false, bundletool: false)).apkToAab(
          apkFile.path,
          options: const ConversionOptions(allowPureDartBundle: false),
        ),
        throwsA(
          isA<ToolNotFoundException>().having(
            (e) => e.missingTools,
            'missingTools',
            ['bundletool'],
          ),
        ),
      );
    });

    test('maps aapt2, bundletool and validation failures', () async {
      fake.aapt2Exit = 1;
      await expectLater(
        engine().apkToAab(apkFile.path),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.toolFailed,
          ),
        ),
      );
      fake.aapt2Exit = 0;
      fake.bundletoolExit = 1;
      await expectLater(
        engine().apkToAab(apkFile.path),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.toolFailed,
          ),
        ),
      );
      fake.bundletoolExit = 0;
      fake.validateExit = 1;
      await expectLater(
        engine().apkToAab(
          apkFile.path,
          options: const ConversionOptions(outputFileName: 'not-written'),
        ),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.validationFailed,
          ),
        ),
      );
      expect(File('${root.path}/not-written.aab').existsSync(), isFalse);
    });

    test('rejects an APK that is not in proto format', () async {
      fake.protoApkBytes = SafeZip.encode([
        ZipEntryData(
          'AndroidManifest.xml',
          Uint8List.fromList(utf8.encode('manifest')),
        ),
        ZipEntryData('resources.arsc', Uint8List.fromList(utf8.encode('res'))),
      ]);
      await expectLater(
        engine().apkToAab(apkFile.path),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.notProtoApk,
          ),
        ),
      );
    });

    test('validates input paths', () async {
      await expectLater(
        engine().apkToAab('${root.path}/missing.apk'),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.inputNotFound,
          ),
        ),
      );
      await expectLater(
        engine().apkToAab(aabFile.path),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.unsupportedInput,
          ),
        ),
      );
    });
  });
}
