import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';

class FakeAuthService implements AuthService {
  AuthUser? currentUser;

  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => currentUser;

  @override
  Stream<AuthUser?> authStateChanges() => Stream.value(currentUser);

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {
    onCodeSent('test_verification_id_123', null);
  }

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    if (smsCode == '123456') {
      final user = AuthUser(
        id: 'test_firebase_uid_123',
        phoneNumber: phoneNumber,
        mode: AuthMode.authenticated,
      );
      currentUser = user;
      return user;
    }
    throw Exception('That verification code is incorrect or has expired. Please try again.');
  }

  @override
  Future<void> signOut() async {
    currentUser = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Milestone 2 Auth Tests with AuthService Abstraction', () {
    late SharedPreferences prefs;
    late FakeAuthService fakeAuthService;
    late AuthRepository repository;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      fakeAuthService = FakeAuthService();
      repository = AuthRepository(prefs, authService: fakeAuthService);
    });

    test('E.164 phone number normalization removes non-digits and appends dial code', () {
      expect(
        AuthRepository.normalizePhoneNumber('+91', '98765 43210'),
        equals('+919876543210'),
      );
      expect(
        AuthRepository.normalizePhoneNumber('91', '98765-43210'),
        equals('+919876543210'),
      );
      expect(
        AuthRepository.normalizePhoneNumber('+1', '(555) 019-2834'),
        equals('+15550192834'),
      );
    });

    test('Initial auth state defaults to unauthenticated on every app launch when no active session exists', () async {
      final state = await repository.getInitialAuthState();
      expect(state.mode, equals(AuthMode.unauthenticated));
      expect(state.user?.mode, equals(AuthMode.unauthenticated));
    });

    test('Guest session is in-memory for the current run and returns to unauthenticated on fresh app start', () async {
      await repository.setGuestMode();
      final stateOnRestart = await repository.getInitialAuthState();
      expect(stateOnRestart.mode, equals(AuthMode.unauthenticated));
    });

    test('Sign out clears authenticated mode and keys without destroying local database', () async {
      await prefs.setString(AuthRepository.keyUserMode, 'authenticated');
      await prefs.setString(AuthRepository.keyUserDisplayName, 'Test User');
      await prefs.setString(AuthRepository.keyUserPhone, '+919876543210');
      fakeAuthService.currentUser = const AuthUser(
        id: 'test_firebase_uid_123',
        phoneNumber: '+919876543210',
        mode: AuthMode.authenticated,
      );

      await repository.signOut();

      expect(prefs.getString(AuthRepository.keyUserMode), equals('unauthenticated'));
      expect(prefs.getString(AuthRepository.keyUserDisplayName), isNull);
      expect(prefs.getString(AuthRepository.keyUserPhone), isNull);

      final state = await repository.getInitialAuthState();
      expect(state.mode, equals(AuthMode.unauthenticated));
    });
  });
}
