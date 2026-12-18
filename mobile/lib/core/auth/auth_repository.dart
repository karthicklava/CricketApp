import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import '../services/supabase_service.dart';
import '../utils/phone_number_util.dart';
import '../../data/cloud/repositories/cloud_identity_repository.dart';
import '../../data/local/database.dart';
import 'auth_service.dart';
import 'auth_state.dart';
import 'firebase_auth_service.dart';
import 'firebase_role_claim_service.dart';

typedef FirebaseRoleClaimEnsurer = Future<void> Function(String firebaseUid);
typedef AccountSessionVerifier = Future<bool?> Function(String firebaseUid);

class AuthRepository {
  final SharedPreferences _prefs;
  final AuthService _authService;
  final CloudIdentityRepository _identityRepository;
  final AppDatabase? _legacyDatabase;
  final AppDatabase? Function(String uid)? accountDatabase;
  final bool usesAccountScopedStorage;
  final FirebaseRoleClaimEnsurer? roleClaimEnsurer;
  final AccountSessionVerifier? accountSessionVerifier;

  static const String keyUserMode = 'auth_user_mode';
  static const String keyUserDisplayName = 'auth_user_display_name';
  static const String keyUserPhone = 'auth_user_phone';
  static const String keyUserDisplayNameOwner = 'auth_user_display_name_owner';
  static const String keyLegacyPersonalizationName = 'profile_user_name';
  static const String keyPendingAccountDeletionUid =
      'auth_pending_account_deletion_uid';

  AuthRepository(
    this._prefs, {
    AuthService? authService,
    CloudIdentityRepository? identityRepository,
    AppDatabase? db,
    this.accountDatabase,
    this.usesAccountScopedStorage = false,
    this.roleClaimEnsurer,
    this.accountSessionVerifier,
  })  : _authService = authService ?? FirebaseAuthService(),
        _identityRepository = identityRepository ?? CloudIdentityRepository(),
        _legacyDatabase = db;

  AuthService get authService => _authService;

  /// Helper to normalize phone numbers into E.164 format via centralized utility.
  static String normalizePhoneNumber(String dialCode, String rawNumber) {
    final trimmed = rawNumber.trim();
    if (trimmed.startsWith('+')) {
      return PhoneNumberUtil.normalize(
        trimmed,
        defaultCountryCode: dialCode,
      );
    }

    final cleanDialCode = dialCode.trim().startsWith('+')
        ? dialCode.trim()
        : '+${dialCode.trim()}';
    final codeDigits = cleanDialCode.replaceAll(RegExp(r'\D'), '');
    final rawDigits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (codeDigits.isNotEmpty &&
        rawDigits.length == 10 + codeDigits.length &&
        rawDigits.startsWith(codeDigits)) {
      return PhoneNumberUtil.normalize(
        trimmed,
        defaultCountryCode: cleanDialCode,
      );
    }

    return PhoneNumberUtil.normalize(
      '$cleanDialCode$trimmed',
      defaultCountryCode: cleanDialCode,
    );
  }

  /// Helper to safely mask phone numbers for development/debug logs.
  static String maskPhoneNumber(String phone) {
    final clean = phone.trim();
    if (clean.length <= 4) return '****';
    final last4 = clean.substring(clean.length - 4);
    final prefix = clean.startsWith('+') ? clean.substring(0, 3) : '';
    return '$prefix******$last4';
  }

  /// Checks active authentication session on app startup.
  Future<AuthState> getInitialAuthState() async {
    try {
      await _authService.initialize();
      var currentUser = _authService.getCurrentUser();

      // If local Firebase sign-out was interrupted after a deletion request
      // was accepted, never restore that account into the app on restart.
      final pendingDeletionUid = _prefs.getString(keyPendingAccountDeletionUid);
      if (pendingDeletionUid != null) {
        if (currentUser?.id == pendingDeletionUid) {
          try {
            await _authService.signOut();
            currentUser = null;
          } catch (error) {
            debugPrint(
              '[TurfScore:AuthRepository] Pending deletion sign-out retry failed: ${error.runtimeType}',
            );
            // Keep the durable fence and fail closed if local Firebase sign-out
            // cannot be completed. Never restore this account into the UI.
            return AuthState.unauthenticated();
          }
        }
        if (currentUser?.id != pendingDeletionUid) {
          await _prefs.remove(keyPendingAccountDeletionUid);
        }
      }

      if (currentUser != null && currentUser.id != null) {
        debugPrint('[TurfScore][ORDER] step=3 FirebaseUserAvailable');

        final uid = currentUser.id!;
        final active = await verifyAccountSession(uid);
        if (active == false) {
          await signOutAfterDeletion(uid);
          return AuthState.unauthenticated();
        }
        await _ensureFirebaseSupabaseRole(uid);

        final cachedPhone =
            currentUser.phoneNumber ?? _prefs.getString(keyUserPhone) ?? '';
        final profile = await _resolveProfile(currentUser);
        final name = profile.name;
        if (name != null) await _cacheProfileName(currentUser.id!, name);
        final authUser = AuthUser(
          id: currentUser.id,
          phoneNumber: cachedPhone,
          displayName: profile.name,
          requiresProfileSetup: profile.requiresSetup,
          mode: AuthMode.authenticated,
          createdAt: currentUser.createdAt,
        );
        await _prefs.setString(keyUserMode, 'authenticated');
        return AuthState.authenticated(authUser);
      }
    } catch (e) {
      debugPrint('[TurfScore:AuthRepository] Session restore check error: $e');
    }

    // Do NOT restore guest mode across app restarts.
    // Non-authenticated users must see the Welcome screen on every fresh app launch.
    return AuthState.unauthenticated();
  }

  /// Removes guest mode preferences on sign out.
  Future<void> clearGuestMode() async {
    await _prefs.remove(keyUserMode);
  }

  /// Mark local auth state as Guest in-memory for the active session.
  Future<void> setGuestMode() async {
    await _prefs.remove(keyUserMode);
  }

  /// Requests Phone SMS OTP using the active [AuthService].
  Future<void> sendPhoneOtp({
    required String normalizedPhone,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {
    debugPrint(
      '[TurfScore:AuthRepository] Requesting Phone OTP for ${maskPhoneNumber(normalizedPhone)}',
    );
    await _authService.sendPhoneOtp(
      phoneNumber: normalizedPhone,
      onCodeSent: onCodeSent,
      onError: onError,
      onAutoVerified: (authUser) async {
        final syncedUser =
            await _onUserAuthenticated(authUser, normalizedPhone);
        onAutoVerified(syncedUser);
      },
    );
  }

  bool _isVerifyingOtp = false;

  /// Verifies Phone SMS OTP using the active [AuthService].
  Future<AuthUser> verifyPhoneOtp({
    required String verificationId,
    required String otpToken,
    required String phone,
  }) async {
    if (_isVerifyingOtp) {
      throw Exception('Verification request already in progress.');
    }
    _isVerifyingOtp = true;
    try {
      debugPrint(
        '[TurfScore:AuthRepository] Verifying OTP for ${maskPhoneNumber(phone)}',
      );
      final user = await _authService.verifyOtp(
        verificationId: verificationId,
        smsCode: otpToken,
        phoneNumber: phone,
      );

      return await _onUserAuthenticated(user, phone);
    } finally {
      _isVerifyingOtp = false;
    }
  }

  /// Internal helper to sync user profile and persist session prefs.
  Future<AuthUser> _onUserAuthenticated(AuthUser user, String phone) async {
    if (user.id == null) return user;

    final normalizedPhone = PhoneNumberUtil.normalize(phone);

    await _ensureFirebaseSupabaseRole(user.id!);
    if (await verifyAccountSession(user.id!) == false) {
      if (_authService.getCurrentUser()?.id == user.id) {
        await signOutAfterDeletion(user.id!);
      }
      throw StateError('This account has been deleted or is pending deletion.');
    }

    // The role-claim service has refreshed the token before any Supabase
    // identity or profile query runs.
    try {
      final fbUser = fb.FirebaseAuth.instance.currentUser;
      final rawToken = await fbUser?.getIdToken(true);
      if (rawToken != null) {
        _logSafeJwtMetadata(rawToken);
      }
    } catch (e) {
      debugPrint('[TurfScore:AuthRepository] Token force-refresh error: $e');
    }

    // 2. Diagnostic RPC call to test JWT role propagation on real device
    try {
      final client = SupabaseService.client;
      if (client != null) {
        debugPrint('[TurfScore][ORDER] step=9 DebugIdentityRPCStarted');
        final diagResult = await client.rpc('verify_firebase_jwt_auth_rpc');
        debugPrint('''[TurfScore][AUTH_DEBUG][DB_IDENTITY_RAW]
type=${diagResult.runtimeType}
result=$diagResult''');
      }
    } catch (diagErr, diagStack) {
      debugPrint('''[TurfScore][AUTH_DEBUG][DB_IDENTITY_ERROR]
error=$diagErr
stack=$diagStack''');
    }

    final profile = await _resolveProfile(user);

    // A profile row can survive an interrupted signup while its canonical
    // player row is missing. Repair it immediately after Firebase verifies
    // this account, before navigation can leave the authenticated flow.
    // This RPC derives the trusted phone from the Firebase JWT and is
    // idempotent; it does not use a searched or client-asserted phone number.
    if (profile.name != null &&
        normalizedPhone.isNotEmpty &&
        SupabaseService.isInitialized) {
      try {
        await _identityRepository
            .syncUserIdentity(
              firebaseUid: user.id,
              rawPhone: normalizedPhone,
              displayName: profile.name,
            )
            .timeout(const Duration(seconds: 8));
      } catch (error) {
        debugPrint(
          '[TurfScore:AuthRepository] Identity repair deferred: ${error.runtimeType}',
        );
      }
    }

    // Leave profile creation to explicit onboarding. Existing profiles are
    // resolved above and their canonical identities are repaired on sign-in.
    final authUser = AuthUser(
      id: user.id,
      phoneNumber: normalizedPhone,
      displayName: profile.name,
      requiresProfileSetup: profile.requiresSetup,
      mode: AuthMode.authenticated,
      createdAt: user.createdAt,
    );

    await _prefs.setString(keyUserMode, 'authenticated');
    await _prefs.setString(keyUserPhone, normalizedPhone);
    final name = profile.name;
    if (name != null) await _cacheProfileName(user.id!, name);
    return authUser;
  }

  /// Returns false only when the identity is no longer authorized.
  /// A timeout or unavailable backend leaves an existing offline session usable.
  Future<bool?> verifyAccountSession(String expectedUid) async {
    final verifier = accountSessionVerifier;
    if (verifier != null) return verifier(expectedUid);
    if (_authService is! FirebaseAuthService) return null;

    try {
      final user = fb.FirebaseAuth.instance.currentUser;
      if (user == null || user.uid != expectedUid) return false;
      // Cached Firebase users can outlive a remote account deletion.
      final token = await user.getIdToken(true).timeout(const Duration(seconds: 6));
      if (token == null || token.isEmpty) return false;
      if (fb.FirebaseAuth.instance.currentUser?.uid != expectedUid) return false;
      final client = SupabaseService.client;
      if (client == null) return null;
      // This RPC returns null while deletion is pending and during the
      // stale-token suppression window after the Firebase account is removed.
      final activeUid = await client
          .rpc('current_firebase_uid')
          .timeout(const Duration(seconds: 6));
      return activeUid == expectedUid;
    } on fb.FirebaseAuthException catch (error) {
      if (const {
        'user-not-found', 'user-disabled', 'user-token-expired',
        'invalid-user-token', 'invalid-refresh-token', 'user-signed-out',
      }.contains(error.code)) return false;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureFirebaseSupabaseRole(String expectedUid) async {
    final injectedEnsurer = roleClaimEnsurer;
    if (injectedEnsurer != null) {
      await injectedEnsurer(expectedUid);
      return;
    }
    // Alternate AuthService implementations are used by tests and do not have
    // a Firebase ID token to refresh. Only the production Firebase adapter
    // performs this Supabase custom-role synchronization.
    if (_authService is! FirebaseAuthService) return;
    final firebaseUser = fb.FirebaseAuth.instance.currentUser;
    if (firebaseUser == null || firebaseUser.uid != expectedUid) {
      throw StateError('Your verified sign-in expired. Please sign in again.');
    }
    await FirebaseRoleClaimService(
      readIdToken: (forceRefresh) => firebaseUser.getIdToken(forceRefresh),
    ).ensureAuthenticatedRole();
  }

  Future<({String? name, bool requiresSetup})> _resolveProfile(
      AuthUser user) async {
    final cachedOwner = _prefs.getString(keyUserDisplayNameOwner);
    final verifiedPhone = PhoneNumberUtil.normalizeOptional(user.phoneNumber);
    final legacyCacheMatches = cachedOwner == null &&
        _prefs.getString(keyUserMode) == 'authenticated' &&
        verifiedPhone != null &&
        PhoneNumberUtil.areEqual(verifiedPhone, _prefs.getString(keyUserPhone));
    final cachedName = cachedOwner == user.id || legacyCacheMatches
        ? AuthUser.usableDisplayName(_prefs.getString(keyUserDisplayName))
        : null;
    final fallback = cachedName ?? AuthUser.usableDisplayName(user.displayName);
    try {
      final profile = await fetchProfile(user.id!);
      final cloudName =
          AuthUser.usableDisplayName(profile?['display_name'] as String?);
      final name = cloudName ??
          (profile == null
              ? null
              : cachedName ??
                  (legacyCacheMatches
                      ? await _verifiedLegacyPlayerName(user.id!, verifiedPhone)
                      : null));
      final requiresSetup = name == null;
      debugPrint(
          '[TurfScore][PROFILE_LOOKUP] found=${profile != null} needsSetup=$requiresSetup');
      return (name: name, requiresSetup: requiresSetup);
    } catch (error) {
      debugPrint(
          '[TurfScore][PROFILE_LOOKUP] unavailable type=${error.runtimeType}');
      // Keep already named accounts usable offline. A nameless account
      // must verify its profile before it can enter the authenticated app.
      return (name: fallback, requiresSetup: fallback == null);
    }
  }

  Future<String?> _verifiedLegacyPlayerName(
      String uid, String? verifiedPhone) async {
    final localName = AuthUser.usableDisplayName(
      _prefs.getString(keyLegacyPersonalizationName),
    );
    final db = accountDatabase?.call(uid) ?? _legacyDatabase;
    if (verifiedPhone == null || localName == null || db == null) return null;

    final matchingPlayers = (await db.getAllPlayers())
        .where(
            (player) => PhoneNumberUtil.areEqual(player.phone, verifiedPhone))
        .toList();
    if (matchingPlayers.length != 1) return null;
    final playerName = AuthUser.usableDisplayName(matchingPlayers.single.name);
    return playerName?.toLowerCase() == localName.toLowerCase()
        ? playerName
        : null;
  }

  /// A successful empty lookup is distinct from an unavailable request.
  Future<Map<String, dynamic>?> fetchProfile(String userId) async {
    debugPrint('[TurfScore][ORDER] step=6 FetchProfileStarted');
    final client = SupabaseService.client;
    if (client == null) throw StateError('Cloud profile lookup unavailable.');
    final isUuid = RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
        .hasMatch(userId);
    final profile = await client
        .from('profiles')
        .select()
        .eq(isUuid ? 'id' : 'firebase_uid', userId)
        .filter('deleted_at', 'is', null)
        .maybeSingle();
    if (profile != null || isUuid) return profile;

    // This existing RLS helper resolves only the authenticated caller and
    // does not create or modify a profile.
    final profileId = await client.rpc('current_profile_id');
    if (profileId is! String || profileId.isEmpty) return null;
    final resolvedProfile = await client
        .from('profiles')
        .select()
        .eq('id', profileId)
        .filter('deleted_at', 'is', null)
        .maybeSingle();
    if (resolvedProfile == null) {
      throw StateError('Cloud profile details unavailable.');
    }
    return resolvedProfile;
  }

  void _logSafeJwtMetadata(String? token) {
    if (token == null || token.isEmpty) {
      debugPrint('''[TurfScore][AUTH_DEBUG][JWT_META]
tokenPresent=false
tokenLength=0''');
      return;
    }

    try {
      final parts = token.split('.');
      final partsCount = parts.length;
      if (partsCount < 2) {
        debugPrint('''[TurfScore][AUTH_DEBUG][JWT_META_ERROR]
reason=invalid_jwt_parts_count
tokenLength=${token.length}
parts=$partsCount''');
        return;
      }

      Map<String, dynamic> decodePart(String part) {
        String normalized = part.replaceAll('-', '+').replaceAll('_', '/');
        while (normalized.length % 4 != 0) {
          normalized += '=';
        }
        final bytes = base64.decode(normalized);
        final str = utf8.decode(bytes);
        return jsonDecode(str) as Map<String, dynamic>;
      }

      final header = decodePart(parts[0]);
      final payload = decodePart(parts[1]);

      final alg = header['alg']?.toString() ?? 'UNKNOWN';
      final kid = header['kid']?.toString() ?? 'UNKNOWN';
      final iss = payload['iss']?.toString() ?? 'UNKNOWN';
      final aud = payload['aud']?.toString() ?? 'UNKNOWN';
      final sub = payload['sub']?.toString() ?? 'UNKNOWN';
      final role = payload['role']?.toString() ?? 'NONE';
      final exp = payload['exp']?.toString() ?? 'UNKNOWN';
      final iat = payload['iat']?.toString() ?? 'UNKNOWN';

      debugPrint('''[TurfScore][AUTH_DEBUG][JWT_META]
tokenPresent=true
tokenLength=${token.length}
parts=$partsCount
alg=$alg
kid=$kid
iss=$iss
aud=$aud
sub=$sub
role=$role
exp=$exp
iat=$iat''');
    } catch (e, stackTrace) {
      debugPrint('''[TurfScore][AUTH_DEBUG][JWT_META_ERROR]
error=$e
stack=$stackTrace''');
    }
  }

  Future<void> _cacheProfileName(String userId, String displayName) async {
    await _prefs.remove(keyUserDisplayNameOwner);
    await _prefs.setString(keyUserDisplayName, displayName);
    await _prefs.setString(keyUserDisplayNameOwner, userId);
  }

  Future<Map<String, dynamic>?> fetchGuestProfileSetup() async {
    final client = SupabaseService.client;
    if (client == null) return null;
    try {
      final result = await client.rpc('get_guest_player_profile_setup_rpc');
      return result as Map<String, dynamic>?;
    } on PostgrestException catch (error) {
      if (!_isMissingSetupRpc(error)) rethrow;
      return null;
    }
  }

  bool _isMissingSetupRpc(PostgrestException error) =>
      error.code == 'PGRST202' || error.code == '42883';

  /// Completes profile setup only after confirming the authenticated account.
  Future<String> upsertProfile({
    required String userId,
    required String displayName,
    required String phone,
    Map<String, String>? playingDetails,
  }) async {
    final name = AuthUser.usableDisplayName(displayName);
    if (name == null) throw StateError('Please enter your player name.');
    var setupStage = 'refresh_auth';

    try {
      await fb.FirebaseAuth.instance.currentUser?.getIdToken(true);
    } catch (_) {
      // The authenticated profile lookup below is authoritative.
    }
    try {
      setupStage = 'lookup_existing_profile';
      final existing = await fetchProfile(userId);
      final existingName =
          AuthUser.usableDisplayName(existing?['display_name'] as String?);
      if (existingName != null) {
        await _cacheProfileName(userId, existingName);
        return existingName;
      }

      final client = SupabaseService.client;
      String? profileId;
      if (playingDetails != null && client != null) {
        try {
          setupStage = 'complete_profile_rpc';
          final result = await client.rpc('complete_player_profile_setup_rpc',
              params: {'p_name': name, ...playingDetails});
          profileId = (result as Map<String, dynamic>)['profile_id'] as String;
        } on PostgrestException catch (error) {
          if (!_isMissingSetupRpc(error)) rethrow;
        }
      }
      if (profileId == null) {
        setupStage = 'sync_identity_fallback';
        final result = await _identityRepository.syncUserIdentity(
          rawPhone: phone,
          displayName: name,
        );
        if (result == null || result.profileId.isEmpty || result.hasConflict) {
          throw StateError('Profile setup was not accepted.');
        }
        profileId = result.profileId;
      }
      setupStage = 'verify_saved_profile';
      final saved = await fetchProfile(userId);
      final savedName =
          AuthUser.usableDisplayName(saved?['display_name'] as String?);
      if (savedName == null || saved?['id'] != profileId) {
        throw StateError('Saved profile could not be verified.');
      }
      await _cacheProfileName(userId, savedName);
      return savedName;
    } catch (error) {
      final code = error is PostgrestException ? error.code : 'not_postgrest';
      final constraint = error is PostgrestException
          ? RegExp(r'unique constraint "([^"]+)"')
                  .firstMatch(error.message)
                  ?.group(1) ??
              'unknown'
          : 'not_applicable';
      debugPrint(
        '[TurfScore][PROFILE_SETUP] failed stage=$setupStage type=${error.runtimeType} code=$code constraint=$constraint',
      );
      throw StateError(
        'TurfScore could not verify your account profile. Please try again shortly.',
      );
    }
  }

  /// Leaves a shared database intact. A populated database must stay bound
  /// to the active account until account-scoped storage is available.
  Future<void> ensureCanSignOut() async {
    if (!usesAccountScopedStorage &&
        await _legacyDatabase?.hasLocalScoringData() == true) {
      throw StateError(
        'Sign out is unavailable while this device contains local scoring data.',
      );
    }
  }

  Future<void> signOut() async {
    await ensureCanSignOut();
    await _authService.signOut();
    SupabaseService.clearProfileCache();
    await _prefs.setString(keyUserMode, 'unauthenticated');
    await _prefs.remove(keyUserDisplayName);
    await _prefs.remove(keyUserDisplayNameOwner);
    await _prefs.remove(keyUserPhone);
  }

  /// Leaves the deleting account locally without applying normal sign-out's
  /// unsynced-data block. Its account-scoped database is retained but inactive.
  Future<void> signOutAfterDeletion(String uid) async {
    await _prefs.setString(keyPendingAccountDeletionUid, uid);
    await _prefs.setString(keyUserMode, 'unauthenticated');
    await _prefs.remove(keyUserDisplayName);
    await _prefs.remove(keyUserDisplayNameOwner);
    await _prefs.remove(keyUserPhone);
    SupabaseService.clearProfileCache();

    await _authService.signOut();
    await _prefs.remove(keyPendingAccountDeletionUid);
  }
}
