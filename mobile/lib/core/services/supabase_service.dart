import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/env_config.dart';

class SupabaseService {
  static bool _isInitialized = false;

  static bool get isInitialized => _isInitialized;

  static SupabaseClient? get client {
    if (!_isInitialized) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Initialize Supabase with the official external accessToken provider.
  /// If internet is unavailable or credentials are omitted, app startup continues
  /// normally with full offline functionality.
  static Future<void> initialize() async {
    if (!EnvConfig.hasSupabaseCredentials) {
      debugPrint('[TurfScore:SupabaseService] Omitted credentials. Running offline-only mode.');
      return;
    }

    try {
      debugPrint('[TurfScore:SupabaseService] Initializing Supabase client (${EnvConfig.supabaseUrl})...');
      await Supabase.initialize(
        url: EnvConfig.supabaseUrl,
        anonKey: EnvConfig.supabaseAnonKey,
        accessToken: () async {
          try {
            final user = fb.FirebaseAuth.instance.currentUser;
            final userPresent = user != null;
            final uid = user?.uid ?? 'NONE';
            if (user == null) {
              debugPrint('''[TurfScore][AUTH_DEBUG][SUPABASE_ACCESS_TOKEN_CALLBACK]
firebaseUserPresent=false
firebaseUid=NONE
tokenPresent=false
tokenLength=0
tokenRole=NONE
tokenIss=NONE
tokenAud=NONE
tokenExp=NONE''');
              return null;
            }
            final idToken = await user.getIdToken(false);
            final tokenPresent = idToken != null && idToken.isNotEmpty;
            final tokenLen = idToken?.length ?? 0;

            String role = 'NONE';
            String iss = 'NONE';
            String aud = 'NONE';
            String exp = 'NONE';

            if (tokenPresent) {
              try {
                final parts = idToken.split('.');
                if (parts.length >= 2) {
                  final payload = _safeDecodeJwtPart(parts[1]);
                  role = payload?['role']?.toString() ?? 'NONE';
                  iss = payload?['iss']?.toString() ?? 'NONE';
                  aud = payload?['aud']?.toString() ?? 'NONE';
                  exp = payload?['exp']?.toString() ?? 'NONE';
                }
              } catch (_) {}
            }

            debugPrint('''[TurfScore][AUTH_DEBUG][SUPABASE_ACCESS_TOKEN_CALLBACK]
firebaseUserPresent=$userPresent
firebaseUid=$uid
tokenPresent=$tokenPresent
tokenLength=$tokenLen
tokenRole=$role
tokenIss=$iss
tokenAud=$aud
tokenExp=$exp''');
            return idToken;
          } catch (e, stack) {
            debugPrint('[TurfScore:SupabaseService] accessToken callback error: $e\n$stack');
            return null;
          }
        },
        debug: kDebugMode,
      );
      _isInitialized = true;
      debugPrint('[TurfScore][ORDER] step=1 SupabaseInitialized (Third-Party Auth Active)');
      checkConnection().catchError((e) {
        debugPrint('[TurfScore:SupabaseService] Async connection check caught error: $e');
        return false;
      });
    } catch (e, stackTrace) {
      _isInitialized = false;
      debugPrint('[TurfScore:SupabaseService] Initialization failed (offline/error): $e\n$stackTrace');
    }
  }

  static String? _cachedProfileId;

  /// Resolves the authenticated user's public.profiles.id UUID.
  /// Never returns or substitutes Firebase UID.
  static Future<String?> resolveCurrentProfileId({bool forceRefresh = false}) async {
    final user = fb.FirebaseAuth.instance.currentUser;
    if (user == null) {
      _cachedProfileId = null;
      return null;
    }

    if (!forceRefresh && _cachedProfileId != null && _cachedProfileId!.isNotEmpty) {
      return _cachedProfileId;
    }

    if (!isInitialized || client == null) {
      return _cachedProfileId;
    }

    try {
      // 1. Query public.current_profile_id() RPC
      final rpcRes = await client!.rpc('current_profile_id');
      final rpcId = rpcRes?.toString();
      if (rpcId != null && rpcId.isNotEmpty && rpcId != 'null') {
        _cachedProfileId = rpcId;
        return rpcId;
      }

      // 2. Query public.profiles by firebase_uid
      final dbRes = await client!
          .from('profiles')
          .select('id')
          .eq('firebase_uid', user.uid)
          .maybeSingle();
      if (dbRes != null && dbRes['id'] != null) {
        final dbId = dbRes['id'].toString();
        _cachedProfileId = dbId;
        return dbId;
      }
    } catch (e) {
      debugPrint('[TurfScore:SupabaseService] Warning: Failed to resolve current profile ID: $e');
    }

    return _cachedProfileId;
  }

  /// Clears in-memory profile ID cache (e.g. on signOut)
  static void clearProfileCache() {
    _cachedProfileId = null;
  }

  /// Binds or unbinds the active Firebase ID token to Supabase client headers.
  /// Set [forceRefresh] to true only during auth error recovery.
  static Future<bool> bindFirebaseTokenHeaders({bool forceRefresh = false}) async {
    if (!isInitialized || client == null) return false;

    fb.User? firebaseUser;
    try {
      firebaseUser = fb.FirebaseAuth.instance.currentUser;
    } catch (_) {}

    final userPresent = firebaseUser != null;
    final uid = firebaseUser?.uid ?? 'NONE';

    if (firebaseUser == null) {
      client!.rest.headers.remove('Authorization');
      debugPrint('''[TurfScore][AUTH_DEBUG]
firebaseUserPresent=false
firebaseUid=NONE
tokenPresent=false
tokenLength=0
authHeaderPresent=false
authHeaderPrefix=NONE''');
      return false;
    }

    try {
      final idToken = await firebaseUser.getIdToken(forceRefresh);
      final tokenPresent = idToken != null && idToken.isNotEmpty;
      final tokenLen = idToken?.length ?? 0;

      if (tokenPresent) {
        debugPrint('[TurfScore][ORDER] step=4 TokenRetrieved');
        
        // Safe JWT metadata extraction (zero token exposure)
        String alg = 'UNKNOWN';
        String iss = 'UNKNOWN';
        String aud = 'UNKNOWN';
        String sub = 'UNKNOWN';
        dynamic exp;
        bool isExpired = false;
        try {
          final parts = idToken.split('.');
          if (parts.length >= 2) {
            final headerJson = _safeDecodeJwtPart(parts[0]);
            final payloadJson = _safeDecodeJwtPart(parts[1]);
            alg = headerJson?['alg']?.toString() ?? 'UNKNOWN';
            iss = payloadJson?['iss']?.toString() ?? 'UNKNOWN';
            aud = payloadJson?['aud']?.toString() ?? 'UNKNOWN';
            sub = payloadJson?['sub']?.toString() ?? 'UNKNOWN';
            exp = payloadJson?['exp'];
            if (exp is int) {
              final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
              isExpired = nowSec > exp;
            }
          }
        } catch (_) {}

        debugPrint('''[TurfScore][AUTH_DEBUG][JWT_META]
tokenLength=$tokenLen
alg=$alg
iss=$iss
aud=$aud
sub=$sub
exp=$exp
isExpired=$isExpired
subMatchesUid=${sub == uid}''');

        final authHeader = 'Bearer $idToken';
        client!.rest.headers['Authorization'] = authHeader;

        final currentHeader = client!.rest.headers['Authorization'];
        final hasHeader = currentHeader != null && currentHeader.isNotEmpty;
        final prefix = hasHeader ? (currentHeader.startsWith('Bearer') ? 'Bearer' : 'NONE') : 'NONE';

        debugPrint('''[TurfScore][AUTH_DEBUG][HEADER_SET]
firebaseTokenBound=true
authHeaderPresent=$hasHeader
authHeaderPrefix=$prefix''');

        debugPrint('[TurfScore][ORDER] step=5 SupabaseAuthorizationBound');

        debugPrint('''[TurfScore][AUTH_DEBUG]
firebaseUserPresent=$userPresent
firebaseUid=$uid
tokenPresent=$tokenPresent
tokenLength=$tokenLen
authHeaderPresent=$hasHeader
authHeaderPrefix=$prefix''');
        return true;
      }
    } catch (e) {
      debugPrint('[TurfScore:SupabaseService] Firebase token binding failed: $e');
    }

    return false;
  }

  /// Performs a live ping check to verify network reachability with your Supabase database.
  static Future<bool> checkConnection() async {
    if (!_isInitialized || client == null) {
      debugPrint('[TurfScore:SupabaseService] Connection check: Supabase not initialized or missing credentials.');
      return false;
    }
    try {
      await client!.rpc('verify_firebase_jwt_auth_rpc').timeout(const Duration(seconds: 5));
      debugPrint('[TurfScore:SupabaseService] Supabase live database connection check PASSED.');
      return true;
    } catch (e) {
      final errorStr = e.toString().toLowerCase();
      // If endpoint responds with any PostgREST response (including 42501 permission denied), server is 100% reachable!
      if (errorStr.contains('pgrst') ||
          errorStr.contains('42501') ||
          errorStr.contains('permission denied') ||
          errorStr.contains('statuscode') ||
          errorStr.contains('401') ||
          errorStr.contains('404')) {
        debugPrint('[TurfScore:SupabaseService] Supabase live connection check PASSED (Database reachable: $e)');
        return true;
      }
      debugPrint('[TurfScore:SupabaseService] Supabase connection check result: $e');
      return false;
    }
  }

  static Map<String, dynamic>? _safeDecodeJwtPart(String part) {
    try {
      final normalized = base64Url.normalize(part);
      final bytes = base64Url.decode(normalized);
      final str = utf8.decode(bytes);
      return jsonDecode(str) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }
}
