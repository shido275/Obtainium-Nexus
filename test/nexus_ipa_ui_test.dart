import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/ipa/ipa_desktop_helper.dart';
import 'package:obtainium/nexus/ipa/ipa_ui.dart';

class _FakeEnvironment {
  _FakeEnvironment({this.launchResult = true, this.canLaunchResult = false});

  bool launchResult;
  bool canLaunchResult;
  final List<String> launched = [];
  final List<String> copied = [];
  final List<String> shared = [];

  IpaHandoffEnvironment get environment => IpaHandoffEnvironment(
    canLaunchUrl: (url) async => canLaunchResult,
    launchUrl: (url) async {
      launched.add(url);
      return launchResult;
    },
    shareFile: (path) async {
      shared.add(path);
    },
    copyText: (text) async {
      copied.add(text);
    },
  );
}

App _ipaApp({String? url, String? otherUrl}) => App(
  id: 'com.example.ipa',
  url: 'https://example.com/app',
  author: 'Example Author',
  name: 'Example IPA',
  latestVersion: '1.2.3',
  packageFormat: PackageFormat.ipa,
  apkUrls: [if (url != null) MapEntry('Example.ipa', url)],
  otherAssetUrls: [if (otherUrl != null) MapEntry('Example.ipa', otherUrl)],
  preferredApkIndex: 0,
  additionalSettings: const {},
);

Future<void> _pumpHost(
  WidgetTester tester,
  Future<void> Function(BuildContext context) onPressed,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => onPressed(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void _useTallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 2400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  group('ipaRemoteUrlForApp', () {
    test('prefers an https IPA asset', () {
      final app = _ipaApp(url: 'https://example.com/download/app.ipa');
      expect(ipaRemoteUrlForApp(app), 'https://example.com/download/app.ipa');
    });

    test('falls back to other assets and non-IPA hosted URLs', () {
      final other = _ipaApp(
        otherUrl: 'https://example.com/download/Example.ipa',
      );
      expect(
        ipaRemoteUrlForApp(other),
        'https://example.com/download/Example.ipa',
      );
      final hosted = _ipaApp(url: 'https://example.com/download?id=1');
      expect(ipaRemoteUrlForApp(hosted), 'https://example.com/download?id=1');
    });

    test('rejects insecure and missing URLs', () {
      expect(
        ipaRemoteUrlForApp(_ipaApp(url: 'http://example.com/app.ipa')),
        isNull,
      );
      expect(ipaRemoteUrlForApp(_ipaApp()), isNull);
    });
  });

  group('showIpaHandoffSheet', () {
    testWidgets('shows hand-off options and copies the download URL', (
      tester,
    ) async {
      _useTallView(tester);
      final env = _FakeEnvironment();
      final app = _ipaApp(url: 'https://example.com/download/app.ipa');
      await _pumpHost(
        tester,
        (context) =>
            showIpaHandoffSheet(context, app, environment: env.environment),
      );
      expect(find.text(tr('ipaHandoffTitle')), findsOneWidget);
      expect(find.text(app.finalName), findsOneWidget);
      expect(find.text(tr('ipaSaveToFiles')), findsNothing);
      expect(find.text(tr('ipaCopyUrl')), findsOneWidget);
      expect(find.text(tr('ipaOpenInSideStore')), findsOneWidget);
      expect(find.text(tr('ipaMarkInstalled')), findsOneWidget);
      await tester.tap(find.text(tr('ipaCopyUrl')));
      await tester.pumpAndSettle();
      expect(env.copied, ['https://example.com/download/app.ipa']);
    });

    testWidgets('opens a detected scheme and closes the sheet', (tester) async {
      _useTallView(tester);
      final env = _FakeEnvironment(canLaunchResult: true);
      final app = _ipaApp(url: 'https://example.com/download/app.ipa');
      await _pumpHost(
        tester,
        (context) =>
            showIpaHandoffSheet(context, app, environment: env.environment),
      );
      expect(find.text(tr('ipaInstallWithTrollStore')), findsOneWidget);
      await tester.tap(find.text(tr('ipaOpenInSideStore')));
      await tester.pumpAndSettle();
      expect(env.launched, [
        'sidestore://install?url=https%3A%2F%2Fexample.com%2Fdownload%2Fapp.ipa',
      ]);
      expect(find.text(tr('ipaHandoffTitle')), findsNothing);
    });

    testWidgets('shows an error when the scheme cannot be opened', (
      tester,
    ) async {
      _useTallView(tester);
      final env = _FakeEnvironment(launchResult: false);
      final app = _ipaApp(url: 'https://example.com/download/app.ipa');
      await _pumpHost(
        tester,
        (context) =>
            showIpaHandoffSheet(context, app, environment: env.environment),
      );
      await tester.tap(find.text(tr('ipaOpenInFeather')));
      await tester.pumpAndSettle();
      expect(
        find.text(tr('ipaHandoffOpenFailed', args: [tr('ipaOpenInFeather')])),
        findsOneWidget,
      );
      expect(find.text(tr('ipaHandoffTitle')), findsOneWidget);
    });

    testWidgets('shares a local IPA file', (tester) async {
      _useTallView(tester);
      final env = _FakeEnvironment();
      final app = _ipaApp();
      await _pumpHost(
        tester,
        (context) => showIpaHandoffSheet(
          context,
          app,
          localIpaPath: '/tmp/Example.ipa',
          environment: env.environment,
        ),
      );
      expect(find.text(tr('ipaSaveToFiles')), findsOneWidget);
      await tester.tap(find.text(tr('ipaCopyPath')));
      await tester.pumpAndSettle();
      expect(env.copied, ['/tmp/Example.ipa']);
      await tester.tap(find.text(tr('share')));
      await tester.pumpAndSettle();
      expect(env.shared, ['/tmp/Example.ipa']);
    });

    testWidgets('marks the app installed manually', (tester) async {
      _useTallView(tester);
      final env = _FakeEnvironment();
      final app = _ipaApp(url: 'https://example.com/download/app.ipa');
      App? saved;
      String? savedVersion;
      await _pumpHost(
        tester,
        (context) => showIpaHandoffSheet(
          context,
          app,
          environment: env.environment,
          onMarkInstalled: (updated, version) async {
            saved = updated;
            savedVersion = version;
          },
        ),
      );
      await tester.tap(find.text(tr('ipaMarkInstalled')));
      await tester.pumpAndSettle();
      expect(savedVersion, '1.2.3');
      expect(saved?.installedVersion, '1.2.3');
      expect(find.text(tr('ipaHandoffTitle')), findsNothing);
    });
  });

  group('AltStore source dialog', () {
    testWidgets('normalizes and returns a valid repo URL', (tester) async {
      _useTallView(tester);
      String? result;
      String? added;
      await _pumpHost(tester, (context) async {
        result = await showAltStoreSourceDialog(
          context,
          onAdd: (url) async {
            added = url;
          },
        );
      });
      expect(find.text(tr('ipaAltStoreDialogTitle')), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'altstore://source/${Uri.encodeComponent('https://example.com/app.json')}',
      );
      await tester.tap(find.widgetWithText(FilledButton, tr('add')));
      await tester.pumpAndSettle();
      expect(added, 'https://example.com/app.json');
      expect(result, 'https://example.com/app.json');
      expect(find.text(tr('ipaAltStoreDialogTitle')), findsNothing);
    });

    testWidgets('shows a validation error and keeps the dialog open', (
      tester,
    ) async {
      _useTallView(tester);
      String? result = 'unchanged';
      await _pumpHost(tester, (context) async {
        result = await showAltStoreSourceDialog(context);
      });
      await tester.enterText(find.byType(TextField), 'not a url');
      await tester.tap(find.widgetWithText(FilledButton, tr('add')));
      await tester.pumpAndSettle();
      expect(find.text(tr('ipaAltStoreInvalidUrl')), findsOneWidget);
      expect(find.text(tr('ipaAltStoreDialogTitle')), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, tr('cancel')));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('info card opens the source dialog', (tester) async {
      _useTallView(tester);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: AltStoreSourceInfoCard(),
            ),
          ),
        ),
      );
      expect(find.text(tr('ipaAltStoreInfoTitle')), findsOneWidget);
      await tester.tap(find.text(tr('ipaAltStoreAddSource')));
      await tester.pumpAndSettle();
      expect(find.text(tr('ipaAltStoreDialogTitle')), findsOneWidget);
    });
  });

  group('showIpaDesktopHelperSheet', () {
    testWidgets('lists devices, requires consent and installs an IPA', (
      tester,
    ) async {
      _useTallView(tester);
      final calls = <String>[];
      final helper = IpaDesktopHelper(
        runner: (executable, arguments) async {
          calls.add('$executable ${arguments.join(' ')}');
          if (executable.contains('idevice_id')) {
            if (arguments.contains('-n')) {
              return const IpaDesktopProcessResult(
                exitCode: 0,
                stdout: '',
                stderr: '',
              );
            }
            return const IpaDesktopProcessResult(
              exitCode: 0,
              stdout: '00008110-000123456789001E\n',
              stderr: '',
            );
          }
          if (executable.contains('ideviceinfo')) {
            return const IpaDesktopProcessResult(
              exitCode: 0,
              stdout: 'Test iPhone\n',
              stderr: '',
            );
          }
          if (executable.contains('ideviceinstaller')) {
            return const IpaDesktopProcessResult(
              exitCode: 0,
              stdout: '',
              stderr: '',
            );
          }
          return const IpaDesktopProcessResult(
            exitCode: 1,
            stdout: '',
            stderr: 'unexpected tool',
          );
        },
      );
      final app = _ipaApp();
      await _pumpHost(
        tester,
        (context) => showIpaDesktopHelperSheet(
          context,
          app,
          localIpaPath: '/tmp/Example.ipa',
          helper: helper,
        ),
      );
      expect(find.text(tr('ipaDesktopHelperTitle')), findsOneWidget);
      expect(find.text('Test iPhone'), findsOneWidget);
      final installButton = find.widgetWithText(
        FilledButton,
        tr('ipaDesktopHelperInstall'),
      );
      expect(tester.widget<FilledButton>(installButton).onPressed, isNull);
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(installButton).onPressed, isNotNull);
      await tester.tap(installButton);
      await tester.pumpAndSettle();
      expect(calls.any((c) => c.startsWith('ideviceinstaller')), isTrue);
      expect(find.text(tr('ipaDesktopHelperTitle')), findsNothing);
      expect(find.text(tr('ipaDesktopHelperInstalled')), findsOneWidget);
      expect(find.textContaining('/tmp/Example.ipa'), findsNothing);
    });

    testWidgets('rejects incomplete signing fields', (tester) async {
      _useTallView(tester);
      final helper = IpaDesktopHelper(
        runner: (executable, arguments) async {
          if (executable.contains('idevice_id')) {
            if (arguments.contains('-n')) {
              return const IpaDesktopProcessResult(
                exitCode: 0,
                stdout: '',
                stderr: '',
              );
            }
            return const IpaDesktopProcessResult(
              exitCode: 0,
              stdout: '00008110-000123456789001E\n',
              stderr: '',
            );
          }
          if (executable.contains('ideviceinfo')) {
            return const IpaDesktopProcessResult(
              exitCode: 0,
              stdout: 'Test iPhone\n',
              stderr: '',
            );
          }
          return const IpaDesktopProcessResult(
            exitCode: 0,
            stdout: '',
            stderr: '',
          );
        },
      );
      await _pumpHost(
        tester,
        (context) => showIpaDesktopHelperSheet(
          context,
          _ipaApp(),
          localIpaPath: '/tmp/Example.ipa',
          helper: helper,
        ),
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.enterText(
        find.widgetWithText(TextField, tr('ipaDesktopHelperCertificatePath')),
        '/tmp/cert.p12',
      );
      await tester.tap(
        find.widgetWithText(FilledButton, tr('ipaDesktopHelperInstall')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(tr('ipaDesktopHelperSigningIncomplete')),
        findsOneWidget,
      );
      expect(find.text(tr('ipaDesktopHelperTitle')), findsOneWidget);
    });
  });
}
