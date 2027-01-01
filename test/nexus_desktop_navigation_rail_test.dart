import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/platform/desktop_navigation_rail.dart';
import 'package:obtainium/nexus/platform/nexus_brand_mark.dart';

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

  Future<void> pumpRail(
    WidgetTester tester, {
    required NexusDesktopNavItem selectedItem,
    required ValueChanged<NexusDesktopNavItem> onSelected,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              NexusDesktopNavigationRail(
                selectedItem: selectedItem,
                onSelected: onSelected,
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('shows the brand, feed first, and keeps the requested order', (
    tester,
  ) async {
    final selected = <NexusDesktopNavItem>[];
    await pumpRail(
      tester,
      selectedItem: NexusDesktopNavItem.apps,
      onSelected: selected.add,
    );

    expect(find.byType(NexusBrandMark), findsOneWidget);
    expect(find.text('Obtainium'), findsOneWidget);
    expect(find.text('NEXUS'), findsOneWidget);

    const labels = ['Social feed', 'Apps', 'Add', 'Refresh', 'Settings'];
    final topPositions = [
      for (final label in labels) tester.getTopLeft(find.text(label)).dy,
    ];
    for (var i = 1; i < topPositions.length; i++) {
      expect(topPositions[i], greaterThan(topPositions[i - 1]));
    }

    for (final label in labels) {
      await tester.tap(find.text(label));
      await tester.pump();
    }

    expect(selected, [
      NexusDesktopNavItem.feed,
      NexusDesktopNavItem.apps,
      NexusDesktopNavItem.add,
      NexusDesktopNavItem.refresh,
      NexusDesktopNavItem.settings,
    ]);
  });

  testWidgets('highlights the selected item', (tester) async {
    await pumpRail(
      tester,
      selectedItem: NexusDesktopNavItem.feed,
      onSelected: (_) {},
    );
    expect(
      find.byKey(const ValueKey('nexusDesktopNavSelected-feed')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('nexusDesktopNavSelected-apps')),
      findsNothing,
    );

    await pumpRail(
      tester,
      selectedItem: NexusDesktopNavItem.apps,
      onSelected: (_) {},
    );
    expect(
      find.byKey(const ValueKey('nexusDesktopNavSelected-apps')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('nexusDesktopNavSelected-feed')),
      findsNothing,
    );
  });
}
