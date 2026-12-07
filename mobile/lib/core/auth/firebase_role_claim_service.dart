import 'dart:convert';

import 'package:dio/dio.dart';

import '../config/env_config.dart';

typedef FirebaseIdTokenReader = Future<String?> Function(bool forceRefresh);
typedef RoleClaimRequest = Future<void> Function(String idToken);

class FirebaseRoleClaimService {
  FirebaseRoleClaimService({
    required FirebaseIdTokenReader readIdToken,
    RoleClaimRequest? requestRoleClaim,
    String? endpoint,
    String? publishableKey,
    Dio? dio,
  })  : _readIdToken = readIdToken,
        _endpoint = endpoint ?? roleClaimEndpoint,
        _publishableKey = publishableKey ?? EnvConfig.supabaseAnonKey,
        _dio = dio ?? Dio(),
        _requestRoleClaim = requestRoleClaim;

  static const roleClaimEndpoint =
      String.fromEnvironment('FIREBASE_ROLE_CLAIM_URL');

  final FirebaseIdTokenReader _readIdToken;
  final RoleClaimRequest? _requestRoleClaim;
  final String _endpoint;
  final String _publishableKey;
  final Dio _dio;

  Future<void> ensureAuthenticatedRole() async {
    var token = await _readIdToken(false);
    var role = _roleFromToken(token);
    if (role == 'authenticated') return;
    if (role != null) {
      throw StateError(
          'This account has a conflicting access role. Contact support.');
    }
    if (_endpoint.isEmpty || Uri.tryParse(_endpoint)?.scheme != 'https') {
      throw StateError(
          'Secure account access is not configured. Please try again later.');
    }
    if (token == null || token.isEmpty) {
      throw StateError(
          'A verified Firebase sign-in is required. Please sign in again.');
    }

    try {
      final requestRoleClaim = _requestRoleClaim;
      if (requestRoleClaim != null) {
        await requestRoleClaim(token);
      } else {
        await _dio.post<void>(
          _endpoint,
          data: const <String, Object?>{},
          options: Options(
            headers: {
              'Authorization': 'Bearer $token',
              'apikey': _publishableKey,
              'Content-Type': 'application/json',
            },
            validateStatus: (status) =>
                status != null && status >= 200 && status < 300,
            receiveTimeout: const Duration(seconds: 12),
            sendTimeout: const Duration(seconds: 12),
          ),
        );
      }
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      final message = status == 409
          ? 'This account has a conflicting access role. Contact support.'
          : 'Could not securely prepare your account. Please retry.';
      throw StateError(message);
    } catch (error) {
      if (error is StateError) rethrow;
      throw StateError(
          'Could not securely prepare your account. Please retry.');
    }

    token = await _readIdToken(true);
    if (_roleFromToken(token) != 'authenticated') {
      throw StateError(
          'Account access is still being prepared. Please retry shortly.');
    }
  }

  static String? _roleFromToken(String? token) {
    if (token == null || token.isEmpty) return null;
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final claims = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (claims is! Map<String, dynamic>) return null;
      final role = claims['role'];
      return role is String ? role : null;
    } catch (_) {
      return null;
    }
  }
}
