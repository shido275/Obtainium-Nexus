import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/installers/installer.dart';
import 'package:obtainium/nexus/aab/aab_install_service.dart';
import 'package:obtainium/nexus/aab/aab_installer_page.dart';
import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/convert/conversion_engine.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/conversion_process.dart';
import 'package:obtainium/nexus/convert/keystore_service.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const AabInspection _inspection = AabInspection(
  path: '/tmp/sample.aab',
  fileName: 'sample.aab',
  sizeBytes: 2048,
  packageName: 'com.example.demo',
  versionName: '1.0.0',
  versionCode: 7,
  minSdk: 26,
  targetSdk: 34,
  modules: [
    AabModuleSummary(
      name: 'base',
      isBase: true,
      isAssetPack: false,
      abis: ['arm64-v8a'],
    ),
    AabModuleSummary(
      name: 'feature',
      isBase: false,
      isAssetPack: false,
      abis: [],
    ),
  ],
  abis: ['arm64-v8a'],
);

const AabProbedDevice _device = AabProbedDevice(
  profile: AabDeviceProfile(
    sdk: 34,
    abis: ['arm64-v8a'],
    textureFormats: ['etc2', 'etc1', 'paletted'],
  ),
  features: ['android.hardware.camera'],
);

class _FakeService extends AabInstallService {
  _FakeService({required this.inspection, this.conversion, this.inspectError});

  final AabInspection inspection;
  final AabPreparedConversion? conversion;
  final AabException? inspectError;
  String? convertedInputPath;
  String? convertedOutputDir;
  String? convertedIdentityPath;
  AabDeviceProfile? convertedDevice;
  List<String>? convertedFeatures;

  @override
  Future<AabInspection> inspect(String path) async {
    final error = inspectError;
    if (error != null) throw error;
    return inspection;
  }

  @override
  Future<AabPreparedConversion> convert({
    required String inputPath,
    required String outputDir,
    required String identityPath,
    required AabDeviceProfile device,
    List<String> features = const [],
  }) async {
    convertedInputPath = inputPath;
    convertedOutputDir = outputDir;
    convertedIdentityPath = identityPath;
    convertedDevice = device;
    convertedFeatures = features;
    return conversion!;
  }
}

class _FakeDesktopEngine implements ConversionEngine {
  final String outputDirectory;
  int calls = 0;
  String? outputFileName;

  _FakeDesktopEngine(this.outputDirectory);

  @override
  bool get supported => true;

  @override
  Future<ConversionResult> aabToApk(
    String inputPath, {
    ConversionOptions options = const ConversionOptions(),
    KeystoreCredentials? keystore,
    ConversionProgressCallback? onProgress,
  }) async {
    calls++;
    outputFileName = options.outputFileName;
    onProgress?.call(const ConversionProgress(ConversionStage.signing, 0.5));
    onProgress?.call(const ConversionProgress(ConversionStage.completed, 1));
    return ConversionResult(
      direction: ConversionDirection.aabToApk,
      outputs: [
        ConversionOutput(
          path:
              '${options.outputDirectory ?? outputDirectory}/app-universal.apk',
          sizeBytes: 4096,
          label: 'universal',
        ),
      ],
      signed: true,
    );
  }

  @override
  Future<ConversionResult> apkToAab(
    String inputPath, {
    ConversionOptions options = const ConversionOptions(),
    ConversionProgressCallback? onProgress,
  }) => throw UnimplementedError();
}

class _FakeToolLocator extends ConversionToolLocator {
  _FakeToolLocator({this.java, this.keytool, this.bundletool});

  final String? java;
  final String? keytool;
  final String? bundletool;

  @override
  String? findJava() => java;

  @override
  String? findKeytool() => keytool;

  @override
  String? findBundletoolJar() => bundletool;
}

Future<void> _pumpPage(WidgetTester tester, AabInstallerPage page) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
  final settings = SettingsProvider()
    ..prefs = await SharedPreferences.getInstance();
  addTearDown(settings.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: MaterialApp(home: page),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('nexus_aab_page_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  testWidgets('shows bundle details and installs converted APKs', (
    tester,
  ) async {
    final basePath = '${tempDir.path}/base.apk';
    final featurePath = '${tempDir.path}/feature.apk';
    File(basePath).writeAsBytesSync(List.filled(10, 0));
    File(featurePath).writeAsBytesSync(List.filled(20, 0));
    final service = _FakeService(
      inspection: _inspection,
      conversion: AabPreparedConversion(
        result: AabConversionResult(
          packageName: 'com.example.demo',
          outputs: [
            AabOutput(
              path: basePath,
              moduleName: 'base',
              sizeBytes: 10,
              isBase: true,
            ),
            AabOutput(
              path: featurePath,
              moduleName: 'feature',
              sizeBytes: 20,
              isBase: false,
            ),
          ],
        ),
        identityRegenerated: true,
      ),
    );
    final installCalls = <({List<String> paths, String appId})>[];
    await _pumpPage(
      tester,
      AabInstallerPage(
        service: service,
        platformOverride: NexusOs.android,
        device: _device,
        identityPath: '${tempDir.path}/signer.json',
        outputDirectory: '${tempDir.path}/out',
        pickFile: ({type, allowedExtensions}) async =>
            '${tempDir.path}/sample.aab',
        installApks: (paths, appId) async {
          installCalls.add((paths: paths, appId: appId));
          return InstallResult.success();
        },
      ),
    );

    expect(find.text('AAB Installer'), findsOneWidget);
    expect(find.text('Choose .aab file'), findsOneWidget);
    final startFinder = find.byKey(const ValueKey('aabInstallerStartButton'));
    expect(tester.widget<FilledButton>(startFinder).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('aabInstallerPickFileButton')));
    await tester.pumpAndSettle();

    expect(find.text('sample.aab'), findsOneWidget);
    expect(find.text('com.example.demo'), findsOneWidget);
    expect(find.text('1.0.0 (7)'), findsOneWidget);
    expect(find.text('26'), findsOneWidget);
    expect(find.text('34'), findsOneWidget);
    expect(find.text('arm64-v8a'), findsOneWidget);
    expect(find.text('• base (base module) · arm64-v8a'), findsOneWidget);
    expect(find.text('• feature (feature module)'), findsOneWidget);
    expect(tester.widget<FilledButton>(startFinder).onPressed, isNotNull);

    await tester.tap(startFinder);
    await tester.pumpAndSettle();

    expect(service.convertedInputPath, '${tempDir.path}/sample.aab');
    expect(service.convertedOutputDir, '${tempDir.path}/out');
    expect(service.convertedIdentityPath, '${tempDir.path}/signer.json');
    expect(service.convertedDevice!.sdk, 34);
    expect(service.convertedDevice!.abis, ['arm64-v8a']);
    expect(service.convertedFeatures, ['android.hardware.camera']);
    expect(installCalls, hasLength(1));
    expect(installCalls.single.paths, [basePath, featurePath]);
    expect(installCalls.single.appId, 'com.example.demo');
    expect(find.text('Install requested'), findsOneWidget);
    expect(find.text('Install again'), findsOneWidget);
    expect(find.text('base.apk'), findsOneWidget);
    expect(find.text('feature.apk'), findsOneWidget);
    expect(
      find.text('A new signing key was created on this device.'),
      findsOneWidget,
    );
    expect(find.text('Install request sent to Android.'), findsOneWidget);
  });

  testWidgets('shows bundle errors from inspection', (tester) async {
    final service = _FakeService(
      inspection: _inspection,
      inspectError: const AabException(AabErrorCode.sdkTooNew, 'minSdk 35'),
    );
    await _pumpPage(
      tester,
      AabInstallerPage(
        service: service,
        platformOverride: NexusOs.android,
        device: _device,
        identityPath: '${tempDir.path}/signer.json',
        outputDirectory: '${tempDir.path}/out',
        pickFile: ({type, allowedExtensions}) async =>
            '${tempDir.path}/sample.aab',
      ),
    );

    await tester.tap(find.byKey(const ValueKey('aabInstallerPickFileButton')));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'This bundle needs a newer Android version than this device has.',
      ),
      findsOneWidget,
    );
    expect(find.text('minSdk 35'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('aabInstallerStartButton')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('shows install errors but keeps the converted files', (
    tester,
  ) async {
    final basePath = '${tempDir.path}/base.apk';
    File(basePath).writeAsBytesSync(List.filled(10, 0));
    final service = _FakeService(
      inspection: _inspection,
      conversion: AabPreparedConversion(
        result: AabConversionResult(
          packageName: 'com.example.demo',
          outputs: [
            AabOutput(
              path: basePath,
              moduleName: 'base',
              sizeBytes: 10,
              isBase: true,
            ),
          ],
        ),
        identityRegenerated: false,
      ),
    );
    await _pumpPage(
      tester,
      AabInstallerPage(
        service: service,
        platformOverride: NexusOs.android,
        device: _device,
        identityPath: '${tempDir.path}/signer.json',
        outputDirectory: '${tempDir.path}/out',
        pickFile: ({type, allowedExtensions}) async =>
            '${tempDir.path}/sample.aab',
        installApks: (paths, appId) async => InstallResult.error(5),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('aabInstallerPickFileButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('aabInstallerStartButton')));
    await tester.pumpAndSettle();

    expect(find.text('Install failed: 5'), findsOneWidget);
    expect(find.text('base.apk'), findsOneWidget);
    expect(find.text('Ready'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);
  });

  testWidgets('shows an unsupported message on iOS', (tester) async {
    await _pumpPage(
      tester,
      const AabInstallerPage(platformOverride: NexusOs.ios),
    );

    expect(
      find.text('The AAB Installer is not available on this platform.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('aabInstallerPickFileButton')),
      findsNothing,
    );
  });

  testWidgets('converts on desktop and hands the APK to the ADB flow', (
    tester,
  ) async {
    final engine = _FakeDesktopEngine(tempDir.path);
    var installedPath = '';
    await _pumpPage(
      tester,
      AabInstallerPage(
        service: _FakeService(inspection: _inspection),
        platformOverride: NexusOs.linux,
        outputDirectory: tempDir.path,
        desktopEngine: engine,
        toolLocator: _FakeToolLocator(
          java: '/fake/java',
          keytool: '/fake/keytool',
          bundletool: '/fake/bundletool.jar',
        ),
        pickFile: ({type, allowedExtensions}) async =>
            '${tempDir.path}/demo.aab',
        installDesktop: (file, context) async {
          installedPath = file.path;
          return true;
        },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('aabInstallerPickFileButton')));
    await tester.pumpAndSettle();
    expect(find.text('Convert APK'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('aabInstallerStartButton')));
    await tester.pumpAndSettle();

    expect(engine.calls, 1);
    expect(engine.outputFileName, 'demo-universal.apk');
    expect(find.text('Converted APK files'), findsOneWidget);
    expect(find.text('app-universal.apk'), findsOneWidget);
    expect(find.text('Install via ADB'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('aabInstallerInstallButton')));
    await tester.pumpAndSettle();
    expect(find.text('Install converted app?'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(installedPath, '${tempDir.path}/app-universal.apk');
    expect(find.text('Install finished.'), findsOneWidget);
  });

  testWidgets('shows missing desktop tools', (tester) async {
    final engine = _FakeDesktopEngine(tempDir.path);
    await _pumpPage(
      tester,
      AabInstallerPage(
        platformOverride: NexusOs.linux,
        desktopEngine: engine,
        toolLocator: _FakeToolLocator(),
      ),
    );

    expect(
      find.text('Missing tools: Java, bundletool, keytool'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Install Java (JDK 17 or newer) and bundletool, or set JAVA_HOME and BUNDLETOOL_JAR. Desktop builds only.',
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('aabInstallerStartButton')),
          )
          .onPressed,
      isNull,
    );
  });
}
