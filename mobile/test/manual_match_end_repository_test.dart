import 'dart:convert';

import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/match_repository.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase database;
  late MatchRepository repository;

  setUp(() async {
    database = AppDatabase.forTesting(NativeDatabase.memory());
    repository = MatchRepository(database);
    await database.createMatch(MatchesTableCompanion.insert(
      id: 'match',
      teamAId: 'a',
      teamBId: 'b',
      scheduledAt: 1,
      status: const Value('live'),
      currentScorerDeviceId: 'device',
      createdAt: 1,
    ));
  });

  tearDown(() => database.close());

  CricketScoringEngine scoring() => CricketScoringEngine.createMatch(
        matchId: 'match',
        config: const MatchConfig(
          format: MatchFormat.custom,
          totalOvers: 2,
          maxOversPerBowler: 2,
        ),
        teamA: const Team(
          id: 'a',
          name: 'Alpha',
          shortName: 'A',
          players: [
            Player(id: 'a1', name: 'A1'),
            Player(id: 'a2', name: 'A2'),
          ],
        ),
        teamB: const Team(
          id: 'b',
          name: 'Beta',
          shortName: 'B',
          players: [
            Player(id: 'b1', name: 'B1'),
            Player(id: 'b2', name: 'B2'),
          ],
        ),
        tossWinnerTeamId: 'a',
        tossDecision: 'BAT',
        openingStrikerId: 'a1',
        openingNonStrikerId: 'a2',
        openingBowlerId: 'b1',
      );

  test('normal completion queues a single result and preserves its ledger', () async {
    final engine = scoring();
    engine.recordDelivery(
      eventId: 'ball',
      scorerDeviceId: 'device',
      runsBatter: 3,
    );
    final completed = engine.state.copyWith(
      status: MatchStatus.completed,
      endedAt: 100,
      result: const MatchResult(
        winnerTeamId: 'a',
        resultString: 'Alpha won by 3 runs',
        winByRuns: 3,
      ),
    );

    await repository.persistState(completed);
    await repository.persistState(completed);
    final operation = (await database.getPendingSyncItems())
        .where((item) => item.entityType == 'match_end')
        .single;
    final payload = jsonDecode(operation.payloadJson) as Map;
    expect(payload['ended_manually'], isFalse);
    expect(payload['status'], 'completed');
    expect(payload['result_text'], 'Alpha won by 3 runs');
    expect(payload['loser_team_id'], 'b');
    expect(payload['delivery_ids'], ['ball']);
  });

  test('recovers an older completion only for a scorer-owned active match', () async {
    final completed = scoring().state.copyWith(
      status: MatchStatus.completed,
      endedAt: 100,
      result: const MatchResult(winnerTeamId: '', resultString: 'Match Tied', isTie: true),
    );
    await database.saveCompletedSnapshotAndAwards(
      'match', jsonEncode(completed.toJson()), completed.endedAt, [],
    );
    expect(await database.recoverNormalMatchCompletions({'other'}), 0);
    expect(await database.recoverNormalMatchCompletions({'match'}), 1);
    expect(await database.recoverNormalMatchCompletions({'match'}), 0);
    final operation = (await database.getPendingSyncItems()).single;
    expect(jsonDecode(operation.payloadJson)['result_type'], 'tie');
  });

  test('offline abandonment is atomic, historical and releases lock', () async {
    final engine = scoring();
    engine.recordDelivery(
      eventId: 'ball',
      scorerDeviceId: 'device',
      runsBatter: 3,
    );
    engine.endMatchManually(
      outcome: MatchEndOutcome.abandoned,
      reason: MatchEndReason.rain,
      reasonText: 'Rain',
      endedBy: 'device',
    );
    await repository.persistManualEnd(engine.state);

    final record = await database.getMatchById('match');
    expect(record!.status, 'abandoned');
    expect(record.endReasonCode, 'rain');
    expect(await database.hasActiveMatch(), isFalse);
    expect(await database.getRecentMatches(), hasLength(1));
    expect(
        (await repository.getMatchState('match'))!.activeInnings.totalRuns, 3);
    expect(await database.getPendingSyncItems(), hasLength(1));
    final audits = await database.select(database.scoringAuditTable).get();
    expect(audits.single.action, 'MATCH_ENDED_MANUALLY');
  });

  test('duplicate terminal persistence does not duplicate sync event',
      () async {
    final engine = scoring();
    engine.endMatchManually(
      outcome: MatchEndOutcome.noResult,
      reason: MatchEndReason.rain,
      reasonText: 'Rain',
      endedBy: 'device',
    );
    await repository.persistManualEnd(engine.state);
    await repository.persistManualEnd(engine.state);
    final pending = (await database.getPendingSyncItems()).single;
    expect(pending.entityType, 'match_end');
    expect(pending.dependencyEntityId, engine.state.matchId);
    expect(pending.payloadJson, contains('"status":"noResult"'));
    expect(pending.payloadJson, contains('"delivery_ids"'));
    expect(
        await database.select(database.scoringAuditTable).get(), hasLength(1));
  });
  test('recovers the rejected delivery-shaped end from its saved snapshot',
      () async {
    final engine = scoring();
    engine.endMatchManually(
      outcome: MatchEndOutcome.abandoned,
      reason: MatchEndReason.timeLimit,
      reasonText: 'Time Limit',
      endedBy: 'device',
    );
    await repository.persistManualEnd(engine.state);
    final pending = (await database.getPendingSyncItems()).single;
    final audit = (await database.select(database.scoringAuditTable).get()).single;
    await (database.update(database.syncQueueTable)
          ..where((row) => row.id.equals(pending.id)))
        .write(SyncQueueTableCompanion(
          entityType: const Value('delivery'),
          entityId: const Value(''),
          payloadJson: Value(audit.payloadJson),
          status: const Value('permanent_failure'),
          attempts: const Value(4),
        ));

    expect(await database.recoverLegacyManualMatchEnds(), 1);
    expect(await database.recoverLegacyManualMatchEnds(), 0);
    final recovered = (await database.getPendingSyncItems()).single;
    expect(recovered.id, pending.id);
    expect(recovered.entityType, 'match_end');
    expect(recovered.payloadJson, pending.payloadJson);
    expect(recovered.attempts, 0);
  });

}
