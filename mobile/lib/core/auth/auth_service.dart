import 'auth_state.dart';

/// Abstract interface for TurfScore authentication providers.
/// This decouples UI and domain logic from any specific vendor (Firebase, Supabase, etc.).
abstract class AuthService {
  /// Initializes authentication SDK services.
  Future<void> initialize();

  /// Retrieves the currently authenticated user session if available.
  AuthUser? getCurrentUser();

  /// Stream emitting changes to authentication state.
  Stream<AuthUser?> authStateChanges();

  /// Requests SMS OTP for the given E.164 phone number.
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  });

  /// Verifies an SMS OTP token using the active verification ID.
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  });

  /// Signs out of the active user authentication session.
  Future<void> signOut();
}
