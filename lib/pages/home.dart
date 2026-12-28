import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/dcl_warning_dialog.dart';
import 'package:obtainium/components/generated_form_renderer.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/nexus/platform/desktop_navigation_rail.dart';
import 'package:obtainium/nexus/platform/dual_fab_bar.dart';
import 'package:obtainium/nexus/platform/desktop_tray.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/platform/single_instance.dart';
import 'package:obtainium/nexus/sources/custom_source_registry.dart';
import 'package:obtainium/nexus/sources/custom_source_store.dart';
import 'package:obtainium/nexus/cloud/cloud_sync_provider.dart';
import 'package:obtainium/nexus/social/social_feed_page.dart';
import 'package:obtainium/pages/app.dart';
import 'package:obtainium/pages/apps.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:obtainium/utils/nav_helper.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final SourceProvider sourceProvider;
  late final SettingsProvider settingsProvider;
  late final AppsProvider appsProvider;

  late AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  StreamSubscription<String>? _commandSubscription;
  Future<void> Function(Uri uri)? _interpretLink;

  bool _providersInitialized = false;

  final GlobalKey<AppsPageState> appsPageKey = GlobalKey<AppsPageState>();
  final GlobalKey<SocialFeedPageState> socialFeedPageKey =
      GlobalKey<SocialFeedPageState>();
  bool _showSocialFeed = false;
  bool _socialFeedOpened = false;
  String? selectedAppId;
  bool appsSelecting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_providersInitialized) {
      sourceProvider = context.read<SourceProvider>();
      settingsProvider = context.read<SettingsProvider>();
      appsProvider = context.read<AppsProvider>();
      _providersInitialized = true;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        unawaited(context.read<CloudSyncProvider>().initialize());
      } on ProviderNotFoundException {
        AppLogger.warn('Cloud sync provider is not available');
      }
      await showWelcomeDialogs();
      if (!mounted) return;
      unawaited(initDeepLinks());
      if (NexusPlatform.isDesktop) {
        _commandSubscription = SingleInstance.defaultInstance.commands.listen((
          message,
        ) {
          unawaited(DesktopTray.instance.showWindow());
          for (final part in message.split('\n')) {
            final uri = Uri.tryParse(part.trim());
            if (uri == null) continue;
            if (uri.scheme == 'obtainiumnexus' || uri.scheme == 'obtainium') {
              unawaited(_interpretLink?.call(uri) ?? Future.value());
            }
          }
        });
      }
    });
  }

  void selectApp(String appId) {
    setState(() {
      selectedAppId = appId;
      _showSocialFeed = false;
    });
  }

  void clearSelectedApp() {
    selectedAppId = null;
    setState(() {});
  }

  void setAppsSelecting(bool has) {
    appsSelecting = has;
    setState(() {});
  }

  Future<bool> waitUntil(
    bool Function() condition, {
    Duration interval = const Duration(milliseconds: 50),
    int maxAttempts = 100,
  }) async {
    var attempts = 0;
    while (!condition()) {
      if (++attempts > maxAttempts) return false;
      await Future.delayed(interval);
    }
    return true;
  }

  void pushAddApp({String? initialUrl}) {
    NavHelper.pushAddAppPage(context, initialUrl: initialUrl);
  }

  void pushSettings() {
    NavHelper.pushSettingsPage(context);
  }

  Future<void> showWelcomeDialogs() async {
    final sp = settingsProvider;
    await sp.initializeSettings();
    if (!mounted) return;
    if (!sp.welcomeShown) {
      await _showAcknowledgedDialog(
        isAcknowledged: () => sp.welcomeShown,
        markAcknowledged: () => sp.welcomeShown = true,
        title: Text(tr('welcome')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacings.sectionGap,
          children: [
            Text(tr('documentationLinksNote')),
            const LinkText(
              text:
                  'https://github.com/shido275/Obtainium-Nexus/blob/main/README.md',
              url:
                  'https://github.com/shido275/Obtainium-Nexus/blob/main/README.md',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      );
    }
    if (!mounted) return;
    if (!sp.googleVerificationWarningShown) {
      await _showAcknowledgedDialog(
        isAcknowledged: () => sp.googleVerificationWarningShown,
        markAcknowledged: () => sp.googleVerificationWarningShown = true,
        title: Text(tr('note')),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacings.sectionGap,
          children: [
            Text(tr('googleVerificationWarningP1')),
            LinkText(
              text: tr('googleVerificationWarningP2'),
              url: 'https://keepandroidopen.org/',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(tr('googleVerificationWarningP3')),
          ],
        ),
      );
    }
    if (!mounted) return;
    if (sp.memoryDclRestricted &&
        sp.useAndroidCertStore &&
        !sp.dclWarningShown) {
      await showDialog(
        context: context,
        builder: (_) => DclWarningDialog(
          autofocus: sp.isTV,
          onOpenSettings: () => unawaited(openAppSettings()),
        ),
      );
      if (!sp.dclWarningShown) sp.dclWarningShown = true;
    }
  }

  /// Shows a single-OK dialog and marks it as acknowledged even when it is
  /// dismissed via the barrier or back button, so it doesn't reappear on every
  /// launch.
  Future<void> _showAcknowledgedDialog({
    required bool Function() isAcknowledged,
    required VoidCallback markAcknowledged,
    required Widget title,
    required Widget content,
    bool scrollable = false,
  }) async {
    await showDialog(
      context: context,
      builder: (BuildContext ctx) {
        return AlertDialog(
          title: title,
          scrollable: scrollable,
          content: content,
          actions: [
            FilledButton.tonal(
              autofocus: settingsProvider.isTV,
              onPressed: () {
                Navigator.of(context).pop(null);
              },
              child: Text(tr('ok')),
            ),
          ],
        );
      },
    );
    if (!isAcknowledged()) markAcknowledged();
  }

  Future<void> initDeepLinks() async {
    _appLinks = AppLinks();

    Future<void> goToAddApp(String data) async {
      if (context.mounted) pushAddApp(initialUrl: data);
    }

    Future<void> goToExistingApp(String appId) async {
      if (_showSocialFeed && mounted) {
        setState(() {
          _showSocialFeed = false;
        });
      }
      await waitUntil(
        () => appsPageKey.currentState != null,
        interval: const Duration(milliseconds: 100),
        maxAttempts: 50,
      );
      appsPageKey.currentState?.openAppById(appId);
    }

    Future<void> interpretLink(Uri uri) async {
      if (NexusPlatform.isDesktop) {
        unawaited(DesktopTray.instance.showWindow());
      }
      final action = uri.host;
      final data =
          uri.queryParameters['url'] ??
          (uri.path.length > 1
              ? Uri.decodeComponent(uri.path.substring(1))
              : '');
      try {
        if (action == 'add') {
          final AppsProvider ap = appsProvider;
          await waitUntil(
            () => !ap.loadingApps,
            interval: const Duration(milliseconds: 10),
            maxAttempts: 500,
          );

          String? standardizedUrl;
          try {
            standardizedUrl = sourceProvider
                .getSource(data)
                .standardizeUrl(data);
          } catch (_) {
            standardizedUrl = null;
          }

          final AppInMemory? existingApp = ap.apps.values
              .where(
                (AppInMemory a) =>
                    a.app.url == standardizedUrl || a.app.url == data,
              )
              .firstOrNull;

          if (existingApp != null) {
            await goToExistingApp(existingApp.app.id);
          } else {
            await goToAddApp(data);
          }
        } else if (action == 'app' || action == 'apps') {
          if (!context.mounted) return;
          final ap = appsProvider;
          await waitUntil(
            () => !ap.loadingApps,
            interval: const Duration(milliseconds: 10),
            maxAttempts: 500,
          );
          dynamic parsedData;
          try {
            parsedData = jsonDecode(data);
          } catch (e) {
            AppLogger.error(e, message: 'Failed to decode deep-link JSON');
            throw ObtainiumError(tr('invalidInput'));
          }
          final importPayload = jsonEncode(<String, dynamic>{
            'apps': action == 'app' ? <dynamic>[parsedData] : parsedData,
          });
          final conflictCount = ap
              .appIdsInImportJSON(importPayload)
              .where((id) => ap.apps.containsKey(id))
              .length;
          if (!mounted) return;
          if (await showDialog(
                context: context,
                builder: (BuildContext ctx) {
                  return GeneratedFormModal(
                    title: tr(
                      'importX',
                      args: [
                        (action == 'app' ? tr('app') : tr('appsString'))
                            .toLowerCase(),
                      ],
                    ),
                    items: const [],
                    additionalWidgets: [
                      if (conflictCount > 0)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            tr(
                              'importOverwriteWarning',
                              args: [conflictCount.toString()],
                            ),
                            style: TextStyle(
                              color: Theme.of(ctx).colorScheme.error,
                            ),
                          ),
                        ),
                      ExpansionTile(
                        title: Text(tr('rawJson')),
                        children: [
                          Text(
                            data,
                            style: const TextStyle(fontFamily: 'monospace'),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ) !=
              null) {
            if (!context.mounted) return;
            final result = await ap.import(importPayload);
            if (mounted) {
              showMessage(
                tr(
                  'importedX',
                  args: [plural('apps', result.key.length).toLowerCase()],
                ),
                context,
              );
            }
          }
        } else if (action == 'open') {
          final targetId = uri.queryParameters['id'];
          final AppsProvider ap = appsProvider;
          await waitUntil(
            () => !ap.loadingApps,
            interval: const Duration(milliseconds: 10),
            maxAttempts: 500,
          );
          if (targetId == null || !ap.apps.containsKey(targetId)) {
            throw ObtainiumError(tr('appNotFound'));
          }
          await goToExistingApp(targetId);
        } else if (action == 'refresh') {
          final targetId = uri.queryParameters['id'];
          await appsProvider.checkUpdates(
            forceAll: targetId == null,
            specificIds: targetId != null ? [targetId] : null,
          );
        } else if (action == 'custom-source' || action == 'customsource') {
          final store = CustomSourceStore(directory: await getAppStorageDir());
          final imported = await store.importFromDeepLink(uri.toString());
          final sources = await store.list();
          CustomSourceRegistry.instance.replaceAll(
            sources
                .where((source) => source.enabled)
                .map((source) => source.definition),
          );
          if (mounted) {
            showMessage(
              tr('customSourceImported', args: [imported.length.toString()]),
              context,
            );
          }
        } else {
          throw ObtainiumError(tr('unknown'));
        }
      } catch (e) {
        if (mounted) {
          showError(e, context);
        }
      }
    }

    _interpretLink = interpretLink;
    final initialLink = await _appLinks.getInitialLink();
    if (initialLink != null) {
      await interpretLink(initialLink);
    }

    if (!mounted) return;
    var dedupeInitial = initialLink != null;
    _linkSubscription = _appLinks.uriLinkStream.listen((uri) async {
      if (dedupeInitial) {
        dedupeInitial = false;
        if (uri == initialLink) {
          return;
        }
      }
      await interpretLink(uri);
    });
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    _commandSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settingsProvider = context.watch<SettingsProvider>();
    final isTV = context.select<SettingsProvider, bool>((p) => p.isTV);
    final cs = Theme.of(context).colorScheme;

    final layoutWidth = MediaQuery.sizeOf(context).width;
    final useLargeScreen = isTV || layoutWidth >= 840;
    final useTwoPane = useLargeScreen && !settingsProvider.alwaysUsePhoneLayout;
    final showDesktopRail =
        NexusPlatform.isDesktop &&
        layoutWidth >= 1080 &&
        !settingsProvider.isTV;

    final detailPane =
        selectedAppId != null &&
            context.select<AppsProvider, bool>(
              (p) => p.apps.containsKey(selectedAppId),
            )
        ? AppPage(
            key: ValueKey(selectedAppId),
            appId: selectedAppId!,
            onClose: () => clearSelectedApp(),
          )
        : EmptyState(
            icon: Icons.touch_app_outlined,
            message: tr('selectAppForDetails'),
          );

    final appsPage = AppsPage(
      key: appsPageKey,
      onAppSelected: useTwoPane ? selectApp : null,
      selectedAppId: selectedAppId,
      onSelectionChanged: setAppsSelecting,
    );

    void onAddPressed() {
      settingsProvider.selectionClick();
      pushAddApp();
    }

    void onRefreshPressed() {
      settingsProvider.selectionClick();
      if (_showSocialFeed) {
        final feedState = socialFeedPageKey.currentState;
        if (feedState != null) unawaited(feedState.refresh());
      } else {
        appsPageKey.currentState?.refreshIndicatorKey.currentState?.show();
      }
    }

    void onSearchPressed() {
      if (_showSocialFeed) return;
      appsPageKey.currentState?.searchFocusNode.requestFocus();
    }

    void onActionsPressed() {
      settingsProvider.selectionClick();
      appsPageKey.currentState?.showSelectedAppActions();
    }

    void onFeedPressed() {
      settingsProvider.selectionClick();
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        _showSocialFeed = true;
        _socialFeedOpened = true;
        selectedAppId = null;
      });
    }

    void onAppsPressed() {
      settingsProvider.selectionClick();
      setState(() {
        _showSocialFeed = false;
        selectedAppId = null;
      });
    }

    void onDesktopNavSelected(NexusDesktopNavItem item) {
      switch (item) {
        case NexusDesktopNavItem.feed:
          onFeedPressed();
        case NexusDesktopNavItem.apps:
          onAppsPressed();
        case NexusDesktopNavItem.add:
          onAddPressed();
        case NexusDesktopNavItem.refresh:
          onRefreshPressed();
        case NexusDesktopNavItem.settings:
          pushSettings();
      }
    }

    // Use the same extended (icon + label) FABs on every layout, so the
    // tablet/two-pane UI matches mobile.
    final fabShape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(AppRadii.fab),
    );
    final actionsFab = TvFocusRing(
      borderRadius: AppRadii.fab,
      shape: fabShape,
      child: FloatingActionButton.extended(
        heroTag: null,
        onPressed: onActionsPressed,
        tooltip: plural('action', 2),
        icon: const Icon(Icons.more_vert),
        label: Text(plural('action', 2)),
      ),
    );
    final createFabExtended = FloatingActionButton.extended(
      heroTag: null,
      onPressed: onAddPressed,
      tooltip: tr('addApp'),
      icon: const Icon(Icons.add_rounded),
      label: Text(tr('add')),
      backgroundColor: cs.primary,
      foregroundColor: cs.onPrimary,
      shape: fabShape,
    );
    final feedFabExtended = FloatingActionButton.extended(
      heroTag: null,
      onPressed: onFeedPressed,
      tooltip: tr('socialTitle'),
      icon: const Icon(Icons.dynamic_feed_rounded),
      label: Text(tr('socialTitle')),
      backgroundColor: cs.surfaceContainerHigh,
      foregroundColor: cs.primary,
      elevation: 2,
      highlightElevation: 4,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(AppRadii.fab),
        side: BorderSide(color: nexusHairline(cs)),
      ),
    );

    final loadingApps = context.select<AppsProvider, bool>(
      (p) => p.loadingApps,
    );

    // On TV the add-app and actions affordances live in the list itself (a
    // FAB would overlap the tiles and is awkward to reach with a remote).
    final showDualFab =
        !isTV &&
        !appsSelecting &&
        !loadingApps &&
        !showDesktopRail &&
        !_showSocialFeed;
    final Widget? fab = isTV
        ? null
        : appsSelecting
        ? actionsFab
        : (loadingApps
              ? null
              : (showDualFab
                    ? NexusDualFabBar(
                        start: feedFabExtended,
                        end: createFabExtended,
                      )
                    : createFabExtended));
    final fabLocation = showDualFab
        ? FloatingActionButtonLocation.centerFloat
        : null;

    final Widget content;
    if (useTwoPane) {
      // Host the FAB in a nested Scaffold around the first pane so it aligns
      // with the app list instead of floating over the detail pane.
      // TVs give the list the larger share: it is the primary navigation
      // surface and the detail pane only ever shows one app.
      content = Row(
        children: [
          Expanded(
            flex: isTV ? 3 : 2,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: appsPage,
              floatingActionButton: fab,
              floatingActionButtonLocation: fabLocation,
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(flex: isTV ? 2 : 3, child: detailPane),
        ],
      );
    } else {
      content = appsPage;
    }

    Widget body = useTwoPane
        ? content
        : Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: content,
            ),
          );
    if (_socialFeedOpened) {
      final appsBody = body;
      body = IndexedStack(
        index: _showSocialFeed ? 0 : 1,
        sizing: StackFit.expand,
        children: [
          SocialFeedPage(
            key: socialFeedPageKey,
            onBack: showDesktopRail ? null : onAppsPressed,
          ),
          appsBody,
        ],
      );
    }
    if (showDesktopRail) {
      body = Row(
        children: [
          NexusDesktopNavigationRail(
            selectedItem: _showSocialFeed
                ? NexusDesktopNavItem.feed
                : NexusDesktopNavItem.apps,
            onSelected: onDesktopNavSelected,
          ),
          Expanded(child: body),
        ],
      );
    }

    final desktopShortcuts = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.keyN, control: true):
          onAddPressed,
      const SingleActivator(LogicalKeyboardKey.keyN, meta: true): onAddPressed,
      const SingleActivator(LogicalKeyboardKey.comma, control: true):
          pushSettings,
      const SingleActivator(LogicalKeyboardKey.comma, meta: true): pushSettings,
      const SingleActivator(LogicalKeyboardKey.keyR, control: true):
          onRefreshPressed,
      const SingleActivator(LogicalKeyboardKey.keyR, meta: true):
          onRefreshPressed,
      const SingleActivator(LogicalKeyboardKey.keyF, control: true):
          onSearchPressed,
      const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
          onSearchPressed,
    };

    final page = PopScope(
      canPop: selectedAppId == null && !_showSocialFeed,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // The first BACK while editing dismisses the keyboard only.
        if (isEditingTextField()) return;
        if (_showSocialFeed) {
          setState(() {
            _showSocialFeed = false;
          });
          return;
        }
        clearSelectedApp();
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: body,
        floatingActionButton: (useTwoPane || _showSocialFeed) ? null : fab,
        floatingActionButtonLocation: (useTwoPane || _showSocialFeed)
            ? null
            : fabLocation,
      ),
    );
    if (!NexusPlatform.isDesktop) return page;
    return CallbackShortcuts(
      bindings: desktopShortcuts,
      child: Focus(autofocus: true, child: page),
    );
  }
}
