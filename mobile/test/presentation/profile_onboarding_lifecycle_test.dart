import 'dart:async';
import 'package:flutter/material.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/presentation/auth/otp_verification_screen.dart';
import 'package:cricket_scorer/presentation/auth/profile_setup_screen.dart';

class MockAuthServiceForLifecycle implements AuthService {
  final AuthUser mockUser;
  MockAuthServiceForLifecycle(this.mockUser);

  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => mockUser;

  @override
  Stream<AuthUser?> authStateChanges() => Stream.value(mockUser);

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {
    onCodeSent('ver_id_123', null);
  }

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    return mockUser;
  }

  @override
  Future<void> signOut() async {}
}

class MockAuthRepositoryWithProfile extends AuthRepository {
  final SharedPreferences myPrefs;
  Map<String, dynamic>? mockProfile;
  bool lookupUnavailable = false;
  Map<String, dynamic>? guestProfile;
  Map<String, String>? submittedPlayingDetails;

  @override
  Future<Map<String, dynamic>?> fetchGuestProfileSetup() async => guestProfile;

  MockAuthRepositoryWithProfile(
    this.myPrefs, {
    required super.authService,
    super.db,
    this.mockProfile,
  }) : super(myPrefs);

  @override
  Future<Map<String, dynamic>?> fetchProfile(String userId) async {
    if (lookupUnavailable) throw StateError('Cloud profile lookup unavailable');
    return mockProfile;
  }

  @override
  Future<String> upsertProfile({
    required String userId,
    required String displayName,
    required String phone,
    Map<String, String>? playingDetails,
  }) async {
    submittedPlayingDetails = playingDetails;
    mockProfile = {
      'id': 'profile_uuid_123',
      'firebase_uid': userId,
      'display_name': displayName,
      'phone_normalized': phone,
    };
    await myPrefs.setString(AuthRepository.keyUserDisplayName, displayName);
    return displayName;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Profile Onboarding Lifecycle Tests', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    testWidgets('TEST 1: First login with no cloud profile -> Routes to Profile Setup', (tester) async {
      final mockAuth = MockAuthServiceForLifecycle(
        const AuthUser(id: 'fb_user_1', phoneNumber: '+919876543210', mode: AuthMode.authenticated),
      );
      final repo = MockAuthRepositoryWithProfile(prefs, authService: mockAuth, mockProfile: null);

      final router = GoRouter(
        initialLocation: '/auth/otp',
        routes: [
          GoRoute(path: '/auth/otp', builder: (_, __) => const OtpVerificationScreen()),
          GoRoute(path: '/auth/profile-setup', builder: (_, __) => const ProfileSetupScreen()),
          GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('Home Screen'))),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            authRepositoryProvider.overrideWithValue(repo),
            authNotifierProvider.overrideWith((ref) => AuthNotifier(
                  repo,
                  const AuthState(
                    mode: AuthMode.unauthenticated,
                    pendingPhoneNumber: '+919876543210',
                    verificationId: 'ver_id_123',
                  ),
                )),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      // Enter 6 digits OTP and submit
      final textFields = find.byType(TextField);
      for (int i = 0; i < 6; i++) {
        await tester.enterText(textFields.at(i), '${i + 1}');
      }
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Verify & Continue'));
      await tester.pumpAndSettle();

      // Should be on Profile Setup screen
      expect(find.text('Create your TurfScore profile'), findsOneWidget);
      expect(find.text('Home Screen'), findsNothing);
    });

    test('a nameless account cannot bypass setup after a failed lookup', () async {
      final auth = MockAuthServiceForLifecycle(const AuthUser(
        id: 'returning', mode: AuthMode.authenticated, phoneNumber: '+919876543210',
      ));
      final repo = MockAuthRepositoryWithProfile(prefs, authService: auth)
        ..lookupUnavailable = true;
      final user = await repo.verifyPhoneOtp(
        verificationId: 'test', otpToken: '123456', phone: '+919876543210',
      );
      expect(user.needsProfileSetup, isTrue);
    });

    test('returning user upgrades a legacy name cache for the same verified phone', () async {
      await prefs.setString(AuthRepository.keyUserMode, 'authenticated');
      await prefs.setString(AuthRepository.keyUserPhone, '+919876543210');
      await prefs.setString(AuthRepository.keyUserDisplayName, 'Existing Player');
      const user = AuthUser(
        id: 'returning-user',
        mode: AuthMode.authenticated,
        phoneNumber: '+919876543210',
      );
      final repo = MockAuthRepositoryWithProfile(
        prefs,
        authService: MockAuthServiceForLifecycle(user),
        mockProfile: {'id': 'existing-profile', 'display_name': 'Guest Scorer'},
      );

      final state = await repo.getInitialAuthState();
      expect(state.user?.displayName, 'Existing Player');
      expect(state.user?.needsProfileSetup, isFalse);
      expect(prefs.getString(AuthRepository.keyUserDisplayNameOwner), user.id);
    });

    test('new account cannot inherit another phone’s legacy cached name', () async {
      await prefs.setString(AuthRepository.keyUserMode, 'authenticated');
      await prefs.setString(AuthRepository.keyUserPhone, '+919876543210');
      await prefs.setString(AuthRepository.keyUserDisplayName, 'Existing Player');
      const user = AuthUser(
        id: 'different-user',
        mode: AuthMode.authenticated,
        phoneNumber: '+919876543211',
      );
      final repo = MockAuthRepositoryWithProfile(
        prefs,
        authService: MockAuthServiceForLifecycle(user),
        mockProfile: {'id': 'different-profile', 'display_name': 'Guest Scorer'},
      );

      final state = await repo.getInitialAuthState();
      expect(state.user?.displayName, isNull);
      expect(state.user?.needsProfileSetup, isTrue);
    });

    test('legacy personalization must match the local player for the verified phone', () async {
      await prefs.setString(AuthRepository.keyUserMode, 'authenticated');
      await prefs.setString(AuthRepository.keyUserPhone, '+919876543210');
      await prefs.setString(AuthRepository.keyLegacyPersonalizationName, 'Existing Player');
      const user = AuthUser(
        id: 'returning-user',
        mode: AuthMode.authenticated,
        phoneNumber: '+919876543210',
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.createPlayer(PlayersTableCompanion.insert(
        id: 'player',
        name: 'Existing Player',
        phone: const Value('+919876543210'),
        createdAt: 1,
      ));
      final repo = MockAuthRepositoryWithProfile(
        prefs,
        authService: MockAuthServiceForLifecycle(user),
        mockProfile: {'id': 'existing-profile', 'display_name': 'Guest Scorer'},
        db: db,
      );

      await prefs.setString(AuthRepository.keyLegacyPersonalizationName, 'Different Player');
      expect((await repo.getInitialAuthState()).user?.needsProfileSetup, isTrue);
      await prefs.setString(AuthRepository.keyLegacyPersonalizationName, 'Existing Player');
      final state = await repo.getInitialAuthState();
      expect(state.user?.displayName, 'Existing Player');
      expect(state.user?.needsProfileSetup, isFalse);
      expect(prefs.getString(AuthRepository.keyUserDisplayNameOwner), user.id);
    });

    test('profile setup cannot complete when the server is unavailable', () async {
      const user = AuthUser(
        id: 'new-user',
        mode: AuthMode.authenticated,
        phoneNumber: '+919876543210',
        requiresProfileSetup: true,
      );
      final repo = AuthRepository(
        prefs,
        authService: MockAuthServiceForLifecycle(user),
      );
      final notifier = AuthNotifier(repo, AuthState.authenticated(user));
      addTearDown(notifier.dispose);

      expect(await notifier.completeProfileSetup('New Player'), isFalse);
      expect(notifier.state.user?.needsProfileSetup, isTrue);
      expect(notifier.state.errorMessage, contains('could not verify'));
      expect(prefs.getString(AuthRepository.keyUserDisplayName), isNull);
    });

    testWidgets('TEST 2: Returning user with existing cloud profile after logout -> Routes directly to Home', (tester) async {
      final mockAuth = MockAuthServiceForLifecycle(
        const AuthUser(id: 'fb_user_1', phoneNumber: '+919876543210', mode: AuthMode.authenticated),
      );
      // Profile exists in Supabase!
      final repo = MockAuthRepositoryWithProfile(
        prefs,
        authService: mockAuth,
        mockProfile: {
          'id': 'profile_uuid_123',
          'firebase_uid': 'fb_user_1',
          'display_name': 'Virat Kohli',
          'phone_normalized': '+919876543210',
        },
      );

      final router = GoRouter(
        initialLocation: '/auth/otp',
        routes: [
          GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('Home Screen'))),
          GoRoute(path: '/auth/otp', builder: (_, __) => const OtpVerificationScreen()),
          GoRoute(path: '/auth/profile-setup', builder: (_, __) => const ProfileSetupScreen()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            authRepositoryProvider.overrideWithValue(repo),
            authNotifierProvider.overrideWith((ref) => AuthNotifier(
                  repo,
                  const AuthState(
                    mode: AuthMode.unauthenticated,
                    pendingPhoneNumber: '+919876543210',
                    verificationId: 'ver_id_123',
                  ),
                )),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      final digitFields = find.byType(TextField);
      for (int i = 0; i < 6; i++) {
        await tester.enterText(digitFields.at(i), '${i + 1}');
      }
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Verify & Continue'));
      await tester.pumpAndSettle();

      // Returning user directly lands on Home Screen
      expect(find.text('Home Screen'), findsOneWidget);
      expect(find.text('Create your TurfScore profile'), findsNothing);
    });

    testWidgets('Account with a placeholder cloud name completes setup', (tester) async {
      final mockAuth = MockAuthServiceForLifecycle(
        const AuthUser(id: 'fb_user_1', phoneNumber: '+919876543210', mode: AuthMode.authenticated),
      );
      // Profile exists in Supabase!
      final repo = MockAuthRepositoryWithProfile(
        prefs,
        authService: mockAuth,
        mockProfile: {
          'id': 'profile_uuid_123',
          'firebase_uid': 'fb_user_1',
          'display_name': 'TurfScore Player',
          'phone_normalized': '+919876543210',
        },
      );

      final router = GoRouter(
        initialLocation: '/auth/otp',
        routes: [
          GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('Home Screen'))),
          GoRoute(path: '/auth/otp', builder: (_, __) => const OtpVerificationScreen()),
          GoRoute(path: '/auth/profile-setup', builder: (_, __) => const ProfileSetupScreen()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            authRepositoryProvider.overrideWithValue(repo),
            authNotifierProvider.overrideWith((ref) => AuthNotifier(
                  repo,
                  const AuthState(
                    mode: AuthMode.unauthenticated,
                    pendingPhoneNumber: '+919876543210',
                    verificationId: 'ver_id_123',
                  ),
                )),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      final digitFields = find.byType(TextField);
      for (int i = 0; i < 6; i++) {
        await tester.enterText(digitFields.at(i), '${i + 1}');
      }
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Verify & Continue'));
      await tester.pumpAndSettle();

      // A placeholder is not a completed player profile.
      expect(find.text('Home Screen'), findsNothing);
      expect(find.text('Create your TurfScore profile'), findsOneWidget);
    });

    testWidgets('TEST 3: Clearing local app data / Second device -> Routes to Home when cloud profile exists', (tester) async {
      await prefs.clear();
      // Simulate fresh device: empty local prefs, but valid cloud profile
      final mockAuth = MockAuthServiceForLifecycle(
        const AuthUser(id: 'fb_user_2', phoneNumber: '+919876543211', mode: AuthMode.authenticated),
      );
      final repo = MockAuthRepositoryWithProfile(
        prefs,
        authService: mockAuth,
        mockProfile: {
          'id': 'profile_uuid_456',
          'firebase_uid': 'fb_user_2',
          'display_name': 'MS Dhoni',
          'phone_normalized': '+919876543211',
        },
      );

      final router = GoRouter(
        initialLocation: '/auth/otp',
        routes: [
          GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('Home Screen'))),
          GoRoute(path: '/auth/otp', builder: (_, __) => const OtpVerificationScreen()),
          GoRoute(path: '/auth/profile-setup', builder: (_, __) => const ProfileSetupScreen()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            authRepositoryProvider.overrideWithValue(repo),
            authNotifierProvider.overrideWith((ref) => AuthNotifier(
                  repo,
                  const AuthState(
                    mode: AuthMode.unauthenticated,
                    pendingPhoneNumber: '+919876543211',
                    verificationId: 'ver_id_456',
                  ),
                )),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );

      final digitFields = find.byType(TextField);
      for (int i = 0; i < 6; i++) {
        await tester.enterText(digitFields.at(i), '${i + 1}');
      }
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Verify & Continue'));
      await tester.pumpAndSettle();

      // Cloud profile resolved -> Direct to Home
      expect(find.text('Home Screen'), findsOneWidget);
      expect(find.text('Create your TurfScore profile'), findsNothing);
    });

    for (final hasGuestHistory in [false, true]) {
      testWidgets('New signup with guest history: $hasGuestHistory', (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final mockAuth = MockAuthServiceForLifecycle(
          const AuthUser(id: 'fb_user_1', phoneNumber: '+919876543210', mode: AuthMode.authenticated),
        );
        final repo = MockAuthRepositoryWithProfile(prefs, authService: mockAuth, mockProfile: null);

        if (hasGuestHistory) {
          repo.guestProfile = {
            'name': 'Historical Player',
            'role': 'allRounder',
            'batting_style': 'leftHand',
            'bowling_style': 'leftArmSpin',
          };
        }

        final router = GoRouter(
          initialLocation: '/auth/profile-setup',
          routes: [
            GoRoute(path: '/auth/profile-setup', builder: (_, __) => const ProfileSetupScreen()),
            GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('Home Screen'))),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPrefsProvider.overrideWithValue(prefs),
              authRepositoryProvider.overrideWithValue(repo),
              authNotifierProvider.overrideWith((ref) => AuthNotifier(
                    repo,
                    const AuthState(
                      mode: AuthMode.authenticated,
                      user: AuthUser(id: 'fb_user_1', phoneNumber: '+919876543210', mode: AuthMode.authenticated),
                    ),
                  )),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.text('Create your TurfScore profile'), findsOneWidget);

        final nameField = find.byType(TextFormField).first;
        if (hasGuestHistory) {
          expect(tester.widget<TextFormField>(nameField).controller!.text, 'Historical Player');
          expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isTrue);
          await tester.tap(find.text('Batter'));
          await tester.pumpAndSettle();
        } else {
          await tester.enterText(nameField, 'Rohit Sharma');
          await tester.pumpAndSettle();
        }

        // Tap Continue button
        await tester.ensureVisible(find.text('Continue'));
        await tester.tap(find.text('Continue'));
        await tester.pumpAndSettle();

        // Should be on Home Screen
        expect(find.text('Home Screen'), findsOneWidget);
        expect(repo.mockProfile?['display_name'],
            hasGuestHistory ? 'Historical Player' : 'Rohit Sharma');
        if (hasGuestHistory) {
          expect(repo.submittedPlayingDetails, {
            'p_role': 'batter',
            'p_batting_style': 'leftHand',
            'p_bowling_style': 'leftArmSpin',
          });
        }
      });
    }

    testWidgets('TEST 5: App cold start with existing session -> Resolves cloud profile synchronously', (tester) async {
      final mockAuth = MockAuthServiceForLifecycle(
        const AuthUser(id: 'fb_user_1', phoneNumber: '+919876543210', mode: AuthMode.authenticated),
      );
      final repo = MockAuthRepositoryWithProfile(
        prefs,
        authService: mockAuth,
        mockProfile: {
          'id': 'profile_uuid_123',
          'firebase_uid': 'fb_user_1',
          'display_name': 'Jasprit Bumrah',
          'phone_normalized': '+919876543210',
        },
      );

      final authState = await repo.getInitialAuthState();
      expect(authState.mode, equals(AuthMode.authenticated));
      expect(authState.user?.displayName, equals('Jasprit Bumrah'));
      expect(prefs.getString(AuthRepository.keyUserDisplayName), equals('Jasprit Bumrah'));
    });

    testWidgets('TEST 6: SignOut clears transient session keys but preserves cloud profile', (tester) async {
      final mockAuth = MockAuthServiceForLifecycle(
        const AuthUser(id: 'fb_user_1', phoneNumber: '+919876543210', mode: AuthMode.authenticated),
      );
      final repo = MockAuthRepositoryWithProfile(
        prefs,
        authService: mockAuth,
        mockProfile: {
          'id': 'profile_uuid_123',
          'firebase_uid': 'fb_user_1',
          'display_name': 'KL Rahul',
          'phone_normalized': '+919876543210',
        },
      );

      // Populate local pref
      await prefs.setString(AuthRepository.keyUserDisplayName, 'KL Rahul');
      await repo.signOut();

      // Prefs cleared
      expect(prefs.getString(AuthRepository.keyUserDisplayName), isNull);

      // Cloud profile in repository still intact
      expect(repo.mockProfile?['display_name'], equals('KL Rahul'));

      // Re-login fetches it back
      final authUser = await repo.verifyPhoneOtp(
        verificationId: 'ver_id_123',
        otpToken: '123456',
        phone: '+919876543210',
      );
      expect(authUser.displayName, equals('KL Rahul'));
      expect(prefs.getString(AuthRepository.keyUserDisplayName), equals('KL Rahul'));
    });
  });
}
