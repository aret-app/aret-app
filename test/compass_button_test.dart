import 'package:aret/features/map/compass_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('shown only while the map is rotated; a tap asks for north up', (tester) async {
    final bearing = ValueNotifier<double>(0);
    addTearDown(bearing.dispose);
    var northUp = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CompassButton(bearing: bearing, onNorthUp: () => northUp++),
        ),
      ),
    );
    expect(find.byType(IconButton), findsNothing, reason: 'north up: nothing to show');

    bearing.value = 42;
    await tester.pump();
    expect(find.byTooltip('North up'), findsOneWidget);
    await tester.tap(find.byType(IconButton));
    expect(northUp, 1);

    bearing.value = 359.8;
    await tester.pump();
    expect(find.byType(IconButton), findsNothing, reason: 'just west of north is north');
  });
}
