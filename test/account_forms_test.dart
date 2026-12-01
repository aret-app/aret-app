import 'package:aret/app/providers.dart';
import 'package:aret/features/account/account.dart';
import 'package:aret/features/account/account_forms.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_kratos.dart';

void main() {
  Future<FakeKratos> pump(WidgetTester tester, Widget screen) async {
    final kratos = FakeKratos();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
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

  testWidgets('a wrong password says so under the form', (tester) async {
    await pump(tester, const LoginScreen());
    await tester.enterText(find.byType(TextField).at(0), 'mario');
    await tester.enterText(find.byType(TextField).at(1), 'wrong');
    await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.textContaining('credentials are invalid'), findsOneWidget);
  });
}
