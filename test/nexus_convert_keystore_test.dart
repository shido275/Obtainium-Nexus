import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/conversion_process.dart';
import 'package:obtainium/nexus/convert/keystore_service.dart';

class _ToolCall {
  final String executable;
  final List<String> args;

  const _ToolCall(this.executable, this.args);

  String? argAfter(String flag) {
    final index = args.indexOf(flag);
    if (index < 0 || index + 1 >= args.length) return null;
    return args[index + 1];
  }
}

ConversionProcessResult _ok([String stdout = '', String stderr = '']) =>
    ConversionProcessResult(exitCode: 0, stdout: stdout, stderr: stderr);

ConversionProcessResult _fail([String stderr = 'failed', String stdout = '']) =>
    ConversionProcessResult(exitCode: 1, stdout: stdout, stderr: stderr);

void main() {
  group('ConversionToolLocator', () {
    test('resolves java, keytool, bundletool jar and newest build-tools', () {
      final locator = ConversionToolLocator(
        environment: const {
          'PATH': '/usr/bin:/opt/bin',
          'JAVA_HOME': '/jdk',
          'ANDROID_HOME': '/sdk',
          'BUNDLETOOL_JAR': '/bt/bundletool.jar',
        },
        operatingSystem: 'linux',
        fileExists: (path) => const {
          '/jdk/bin/java',
          '/jdk/bin/keytool',
          '/bt/bundletool.jar',
          '/sdk/build-tools/34.0.0/aapt2',
          '/sdk/build-tools/35.0.0/aapt2',
          '/sdk/build-tools/35.0.0/apksigner',
        }.contains(path),
        listDirectories: (path) => path == '/sdk/build-tools'
            ? const ['/sdk/build-tools/34.0.0', '/sdk/build-tools/35.0.0']
            : const [],
      );
      expect(locator.findJava(), '/jdk/bin/java');
      expect(locator.findKeytool(), '/jdk/bin/keytool');
      expect(locator.findBundletoolJar(), '/bt/bundletool.jar');
      expect(locator.findAapt2(), '/sdk/build-tools/35.0.0/aapt2');
      expect(locator.findApksigner(), '/sdk/build-tools/35.0.0/apksigner');
      final tools = locator.resolve(
        requireBundletool: true,
        requireAapt2: true,
        requireApksigner: true,
      );
      expect(tools.javaPath, '/jdk/bin/java');
      expect(tools.bundletoolJar, '/bt/bundletool.jar');
      expect(tools.aapt2Path, '/sdk/build-tools/35.0.0/aapt2');
      expect(tools.apksignerPath, '/sdk/build-tools/35.0.0/apksigner');
    });

    test('prefers explicit tool paths and searches PATH', () {
      final locator = ConversionToolLocator(
        environment: const {
          'PATH': '/usr/bin',
          'ANDROID_SDK_ROOT': '/other-sdk',
        },
        explicitJavaPath: '/custom/java',
        explicitBundletoolJar: '/custom/bundletool.jar',
        explicitAapt2Path: '/custom/aapt2',
        fileExists: (path) => const {
          '/custom/java',
          '/custom/bundletool.jar',
          '/custom/aapt2',
          '/usr/bin/keytool',
        }.contains(path),
      );
      expect(locator.findJava(), '/custom/java');
      expect(locator.findBundletoolJar(), '/custom/bundletool.jar');
      expect(locator.findAapt2(), '/custom/aapt2');
      expect(locator.findKeytool(), '/usr/bin/keytool');
    });

    test('uses executable suffixes on Windows', () {
      final locator = ConversionToolLocator(
        environment: const {'PATH': r'C:\tools'},
        operatingSystem: 'windows',
        explicitJavaPath: r'C:\jdk\bin\java.exe',
        fileExists: (path) =>
            path == r'C:\jdk\bin\java.exe' || path == r'C:\tools\keytool.exe',
      );
      expect(locator.findJava(), r'C:\jdk\bin\java.exe');
      expect(locator.findKeytool(), r'C:\tools\keytool.exe');
    });

    test('reports missing tools', () {
      final locator = ConversionToolLocator(
        environment: const {},
        operatingSystem: 'linux',
        fileExists: (path) => false,
        listDirectories: (path) => const [],
      );
      expect(
        () => locator.resolve(
          requireBundletool: true,
          requireAapt2: true,
          requireApksigner: true,
        ),
        throwsA(
          isA<ToolNotFoundException>()
              .having((e) => e.code, 'code', ConversionErrorCode.toolNotFound)
              .having(
                (e) => e.missingTools,
                'missingTools',
                containsAll(['java', 'bundletool', 'aapt2', 'apksigner']),
              ),
        ),
      );
      expect(
        () => locator.resolve(
          requireBundletool: false,
          requireAapt2: true,
          requireJava: false,
        ),
        throwsA(
          isA<ToolNotFoundException>().having(
            (e) => e.missingTools,
            'missingTools',
            ['aapt2'],
          ),
        ),
      );
    });
  });

  group('KeystoreService', () {
    late Directory root;
    late Directory keystoreDir;
    late List<_ToolCall> calls;
    late ConversionProcessResult Function(_ToolCall call) responder;
    var idCounter = 0;

    KeystoreService service({String? keytoolPath = '/tools/keytool'}) {
      return KeystoreService(
        directory: keystoreDir,
        runner: (executable, args) async {
          final call = _ToolCall(executable, List.of(args));
          calls.add(call);
          return responder(call);
        },
        keytoolPath: keytoolPath,
        now: () => DateTime.utc(2026, 1, 2, 3, 4, 5),
        idGenerator: () => 'id${++idCounter}',
      );
    }

    setUp(() {
      root = Directory.systemTemp.createTempSync('nexus_keystore_test_');
      keystoreDir = Directory('${root.path}/keystores');
      calls = [];
      idCounter = 0;
      responder = (call) {
        final path = call.argAfter('-keystore');
        if (path != null) {
          File(path)
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync([1, 2, 3]);
        }
        return _ok();
      };
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test(
      'generates a debug keystore without persisting its password',
      () async {
        final s = service();
        final result = await s.generateDebugKeystore(password: 'sup3rsecret');
        expect(result.metadata.kind, KeystoreKind.generatedDebug);
        expect(result.metadata.alias, defaultDebugKeyAlias);
        expect(result.credentials.storePassword, 'sup3rsecret');
        expect(result.credentials.keyPassword, 'sup3rsecret');
        expect(File(result.credentials.path).existsSync(), isTrue);
        expect(calls, hasLength(1));
        final args = calls.single.args;
        expect(calls.single.executable, '/tools/keytool');
        expect(
          args,
          containsAll([
            '-genkeypair',
            '-alias',
            defaultDebugKeyAlias,
            '-storetype',
            'PKCS12',
            '-keyalg',
            'RSA',
          ]),
        );
        expect(args[args.indexOf('-storepass') + 1], 'sup3rsecret');
        final metadataText = File(
          '${keystoreDir.path}/${KeystoreService.metadataFileName}',
        ).readAsStringSync();
        expect(metadataText.toLowerCase(), isNot(contains('password')));
        expect(metadataText, isNot(contains('sup3rsecret')));
        final listed = await s.listKeystores();
        expect(listed, hasLength(1));
        expect(listed.single.id, result.metadata.id);
        final reusable = await s.findReusableDebugKeystore();
        expect(reusable?.id, result.metadata.id);
      },
    );

    test(
      'reuses an existing debug keystore only when its file exists',
      () async {
        final s = service();
        final first = await s.generateDebugKeystore();
        expect(await s.findReusableDebugKeystore(), isNotNull);
        File(first.credentials.path).deleteSync();
        expect(await s.findReusableDebugKeystore(), isNull);
      },
    );

    test('redacts the password from keytool failures', () async {
      responder = (call) =>
          _fail('keytool error: password sup3rsecret is too short');
      final s = service();
      ConversionException? caught;
      try {
        await s.generateDebugKeystore(password: 'sup3rsecret');
      } on ConversionException catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(caught!.code, ConversionErrorCode.keystoreInvalid);
      expect(caught.toString(), isNot(contains('sup3rsecret')));
      expect(caught.detail, contains('***'));
      expect(await s.listKeystores(), isEmpty);
    });

    test('rejects short passwords and invalid aliases', () async {
      final s = service();
      expect(
        () => s.generateDebugKeystore(password: 'short'),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.keystoreInvalid,
          ),
        ),
      );
      expect(
        () => s.generateDebugKeystore(alias: '../bad alias'),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.keystoreInvalid,
          ),
        ),
      );
    });

    test('reports a missing keytool', () async {
      final s = KeystoreService(
        directory: keystoreDir,
        runner: (executable, args) async => _ok(),
        toolLocator: ConversionToolLocator(
          environment: const {},
          operatingSystem: 'linux',
          fileExists: (_) => false,
          listDirectories: (_) => const [],
        ),
        now: () => DateTime.utc(2026, 1, 2, 3, 4, 5),
        idGenerator: () => 'id${++idCounter}',
      );
      await expectLater(
        s.generateDebugKeystore(),
        throwsA(isA<ToolNotFoundException>()),
      );
    });

    test(
      'imports keystore files and rejects duplicates and bad types',
      () async {
        final s = service();
        final source = File('${root.path}/release.jks')
          ..writeAsBytesSync([9, 8, 7]);
        final metadata = await s.importKeystore(
          sourcePath: source.path,
          alias: 'release',
          displayName: 'Release',
        );
        expect(metadata.kind, KeystoreKind.imported);
        expect(metadata.alias, 'release');
        expect(metadata.displayName, 'Release');
        expect(File(s.pathFor(metadata)).readAsBytesSync(), [9, 8, 7]);
        expect(calls, isEmpty);
        await expectLater(
          s.importKeystore(sourcePath: source.path, alias: 'release'),
          throwsA(
            isA<ConversionException>().having(
              (e) => e.code,
              'code',
              ConversionErrorCode.keystoreInvalid,
            ),
          ),
        );
        final textFile = File('${root.path}/notes.txt')..writeAsStringSync('x');
        await expectLater(
          s.importKeystore(sourcePath: textFile.path, alias: 'other'),
          throwsA(
            isA<ConversionException>().having(
              (e) => e.code,
              'code',
              ConversionErrorCode.keystoreInvalid,
            ),
          ),
        );
        await expectLater(
          s.importKeystore(
            sourcePath: '${root.path}/missing.jks',
            alias: 'other',
          ),
          throwsA(
            isA<ConversionException>().having(
              (e) => e.code,
              'code',
              ConversionErrorCode.keystoreInvalid,
            ),
          ),
        );
      },
    );

    test(
      'verifies credentials without leaking or throwing on mismatch',
      () async {
        final s = service();
        final file = File('${root.path}/key.jks')..writeAsBytesSync([1]);
        final creds = KeystoreCredentials(
          path: file.path,
          alias: 'release',
          storePassword: 'storepass',
        );
        responder = (call) => _ok();
        expect(await s.verifyCredentials(creds), isTrue);
        expect(
          calls.single.args,
          containsAll(['-list', '-keystore', file.path, '-alias', 'release']),
        );
        responder = (call) => _fail('wrong password');
        expect(await s.verifyCredentials(creds), isFalse);
        await expectLater(
          s.verifyCredentials(
            KeystoreCredentials(
              path: '${root.path}/missing.jks',
              alias: 'release',
              storePassword: 'storepass',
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
      },
    );

    test('removes keystores and handles corrupt metadata', () async {
      final s = service();
      final generated = await s.generateDebugKeystore();
      await s.removeKeystore(generated.metadata.id);
      expect(File(generated.credentials.path).existsSync(), isFalse);
      expect(await s.listKeystores(), isEmpty);
      await expectLater(
        s.removeKeystore('missing'),
        throwsA(isA<ConversionException>()),
      );
      File(
        '${keystoreDir.path}/${KeystoreService.metadataFileName}',
      ).writeAsStringSync(jsonEncode({'not': 'a list'}));
      await expectLater(
        s.listKeystores(),
        throwsA(
          isA<ConversionException>().having(
            (e) => e.code,
            'code',
            ConversionErrorCode.keystoreInvalid,
          ),
        ),
      );
    });

    test('redacts credentials in toString', () {
      const creds = KeystoreCredentials(
        path: '/tmp/key.jks',
        alias: 'release',
        storePassword: 'storepass',
        keyPassword: 'keypass',
      );
      expect(creds.toString(), isNot(contains('storepass')));
      expect(creds.toString(), isNot(contains('keypass')));
      expect(creds.secrets, ['storepass', 'keypass']);
    });
  });
}
