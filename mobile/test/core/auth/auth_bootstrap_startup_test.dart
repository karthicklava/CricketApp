import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';

class MockOfflineAuthService implements AuthService {
  final AuthUser? userToReturn;
  MockOfflineAuthService(this.userToReturn);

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
  }) async => userToReturn ?? AuthUser.unauthenticated();

  @override
  Future<void> signOut() async {}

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

    test('Initial AuthState is initializing before session check completes', () {
      final state = AuthState.initializing();
      expect(state.mode, equals(AuthMode.initializing));
      expect(state.isLoading, isTrue);
      expect(state.user?.isInitializing, isTrue);
    });

    test('Offline startup with existing Firebase session restores authenticated state immediately without login flash', () async {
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

      final repo = AuthRepository(prefs, authService: mockAuth);
      final authState = await repo.getInitialAuthState();

      expect(authState.mode, equals(AuthMode.authenticated));
      expect(authState.user?.id, equals('fb_user_123'));
      expect(authState.user?.displayName, equals('Karthick'));
      expect(authState.user?.phoneNumber, equals('+919876543210'));
    });

    test('Fresh install with no Firebase user resolves to unauthenticated', () async {
      final mockAuth = MockOfflineAuthService(null);
      final repo = AuthRepository(prefs, authService: mockAuth);

      final authState = await repo.getInitialAuthState();
      expect(authState.mode, equals(AuthMode.unauthenticated));
      expect(authState.user?.mode, equals(AuthMode.unauthenticated));
    });
  });
}
