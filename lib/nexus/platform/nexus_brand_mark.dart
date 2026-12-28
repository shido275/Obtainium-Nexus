import 'package:material_ui/material_ui.dart';
import 'package:obtainium/theme.dart';

class NexusBrandMark extends StatelessWidget {
  const NexusBrandMark({super.key, this.size = 42});

  final double size;

  @override
  Widget build(BuildContext context) {
    final radius = size * 0.28;
    final ringSize = size * 0.68;
    final nodeSize = size * 0.085;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: NexusGradients.brandTile,
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF6D28D9).withValues(alpha: 0.32),
              blurRadius: size * 0.38,
              offset: Offset(0, size * 0.14),
            ),
          ],
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Center(
              child: Container(
                width: ringSize,
                height: ringSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.22),
                    width: size * 0.035,
                  ),
                ),
              ),
            ),
            Center(
              child: Transform.rotate(
                angle: -0.5,
                child: Icon(
                  Icons.download_rounded,
                  color: Colors.white,
                  size: size * 0.46,
                ),
              ),
            ),
            Positioned(
              right: size * 0.19,
              top: size * 0.2,
              child: Container(
                width: nodeSize,
                height: nodeSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.95),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
