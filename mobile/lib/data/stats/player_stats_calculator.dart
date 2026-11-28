import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import '../local/database.dart';
import '../repositories/team_repository.dart';
import '../../core/utils/phone_number_util.dart';
import '../../main.dart';

final playerCareerStatsProvider = FutureProvider.autoDispose<PlayerCareerStats>((ref) async {
  final db = ref.watch(databaseProvider);
  final teamRepo = ref.watch(teamRepositoryProvider);
  return PlayerStatsCalculator.loadCareerStatsForUser(
    db: db,
    teamRepo: teamRepo,
  );
});

class BattingStats {
  final int matches;
  final int innings;
  final int runs;
  final int ballsFaced;
  final int highestScore;
  final bool isHighestScoreNotOut;
  final int fours;
  final int sixes;
  final int fifties;
  final int hundreds;
  final int notOuts;

  const BattingStats({
    this.matches = 0,
    this.innings = 0,
    this.runs = 0,
    this.ballsFaced = 0,
    this.highestScore = 0,
    this.isHighestScoreNotOut = false,
    this.fours = 0,
    this.sixes = 0,
    this.fifties = 0,
    this.hundreds = 0,
    this.notOuts = 0,
  });

  int get dismissals => innings - notOuts;

  String get averageString {
    if (innings == 0) return '-';
    if (dismissals == 0) return runs.toString();
    return (runs / dismissals).toStringAsFixed(2);
  }

  String get strikeRateString {
    if (ballsFaced == 0) return '0.00';
    return ((runs / ballsFaced) * 100).toStringAsFixed(2);
  }

  String get highestScoreString {
    if (innings == 0) return '0';
    return '$highestScore${isHighestScoreNotOut ? '*' : ''}';
  }
}

class BowlingStats {
  final int matches;
  final int legalBalls;
  final int runsConceded;
  final int wickets;
  final int bestWickets;
  final int bestRuns;

  const BowlingStats({
    this.matches = 0,
    this.legalBalls = 0,
    this.runsConceded = 0,
    this.wickets = 0,
    this.bestWickets = 0,
    this.bestRuns = 0,
  });

  String get oversFormatted {
    final fullOvers = legalBalls ~/ 6;
    final remainingBalls = legalBalls % 6;
    return '$fullOvers.$remainingBalls';
  }

  double get exactOvers => legalBalls / 6.0;

  String get economyString {
    if (legalBalls == 0) return '-';
    return (runsConceded / exactOvers).toStringAsFixed(2);
  }

  String get averageString {
    if (wickets == 0) return '-';
    return (runsConceded / wickets).toStringAsFixed(2);
  }

  String get strikeRateString {
    if (wickets == 0) return '-';
    return (legalBalls / wickets).toStringAsFixed(2);
  }

  String get bestFiguresString {
    if (bestWickets == 0 && bestRuns == 0) return '-';
    return '$bestWickets/$bestRuns';
  }
}

class FieldingStats {
  final int catches;
  final int runOuts;
  final int stumpings;
  final bool isDataAvailable;

  const FieldingStats({
    this.catches = 0,
    this.runOuts = 0,
    this.stumpings = 0,
    this.isDataAvailable = true,
  });
}

class PlayerCareerStats {
  final List<String> claimedPlayerIds;
  final BattingStats batting;
  final BowlingStats bowling;
  final FieldingStats fielding;

  const PlayerCareerStats({
    required this.claimedPlayerIds,
    this.batting = const BattingStats(),
    this.bowling = const BowlingStats(),
    this.fielding = const FieldingStats(),
  });

  bool get isEmpty =>
      batting.matches == 0 && bowling.matches == 0 && fielding.catches == 0;
  bool get isNotEmpty => !isEmpty;
}

class RawDeliveryInput {
  final String eventId;
  final String matchId;
  final String inningsId;
  final String strikerId;
  final String nonStrikerId;
  final String bowlerId;
  final int runsBatter;
  final String extrasType;
  final int wideRuns;
  final int noBallRuns;
  final bool isLegal;
  final bool isBoundaryFour;
  final bool isBoundarySix;
  final bool isWicket;
  final String? wicketType;
  final String? dismissedPlayerId;
  final String? fielderId;
  final String matchStatus; // completed, draft, live

  const RawDeliveryInput({
    required this.eventId,
    required this.matchId,
    required this.inningsId,
    required this.strikerId,
    required this.nonStrikerId,
    required this.bowlerId,
    required this.runsBatter,
    this.extrasType = 'none',
    this.wideRuns = 0,
    this.noBallRuns = 0,
    this.isLegal = true,
    this.isBoundaryFour = false,
    this.isBoundarySix = false,
    this.isWicket = false,
    this.wicketType,
    this.dismissedPlayerId,
    this.fielderId,
    this.matchStatus = 'completed',
  });
}

class PlayerStatsCalculator {
  /// Loads and computes career statistics for the active user across all completed matches.
  static Future<PlayerCareerStats> loadCareerStatsForUser({
    required AppDatabase db,
    required TeamRepository teamRepo,
    String? explicitPlayerId,
  }) async {
    // 1. Resolve claimed / canonical player IDs
    final List<String> claimedPlayerIds = [];

    if (explicitPlayerId != null && explicitPlayerId.isNotEmpty) {
      claimedPlayerIds.add(explicitPlayerId);
    }

    final canonicalPlayer = await teamRepo.getCurrentUserCanonicalPlayer();
    if (canonicalPlayer != null && !claimedPlayerIds.contains(canonicalPlayer.id)) {
      claimedPlayerIds.add(canonicalPlayer.id);
    }

    final allPlayers = await db.getAllPlayers();
    if (canonicalPlayer != null) {
      for (final p in allPlayers) {
        if (canonicalPlayer.phone != null &&
            p.phone != null &&
            PhoneNumberUtil.areEqual(p.phone, canonicalPlayer.phone)) {
          if (!claimedPlayerIds.contains(p.id)) {
            claimedPlayerIds.add(p.id);
          }
        } else if (canonicalPlayer.name.trim().isNotEmpty &&
            p.name.trim().toLowerCase() == canonicalPlayer.name.trim().toLowerCase()) {
          if (!claimedPlayerIds.contains(p.id)) {
            claimedPlayerIds.add(p.id);
          }
        }
      }
    }

    if (claimedPlayerIds.isEmpty) {
      return const PlayerCareerStats(claimedPlayerIds: []);
    }

    // 2. Query all matches from SQLite
    final allMatches = await db.getAllMatches();
    final completedMatches = allMatches.where((m) {
      final status = m.status.toLowerCase();
      return status == 'completed' || status == 'abandoned' || m.endedManually == true;
    }).toList();

    if (completedMatches.isEmpty) {
      return PlayerCareerStats(claimedPlayerIds: claimedPlayerIds);
    }

    final List<RawDeliveryInput> allRawDeliveries = [];
    final Set<String> processedDeliveryEventIds = {};

    for (final m in completedMatches) {
      // 2a. Fetch from DeliveriesTable
      final deliveries = await db.getDeliveriesForMatch(m.id);
      if (deliveries.isNotEmpty) {
        for (final d in deliveries) {
          if (!processedDeliveryEventIds.contains(d.eventId)) {
            processedDeliveryEventIds.add(d.eventId);
            final isWicket = d.wicketType != null &&
                d.wicketType != 'none' &&
                d.wicketType!.isNotEmpty;
            allRawDeliveries.add(
              RawDeliveryInput(
                eventId: d.eventId,
                matchId: d.matchId,
                inningsId: d.inningsId,
                strikerId: d.strikerId,
                nonStrikerId: d.nonStrikerId,
                bowlerId: d.bowlerId,
                runsBatter: d.runsBatter,
                extrasType: d.extrasType,
                wideRuns: d.wideRuns,
                noBallRuns: d.noBallRuns,
                isLegal: d.isLegal,
                isBoundaryFour: d.isBoundaryFour,
                isBoundarySix: d.isBoundarySix,
                isWicket: isWicket,
                wicketType: d.wicketType,
                dismissedPlayerId: d.dismissedPlayerId,
                fielderId: d.fielderId,
                matchStatus: 'completed',
              ),
            );
          }
        }
      } else if (m.stateJson != null && m.stateJson!.isNotEmpty) {
        // 2b. Fallback parsing from stateJson snapshot
        try {
          final stateMap = jsonDecode(m.stateJson!) as Map<String, dynamic>;
          final state = MatchState.fromJson(stateMap);
          final List<DeliveryEvent> matchDeliveries = state.events;
          for (final d in matchDeliveries) {
            if (!processedDeliveryEventIds.contains(d.eventId)) {
              processedDeliveryEventIds.add(d.eventId);
              allRawDeliveries.add(
                RawDeliveryInput(
                  eventId: d.eventId,
                  matchId: d.matchId,
                  inningsId: d.inningsId,
                  strikerId: d.strikerId,
                  nonStrikerId: d.nonStrikerId,
                  bowlerId: d.bowlerId,
                  runsBatter: d.runsBatter,
                  extrasType: d.extrasType.name,
                  wideRuns: d.wideRuns,
                  noBallRuns: d.noBallRuns,
                  isLegal: d.isLegal,
                  isBoundaryFour: d.isBoundaryFour,
                  isBoundarySix: d.isBoundarySix,
                  isWicket: d.wicket != null,
                  wicketType: d.wicket?.type.name,
                  dismissedPlayerId: d.wicket?.dismissedPlayerId,
                  fielderId: d.wicket?.fielderId,
                  matchStatus: 'completed',
                ),
              );
            }
          }
        } catch (e) {
          debugPrint('[TurfScore:StatsCalculator] Error parsing stateJson for match ${m.id}: $e');
        }
      }
    }

    return calculate(
      claimedPlayerIds: claimedPlayerIds,
      deliveries: allRawDeliveries,
    );
  }

  /// Pure deterministic statistics calculation from source deliveries
  static PlayerCareerStats calculate({
    required List<String> claimedPlayerIds,
    required List<RawDeliveryInput> deliveries,
  }) {
    if (claimedPlayerIds.isEmpty || deliveries.isEmpty) {
      return PlayerCareerStats(claimedPlayerIds: claimedPlayerIds);
    }

    final claimedSet = Set<String>.from(claimedPlayerIds);

    // Filter ONLY completed valid matches
    final validDeliveries = deliveries
        .where((d) => d.matchStatus.toLowerCase() == 'completed')
        .toList();

    if (validDeliveries.isEmpty) {
      return PlayerCareerStats(claimedPlayerIds: claimedPlayerIds);
    }

    // --- 1. BATTING CALCULATION ---
    final Map<String, int> matchInningsRuns = {};
    final Map<String, bool> matchInningsNotOut = {};
    final Set<String> battingMatches = {};
    int totalBattingRuns = 0;
    int totalBallsFaced = 0;
    int totalFours = 0;
    int totalSixes = 0;

    for (final d in validDeliveries) {
      if (claimedSet.contains(d.strikerId)) {
        battingMatches.add(d.matchId);
        final key = '${d.matchId}_${d.inningsId}_${d.strikerId}';

        matchInningsRuns[key] = (matchInningsRuns[key] ?? 0) + d.runsBatter;
        matchInningsNotOut.putIfAbsent(key, () => true);

        // Wides do NOT count as balls faced by batter
        if (d.extrasType != 'wide' && d.wideRuns == 0) {
          totalBallsFaced++;
        }

        if (d.isBoundaryFour) totalFours++;
        if (d.isBoundarySix) totalSixes++;

        if (d.isWicket && d.dismissedPlayerId == d.strikerId) {
          matchInningsNotOut[key] = false;
        }
      }

      if (claimedSet.contains(d.nonStrikerId)) {
        battingMatches.add(d.matchId);
        final key = '${d.matchId}_${d.inningsId}_${d.nonStrikerId}';
        matchInningsNotOut.putIfAbsent(key, () => true);

        if (d.isWicket && d.dismissedPlayerId == d.nonStrikerId) {
          matchInningsNotOut[key] = false;
        }
      }
    }

    int highestScore = 0;
    bool isHsNotOut = false;
    int totalInnings = matchInningsRuns.length;
    int totalNotOuts = 0;
    int totalFifties = 0;
    int totalHundreds = 0;

    matchInningsRuns.forEach((key, runs) {
      totalBattingRuns += runs;
      final isNotOut = matchInningsNotOut[key] ?? false;

      if (isNotOut) totalNotOuts++;

      if (runs >= 100) {
        totalHundreds++;
      } else if (runs >= 50) {
        totalFifties++;
      }

      if (runs > highestScore || (runs == highestScore && isNotOut && !isHsNotOut)) {
        highestScore = runs;
        isHsNotOut = isNotOut;
      }
    });

    final battingStats = BattingStats(
      matches: battingMatches.length,
      innings: totalInnings,
      runs: totalBattingRuns,
      ballsFaced: totalBallsFaced,
      highestScore: highestScore,
      isHighestScoreNotOut: isHsNotOut,
      fours: totalFours,
      sixes: totalSixes,
      fifties: totalFifties,
      hundreds: totalHundreds,
      notOuts: totalNotOuts,
    );

    // --- 2. BOWLING CALCULATION ---
    final Set<String> bowlingMatches = {};
    int totalLegalBalls = 0;
    int totalRunsConceded = 0;
    int totalWickets = 0;
    final Map<String, Map<String, int>> inningsBowlingWickets = {};
    final Map<String, Map<String, int>> inningsBowlingRuns = {};

    for (final d in validDeliveries) {
      if (claimedSet.contains(d.bowlerId)) {
        bowlingMatches.add(d.matchId);
        final key = '${d.matchId}_${d.inningsId}';

        if (d.isLegal) totalLegalBalls++;

        // Runs conceded = batter runs + wides + no-ball penalties
        final runsOffBowler = d.runsBatter + d.wideRuns + d.noBallRuns;
        totalRunsConceded += runsOffBowler;

        inningsBowlingRuns.putIfAbsent(key, () => {});
        inningsBowlingRuns[key]![d.bowlerId] =
            (inningsBowlingRuns[key]![d.bowlerId] ?? 0) + runsOffBowler;

        // Bowler-credited wickets (exclude run outs)
        final isBowlerWicket = d.isWicket &&
            d.wicketType != null &&
            d.wicketType != 'runOut' &&
            d.wicketType != 'timedOut';

        if (isBowlerWicket) {
          totalWickets++;
          inningsBowlingWickets.putIfAbsent(key, () => {});
          inningsBowlingWickets[key]![d.bowlerId] =
              (inningsBowlingWickets[key]![d.bowlerId] ?? 0) + 1;
        }
      }
    }

    int bestWickets = 0;
    int bestRuns = 0;

    inningsBowlingRuns.forEach((key, bowlerMap) {
      bowlerMap.forEach((bowlerId, runs) {
        final wickets = inningsBowlingWickets[key]?[bowlerId] ?? 0;
        if (wickets > bestWickets || (wickets == bestWickets && runs < bestRuns)) {
          bestWickets = wickets;
          bestRuns = runs;
        }
      });
    });

    final bowlingStats = BowlingStats(
      matches: bowlingMatches.length,
      legalBalls: totalLegalBalls,
      runsConceded: totalRunsConceded,
      wickets: totalWickets,
      bestWickets: bestWickets,
      bestRuns: bestRuns,
    );

    // --- 3. FIELDING CALCULATION ---
    int catches = 0;
    int runOuts = 0;
    int stumpings = 0;

    for (final d in validDeliveries) {
      if (d.isWicket && d.fielderId != null && claimedSet.contains(d.fielderId)) {
        if (d.wicketType == 'caught') catches++;
        if (d.wicketType == 'runOut') runOuts++;
        if (d.wicketType == 'stumped') stumpings++;
      }
    }

    final fieldingStats = FieldingStats(
      catches: catches,
      runOuts: runOuts,
      stumpings: stumpings,
      isDataAvailable: true,
    );

    return PlayerCareerStats(
      claimedPlayerIds: claimedPlayerIds,
      batting: battingStats,
      bowling: bowlingStats,
      fielding: fieldingStats,
    );
  }
}
