import 'package:aret/app/providers.dart';
import 'package:aret/features/account/account.dart';
import 'package:aret/features/account/account_forms.dart';
import 'package:aret/features/me/mailpit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_kratos.dart';

void main() {
  Future<FakeKratos> pump(WidgetTester tester, Widget screen) async {
    final kratos = FakeKratos();
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          dioProvider.overrideWithValue(kratos.api.dio()),
          sessionStoreProvider.overrideWithValue(MemorySessionStore()),
        ],
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pumpAndSettle();
    return kratos;
  }

  testWidgets('sign-up lowercases the username and shows a refusal under it', (tester) async {
    await pump(tester, const RegisterScreen());
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'mario@example.org');
    await tester.enterText(fields.at(1), 'ADMIN');
    expect(find.text('admin'), findsOneWidget, reason: 'lowercased as typed');
    await tester.enterText(fields.at(2), 'right-password');
    await tester.tap(find.text('Create account'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('admin is reserved: choose another username.'), findsOneWidget);
  });

  testWidgets('sign-up closed on the server says so, in the app\'s words', (tester) async {
    final kratos = await pump(tester, const RegisterScreen());
    // What Kratos answers with ARET_SIGNUP_OPEN=false (checked on Kratos v26.2.0)
    kratos.api.routes['/kratos/self-service/registration/api'] = (_) => (
      status: 400,
      body: {
        'error': {
          'id': 'self_service_flow_disabled',
          'code': 400,
          'status': 'Bad Request',
          'reason': 'Registration is not allowed because it was disabled.',
          'message': 'registration flow disabled',
        },
      },
    );
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'someone@example.org');
    await tester.enterText(fields.at(1), 'someone');
    await tester.enterText(fields.at(2), 'a-good-password');
    await tester.tap(find.text('Create account'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(
      find.text('Aret is in a closed beta: the Aret team creates the accounts. Ask them for one.'),
      findsOneWidget,
    );
    expect(find.textContaining('disabled'), findsNothing, reason: 'not Kratos\'s own text');
  });

  testWidgets('a wrong password says so under the form', (tester) async {
    await pump(tester, const LoginScreen());
    await tester.enterText(find.byType(TextField).at(0), 'mario');
    await tester.enterText(find.byType(TextField).at(1), 'wrong');
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.textContaining('credentials are invalid'), findsOneWidget);
  });

  test('Mailpit is on the backend\'s host, port 8025', () {
    expect(mailpitUrl('http://127.0.0.1:8080').toString(), 'http://127.0.0.1:8025/');
    expect(mailpitUrl('http://192.168.1.20:8080').toString(), 'http://192.168.1.20:8025/');
  });

  testWidgets('the verify screen links to Mailpit in dev builds', (tester) async {
    await pump(tester, const VerifyScreen());
    expect(find.textContaining('Open Mailpit'), findsOneWidget);
  });
}
