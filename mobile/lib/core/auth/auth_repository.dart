import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/supabase_service.dart';
import '../utils/phone_number_util.dart';
import '../../data/cloud/repositories/cloud_identity_repository.dart';
import '../../data/local/database.dart';
import 'auth_service.dart';
import 'auth_state.dart';
import 'firebase_auth_service.dart';

class AuthRepository {
  final SharedPreferences _prefs;
  final AuthService _authService;
  final CloudIdentityRepository _identityRepository;
  final AppDatabase? _db;

  static const String keyUserMode = 'auth_user_mode';
  static const String keyUserDisplayName = 'auth_user_display_name';
  static const String keyUserPhone = 'auth_user_phone';

  AuthRepository(
    this._prefs, {
    AuthService? authService,
    CloudIdentityRepository? identityRepository,
    AppDatabase? db,
  })  : _authService = authService ?? FirebaseAuthService(),
        _identityRepository = identityRepository ?? CloudIdentityRepository(),
        _db = db;

  AuthService get authService => _authService;

  /// Helper to normalize phone numbers into E.164 format via centralized utility.
  static String normalizePhoneNumber(String dialCode, String rawNumber) {
    return PhoneNumberUtil.normalize('$dialCode$rawNumber');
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
      final currentUser = _authService.getCurrentUser();

      if (currentUser != null && currentUser.id != null) {
        debugPrint('[TurfScore][ORDER] step=3 FirebaseUserAvailable');

        final cachedPhone =
            currentUser.phoneNumber ?? _prefs.getString(keyUserPhone) ?? '';
        final profile = await _resolveProfile(currentUser);
        final name = profile.name;
        if (name != null) await _prefs.setString(keyUserDisplayName, name);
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

    // 1. Force refresh once to obtain the custom role claim from Firebase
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

    // Leave profile creation to explicit onboarding. Existing accounts are
    // resolved before navigation, and their identity is synced on Home.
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
    if (name != null) await _prefs.setString(keyUserDisplayName, name);
    return authUser;
  }

  Future<({String? name, bool requiresSetup})> _resolveProfile(
      AuthUser user) async {
    final fallback =
        AuthUser.usableDisplayName(_prefs.getString(keyUserDisplayName)) ??
            AuthUser.usableDisplayName(user.displayName);
    try {
      final profile = await fetchProfile(user.id!);
      final cloudName =
          AuthUser.usableDisplayName(profile?['display_name'] as String?);
      final name = cloudName ?? fallback;
      final requiresSetup = profile == null && name == null;
      debugPrint(
          '[TurfScore][PROFILE_LOOKUP] found=${profile != null} needsSetup=$requiresSetup');
      return (name: name, requiresSetup: requiresSetup);
    } catch (error) {
      debugPrint(
          '[TurfScore][PROFILE_LOOKUP] unavailable type=${error.runtimeType}');
      // An unavailable lookup does not prove this is a new account.
      return (name: fallback, requiresSetup: false);
    }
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
    return profileId is String && profileId.isNotEmpty
        ? {'id': profileId}
        : null;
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

  /// Synchronizes profile record via secure identity RPC instead of direct table upserts.
  Future<void> upsertProfile({
    required String userId,
    required String displayName,
    required String phone,
  }) async {
    await _prefs.setString(keyUserDisplayName, displayName);
    try {
      await _identityRepository.syncUserIdentity(
        rawPhone: phone,
        displayName: displayName,
      );
    } catch (e) {
      debugPrint(
          '[TurfScore:AuthRepository] Identity sync warning (offline): $e');
    }
  }

  /// Signs out of the authentication session and isolates local SQLite dataset.
  Future<void> signOut() async {
    try {
      await _authService.signOut();
    } catch (e) {
      debugPrint('[TurfScore:AuthRepository] Sign out warning: $e');
    }
    SupabaseService.clearProfileCache();
    await _prefs.setString(keyUserMode, 'unauthenticated');
    await _prefs.remove(keyUserDisplayName);
    await _prefs.remove(keyUserPhone);
    if (_db != null) {
      try {
        await _db!.clearAllData();
      } catch (e) {
        debugPrint(
            '[TurfScore:AuthRepository] Clear local db on signOut error: $e');
      }
    }
  }
}
