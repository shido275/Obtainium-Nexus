import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/platform/desktop_navigation_rail.dart';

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
          body: NexusDesktopNavigationRail(
            selectedItem: selectedItem,
            onSelected: onSelected,
          ),
        ),
      ),
    );
  }

  testWidgets('shows the social feed first and keeps the requested order', (
    tester,
  ) async {
    final selected = <NexusDesktopNavItem>[];
    await pumpRail(
      tester,
      selectedItem: NexusDesktopNavItem.apps,
      onSelected: selected.add,
    );

    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.destinations, hasLength(5));
    expect(rail.selectedIndex, 1);
    expect(
      rail.destinations
          .cast<NavigationRailDestination>()
          .map((destination) => (destination.label as Text).data)
          .toList(),
      ['Social feed', 'Apps', 'Add', 'Refresh', 'Settings'],
    );

    for (final label in ['Social feed', 'Apps', 'Add', 'Refresh', 'Settings']) {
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

  testWidgets('highlights the social feed item when it is selected', (
    tester,
  ) async {
    await pumpRail(
      tester,
      selectedItem: NexusDesktopNavItem.feed,
      onSelected: (_) {},
    );

    final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
    expect(rail.selectedIndex, 0);
  });
}
