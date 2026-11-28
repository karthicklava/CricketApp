class PhoneNumberUtil {
  /// Normalizes any raw phone number string into canonical E.164 format.
  /// Standard default country code for India is '+91'.
  ///
  /// Examples:
  /// - 9876543210       -> +919876543210
  /// - 919876543210     -> +919876543210
  /// - +919876543210    -> +919876543210
  /// - +91 98765 43210  -> +919876543210
  static String normalize(String? rawPhone, {String defaultCountryCode = '+91'}) {
    if (rawPhone == null) return '';
    final trimmed = rawPhone.trim();
    if (trimmed.isEmpty) return '';

    final cleanDefaultCode = defaultCountryCode.startsWith('+')
        ? defaultCountryCode
        : '+$defaultCountryCode';
    final codeDigits = cleanDefaultCode.replaceAll(RegExp(r'\D'), '');

    // Extract all numeric digits
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';

    // If input explicitly started with '+'
    if (trimmed.startsWith('+')) {
      return '+$digits';
    }

    // If input starts with country code digits without '+' (e.g., '919876543210' -> 12 digits for India)
    if (digits.length == 10 + codeDigits.length && digits.startsWith(codeDigits)) {
      return '+$digits';
    }

    // If standard 10-digit national number
    if (digits.length == 10) {
      return '$cleanDefaultCode$digits';
    }

    // Fallback for custom or international strings (must have at least 7 digits)
    if (digits.length >= 7) {
      return '+$digits';
    }

    return '';
  }

  /// Checks whether two raw phone strings match after E.164 normalization.
  static bool areEqual(String? phoneA, String? phoneB, {String defaultCountryCode = '+91'}) {
    final normA = normalize(phoneA, defaultCountryCode: defaultCountryCode);
    final normB = normalize(phoneB, defaultCountryCode: defaultCountryCode);
    if (normA.isEmpty || normB.isEmpty) return false;
    return normA == normB;
  }

  /// Returns normalized E.164 string if non-empty, otherwise returns Dart null.
  static String? normalizeOptional(String? rawPhone, {String defaultCountryCode = '+91'}) {
    final raw = rawPhone?.trim();
    if (raw == null || raw.isEmpty) return null;
    final normalized = normalize(raw, defaultCountryCode: defaultCountryCode);
    if (normalized.trim().isEmpty) return null;
    return normalized;
  }
}
