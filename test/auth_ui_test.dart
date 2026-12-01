import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:http/testing.dart';
import 'package:jobmate/features/auth/login_page.dart';
import 'package:jobmate/features/auth/sign_up_page.dart';
import 'package:jobmate/features/profile/change_password_page.dart';
import 'package:jobmate/features/profile/verify_password_page.dart';
import 'package:jobmate/shared/widgets/auth_style.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final requests = <http.Request>[];
  Completer<void>? pendingSignIn;

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://auth-fixture.example.invalid',
      publishableKey: 'fixture-key',
      authOptions: FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
        localStorage: const EmptyLocalStorage(),
        pkceAsyncStorage: _MemoryAuthStorage(),
      ),
      httpClient: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/auth/v1/recover') {
          return http.Response('{}', 200);
        }
        expect(request.url.path, '/auth/v1/token');
        await pendingSignIn?.future;
        return http.Response(
          '{"code":"invalid_credentials","msg":"Invalid login credentials"}',
          400,
        );
      }),
    );
  });

  setUp(() {
    requests.clear();
    pendingSignIn = null;
  });

  tearDownAll(() => Supabase.instance.dispose());

  for (final width in [320.0, 768.0, 1024.0, 1440.0]) {
    testWidgets('Login layout and validation at $width', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      expect(find.byType(AuthWordmark), findsOneWidget);
      expect(
        find.text('From opportunity to a job well done'),
        width >= 1024 ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Good work starts\nwith the right people.'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Sign In'));
      await tester.tap(find.text('Sign In'));
      await tester.pump();
      expect(
        find.text('Please enter both email and password.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Sign In Next focuses password and Done validates', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LoginPage()));
    final fields = find.byType(TextField);
    expect(
      tester.widget<TextField>(fields.first).textInputAction,
      TextInputAction.next,
    );
    expect(
      tester.widget<TextField>(fields.last).textInputAction,
      TextInputAction.done,
    );

    await tester.enterText(fields.first, 'fixture@example.invalid');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).last)
          .focusNode
          .hasPrimaryFocus,
      isTrue,
    );
    expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
    expect(requests, isEmpty);

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Please enter both email and password.'), findsOneWidget);
    expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
    expect(requests, isEmpty);
  });

  testWidgets('Sign In visibility responds to Tab, Enter, Space and tap', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LoginPage()));
    final password = find.byType(TextField).last;
    await tester.enterText(password, 'fixture password');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tester.widget<TextField>(password).obscureText, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(tester.widget<TextField>(password).obscureText, isTrue);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(tester.widget<TextField>(password).obscureText, isFalse);
    expect(requests, isEmpty);
  });

  testWidgets(
    'Sign In Done and button share validation and the in-flight guard',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: LoginPage()));
      final fields = find.byType(TextField);
      await tester.enterText(fields.first, ' fixture@example.invalid ');
      await tester.enterText(fields.last, 'fixture password');
      final submitPassword = tester.widget<TextField>(fields.last).onSubmitted!;
      final submit = tester
          .widget<FilledButton>(find.byType(FilledButton))
          .onPressed!;
      pendingSignIn = Completer<void>();

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(requests, hasLength(1));
      expect(requests.single.url.queryParameters['grant_type'], 'password');
      final credentials =
          jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(credentials['email'], 'fixture@example.invalid');
      expect(credentials['password'], 'fixture password');
      expect(tester.widget<TextField>(fields.last).obscureText, isTrue);
      expect(find.text('Signing in...'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(FilledButton),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      submitPassword('fixture password');
      submit();
      await tester.pump();
      expect(requests, hasLength(1));

      pendingSignIn!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Invalid login credentials'), findsOneWidget);
      expect(find.text('Signing in...'), findsNothing);
      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(requests.last.body, requests.first.body);
    },
  );

  testWidgets(
    'Registration Next skips visibility and Done preserves terms and validation',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: SignUpPage()));
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Test User');
      await tester.enterText(fields.at(1), 'test@example.com');
      await tester.enterText(fields.at(2), 'Password123!');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .focusNode
            .hasPrimaryFocus,
        isTrue,
      );
      await tester.enterText(fields.at(3), 'Different123!');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Passwords do not match'), findsNothing);
      expect(requests, isEmpty);

      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.showKeyboard(fields.at(3));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.text('Passwords do not match'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Show password').first);
      await tester.tap(find.byTooltip('Show password').first);
      await tester.pump();
      expect(tester.widget<TextField>(fields.at(2)).obscureText, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Forgot Password Done sends the link and validates the code', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: VerifyPasswordPage(isForgorPassword: true)),
    );
    final email = find.byType(TextField);
    await tester.enterText(email, 'invalid');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(find.text('Enter a valid email address.'), findsOneWidget);
    expect(requests, isEmpty);

    await tester.enterText(email, 'fixture@example.invalid');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(requests.single.url.path, '/auth/v1/recover');
    await tester.tap(find.text('Enter verification code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '1234');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(
      find.text('Enter the 8-digit code from your email.'),
      findsOneWidget,
    );
    expect(requests, hasLength(1));
  });

  testWidgets(
    'Change Password Next focuses confirmation and Done checks the session',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: ChangePasswordPage(expectedUserId: 'fixture-user'),
        ),
      );
      final fields = find.byType(TextField);
      expect(
        tester.widget<TextField>(fields.first).textInputAction,
        TextInputAction.next,
      );
      await tester.enterText(fields.first, 'Password123!');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).last)
            .focusNode
            .hasPrimaryFocus,
        isTrue,
      );
      await tester.enterText(fields.last, 'Password123!');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(
        find.text('Your login has changed. Please verify again.'),
        findsOneWidget,
      );
      expect(requests, isEmpty);
    },
  );
}

class _MemoryAuthStorage extends GotrueAsyncStorage {
  final _items = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _items[key];

  @override
  Future<void> removeItem({required String key}) async => _items.remove(key);

  @override
  Future<void> setItem({required String key, required String value}) async {
    _items[key] = value;
  }
}
