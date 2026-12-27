import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';

enum NexusDesktopNavItem { feed, apps, add, refresh, settings }

class NexusDesktopNavigationRail extends StatelessWidget {
  const NexusDesktopNavigationRail({
    super.key,
    required this.selectedItem,
    required this.onSelected,
  });

  final NexusDesktopNavItem selectedItem;
  final ValueChanged<NexusDesktopNavItem> onSelected;

  @override
  Widget build(BuildContext context) {
    return NavigationRail(
      selectedIndex: selectedItem == NexusDesktopNavItem.feed ? 0 : 1,
      labelType: NavigationRailLabelType.all,
      onDestinationSelected: (index) =>
          onSelected(NexusDesktopNavItem.values[index]),
      destinations: [
        NavigationRailDestination(
          icon: const Icon(Icons.dynamic_feed),
          label: Text(tr('socialTitle')),
        ),
        NavigationRailDestination(
          icon: const Icon(Icons.apps_rounded),
          label: Text(tr('appsString')),
        ),
        NavigationRailDestination(
          icon: const Icon(Icons.add_rounded),
          label: Text(tr('add')),
        ),
        NavigationRailDestination(
          icon: const Icon(Icons.refresh_rounded),
          label: Text(tr('refresh')),
        ),
        NavigationRailDestination(
          icon: const Icon(Icons.settings_outlined),
          label: Text(tr('settings')),
        ),
      ],
    );
  }
}
