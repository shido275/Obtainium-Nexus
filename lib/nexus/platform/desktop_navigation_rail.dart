import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/platform/nexus_brand_mark.dart';
import 'package:obtainium/theme.dart';

enum NexusDesktopNavItem { feed, apps, add, refresh, settings }

class NexusDesktopNavigationRail extends StatelessWidget {
  const NexusDesktopNavigationRail({
    super.key,
    required this.selectedItem,
    required this.onSelected,
  });

  final NexusDesktopNavItem selectedItem;
  final ValueChanged<NexusDesktopNavItem> onSelected;

  static const double width = 236;

  Widget _item(BuildContext context, NexusDesktopNavItem item) {
    final label = switch (item) {
      NexusDesktopNavItem.feed => tr('socialTitle'),
      NexusDesktopNavItem.apps => tr('appsString'),
      NexusDesktopNavItem.add => tr('add'),
      NexusDesktopNavItem.refresh => tr('refresh'),
      NexusDesktopNavItem.settings => tr('settings'),
    };
    return _NexusSidebarItem(
      item: item,
      label: label,
      selected: selectedItem == item,
      onTap: () => onSelected(item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        border: Border(right: BorderSide(color: nexusHairline(cs))),
      ),
      child: ClipRect(
        child: Stack(
          children: [
            Positioned(
              left: -72,
              bottom: -64,
              child: ExcludeSemantics(
                child: Container(
                  width: 200,
                  height: 200,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: cs.primary.withValues(alpha: 0.08),
                      width: 28,
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              right: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                    child: Semantics(
                      header: true,
                      label: 'Obtainium Nexus',
                      excludeSemantics: true,
                      child: Row(
                        children: [
                          const NexusBrandMark(size: 42),
                          const SizedBox(width: AppSpacings.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Obtainium',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    height: 1.1,
                                  ),
                                ),
                                Text(
                                  'NEXUS',
                                  style: textTheme.labelSmall?.copyWith(
                                    color: cs.primary,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 2.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: nexusHairline(cs),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                      children: [
                        for (final item in NexusDesktopNavItem.values)
                          if (item != NexusDesktopNavItem.settings)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: _item(context, item),
                            ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Divider(
                          height: 17,
                          thickness: 1,
                          indent: 4,
                          endIndent: 4,
                          color: nexusHairline(cs),
                        ),
                        _item(context, NexusDesktopNavItem.settings),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NexusSidebarItem extends StatelessWidget {
  const _NexusSidebarItem({
    required this.item,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final NexusDesktopNavItem item;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  IconData get _icon => switch (item) {
    NexusDesktopNavItem.feed => Icons.dynamic_feed_rounded,
    NexusDesktopNavItem.apps => Icons.apps_rounded,
    NexusDesktopNavItem.add => Icons.add_rounded,
    NexusDesktopNavItem.refresh => Icons.refresh_rounded,
    NexusDesktopNavItem.settings => Icons.settings_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final foreground = selected
        ? NexusGradients.onOrbit(cs)
        : cs.onSurfaceVariant;
    return Semantics(
      key: ValueKey('nexusDesktopNav-${item.name}'),
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: AnimatedContainer(
        key: selected ? ValueKey('nexusDesktopNavSelected-${item.name}') : null,
        duration: ExpressiveMotion.short,
        curve: ExpressiveMotion.emphasized,
        decoration: BoxDecoration(
          gradient: selected ? NexusGradients.orbit(cs) : null,
          borderRadius: BorderRadius.circular(AppRadii.medium),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: cs.primary.withValues(alpha: 0.24),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.medium),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            hoverColor: selected
                ? foreground.withValues(alpha: 0.10)
                : cs.primary.withValues(alpha: 0.06),
            splashColor: selected
                ? foreground.withValues(alpha: 0.14)
                : cs.primary.withValues(alpha: 0.12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(_icon, size: 20, color: foreground),
                  const SizedBox(width: AppSpacings.md),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelLarge?.copyWith(
                        color: foreground,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                    ),
                  ),
                  if (selected)
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: foreground.withValues(alpha: 0.85),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
