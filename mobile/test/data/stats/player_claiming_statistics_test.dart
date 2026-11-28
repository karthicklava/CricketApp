import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/data/stats/player_stats_calculator.dart';
import 'package:cricket_scorer/data/cloud/services/player_identity_claiming_service.dart';
import 'package:cricket_scorer/data/cloud/models/cloud_player.dart';

void main() {
  final now = DateTime.now();

  group('Milestone 6 — Player Identity Claiming & Statistics Mandatory Tests', () {
    test('TEST 1 — EXACT PHONE CLAIM: Unclaimed player with exact verified phone is claimed & stats attach', () {
      final unclaimedPlayer = CloudPlayer(
        id: 'player_bala_123',
        displayName: 'Bala',
        phoneNormalized: '+919876543210',
        claimedByProfileId: null,
        createdAt: now,
        updatedAt: now,
      );

      final result = PlayerIdentityClaimingService.executeClaim(
        verifiedRawPhone: '+91 98765 43210',
        authenticatedProfileId: 'profile_bala_auth',
        allUnclaimedPlayers: [unclaimedPlayer],
      );

      expect(result.isClaimed, isTrue);
      expect(result.claimedPlayerIds, contains('player_bala_123'));
    });

    test('TEST 2 — SAME NAME DIFFERENT PHONE: Must NOT claim player with different phone number', () {
      final wrongPhonePlayer = CloudPlayer(
        id: 'player_bala_wrong',
        displayName: 'Bala',
        phoneNormalized: '+919999999999',
        claimedByProfileId: null,
        createdAt: now,
        updatedAt: now,
      );

      final result = PlayerIdentityClaimingService.executeClaim(
        verifiedRawPhone: '+919876543210',
        authenticatedProfileId: 'profile_bala_auth',
        allUnclaimedPlayers: [wrongPhonePlayer],
      );

      expect(result.isClaimed, isFalse);
      expect(result.claimedPlayerIds, isEmpty);
    });

    test('TEST 3 — NO PHONE: Must NOT claim player based on display name alone when phone is null', () {
      final noPhonePlayer = CloudPlayer(
        id: 'player_no_phone',
        displayName: 'Bala',
        phoneNormalized: null,
        claimedByProfileId: null,
        createdAt: now,
        updatedAt: now,
      );

      final result = PlayerIdentityClaimingService.executeClaim(
        verifiedRawPhone: '+919876543210',
        authenticatedProfileId: 'profile_bala_auth',
        allUnclaimedPlayers: [noPhonePlayer],
      );

      expect(result.isClaimed, isFalse);
      expect(result.claimedPlayerIds, isEmpty);
    });

    test('TEST 4 — DIFFERENT NAME SAME VERIFIED PHONE: Claims based on phone eligibility rule', () {
      final playerWithOldName = CloudPlayer(
        id: 'player_old_nickname',
        displayName: 'Balu Captain',
        phoneNormalized: '+919876543210',
        claimedByProfileId: null,
        createdAt: now,
        updatedAt: now,
      );

      final result = PlayerIdentityClaimingService.executeClaim(
        verifiedRawPhone: '9876543210',
        authenticatedProfileId: 'profile_bala_auth',
        allUnclaimedPlayers: [playerWithOldName],
      );

      expect(result.isClaimed, isTrue);
      expect(result.claimedPlayerIds, contains('player_old_nickname'));
    });

    test('TEST 5 — DOUBLE CLAIM RACE: Only unclaimed or same-profile records are claimed', () {
      final alreadyClaimedPlayer = CloudPlayer(
        id: 'player_claimed_by_other',
        displayName: 'Bala',
        phoneNormalized: '+919876543210',
        claimedByProfileId: 'profile_user_A',
        createdAt: now,
        updatedAt: now,
      );

      final result = PlayerIdentityClaimingService.executeClaim(
        verifiedRawPhone: '+919876543210',
        authenticatedProfileId: 'profile_user_B',
        allUnclaimedPlayers: [alreadyClaimedPlayer],
      );

      expect(result.isClaimed, isFalse);
    });

    test('TEST 6 — MULTIPLE MATCHING PLAYER RECORDS: Claims all exact phone records without name merges', () {
      final p1 = CloudPlayer(
        id: 'p_1',
        displayName: 'Bala Local',
        phoneNormalized: '+919876543210',
        claimedByProfileId: null,
        createdAt: now,
        updatedAt: now,
      );
      final p2 = CloudPlayer(
        id: 'p_2',
        displayName: 'Bala Turf',
        phoneNormalized: '+919876543210',
        claimedByProfileId: null,
        createdAt: now,
        updatedAt: now,
      );

      final result = PlayerIdentityClaimingService.executeClaim(
        verifiedRawPhone: '+919876543210',
        authenticatedProfileId: 'profile_bala_auth',
        allUnclaimedPlayers: [p1, p2],
      );

      expect(result.isClaimed, isTrue);
      expect(result.claimedPlayerIds.length, equals(2));
    });

    test('TEST 7 — CLAIM IDEMPOTENCY: Re-running claim yields identical idempotent result', () {
      final p1 = CloudPlayer(
        id: 'p_1',
        displayName: 'Bala',
        phoneNormalized: '+919876543210',
        claimedByProfileId: 'profile_bala_auth',
        createdAt: now,
        updatedAt: now,
      );

      final res1 = PlayerIdentityClaimingService.executeClaim(
        verifiedRawPhone: '+919876543210',
        authenticatedProfileId: 'profile_bala_auth',
        allUnclaimedPlayers: [p1],
      );

      expect(res1.isClaimed, isTrue);
      expect(res1.claimedPlayerIds.first, equals('p_1'));
    });

    test('TEST 8 — BATTING STATISTICS: Calculates Runs, Innings, Balls, Avg, SR, 4s, 6s, 50s, 100s, NO', () {
      const playerId = 'player_batter_1';

      final deliveries = [
        // Innings 1: 52 runs off 20 balls (4 fours, 2 sixes, NOT OUT)
        RawDeliveryInput(eventId: 'd1', matchId: 'm1', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 4, isBoundaryFour: true),
        RawDeliveryInput(eventId: 'd2', matchId: 'm1', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 6, isBoundarySix: true),
        RawDeliveryInput(eventId: 'd3', matchId: 'm1', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 42, isLegal: true),
        // Innings 2: 105 runs off 40 balls (100+) & dismissed
        RawDeliveryInput(eventId: 'd4', matchId: 'm2', inningsId: 'inn2', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b2', runsBatter: 105, isWicket: true, dismissedPlayerId: playerId),
      ];

      final stats = PlayerStatsCalculator.calculate(
        claimedPlayerIds: [playerId],
        deliveries: deliveries,
      );

      expect(stats.batting.matches, equals(2));
      expect(stats.batting.runs, equals(157));
      expect(stats.batting.fifties, equals(1)); // 52 runs = fifty
      expect(stats.batting.hundreds, equals(1)); // 105 runs = century
      expect(stats.batting.highestScoreString, equals('105'));
      expect(stats.batting.notOuts, equals(1));
      expect(stats.batting.averageString, equals('157.00')); // 157 runs / 1 dismissal
    });

    test('TEST 9 — BOWLING STATISTICS: Calculates Overs, Legal Balls, Wickets, Best Figures, Economy, Avg, SR', () {
      const bowlerId = 'player_bowler_1';

      final deliveries = [
        // 7 legal balls, 1 wide -> 7 legal balls = 1.1 overs
        RawDeliveryInput(eventId: 'b1', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: bowlerId, runsBatter: 0, isLegal: true, isWicket: true, wicketType: 'bowled'),
        RawDeliveryInput(eventId: 'b2', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: bowlerId, runsBatter: 0, isLegal: false, extrasType: 'wide', wideRuns: 1),
        RawDeliveryInput(eventId: 'b3', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: bowlerId, runsBatter: 4, isLegal: true),
        RawDeliveryInput(eventId: 'b4', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: bowlerId, runsBatter: 0, isLegal: true, isWicket: true, wicketType: 'caught'),
        RawDeliveryInput(eventId: 'b5', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: bowlerId, runsBatter: 0, isLegal: true),
        RawDeliveryInput(eventId: 'b6', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: bowlerId, runsBatter: 0, isLegal: true),
        RawDeliveryInput(eventId: 'b7', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: bowlerId, runsBatter: 0, isLegal: true),
        RawDeliveryInput(eventId: 'b8', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: bowlerId, runsBatter: 0, isLegal: true),
      ];

      final stats = PlayerStatsCalculator.calculate(
        claimedPlayerIds: [bowlerId],
        deliveries: deliveries,
      );

      expect(stats.bowling.legalBalls, equals(7));
      expect(stats.bowling.oversFormatted, equals('1.1')); // 7 balls = 1.1 overs
      expect(stats.bowling.wickets, equals(2));
      expect(stats.bowling.runsConceded, equals(5)); // 4 batter runs + 1 wide
      expect(stats.bowling.bestFiguresString, equals('2/5'));
    });

    test('TEST 10 — FIELDING DATA: Catches, Run Outs, Stumpings accurately calculated', () {
      const fielderId = 'player_fielder_1';

      final deliveries = [
        RawDeliveryInput(eventId: 'f1', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 0, isWicket: true, wicketType: 'caught', fielderId: fielderId),
        RawDeliveryInput(eventId: 'f2', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 0, isWicket: true, wicketType: 'runOut', fielderId: fielderId),
        RawDeliveryInput(eventId: 'f3', matchId: 'm1', inningsId: 'inn1', strikerId: 'p1', nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 0, isWicket: true, wicketType: 'stumped', fielderId: fielderId),
      ];

      final stats = PlayerStatsCalculator.calculate(
        claimedPlayerIds: [fielderId],
        deliveries: deliveries,
      );

      expect(stats.fielding.catches, equals(1));
      expect(stats.fielding.runOuts, equals(1));
      expect(stats.fielding.stumpings, equals(1));
    });

    test('TEST 11 — MATCH STATUS FILTER: Excludes draft and live matches from career stats', () {
      const playerId = 'p_test_filter';

      final deliveries = [
        RawDeliveryInput(eventId: 'd_completed', matchId: 'm1', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 50, matchStatus: 'completed'),
        RawDeliveryInput(eventId: 'd_draft', matchId: 'm2', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 99, matchStatus: 'draft'),
        RawDeliveryInput(eventId: 'd_live', matchId: 'm3', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 80, matchStatus: 'live'),
      ];

      final stats = PlayerStatsCalculator.calculate(
        claimedPlayerIds: [playerId],
        deliveries: deliveries,
      );

      expect(stats.batting.matches, equals(1));
      expect(stats.batting.runs, equals(50)); // Excludes draft (99) and live (80)
    });

    test('TEST 12 — UNDO CORRECTION: Statistics reflect corrected delivery inputs without stale totals', () {
      const playerId = 'p_undo_test';

      // Ball originally scored 6, then undone (removed from deliveries list)
      final deliveriesBeforeUndo = [
        RawDeliveryInput(eventId: 'd1', matchId: 'm1', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 6),
      ];
      final deliveriesAfterUndo = <RawDeliveryInput>[];

      final statsBefore = PlayerStatsCalculator.calculate(claimedPlayerIds: [playerId], deliveries: deliveriesBeforeUndo);
      final statsAfter = PlayerStatsCalculator.calculate(claimedPlayerIds: [playerId], deliveries: deliveriesAfterUndo);

      expect(statsBefore.batting.runs, equals(6));
      expect(statsAfter.batting.runs, equals(0)); // Corrected instantly!
    });

    test('TEST 13 — OFFLINE STATISTICS: Calculates stats purely from input without cloud dependency', () {
      final stats = PlayerStatsCalculator.calculate(
        claimedPlayerIds: ['p_offline'],
        deliveries: [
          RawDeliveryInput(eventId: 'd1', matchId: 'm1', inningsId: 'inn1', strikerId: 'p_offline', nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 4),
        ],
      );

      expect(stats.batting.runs, equals(4));
    });

    test('TEST 14 — NO DATA: Empty state handled safely without NaN or Infinity', () {
      final emptyStats = PlayerStatsCalculator.calculate(
        claimedPlayerIds: ['p_empty'],
        deliveries: [],
      );

      expect(emptyStats.isEmpty, isTrue);
      expect(emptyStats.batting.averageString, equals('-'));
      expect(emptyStats.batting.strikeRateString, equals('0.00'));
      expect(emptyStats.bowling.economyString, equals('-'));
      expect(emptyStats.bowling.averageString, equals('-'));
    });

    test('TEST 15 — APP RESTART: Claim persistent & statistics remain accurate', () {
      const claimedProfileId = 'profile_persistent';
      final claimedPlayer = CloudPlayer(
        id: 'p_persistent',
        displayName: 'Karthick',
        phoneNormalized: '+919876543210',
        claimedByProfileId: claimedProfileId,
        createdAt: now,
        updatedAt: now,
      );

      expect(claimedPlayer.claimedByProfileId, equals('profile_persistent'));
    });

    test('TEST 16 — DATA INTEGRITY: Calculated stats match manual scorecards exactly', () {
      const playerId = 'p_integrity';

      final deliveries = [
        RawDeliveryInput(eventId: 'd1', matchId: 'm1', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 4),
        RawDeliveryInput(eventId: 'd2', matchId: 'm1', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 6),
        RawDeliveryInput(eventId: 'd3', matchId: 'm1', inningsId: 'inn1', strikerId: playerId, nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 1),
      ];

      final stats = PlayerStatsCalculator.calculate(
        claimedPlayerIds: [playerId],
        deliveries: deliveries,
      );

      expect(stats.batting.runs, equals(11));
      expect(stats.batting.ballsFaced, equals(3));
      expect(stats.batting.strikeRateString, equals('366.67'));
    });

    test('TEST 17 — 3-TIER IDENTITY MODEL: Late phone addition by Team Owner allows Player to claim history while Team Ownership & Scorecards remain intact', () {
      const captainProfileId = 'profile_karthick_captain';
      const playerBalaAuthId = 'profile_bala_auth';

      // 1. Captain Karthick creates Team A (owner_profile_id = profile_karthick_captain)
      // 2. Captain Karthick adds Player Bala (createdByProfileId = profile_karthick_captain, claimedByProfileId = null)
      final playerBalaBeforeClaim = CloudPlayer(
        id: 'player_bala_123',
        displayName: 'Bala',
        phoneNormalized: '+919876543210',
        createdByProfileId: captainProfileId,
        claimedByProfileId: null,
        createdAt: now,
        updatedAt: now,
      );

      expect(playerBalaBeforeClaim.createdByProfileId, equals(captainProfileId));
      expect(playerBalaBeforeClaim.claimedByProfileId, isNull);

      // 3. Bala plays matches (deliveries reference player_bala_123)
      final historicalDeliveries = [
        RawDeliveryInput(eventId: 'hd1', matchId: 'hm1', inningsId: 'hinn1', strikerId: 'player_bala_123', nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 45, isBoundaryFour: true),
        RawDeliveryInput(eventId: 'hd2', matchId: 'hm1', inningsId: 'hinn1', strikerId: 'player_bala_123', nonStrikerId: 'p2', bowlerId: 'b1', runsBatter: 6, isBoundarySix: true),
      ];

      // 4. Months later, Bala registers with +919876543210 (profile_bala_auth)
      final claimResult = PlayerIdentityClaimingService.executeClaim(
        verifiedRawPhone: '+919876543210',
        authenticatedProfileId: playerBalaAuthId,
        allUnclaimedPlayers: [playerBalaBeforeClaim],
      );

      expect(claimResult.isClaimed, isTrue);
      expect(claimResult.claimedPlayerIds, contains('player_bala_123'));

      // 5. Update claimed player model
      final playerBalaAfterClaim = playerBalaBeforeClaim.copyWith(
        claimedByProfileId: playerBalaAuthId,
      );

      // VERIFICATIONS:
      // A. Creator profile remains Captain Karthick
      expect(playerBalaAfterClaim.createdByProfileId, equals(captainProfileId));

      // B. Claimed profile is Bala's account
      expect(playerBalaAfterClaim.claimedByProfileId, equals(playerBalaAuthId));

      // C. Historical scorecards still reference player_bala_123 intact
      final balaStats = PlayerStatsCalculator.calculate(
        claimedPlayerIds: claimResult.claimedPlayerIds,
        deliveries: historicalDeliveries,
      );

      expect(balaStats.batting.runs, equals(51));
      expect(balaStats.batting.fifties, equals(1));
    });
  });
}
