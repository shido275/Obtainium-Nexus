import 'package:material_ui/material_ui.dart';
import 'package:obtainium/theme.dart';

class NexusDualFabBar extends StatelessWidget {
  const NexusDualFabBar({super.key, required this.start, required this.end});

  final Widget start;
  final Widget end;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacings.lg),
        child: Row(children: [start, const Spacer(), end]),
      ),
    );
  }
}
