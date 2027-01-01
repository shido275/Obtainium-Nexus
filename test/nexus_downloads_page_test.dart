import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/downloads/download_engine.dart';
import 'package:obtainium/nexus/downloads/download_models.dart';
import 'package:obtainium/nexus/downloads/download_schedule.dart';
import 'package:obtainium/nexus/downloads/download_store.dart';
import 'package:obtainium/nexus/downloads/downloads_page.dart';
import 'package:obtainium/nexus/downloads/downloads_ui_controller.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

DownloadEngine _testEngine(
  DownloadStore store,
  String directory,
  DownloadSettings settings,
) {
  return DownloadEngine(
    store: store,
    defaultDirectory: directory,
    config: DownloadEngineConfig(
      autoStart: false,
      maxConcurrent: settings.maxConcurrent,
      defaultSegments: settings.defaultSegments,
      schedule: settings.schedule,
    ),
  );
}

void _useTallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1000, 3600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

DownloadEngine _memoryTestEngine(
  DownloadStore store,
  String directory,
  DownloadSettings settings,
) {
  return DownloadEngine(
    store: MemoryDownloadStore(),
    defaultDirectory: directory,
    config: DownloadEngineConfig(
      autoStart: false,
      maxConcurrent: settings.maxConcurrent,
      defaultSegments: settings.defaultSegments,
      schedule: settings.schedule,
    ),
  );
}

Future<void> _pumpPage(
  WidgetTester tester,
  DownloadsController controller,
  SettingsProvider settings,
) async {
  _useTallView(tester);
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: MaterialApp(home: DownloadsPage(controller: controller)),
    ),
  );
  await _settle(tester);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  late SettingsProvider settings;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
    settings = SettingsProvider();
    settings.prefs = await SharedPreferences.getInstance();
  });

  group('DownloadsController', () {
    late Directory tempDir;
    late DownloadsController controller;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_dl_ui_');
      controller = DownloadsController(
        storageDirectory: tempDir.path,
        downloadDirectory: '${tempDir.path}${Platform.pathSeparator}out',
        engineFactory: _testEngine,
      );
      await controller.initialize();
    });

    tearDown(() async {
      await controller.shutdown();
      controller.dispose();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('adds links, batch lists and reports bad lines', () async {
      final task = await controller.addLink(
        'https://example.com/file.zip',
        fileName: 'custom.zip',
      );
      expect(task.status, DownloadStatus.queued);
      expect(task.request.fileName, 'custom.zip');

      final duplicate = await controller.addFromText(
        'https://example.com/second.apk',
      );
      expect(duplicate, hasLength(1));
      expect(controller.tasks, hasLength(2));

      final batch = await controller.addBatchList('''
# comment
https://example.com/one.bin
ftp://example.com/bad.bin
not a url
obtainiumnexus://download?url=${Uri.encodeComponent('https://example.com/deep.bin')}
https://example.com/one.bin
''');
      expect(batch.added, hasLength(2));
      expect(batch.errors, hasLength(2));
      expect(batch.errors[0].lineNumber, 3);
      expect(batch.errors[0].kind, DownloadBatchErrorKind.unsupportedScheme);
      expect(batch.errors[1].lineNumber, 4);
      expect(batch.errors[1].kind, DownloadBatchErrorKind.invalidUrl);
      expect(
        controller.tasks.map((t) => t.request.url),
        contains('https://example.com/deep.bin'),
      );
      expect(controller.tasks, hasLength(4));
    });

    test('rejects invalid links and proxy values', () async {
      expect(
        () => controller.addLink('ftp://example.com/file'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        controller.updateProxy('not a proxy'),
        throwsA(isA<FormatException>()),
      );
      await controller.updateProxy('127.0.0.1:8080');
      await controller.updateSpeedLimit(64 * 1024);
      final task = await controller.addLink('https://example.com/a.bin');
      expect(task.request.proxy, '127.0.0.1:8080');
      expect(task.request.speedLimitBytesPerSecond, 64 * 1024);
    });

    test('persists settings and reconfigures the engine', () async {
      await controller.updateProxy('http://127.0.0.1:3128');
      await controller.updateSpeedLimit(128 * 1024);
      await controller.updateSettings(
        DownloadSettings(
          maxConcurrent: 3,
          defaultSegments: 6,
          schedule: DownloadSchedule(
            enabled: true,
            window: TimeWindow(ClockTime(22, 0), ClockTime(6, 0)),
          ),
        ),
      );
      expect(controller.engine?.settings.maxConcurrent, 3);
      expect(controller.engine?.settings.defaultSegments, 6);
      expect(controller.settings.schedule.enabled, isTrue);
      expect(controller.settings.schedule.window, isNotNull);
      final prefsFile = File(
        '${tempDir.path}${Platform.pathSeparator}nexus_downloads_preferences.json',
      );
      expect(await prefsFile.exists(), isTrue);
      final stored = jsonDecode(await prefsFile.readAsString()) as Map;
      expect(stored['speedLimitBytesPerSecond'], 128 * 1024);
      expect(stored['proxy'], 'http://127.0.0.1:3128');
      expect((stored['settings'] as Map)['maxConcurrent'], 3);

      final restored = DownloadsController(
        storageDirectory: tempDir.path,
        downloadDirectory: '${tempDir.path}${Platform.pathSeparator}out',
        engineFactory: _testEngine,
      );
      await restored.initialize();
      expect(restored.proxy, 'http://127.0.0.1:3128');
      expect(restored.speedLimitBytesPerSecond, 128 * 1024);
      expect(restored.settings.maxConcurrent, 3);
      expect(restored.settings.schedule.window?.start, ClockTime(22, 0));
      await restored.shutdown();
      restored.dispose();
    });
  });

  group('DownloadsPage', () {
    late Directory tempDir;
    late DownloadsController controller;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_dl_page_');
      controller = DownloadsController(
        storageDirectory: tempDir.path,
        downloadDirectory: '${tempDir.path}${Platform.pathSeparator}out',
        engineFactory: _memoryTestEngine,
      );
      await controller.initialize();
    });

    tearDown(() async {
      controller.dispose();
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    testWidgets('shows empty state and adds a download from the dialog', (
      tester,
    ) async {
      await _pumpPage(tester, controller, settings);
      expect(find.text(tr('downloadsTitle')), findsOneWidget);
      expect(find.text(tr('downloadsEmptyActive')), findsOneWidget);

      await tester.tap(find.text(tr('downloadsAddDownload')));
      await _settle(tester);
      expect(find.text(tr('downloadsAddDownload')), findsWidgets);

      await tester.tap(find.widgetWithText(FilledButton, tr('add')));
      await _settle(tester);
      expect(find.text(tr('downloadsErrorInvalidUrl')), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, tr('downloadsUrl')),
        'https://example.com/files/app.apk',
      );
      await tester.enterText(
        find.widgetWithText(TextField, tr('downloadsFileName')),
        'renamed.apk',
      );
      await tester.tap(find.widgetWithText(FilledButton, tr('add')));
      await _settle(tester);

      expect(find.text(tr('downloadsAddDownload')), findsOneWidget);
      expect(find.text('renamed.apk'), findsOneWidget);
      expect(find.text(tr('downloadsStatusQueued')), findsOneWidget);
      expect(find.text(tr('downloadsEmptyActive')), findsNothing);
    });

    testWidgets('batch dialog keeps bad lines visible and adds good ones', (
      tester,
    ) async {
      await _pumpPage(tester, controller, settings);
      await tester.tap(find.text(tr('downloadsAddUrlList')));
      await _settle(tester);

      await tester.tap(find.widgetWithText(FilledButton, tr('add')));
      await _settle(tester);
      expect(find.text(tr('downloadsBatchEmpty')), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, tr('downloadsUrlList')),
        'https://example.com/good.bin\nftp://example.com/bad.bin',
      );
      await tester.tap(find.widgetWithText(FilledButton, tr('add')));
      await _settle(tester);

      expect(
        find.text(
          tr(
            'downloadsBatchLine',
            args: ['2', tr('downloadsErrorUnsupportedScheme')],
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(tr('downloadsBatchFailed', args: ['1'])),
        findsOneWidget,
      );
      expect(controller.tasks, hasLength(1));
      expect(
        controller.tasks.first.request.url,
        'https://example.com/good.bin',
      );

      await tester.tap(find.widgetWithText(TextButton, tr('close')));
      await _settle(tester);
      expect(find.text('good.bin'), findsOneWidget);
    });

    testWidgets('task cards expose status actions and filters', (tester) async {
      await tester.runAsync(() async {
        await controller.addLink('https://example.com/cancel-me.bin');
        final task = controller.tasks.first;
        await controller.cancel(task.id);
        await controller.addLink('https://example.com/queued.bin');
      });
      await _pumpPage(tester, controller, settings);

      expect(find.text(tr('downloadsEmptyActive')), findsNothing);
      expect(find.text('queued.bin'), findsOneWidget);
      expect(find.text(tr('downloadsStatusCanceled')), findsNothing);

      await tester.tap(find.text(tr('downloadsFilterDone')));
      await _settle(tester);
      expect(find.text('cancel-me.bin'), findsOneWidget);
      expect(find.text('queued.bin'), findsNothing);
      expect(find.text(tr('retry')), findsOneWidget);
      expect(find.text(tr('remove')), findsOneWidget);

      await tester.ensureVisible(find.text(tr('retry')));
      await tester.tap(find.text(tr('retry')));
      await _settle(tester);
      expect(controller.tasks, hasLength(2));
      expect(
        controller.tasks.where((t) => t.status == DownloadStatus.canceled),
        isEmpty,
      );
    });

    testWidgets('saves settings and shows validation errors', (tester) async {
      await _pumpPage(tester, controller, settings);

      await tester.enterText(
        find.widgetWithText(TextFormField, tr('downloadsSpeedLimit')),
        'abc',
      );
      await tester.ensureVisible(find.text(tr('save')));
      await tester.tap(find.text(tr('save')));
      await _settle(tester);
      expect(find.text(tr('downloadsInvalidSpeed')), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, tr('downloadsSpeedLimit')),
        '256',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, tr('downloadsConcurrency')),
        '0',
      );
      await tester.ensureVisible(find.text(tr('save')));
      await tester.tap(find.text(tr('save')));
      await _settle(tester);
      expect(find.text(tr('downloadsInvalidConcurrency')), findsOneWidget);
    });
  });
}
