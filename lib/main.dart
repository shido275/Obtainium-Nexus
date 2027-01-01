import 'dart:async';
import 'dart:io' show exit;
import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/nexus/ipa/altstore_registry.dart';
import 'package:obtainium/nexus/platform/desktop_tray.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/platform/platform_services.dart';
import 'package:obtainium/nexus/platform/single_instance.dart';
import 'package:obtainium/nexus/sources/custom_source_registry.dart';
import 'package:obtainium/nexus/sources/custom_source_store.dart';
import 'package:obtainium/nexus/cloud/cloud_sync_provider.dart';
import 'package:obtainium/nexus/sync/sync_provider.dart';
import 'package:obtainium/pages/home.dart';
import 'package:obtainium/theme.dart';
import 'package:obtainium/utils/dynamic_color_utils.dart';
import 'package:provider/provider.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

List<MapEntry<Locale, String>> supportedLocales = const [
  MapEntry(Locale('en'), 'English'),
  MapEntry(Locale('bn'), 'বাংলা'),
  MapEntry(Locale('zh', 'Hant_TW'), '臺灣話'),
  MapEntry(Locale('zh'), '简体中文'),
  MapEntry(Locale('it'), 'Italiano'),
  MapEntry(Locale('ja'), '日本語'),
  MapEntry(Locale('hu'), 'Magyar'),
  MapEntry(Locale('de'), 'Deutsch'),
  MapEntry(Locale('el'), 'Ελληνικά'),
  MapEntry(Locale('fa'), 'فارسی'),
  MapEntry(Locale('fr'), 'Français'),
  MapEntry(Locale('es'), 'Español'),
  MapEntry(Locale('pl'), 'Polski'),
  MapEntry(Locale('ru'), 'Русский'),
  MapEntry(Locale('bs'), 'Bosanski'),
  MapEntry(Locale('pt', 'BR'), 'Brasileiro'),
  MapEntry(Locale('pt'), 'Português'),
  MapEntry(Locale('cs'), 'Česky'),
  MapEntry(Locale('sv'), 'Svenska'),
  MapEntry(Locale('nl'), 'Nederlands'),
  MapEntry(Locale('vi'), 'Tiếng Việt'),
  MapEntry(Locale('tr'), 'Türkçe'),
  MapEntry(Locale('uk'), 'Українська'),
  MapEntry(Locale('da'), 'Dansk'),
  MapEntry(Locale('en', 'EO'), 'Esperanto'),
  MapEntry(Locale('id'), 'Bahasa Indonesia'),
  MapEntry(Locale('ko'), '한국어'),
  MapEntry(Locale('ca'), 'Català'),
  MapEntry(Locale('ar'), 'العربية'),
  MapEntry(Locale('ml'), 'മലയാളം'),
  MapEntry(Locale('gl'), 'Galego'),
];
const fallbackLocale = Locale('en');
final Set<Locale> supportedLocaleSet = supportedLocales
    .map((e) => e.key)
    .toSet();
const localeDir = 'assets/translations';
bool isFdroidBuild = false;

const String _unexpectedErrorText = 'An unexpected error occurred.';
const String _closeText = 'Close';

/// Global navigator key, used to navigate from outside the widget tree
/// (e.g. tapping a notification).
final appNavigatorKey = GlobalKey<NavigatorState>();

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    WidgetsFlutterBinding.ensureInitialized();
    await AppLogger.init();
    try {
      AppLogger.info('WorkManager callback invoked (task: $taskName)');
      final taskId = 'wm_${DateTime.now().millisecondsSinceEpoch}';
      await bgUpdateCheck(taskId, inputData);
      AppLogger.info('WorkManager callback completed successfully');
      return true;
    } catch (e, stack) {
      AppLogger.error(
        e,
        stackTrace: stack,
        message: 'WorkManager callback crashed',
      );
      return false;
    }
  });
}

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLogger.init();
  PlatformServices.configureWorkManagerDispatcher(callbackDispatcher);

  if (NexusPlatform.isDesktop && args.contains('--bg-check')) {
    try {
      await bgUpdateCheck(
        'desktop_${DateTime.now().millisecondsSinceEpoch}',
        null,
      );
      exit(0);
    } catch (e, stack) {
      AppLogger.error(
        e,
        stackTrace: stack,
        message: 'Headless background check failed',
      );
      exit(1);
    }
  }

  PlatformDispatcher.instance.onError = (error, stack) {
    AppLogger.error(
      error,
      stackTrace: stack,
      message: 'Uncaught platform error',
    );
    return true;
  };

  // Exceptions thrown in UI handlers are reported to FlutterError.onError
  // rather than PlatformDispatcher.onError, so hook both into the log store.
  final prevFlutterErrorHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    prevFlutterErrorHandler?.call(details);
    AppLogger.error(
      details.exception,
      stackTrace: details.stack,
      message: 'Uncaught framework error',
    );
  };

  if (NexusPlatform.isDesktop) {
    final isPrimary = await SingleInstance.defaultInstance.ensurePrimary(args);
    if (!isPrimary) {
      exit(0);
    }
  }

  final settingsProvider = SettingsProvider();
  final sourceProvider = SourceProvider();
  final appsProvider = AppsProvider(settingsProvider: settingsProvider);
  final syncProvider = SyncProvider(
    settingsProvider: settingsProvider,
    appsProvider: appsProvider,
  );
  final cloudSyncProvider = CloudSyncProvider(
    settingsProvider: settingsProvider,
    appsProvider: appsProvider,
  );
  final np = NotificationsProvider();
  await np.initialize();

  await initializeDateFormatting();
  await EasyLocalization.ensureInitialized();

  try {
    final storageDir = await getAppStorageDir();
    final customSourceStore = CustomSourceStore(directory: storageDir);
    final storedSources = await customSourceStore.list();
    CustomSourceRegistry.instance.replaceAll(
      storedSources
          .where((source) => source.enabled)
          .map((source) => source.definition),
    );
    CustomSourceRegistry.instance.setIncludeInExports(
      customSourceStore.syncCustomSources,
    );
  } catch (e, stack) {
    AppLogger.error(
      e,
      stackTrace: stack,
      message: 'Failed to load custom sources',
    );
  }
  try {
    final prefs = await SharedPreferences.getInstance();
    AltStoreRegistry.instance.replaceAll(
      prefs.getStringList(altStoreSourcesPrefsKey) ?? const [],
    );
  } catch (e) {
    AppLogger.warn('Failed to load AltStore sources: $e');
  }

  ErrorWidget.builder = (details) {
    return const Directionality(
      textDirection: TextDirection.ltr,
      child: Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(AppSpacings.xxl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline, size: 64),
                SizedBox(height: 16),
                Text(_unexpectedErrorText),
                SizedBox(height: 16),
                FilledButton(
                  onPressed: SystemNavigator.pop,
                  child: Text(_closeText),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  };

  if (NexusPlatform.isAndroid) {
    final sdkInt = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    if (sdkInt >= 29) {
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          systemNavigationBarColor: Colors.transparent,
          statusBarColor: Colors.transparent,
          systemStatusBarContrastEnforced: false,
        ),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
  }

  await PlatformServices.backgroundScheduler.initialize();
  AppLogger.info('Background scheduler initialised');

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: appsProvider),
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProvider.value(value: syncProvider),
        ChangeNotifierProvider.value(value: cloudSyncProvider),
        Provider.value(value: np),
        Provider<SourceProvider>.value(value: sourceProvider),
      ],
      child: EasyLocalization(
        supportedLocales: supportedLocales.map((e) => e.key).toList(),
        path: localeDir,
        fallbackLocale: fallbackLocale,
        useOnlyLangCode: false,
        useFallbackTranslations: true,
        child: const Obtainium(),
      ),
    ),
  );
}

class Obtainium extends StatefulWidget {
  const Obtainium({super.key});

  @override
  State<Obtainium> createState() => _ObtainiumState();
}

class _ObtainiumState extends State<Obtainium> {
  var _firstRunHandled = false;
  var _launchByNotifChecked = false;
  Locale? _lastLocale;
  SettingsProvider? _settingsProvider;
  int? _lastSyncedUpdateInterval;

  Future<void> _syncWorkManager() async {
    final settingsProvider = _settingsProvider;
    if (settingsProvider == null) return;
    final updateInterval = settingsProvider.updateInterval;
    _lastSyncedUpdateInterval = updateInterval;
    await PlatformServices.backgroundScheduler.syncPeriodic(
      enabled: updateInterval > 0,
    );
  }

  Future<void> _syncDesktopTray() async {
    final settingsProvider = _settingsProvider;
    if (settingsProvider == null || !NexusPlatform.isDesktop) return;
    if (!settingsProvider.minimizeToTray) return;
    final available = await DesktopTray.instance.setEnabled(
      true,
      showLabel: tr('trayShowWindow'),
      quitLabel: tr('trayQuit'),
    );
    if (!available && settingsProvider.minimizeToTray) {
      settingsProvider.minimizeToTray = false;
      AppLogger.warn(
        'Minimize-to-tray was turned off because the system tray failed to load',
      );
    }
  }

  void _onSettingsChanged() {
    final settingsProvider = _settingsProvider;
    if (settingsProvider != null &&
        settingsProvider.updateInterval != _lastSyncedUpdateInterval) {
      unawaited(_syncWorkManager());
    }
  }

  void _handleFirstRun(
    SettingsProvider settings,
    AppsProvider apps,
    BuildContext context,
  ) {
    if (_firstRunHandled) return;
    _firstRunHandled = true;
    final isFirstRun = settings.checkAndFlipFirstRun();
    unawaited(
      settings.defaultLegacyVerifierUsersToAnyApp(
        isFirstRun: isFirstRun,
        legacyVerifierInstalled: () async =>
            await getInstalledInfo('dev.soupslurpr.appverifier') != null ||
            await getInstalledInfo('com.roundsalmon4.appverifier') != null,
      ),
    );
    if (isFirstRun) {
      AppLogger.info('This is the first ever run of Obtainium Nexus.');
      if (!settings.isTV) {
        unawaited(
          PlatformServices.systemIntegration.requestNotificationPermission(),
        );
      }
      if (!isFdroidBuild) {
        getInstalledInfo(obtainiumId)
            .then((value) {
              if (value?.versionName != null) {
                unawaited(
                  apps.saveApps([
                    App(
                      id: obtainiumId,
                      url: obtainiumUrl,
                      author: 'shido275',
                      name: 'Obtainium Nexus',
                      installedVersion: value!.versionName,
                      latestVersion: value.versionName!,
                      apkUrls: [],
                      preferredApkIndex: 0,
                      additionalSettings: {
                        installedVersionMatchSetting:
                            InstalledVersionMatch.name.name,
                        'versionDetection': true,
                        'apkFilterRegEx': 'fdroid',
                        'invertAPKFilter': true,
                      },
                      lastUpdateCheck: null,
                      pinned: false,
                    ),
                  ], onlyIfExists: false),
                );
              }
            })
            .catchError((err, stack) {
              AppLogger.error(
                err,
                stackTrace: stack,
                message: 'Failed to add Obtainium Nexus on first run',
              );
            });
      }
    }
    final currentLang = context.locale.languageCode;
    final deviceLang = context.deviceLocale.languageCode;
    if (!supportedLocaleSet.contains(context.locale) ||
        (settings.forcedLocale == null && deviceLang != currentLang)) {
      settings.resetLocaleSafe(context);
    } else if (settings.forcedLocale != null) {
      context.setLocale(settings.forcedLocale!);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final settingsProvider = context.read<SettingsProvider>();
      await settingsProvider.initializeSettings();
      if (!mounted) return;
      _settingsProvider = settingsProvider;
      if (settingsProvider.isTV) {
        // TV remotes are the primary input, so focus highlights must always be
        // painted. The default automatic strategy can get stuck in "touch"
        // mode and leave the user with no visible focus position at all.
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
      }
      settingsProvider.addListener(_onSettingsChanged);
      final appsProvider = context.read<AppsProvider>();
      final notifs = context.read<NotificationsProvider>();

      unawaited(_syncWorkManager());
      unawaited(_syncDesktopTray());
      _handleFirstRun(settingsProvider, appsProvider, context);

      if (!_launchByNotifChecked) {
        _launchByNotifChecked = true;
        unawaited(notifs.checkLaunchByNotif());
      }
    });
  }

  @override
  void dispose() {
    _settingsProvider?.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themeColor = context.select<SettingsProvider, Color>(
      (p) => p.themeColor,
    );
    final colourSchemeMode = context.select<SettingsProvider, ColourSchemeMode>(
      (p) => p.colourSchemeMode,
    );
    final useBlackTheme = context.select<SettingsProvider, bool>(
      (p) => p.useBlackTheme,
    );
    final themeSetting = context.select<SettingsProvider, ThemeSettings>(
      (p) => p.theme,
    );
    final appFont = context.select<SettingsProvider, AppFont>((p) => p.appFont);
    final isTV = context.select<SettingsProvider, bool>((p) => p.isTV);

    return ObtainiumDynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        final schemes = buildAppColourSchemes(
          mode: colourSchemeMode,
          seedColor: themeColor,
          useBlackTheme: useBlackTheme,
          lightDynamic: lightDynamic,
          darkDynamic: darkDynamic,
        );
        final lightColorScheme = schemes.light;
        final darkColorScheme = schemes.dark;

        if (appFont == AppFont.detectedSystem && NexusPlatform.isAndroid) {
          unawaited(PlatformServices.systemIntegration.loadSystemFont());
        }
        final fontFamily = switch (appFont) {
          AppFont.montserrat => 'Montserrat',
          AppFont.detectedSystem =>
            NexusPlatform.isAndroid ? 'SystemFont' : null,
          AppFont.flutterDefault => null,
        };

        return MaterialApp(
          title: 'Obtainium Nexus',
          navigatorKey: appNavigatorKey,
          localizationsDelegates: [
            ...context.localizationDelegates,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          debugShowCheckedModeBanner: false,
          theme: buildObtainiumTheme(
            themeSetting == ThemeSettings.dark
                ? darkColorScheme
                : lightColorScheme,
            fontFamily,
            isTV: isTV,
          ),
          darkTheme: buildObtainiumTheme(
            themeSetting == ThemeSettings.light
                ? lightColorScheme
                : darkColorScheme,
            fontFamily,
            isTV: isTV,
          ),
          home: const HomePage(),
          builder: (context, child) {
            if (context.locale != _lastLocale) {
              _lastLocale = context.locale;
              setAppLocale(context.locale);
            }
            final content = Shortcuts(
              shortcuts: <LogicalKeySet, Intent>{
                LogicalKeySet(LogicalKeyboardKey.select):
                    const ActivateIntent(),
              },
              child: child ?? const SizedBox.shrink(),
            );
            // Geometric D-pad navigation, tuned for TV's two-pane layout and
            // remote-control usage. Left on the default reading-order policy
            // for touch devices.
            return isTV
                ? FocusTraversalGroup(
                    policy: WidgetOrderTraversalPolicy(),
                    child: content,
                  )
                : content;
          },
        );
      },
    );
  }
}
