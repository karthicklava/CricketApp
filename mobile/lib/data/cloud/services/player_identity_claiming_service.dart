import 'package:flutter/foundation.dart';
import '../../../core/utils/phone_number_util.dart';
import '../models/cloud_player.dart';

class ClaimResult {
  final bool isClaimed;
  final String? profileId;
  final List<String> claimedPlayerIds;
  final String? error;

  const ClaimResult({
    required this.isClaimed,
    this.profileId,
    this.claimedPlayerIds = const [],
    this.error,
  });
}

class PlayerIdentityClaimingService {
  /// Atomic phone-based player identity claiming service
  static ClaimResult executeClaim({
    required String verifiedRawPhone,
    required String authenticatedProfileId,
    required List<CloudPlayer> allUnclaimedPlayers,
  }) {
    if (verifiedRawPhone.isEmpty || authenticatedProfileId.isEmpty) {
      return const ClaimResult(
        isClaimed: false,
        error: 'Invalid authentication identity or phone number.',
      );
    }

    final normalizedVerifiedPhone = PhoneNumberUtil.normalize(verifiedRawPhone);
    final List<String> newlyClaimedIds = [];

    for (final player in allUnclaimedPlayers) {
      // SECURITY RULE 1: Never claim by display name alone!
      if (player.phoneNormalized == null || player.phoneNormalized!.isEmpty) {
        continue; // No phone -> SKIP completely!
      }

      // SECURITY RULE 2: Canonical E.164 exact phone match ONLY!
      final playerNormalizedPhone = PhoneNumberUtil.normalize(player.phoneNormalized!);
      if (playerNormalizedPhone != normalizedVerifiedPhone) {
        continue; // Different phone -> SKIP completely!
      }

      // SECURITY RULE 3: Check eligibility (unclaimed or already owned by same profile)
      if (player.claimedByProfileId == null ||
          player.claimedByProfileId == authenticatedProfileId) {
        newlyClaimedIds.add(player.id);
      }
    }

    if (newlyClaimedIds.isEmpty) {
      debugPrint('[TurfScore:ClaimService] No unclaimed player records found matching phone $normalizedVerifiedPhone.');
      return const ClaimResult(isClaimed: false);
    }

    debugPrint('[TurfScore:ClaimService] Atomically claimed ${newlyClaimedIds.length} player identity records for profile $authenticatedProfileId.');

    return ClaimResult(
      isClaimed: true,
      profileId: authenticatedProfileId,
      claimedPlayerIds: newlyClaimedIds,
    );
  }
}
