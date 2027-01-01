import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/platform/dual_fab_bar.dart';

void main() {
  testWidgets('places two FABs in the bottom corners and keeps both actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var feedTaps = 0;
    var addTaps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const SizedBox.expand(),
          floatingActionButtonLocation:
              FloatingActionButtonLocation.centerFloat,
          floatingActionButton: NexusDualFabBar(
            start: FloatingActionButton.extended(
              heroTag: null,
              onPressed: () => feedTaps++,
              tooltip: 'Social feed',
              icon: const Icon(Icons.dynamic_feed),
              label: const Text('Social feed'),
            ),
            end: FloatingActionButton.extended(
              heroTag: null,
              onPressed: () => addTaps++,
              tooltip: 'Add app',
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final fabs = find.byType(FloatingActionButton);
    expect(fabs, findsNWidgets(2));
    final feedRect = tester.getRect(fabs.at(0));
    final addRect = tester.getRect(fabs.at(1));
    expect(feedRect.left, closeTo(16, 0.01));
    expect(addRect.right, closeTo(384, 0.01));
    expect(feedRect.center.dy, closeTo(addRect.center.dy, 0.01));
    expect(tester.takeException(), isNull);

    await tester.tap(fabs.at(0));
    await tester.tap(fabs.at(1));
    expect(feedTaps, 1);
    expect(addTaps, 1);
  });
}
