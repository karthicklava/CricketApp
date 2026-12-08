/// Privacy state for player records.
///
/// `standard` is the normal player entry flow and does not assert an age.
/// `known_minor` keeps identifying details out of cloud storage. The older
/// `youth_or_unknown`, `unknown`, and `unclassified` values remain restricted
/// for records created before this policy change; they are not upgraded here.
abstract final class PlayerIdentityPrivacy {
  static const adult = 'adult';
  static const standard = 'standard';
  static const knownMinor = 'known_minor';
  static const youthOrUnknown = 'youth_or_unknown';
  static const unclassified = 'unclassified';

  static bool isCloudEligible(String value) =>
      value == adult || value == standard;

  static bool isKnownMinor(String value) => value == knownMinor;

  static String localLabel(int number) => 'Private Player $number';

  static String matchLabel(String teamLabel, int number) =>
      '$teamLabel Player $number';
}
