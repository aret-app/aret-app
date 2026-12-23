import 'package:aret/features/watch/companion.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Peer extends WatchState {
  @override
  Map<Object?, Object?> build() => const {};
  void update({bool paused = false, bool connected = true}) {
    state = {
      'watch': true,
      'reachable': connected,
      'paused': paused,
      'seconds': 600,
      'metres': 550,
      'rev': paused ? 2 : 1,
      'id': 'fixture',
      'route': 'Fixture route with long title',
    };
  }
}

void main() {
  testWidgets('Only owner frames confirm a command and offline disables stop', (tester) async {
    const channel = MethodChannel('app.aret/watch');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final peer = _Peer();
    await tester.binding.setSurfaceSize(const Size(320, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [watchStateProvider.overrideWith(() => peer)],
        child: MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: const WatchStrip(child: TextField()),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'draft');
    peer.update();
    await tester.pump();
    expect(find.text('draft'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.pause));
    await tester.pump();
    expect(calls.single.arguments, {'id': 'fixture', 'rev': 1, 'cmd': 'pause'});
    expect(find.byIcon(Icons.pause), findsOneWidget);
    peer.update(paused: true);
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await tester.tap(find.byIcon(Icons.stop));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    peer.update(paused: true, connected: false);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.stop));
    expect(calls, hasLength(1));
    expect(tester.takeException(), isNull);
  });
}
