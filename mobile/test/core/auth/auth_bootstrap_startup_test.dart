import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';

class MockOfflineAuthService implements AuthService {
  final AuthUser? userToReturn;
  bool failSignOut;
  int signOutCalls = 0;
  MockOfflineAuthService(this.userToReturn, {this.failSignOut = false});

  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => userToReturn;

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {}

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async =>
      userToReturn ?? AuthUser.unauthenticated();

  @override
  Future<void> signOut() async {
    signOutCalls++;
    if (failSignOut) throw StateError('simulated sign-out failure');
  }

  @override
  Stream<AuthUser?> authStateChanges() => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Issue 1: Auth Bootstrap & Startup Lifecycle Tests', () {
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('Initial AuthState is initializing before session check completes',
        () {
      final state = AuthState.initializing();
      expect(state.mode, equals(AuthMode.initializing));
      expect(state.isLoading, isTrue);
      expect(state.user?.isInitializing, isTrue);
    });

    test(
        'Offline startup with existing Firebase session restores authenticated state immediately without login flash',
        () async {
      final mockAuth = MockOfflineAuthService(
        const AuthUser(
          id: 'fb_user_123',
          phoneNumber: '+919876543210',
          displayName: 'Karthick',
          mode: AuthMode.authenticated,
        ),
      );

      await prefs.setString(AuthRepository.keyUserDisplayName, 'Karthick');
      await prefs.setString(AuthRepository.keyUserPhone, '+919876543210');

      final repo = AuthRepository(
        prefs,
        authService: mockAuth,
        roleClaimEnsurer: (_) async {},
      );
      final authState = await repo.getInitialAuthState();

      expect(authState.mode, equals(AuthMode.authenticated));
      expect(authState.user?.id, equals('fb_user_123'));
      expect(authState.user?.displayName, equals('Karthick'));
      expect(authState.user?.phoneNumber, equals('+919876543210'));
    });

    test('Fresh install with no Firebase user resolves to unauthenticated',
        () async {
      final mockAuth = MockOfflineAuthService(null);
      final repo = AuthRepository(prefs, authService: mockAuth);

      final authState = await repo.getInitialAuthState();
      expect(authState.mode, equals(AuthMode.unauthenticated));
      expect(authState.user?.mode, equals(AuthMode.unauthenticated));
    });

    test('Firebase initialization failure still allows unauthenticated startup',
        () async {
      // The test has no initialized Firebase app. Constructing the repository
      // must succeed so the router can recover to the welcome screen.
      final repo = AuthRepository(prefs);

      final authState = await repo.getInitialAuthState();
      expect(authState.mode, AuthMode.unauthenticated);
      await repo.setGuestMode();
      expect(prefs.getString(AuthRepository.keyUserMode), isNull);
    });

    test('Remote deletion restores Welcome instead of Create Profile', () async {
      const uid = 'remote-deleted-user';
      final mockAuth = MockOfflineAuthService(const AuthUser(
        id: uid, mode: AuthMode.authenticated,
      ));
      await prefs.setString(AuthRepository.keyUserDisplayNameOwner, uid);
      await prefs.setString(AuthRepository.keyUserDisplayName, 'Former Player');
      var roleEnsured = false;
      final repo = AuthRepository(
        prefs,
        authService: mockAuth,
        roleClaimEnsurer: (_) async { roleEnsured = true; },
        accountSessionVerifier: (identifiedUid) async {
          expect(identifiedUid, uid);
          return false;
        },
      );
      final result = await repo.getInitialAuthState();
      expect(result.mode, AuthMode.unauthenticated);
      expect(mockAuth.signOutCalls, 1);
      expect(roleEnsured, isFalse);
      expect(prefs.getString(AuthRepository.keyUserDisplayNameOwner), isNull);
      expect(prefs.getString(AuthRepository.keyUserDisplayName), isNull);
    });

    test('Unavailable verifier preserves named offline account', () async {
      final mockAuth = MockOfflineAuthService(const AuthUser(
        id: 'offline-user', displayName: 'Existing Player',
        mode: AuthMode.authenticated,
      ));
      final repo = AuthRepository(prefs,
        authService: mockAuth,
        accountSessionVerifier: (_) async => null);
      final result = await repo.getInitialAuthState();
      expect(result.mode, AuthMode.authenticated);
      expect(result.user?.needsProfileSetup, isFalse);
      expect(mockAuth.signOutCalls, 0);
    });

    test('Deletion sign-out clears personal auth cache and signs out Firebase',
        () async {
      final mockAuth = MockOfflineAuthService(
        const AuthUser(
          id: 'fb_user_123',
          phoneNumber: '+919876543210',
          mode: AuthMode.authenticated,
        ),
      );
      final repo = AuthRepository(prefs, authService: mockAuth);
      await prefs.setString(AuthRepository.keyUserDisplayName, 'Test Player');
      await prefs.setString(
          AuthRepository.keyUserDisplayNameOwner, 'fb_user_123');
      await prefs.setString(AuthRepository.keyUserPhone, '+919876543210');

      await repo.signOutAfterDeletion('fb_user_123');

      expect(mockAuth.signOutCalls, 1);
      expect(prefs.getString(AuthRepository.keyUserMode), 'unauthenticated');
      expect(prefs.getString(AuthRepository.keyUserDisplayName), isNull);
      expect(prefs.getString(AuthRepository.keyUserDisplayNameOwner), isNull);
      expect(prefs.getString(AuthRepository.keyUserPhone), isNull);
      expect(
        prefs.getString(AuthRepository.keyPendingAccountDeletionUid),
        isNull,
      );
    });

    test('Startup fails closed and retries sign-out for a pending deletion',
        () async {
      await prefs.setString(
        AuthRepository.keyPendingAccountDeletionUid,
        'fb_user_123',
      );
      final mockAuth = MockOfflineAuthService(
        const AuthUser(
          id: 'fb_user_123',
          phoneNumber: '+919876543210',
          mode: AuthMode.authenticated,
        ),
        failSignOut: true,
      );
      final repo = AuthRepository(prefs, authService: mockAuth);

      final authState = await repo.getInitialAuthState();

      expect(authState.mode, AuthMode.unauthenticated);
      expect(mockAuth.signOutCalls, 1);
      expect(
        prefs.getString(AuthRepository.keyPendingAccountDeletionUid),
        'fb_user_123',
      );
    });
  });
}
