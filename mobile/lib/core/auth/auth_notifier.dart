import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../main.dart';
import '../services/push_notification_service.dart';
import 'auth_repository.dart';
import 'auth_state.dart';

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  final db = ref.watch(databaseProvider);
  return AuthRepository(prefs, db: db);
});

final authNotifierProvider =
    StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final repo = ref.watch(authRepositoryProvider);
  return AuthNotifier(repo, null, ref);
});

class AuthNotifier extends StateNotifier<AuthState> {
  final AuthRepository _repository;
  final Ref? _ref;

  AuthNotifier(this._repository, [AuthState? initialState, Ref? ref])
      : _ref = ref,
        super(initialState ?? AuthState.initializing()) {
    if (initialState == null) {
      init();
    }
  }

  void _onAuthenticated() {
    try {
      _ref?.read(pushNotificationServiceProvider).registerDevice();
    } catch (e) {
      debugPrint('[TurfScore:AuthNotifier] Push registration warning on login: $e');
    }
  }

  Future<void> init() async {
    state = state.copyWith(isLoading: true, clearErrorMessage: true);
    try {
      final initialState = await _repository.getInitialAuthState();
      state = initialState;
      if (initialState.mode == AuthMode.authenticated) {
        _onAuthenticated();
      }
    } catch (e) {
      state = AuthState.unauthenticated();
    }
  }

  /// Clears any transient error message.
  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearErrorMessage: true);
    }
  }

  /// Continue app usage as Guest.
  Future<void> continueAsGuest() async {
    state = state.copyWith(isLoading: true, clearErrorMessage: true);
    await _repository.setGuestMode();
    state = AuthState.guest();
  }

  Future<void> _recordGuestBackupIntent(AuthUser user) async {
    final uid = user.id;
    if (!state.isGuest || uid == null || uid.isEmpty) return;
    await _ref?.read(sharedPrefsProvider).setBool('guest_backup_requested_$uid', true);
  }

  /// Sends Phone SMS OTP using Firebase Phone Auth.
  Future<bool> sendPhoneOtp(String normalizedPhone) async {
    final completer = Completer<bool>();

    state = state.copyWith(
      isLoading: true,
      pendingPhoneNumber: normalizedPhone,
      clearErrorMessage: true,
    );

    try {
      await _repository.sendPhoneOtp(
        normalizedPhone: normalizedPhone,
        onCodeSent: (verificationId, resendToken) {
          state = state.copyWith(
            isLoading: false,
            verificationId: verificationId,
          );
          if (!completer.isCompleted) completer.complete(true);
        },
        onError: (errorMessage) {
          state = state.copyWith(
            isLoading: false,
            errorMessage: errorMessage,
          );
          if (!completer.isCompleted) completer.complete(false);
        },
        onAutoVerified: (authUser) async {
          await _recordGuestBackupIntent(authUser);
          state = AuthState.authenticated(authUser);
          if (!completer.isCompleted) completer.complete(true);
        },
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString().replaceAll('Exception: ', ''),
      );
      if (!completer.isCompleted) completer.complete(false);
    }

    return completer.future;
  }

  /// Verifies OTP code using stored verification ID.
  Future<bool> verifyPhoneOtp(String otpToken) async {
    if (state.isLoading || state.mode == AuthMode.authenticated) {
      return state.mode == AuthMode.authenticated;
    }
    final phone = state.pendingPhoneNumber;
    final verificationId = state.verificationId;

    if (phone == null || phone.isEmpty) {
      state = state.copyWith(errorMessage: 'Phone number is missing.');
      return false;
    }

    if (verificationId == null || verificationId.isEmpty) {
      state = state.copyWith(
        errorMessage: 'Verification session expired. Please request a new code.',
      );
      return false;
    }

    state = state.copyWith(isLoading: true, clearErrorMessage: true);
    try {
      final user = await _repository.verifyPhoneOtp(
        verificationId: verificationId,
        otpToken: otpToken,
        phone: phone,
      );
      await _recordGuestBackupIntent(user);
      state = AuthState.authenticated(user);
      _onAuthenticated();
      return true;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString().replaceAll('Exception: ', ''),
      );
      return false;
    }
  }

  /// Completes profile setup for newly registered users.
  Future<bool> completeProfileSetup(String displayName) async {
    final user = state.user;
    if (user == null || user.id == null) {
      state = state.copyWith(errorMessage: 'User session expired.');
      return false;
    }

    state = state.copyWith(isLoading: true, clearErrorMessage: true);
    try {
      final savedName = await _repository.upsertProfile(
        userId: user.id!,
        displayName: displayName.trim(),
        phone: user.phoneNumber ?? '',
      );

      final updatedUser = AuthUser(
        id: user.id,
        phoneNumber: user.phoneNumber,
        displayName: savedName,
        requiresProfileSetup: false,
        mode: AuthMode.authenticated,
        createdAt: user.createdAt,
      );

      state = AuthState.authenticated(updatedUser);
      _onAuthenticated();
      return true;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e is StateError
            ? e.message
            : e.toString().replaceFirst('Exception: ', ''),
      );
      return false;
    }
  }

  /// Sign out without destroying local SQLite data.
  Future<void> signOut() async {
    state = state.copyWith(isLoading: true);
    try {
      await _ref?.read(pushNotificationServiceProvider).deactivateCurrentDevice();
    } catch (e) {
      debugPrint('[TurfScore:AuthNotifier] Push deactivation warning on signOut: $e');
    }
    try {
      await _repository.signOut();
    } catch (e) {
      debugPrint('[TurfScore:AuthNotifier] Error during signOut repository call: $e');
    } finally {
      state = AuthState.unauthenticated();
    }
  }
}
