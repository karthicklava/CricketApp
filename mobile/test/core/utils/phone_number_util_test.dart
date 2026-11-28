import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/core/utils/phone_number_util.dart';

void main() {
  group('PhoneNumberUtil Requirement Tests', () {
    test('TEST 6 — Phone Format Variations normalize to canonical +91 E.164 format', () {
      expect(PhoneNumberUtil.normalize('9876543210'), equals('+919876543210'));
      expect(PhoneNumberUtil.normalize('919876543210'), equals('+919876543210'));
      expect(PhoneNumberUtil.normalize('+919876543210'), equals('+919876543210'));
      expect(PhoneNumberUtil.normalize('+91 98765 43210'), equals('+919876543210'));
    });

    test('Edge cases and comparisons', () {
      expect(PhoneNumberUtil.normalize(''), equals(''));
      expect(PhoneNumberUtil.normalize(null), equals(''));
      expect(PhoneNumberUtil.areEqual('9876543210', '+91 98765 43210'), isTrue);
      expect(PhoneNumberUtil.areEqual('9876543210', '9876543211'), isFalse);
    });
  });
}
