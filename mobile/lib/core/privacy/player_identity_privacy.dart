/// Local privacy classification for player records.
///
/// This is a scorer-provided choice, not age verification. Only explicitly
/// adult-classified identities may be included in cloud player data.
abstract final class PlayerIdentityPrivacy {
  static const adult = 'adult';
  static const youthOrUnknown = 'youth_or_unknown';
  static const unclassified = 'unclassified';

  static bool isCloudEligible(String value) => value == adult;

  static String localLabel(int number) => 'Private Player $number';

  static String matchLabel(String teamLabel, int number) =>
      '$teamLabel Player $number';
}
