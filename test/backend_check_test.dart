import 'package:aret/app/app.dart';
import 'package:aret/app/backend_check.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/account/account.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';
import 'support/fake_kratos.dart';

void main() {
  test('says what to do, depending on the device and the address', () {
    expect(isLoopback('http://127.0.0.1:8080'), isTrue);
    expect(isLoopback('http://localhost:8080'), isTrue);
    expect(isLoopback('http://192.168.1.16:8090'), isFalse);
    expect(
      unreachableHint('http://127.0.0.1:8080', onPhone: true),
      contains('127.0.0.1 is the phone itself'),
    );
    expect(unreachableHint('http://192.168.1.16:8090', onPhone: true), contains('bridge on'));
    expect(
      unreachableHint('http://127.0.0.1:8080', onPhone: false),
      contains('docker compose up -d'),
    );
  });

  Future<void> pump(WidgetTester tester, {required bool reachable}) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final api = FakeApi({
      if (reachable) '/api/places/health': (_) => (status: 200, body: {'status': 'ok'}),
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          dioProvider.overrideWithValue(api.dio()),
          sessionStoreProvider.overrideWithValue(MemorySessionStore()),
          onPhoneProvider.overrideWithValue(true),
          // A developer testing against the local stack (dev builds start on production)
          appConfigProvider.overrideWithValue(
            const AppConfig(flavor: Flavor.dev, apiBaseUrl: AppConfig.localStack),
          ),
        ],
        child: const AretApp(initialLocation: '/me'),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  testWidgets('a phone pointing at itself is told what to do', (tester) async {
    await pump(tester, reachable: false);
    expect(find.byType(MaterialBanner), findsOneWidget);
    expect(find.textContaining('127.0.0.1 is the phone itself'), findsOneWidget);

    await tester.tap(find.text('Set address'));
    await tester.pumpAndSettle();
    expect(find.text('Use this address'), findsOneWidget, reason: 'the developer tools');
  });

  testWidgets('no banner when the backend answers', (tester) async {
    await pump(tester, reachable: true);
    expect(find.byType(MaterialBanner), findsNothing);
  });
}
