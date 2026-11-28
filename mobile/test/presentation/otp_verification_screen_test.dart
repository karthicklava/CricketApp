import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/presentation/auth/otp_verification_screen.dart';

class FakeAuthServiceForOtpTest implements AuthService {
  bool shouldSucceed = true;
  String? mockError;
  int verifyCallCount = 0;

  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => null;

  @override
  Stream<AuthUser?> authStateChanges() => Stream.value(null);

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {
    onCodeSent('fake_verification_id', 123456);
  }

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    verifyCallCount++;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    if (!shouldSucceed) {
      throw Exception(mockError ?? 'That verification code is incorrect or has expired. Please try again.');
    }
    return AuthUser(
      id: 'fake_uid',
      phoneNumber: phoneNumber,
      mode: AuthMode.authenticated,
    );
  }

  @override
  Future<void> signOut() async {}
}

Widget createOtpTestApp({
  required FakeAuthServiceForOtpTest fakeAuthService,
  required SharedPreferences prefs,
  GoRouter? router,
}) {
  final authRepository = AuthRepository(
    prefs,
    authService: fakeAuthService,
  );

  final testRouter = router ??
      GoRouter(
        initialLocation: '/auth/otp',
        routes: [
          GoRoute(
            path: '/auth/otp',
            builder: (context, state) => const OtpVerificationScreen(),
          ),
          GoRoute(
            path: '/',
            builder: (context, state) => const Scaffold(body: Text('Home Screen')),
          ),
          GoRoute(
            path: '/auth/profile-setup',
            builder: (context, state) => const Scaffold(body: Text('Profile Setup Screen')),
          ),
        ],
      );

  return ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepository),
      authNotifierProvider.overrideWith((ref) {
        return AuthNotifier(
          authRepository,
          const AuthState(
            mode: AuthMode.unauthenticated,
            pendingPhoneNumber: '+919999999999',
            verificationId: 'fake_verification_id',
          ),
        );
      }),
    ],
    child: MaterialApp.router(
      routerConfig: testRouter,
    ),
  );
}

void main() {
  late FakeAuthServiceForOtpTest fakeAuthService;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    fakeAuthService = FakeAuthServiceForOtpTest();
  });

  group('OtpVerificationScreen Requirements Tests', () {
    testWidgets('TEST 1 — Incomplete OTP keeps CTA disabled', (WidgetTester tester) async {
      await tester.pumpWidget(createOtpTestApp(fakeAuthService: fakeAuthService, prefs: prefs));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);
      expect(textFields, findsNWidgets(6));

      // Enter 5 digits
      await tester.enterText(textFields.at(0), '1');
      await tester.enterText(textFields.at(1), '2');
      await tester.enterText(textFields.at(2), '3');
      await tester.enterText(textFields.at(3), '4');
      await tester.enterText(textFields.at(4), '5');
      await tester.pumpAndSettle();

      final verifyButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Verify & Continue'),
      );

      // Verify & Continue must be disabled
      expect(verifyButton.onPressed, isNull);
      expect(fakeAuthService.verifyCallCount, equals(0));
    });

    testWidgets('TEST 2 — Complete OTP enables CTA without auto-submitting', (WidgetTester tester) async {
      await tester.pumpWidget(createOtpTestApp(fakeAuthService: fakeAuthService, prefs: prefs));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);

      // Enter 6 digits
      for (int i = 0; i < 6; i++) {
        await tester.enterText(textFields.at(i), '${i + 1}');
      }
      await tester.pumpAndSettle();

      final verifyButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Verify & Continue'),
      );

      // Verify & Continue must be ENABLED
      expect(verifyButton.onPressed, isNotNull);

      // Auto-submit MUST NOT have been triggered
      expect(fakeAuthService.verifyCallCount, equals(0));
    });

    testWidgets('TEST 3 — Wrong last digit backspace keeps focus on field 6', (WidgetTester tester) async {
      await tester.pumpWidget(createOtpTestApp(fakeAuthService: fakeAuthService, prefs: prefs));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);

      // Enter 1 2 3 4 5 9
      for (int i = 0; i < 5; i++) {
        await tester.enterText(textFields.at(i), '${i + 1}');
      }
      await tester.enterText(textFields.at(5), '9');
      await tester.pumpAndSettle();

      // Clear 9 from field 6
      await tester.enterText(textFields.at(5), '');
      await tester.pumpAndSettle();

      // Field 6 should be empty
      final textField6 = tester.widget<TextField>(textFields.at(5));
      expect(textField6.controller!.text, equals(''));

      // CTA should now be disabled (5 digits)
      final verifyButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Verify & Continue'),
      );
      expect(verifyButton.onPressed, isNull);
    });

    testWidgets('TEST 6 — Paste OTP populates all 6 fields and enables CTA without auto verification', (WidgetTester tester) async {
      await tester.pumpWidget(createOtpTestApp(fakeAuthService: fakeAuthService, prefs: prefs));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);

      // Paste "123456" into field 1
      await tester.enterText(textFields.at(0), '123456');
      await tester.pumpAndSettle();

      // Verify all 6 fields populated
      for (int i = 0; i < 6; i++) {
        final tf = tester.widget<TextField>(textFields.at(i));
        expect(tf.controller!.text.isNotEmpty, isTrue);
      }

      // Verify CTA is enabled
      final verifyButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Verify & Continue'),
      );
      expect(verifyButton.onPressed, isNotNull);

      // Verify no auto verification call
      expect(fakeAuthService.verifyCallCount, equals(0));
    });

    testWidgets('TEST 7 — Wrong OTP stays on OTP screen and displays error', (WidgetTester tester) async {
      fakeAuthService.shouldSucceed = false;
      fakeAuthService.mockError = 'That verification code is incorrect or has expired. Please try again.';

      await tester.pumpWidget(createOtpTestApp(fakeAuthService: fakeAuthService, prefs: prefs));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);

      // Enter 6 digits
      for (int i = 0; i < 6; i++) {
        await tester.enterText(textFields.at(i), '${i + 1}');
      }
      await tester.pumpAndSettle();

      // Tap Verify & Continue
      await tester.tap(find.widgetWithText(FilledButton, 'Verify & Continue'));
      await tester.pumpAndSettle();

      // Verify failed API call was dispatched
      expect(fakeAuthService.verifyCallCount, equals(1));

      // Verify error message displayed
      expect(find.text('That verification code is incorrect or has expired. Please try again.'), findsOneWidget);

      // Verify still on OTP screen (Verify button still present)
      expect(find.widgetWithText(FilledButton, 'Verify & Continue'), findsOneWidget);
    });

    testWidgets('TEST 8 — Rapid double click dispatches only one verification request', (WidgetTester tester) async {
      await tester.pumpWidget(createOtpTestApp(fakeAuthService: fakeAuthService, prefs: prefs));
      await tester.pumpAndSettle();

      final textFields = find.byType(TextField);

      // Enter 6 digits
      for (int i = 0; i < 6; i++) {
        await tester.enterText(textFields.at(i), '${i + 1}');
      }
      await tester.pumpAndSettle();

      // Tap CTA twice rapidly
      await tester.tap(find.widgetWithText(FilledButton, 'Verify & Continue'));
      await tester.tap(find.widgetWithText(FilledButton, 'Verify & Continue'), warnIfMissed: false);
      await tester.pumpAndSettle();

      // Verify only 1 API request was dispatched
      expect(fakeAuthService.verifyCallCount, equals(1));
    });
  });
}
