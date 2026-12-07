/// Shared PII and credential sanitization utilities for Analytics and Crashlytics.
///
/// Ensures mobile numbers, OTPs, JWTs, auth headers, UUIDs, player/team names,
/// and raw database/API payloads are never transmitted to telemetry backends.
class TelemetrySanitizer {
  static final RegExp _bearerRegex =
      RegExp(r'Bearer\s+[A-Za-z0-9\-._~+/]+=*', caseSensitive: false);
  static final RegExp _jwtRegex =
      RegExp(r'\beyJ[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+\b');
  static final RegExp _headerSecretRegex = RegExp(
    r'(authorization|apikey|x-api-key|x-client-info|access_token|refresh_token|id_token|secret|password|fcm_token)\s*[:=]\s*[^\s,;\)]+',
    caseSensitive: false,
  );
  static final RegExp _keyValuePiiRegex = RegExp(
    r'(firebase_uid|profile_id|player_id|recipient_profile_id|claimed_by_profile_id|created_by_profile_id|phone_normalized|phone_number|phone|mobile|otp|sms_code|display_name|striker_id|non_striker_id|bowler_id|dismissed_player_id|fielder_id)\s*[:=]\s*[^\s,;\}]+',
    caseSensitive: false,
  );
  static final RegExp _emailRegex =
      RegExp(r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b');
  static final RegExp _phoneRegex =
      RegExp(r'(?<!\d)(?:\+?\d[\d\s\-()]{7,16}\d)(?!\d)');
  static final RegExp _uuidRegex = RegExp(
    r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
  );
  static final RegExp _whitespaceRegex = RegExp(r'\s+');
  static final RegExp _safeTagRegex = RegExp(r'^[a-z][a-z0-9_]{0,39}$');

  static const Set<String> _blockedAnalyticsKeys = {
    'phone',
    'phone_number',
    'phone_normalized',
    'mobile',
    'otp',
    'sms_code',
    'verification_code',
    'verification_id',
    'token',
    'jwt',
    'id_token',
    'access_token',
    'fcm_token',
    'authorization',
    'apikey',
    'uid',
    'firebase_uid',
    'user_id',
    'profile_id',
    'player_id',
    'team_id',
    'match_id',
    'innings_id',
    'event_id',
    'striker_id',
    'non_striker_id',
    'bowler_id',
    'name',
    'player_name',
    'team_name',
    'display_name',
    'email',
    'venue',
    'venue_name',
    'scorecard',
    'delivery',
    'payload',
    'state_json',
    'end_note',
    'notes',
    'scorer_device_id',
  };

  /// Redacts sensitive tokens, credentials, phones, emails, and UUIDs from text.
  static String sanitizeText(String? input, {int maxLength = 240}) {
    if (input == null || input.trim().isEmpty) return '';
    var sanitized = input
        .replaceAll(_bearerRegex, 'Bearer [REDACTED_TOKEN]')
        .replaceAll(_jwtRegex, '[REDACTED_JWT]')
        .replaceAllMapped(
          _headerSecretRegex,
          (m) => '${m.group(1)}=[REDACTED]',
        )
        .replaceAllMapped(
          _keyValuePiiRegex,
          (m) => '${m.group(1)}=[REDACTED]',
        )
        .replaceAll(_emailRegex, '[REDACTED_EMAIL]')
        .replaceAll(_uuidRegex, '[REDACTED_ID]')
        .replaceAll(_phoneRegex, '[REDACTED_PHONE]')
        .replaceAll(_whitespaceRegex, ' ')
        .trim();

    if (sanitized.length > maxLength) {
      sanitized = '${sanitized.substring(0, maxLength - 3)}...';
    }
    return sanitized;
  }

  /// Converts arbitrary error descriptions into a safe low-cardinality category.
  static String sanitizeFailureCategory(
    String? raw, {
    String fallback = 'unknown_error',
  }) {
    if (raw == null || raw.trim().isEmpty) return fallback;
    final trimmed = raw.trim();
    if (_safeTagRegex.hasMatch(trimmed) && !RegExp(r'\d{6,}').hasMatch(trimmed)) {
      return trimmed;
    }

    final lower = trimmed.toLowerCase();
    if (lower.contains('timeout') || lower.contains('timed out')) {
      return 'timeout';
    }
    if (lower.contains('socket') ||
        lower.contains('network') ||
        lower.contains('host lookup') ||
        lower.contains('connection') ||
        lower.contains('offline')) {
      return 'network_error';
    }
    if (lower.contains('42501') ||
        lower.contains('permission') ||
        lower.contains('unauthorized') ||
        lower.contains('401') ||
        lower.contains('403') ||
        lower.contains('jwt')) {
      return 'auth_error';
    }
    if (lower.contains('23505') ||
        lower.contains('409') ||
        lower.contains('conflict') ||
        lower.contains('duplicate')) {
      return 'conflict';
    }
    if (lower.contains('sqlite') ||
        lower.contains('database') ||
        lower.contains('drift') ||
        lower.contains('postgrest')) {
      return 'database_error';
    }
    if (lower.contains('invalid') ||
        lower.contains('validation') ||
        lower.contains('format') ||
        lower.contains('argument')) {
      return 'validation_error';
    }
    if (lower.contains('backup')) {
      return 'backup_error';
    }
    if (lower.contains('restore')) {
      return 'restore_error';
    }
    if (lower.contains('sync')) {
      return 'sync_error';
    }
    return fallback;
  }

  /// Filters and sanitizes analytics parameters to enforce strict no-PII rules.
  static Map<String, Object>? sanitizeAnalyticsParameters(
    Map<String, Object>? raw,
  ) {
    if (raw == null || raw.isEmpty) return null;
    final clean = <String, Object>{};
    for (final entry in raw.entries) {
      final key = entry.key.trim().toLowerCase();
      if (_blockedAnalyticsKeys.contains(key)) continue;

      final value = entry.value;
      if (value is num) {
        clean[entry.key] = value;
      } else if (value is bool) {
        // Firebase Analytics accepts String/num in custom params on Android.
        clean[entry.key] = value ? 1 : 0;
      } else if (value is String) {
        if (key == 'failure_reason' || key == 'error_category') {
          clean[entry.key] = sanitizeFailureCategory(value);
        } else {
          final safe = sanitizeText(value, maxLength: 100);
          if (safe.isNotEmpty) {
            clean[entry.key] = safe;
          }
        }
      }
    }
    return clean.isEmpty ? null : clean;
  }
}
