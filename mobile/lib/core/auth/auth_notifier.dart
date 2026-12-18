import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../main.dart';
import '../../data/local/scoring_store_scope.dart';
import '../services/analytics_service.dart';
import '../services/crashlytics_service.dart';
import '../services/push_notification_service.dart';
import 'auth_repository.dart';
import 'auth_state.dart';

final Provider<AuthRepository> authRepositoryProvider =
    Provider<AuthRepository>((ref) {
  final prefs = ref.watch(sharedPrefsProvider);
  final stores = ref.watch(scoringStoreScopeProvider);
  if (stores == null)
    return AuthRepository(prefs, db: ref.watch(databaseProvider));
  return AuthRepository(
    prefs,
    accountDatabase: (uid) =>
        stores.databaseFor(ScoringStoreScope.account(uid)),
    usesAccountScopedStorage: true,
  );
});

final StateNotifierProvider<AuthNotifier, AuthState> authNotifierProvider =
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
      debugPrint(
          '[TurfScore:AuthNotifier] Push registration warning on login: $e');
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
    if (state.isGuest || state.isLoading) return;
    state = state.copyWith(isLoading: true, clearErrorMessage: true);
    await _ref?.read(scoringStoreScopeProvider)?.prepareGuest();
    await _repository.setGuestMode();
    state = AuthState.guest();
  }

  String? _blockedGuestBackupUid;

  bool takeGuestBackupConflict(String uid) {
    if (_blockedGuestBackupUid != uid) return false;
    _blockedGuestBackupUid = null;
    return true;
  }

  Future<void> _recordGuestBackupIntent(AuthUser user) async {
    final uid = user.id;
    _blockedGuestBackupUid = null;
    if (!state.isGuest || uid == null || uid.isEmpty) return;
    final prefs = _ref?.read(sharedPrefsProvider);
    if (prefs == null) return;
    final stores = _ref?.read(scoringStoreScopeProvider);
    if (stores != null) {
      if (!await stores.requestBackup(uid)) _blockedGuestBackupUid = uid;
      return;
    }
    await prefs.setBool('guest_backup_requested_$uid', true);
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
          AnalyticsService.logLoginSuccess(mode: 'authenticated');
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
        errorMessage:
            'Verification session expired. Please request a new code.',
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
      AnalyticsService.logLoginSuccess(mode: 'authenticated');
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
  Future<Map<String, dynamic>?> fetchGuestProfileSetup() =>
      _repository.fetchGuestProfileSetup();

  Future<bool> completeProfileSetup(
    String displayName, {
    Map<String, String>? playingDetails,
  }) async {
    final user = state.user;
    if (user == null || user.id == null) {
      state = state.copyWith(errorMessage: 'User session expired.');
      return false;
    }

    state = state.copyWith(isLoading: true, clearErrorMessage: true);
    try {
      final active = await _repository.verifyAccountSession(user.id!);
      if (state.user?.id != user.id || !state.isAuthenticated) return false;
      if (active == false) {
        await signOutAfterDeletion();
        return false;
      }
      final savedName = await _repository.upsertProfile(
        userId: user.id!,
        displayName: displayName.trim(),
        phone: user.phoneNumber ?? '',
        playingDetails: playingDetails,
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
      AnalyticsService.logOnboardingCompleted(role: playingDetails?['p_role']);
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

  /// Sign out only when local data can stay private.
  Future<bool> signOut() async {
    state = state.copyWith(isLoading: true, clearErrorMessage: true);
    try {
      await _repository.ensureCanSignOut();
      try {
        await _ref
            ?.read(pushNotificationServiceProvider)
            .deactivateCurrentDevice();
      } catch (error) {
        debugPrint('[TurfScore:AuthNotifier] Push deactivation failed: $error');
      }
      final stores = _ref?.read(scoringStoreScopeProvider);
      final uid = state.user?.id;
      await stores?.pauseAccountSync(uid);
      try {
        await _repository.signOut();
      } catch (_) {
        stores?.resumeAccountSync(uid);
        rethrow;
      }
      await AnalyticsService.clearAuthenticatedUser();
      await CrashlyticsService.clearTelemetryIdentity();
      state = AuthState.unauthenticated();
      return true;
    } catch (error) {
      debugPrint(
          '[TurfScore:AuthNotifier] Sign-out failed: ${error.runtimeType}');
      state = state.copyWith(
        isLoading: false,
        errorMessage:
            error is StateError ? error.message : 'Sign out failed. Try again.',
      );
      return false;
    }
  }

  /// Re-check on foreground refresh before provisioning or syncing.
  Future<bool> verifyActiveAccount(String uid) async {
    final active = await _repository.verifyAccountSession(uid);
    if (state.user?.id != uid || !state.isAuthenticated) return false;
    if (active == false) {
      await signOutAfterDeletion();
      return false;
    }
    // Offline scoring remains usable. Cloud sync must wait for verification.
    return active == true;
  }

  /// Immediately removes a deletion-requesting account from this device.
  /// Unlike ordinary sign-out, this preserves its local database in place and
  /// never resumes its synchronization queue.
  Future<bool> signOutAfterDeletion() async {
    final uid = state.user?.id;
    state = state.copyWith(isLoading: true, clearErrorMessage: true);

    if (uid != null) {
      try {
        final stores = _ref?.read(scoringStoreScopeProvider);
        await stores?.pauseAccountSync(uid);
      } catch (error) {
        debugPrint(
          '[TurfScore:AuthNotifier] Could not pause sync for deletion: ${error.runtimeType}',
        );
      }
      try {
        final pushService = _ref?.read(pushNotificationServiceProvider);
        await pushService?.deactivateCurrentDevice();
      } catch (error) {
        debugPrint(
          '[TurfScore:AuthNotifier] Push deactivation after deletion failed: ${error.runtimeType}',
        );
      }
    }

    try {
      if (uid == null || uid.isEmpty) {
        throw StateError(
            'The deleting account could not be identified locally.');
      }
      await _repository.signOutAfterDeletion(uid);
      await AnalyticsService.clearAuthenticatedUser();
      await CrashlyticsService.clearTelemetryIdentity();
      state = AuthState.unauthenticated();
      return true;
    } catch (error) {
      // The repository persists a pending-deletion fence before touching
      // Firebase, so a restart will retry sign-out rather than restore access.
      debugPrint(
        '[TurfScore:AuthNotifier] Local sign-out after deletion failed: ${error.runtimeType}',
      );
      state = AuthState.unauthenticated();
      return false;
    }
  }
}
