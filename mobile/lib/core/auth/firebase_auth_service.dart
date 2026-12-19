import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'auth_service.dart';
import 'auth_state.dart';

/// Firebase implementation of [AuthService].
class FirebaseAuthService implements AuthService {
  final FirebaseAuth? _injectedFirebaseAuth;

  // Resolve the default app only when an auth operation starts. If native
  // Firebase initialization fails, repository construction must still work
  // so the router can present Welcome and allow local guest scoring.
  FirebaseAuth get _firebaseAuth =>
      _injectedFirebaseAuth ?? FirebaseAuth.instance;

  FirebaseAuthService({FirebaseAuth? firebaseAuth})
      : _injectedFirebaseAuth = firebaseAuth;

  @override
  Future<void> initialize() async {
    debugPrint('[TurfScore][ORDER] step=2 FirebaseInitialized');
  }

  @override
  AuthUser? getCurrentUser() {
    final user = _firebaseAuth.currentUser;
    if (user == null) return null;
    return _mapFirebaseUser(user);
  }

  @override
  Stream<AuthUser?> authStateChanges() {
    return _firebaseAuth.authStateChanges().map((user) {
      if (user == null) return null;
      return _mapFirebaseUser(user);
    });
  }

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {
    try {
      await initialize();
      debugPrint('[TurfScore:FirebaseAuthService] Requesting SMS verification for $phoneNumber');
      await _firebaseAuth.verifyPhoneNumber(
        phoneNumber: phoneNumber,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (PhoneAuthCredential credential) async {
          debugPrint('[TurfScore:FirebaseAuthService] Automatic phone verification completed.');
          try {
            final userCredential = await _firebaseAuth.signInWithCredential(credential);
            final user = userCredential.user;
            if (user != null) {
              onAutoVerified(_mapFirebaseUser(user));
            }
          } catch (e) {
            onError(mapFirebaseAuthException(e));
          }
        },
        verificationFailed: (FirebaseAuthException e) {
          debugPrint('[TurfScore:FirebaseAuthService] Phone verification failed: ${e.code} - ${e.message}');
          onError(mapFirebaseAuthException(e));
        },
        codeSent: (String verificationId, int? resendToken) {
          debugPrint('[TurfScore:FirebaseAuthService] OTP code sent successfully (ID: $verificationId)');
          onCodeSent(verificationId, resendToken);
        },
        codeAutoRetrievalTimeout: (String verificationId) {
          debugPrint('[TurfScore:FirebaseAuthService] Auto retrieval timeout reached for verification ID $verificationId');
        },
      );
    } catch (e) {
      debugPrint('[TurfScore:FirebaseAuthService] Error requesting OTP: $e');
      onError(mapFirebaseAuthException(e));
    }
  }

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    try {
      debugPrint('[TurfScore:FirebaseAuthService] Verifying OTP code for $phoneNumber');
      final credential = PhoneAuthProvider.credential(
        verificationId: verificationId,
        smsCode: smsCode,
      );

      final userCredential = await _firebaseAuth.signInWithCredential(credential);
      final user = userCredential.user;

      if (user == null) {
        throw Exception('That verification code is incorrect or has expired. Please try again.');
      }

      debugPrint('[TurfScore:FirebaseAuthService] OTP verification succeeded for Firebase UID ${user.uid}');
      return _mapFirebaseUser(user);
    } catch (e) {
      debugPrint('[TurfScore:FirebaseAuthService] OTP verification error: $e');
      throw Exception(mapFirebaseAuthException(e));
    }
  }

  @override
  Future<void> signOut() async {
    debugPrint('[TurfScore:FirebaseAuthService] Signing out of Firebase Auth session.');
    await _firebaseAuth.signOut();
  }

  /// Maps Firebase authentication exceptions to clean, user-facing error messages.
  static String mapFirebaseAuthException(Object error) {
    if (error is FirebaseAuthException) {
      switch (error.code) {
        case 'invalid-phone-number':
          return 'Please enter a valid mobile number.';
        case 'too-many-requests':
          return 'Too many verification attempts. Please wait a few minutes before trying again.';
        case 'quota-exceeded':
          return 'Verification service is temporarily unavailable. Please try again later.';
        case 'invalid-verification-code':
        case 'invalid-verification-id':
          return 'That verification code is incorrect or has expired. Please try again.';
        case 'session-expired':
          return 'Your verification session expired. Please request a new code.';
        case 'network-request-failed':
          return 'Unable to connect. Please check your internet connection.';
        default:
          if (error.message != null && error.message!.isNotEmpty) {
            return error.message!;
          }
      }
    }

    final errStr = error.toString().toLowerCase();
    if (errStr.contains('socketexception') ||
        errStr.contains('network') ||
        errStr.contains('connection refused') ||
        errStr.contains('timeout')) {
      return 'Unable to connect. Please check your internet connection and try again.';
    }

    if (errStr.contains('invalid verification code') ||
        errStr.contains('invalid-verification-code') ||
        errStr.contains('bad format')) {
      return 'That verification code is incorrect or has expired. Please try again.';
    }

    return 'Something went wrong while processing your request. Please try again.';
  }

  static AuthUser _mapFirebaseUser(User user) {
    return AuthUser(
      id: user.uid,
      phoneNumber: user.phoneNumber,
      mode: AuthMode.authenticated,
      createdAt: user.metadata.creationTime,
    );
  }
}
