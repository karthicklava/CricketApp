import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../../core/services/crashlytics_service.dart';
import '../../core/privacy/player_identity_privacy.dart';

part 'database.g.dart';

class TeamsTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get shortName => text()();
  TextColumn get logoUrl => text().nullable()();
  TextColumn get city => text().nullable()();
  TextColumn get color => text().nullable()();
  TextColumn get defaultCaptainId => text().nullable()();
  IntColumn get createdAt => integer()();
  TextColumn get syncStatus =>
      text().withDefault(const Constant('localOnly'))();

  @override
  Set<Column> get primaryKey => {id};
}

class PlayersTable extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get phone => text().nullable()();
  // `adult` is an explicit scorer confirmation. Until then, keep identity
  // details local and use neutral match labels.
  TextColumn get identityPrivacy =>
      text().withDefault(const Constant('unknown'))();
  TextColumn get jerseyNumber => text().nullable()();
  TextColumn get role => text().withDefault(const Constant(
      'allRounder'))(); // batter, bowler, allRounder, wicketKeeper, wicketKeeperBatter
  TextColumn get battingStyle => text().withDefault(const Constant('notSet'))();
  TextColumn get bowlingStyle => text().withDefault(const Constant('notSet'))();
  BoolColumn get isCaptain => boolean().withDefault(const Constant(false))();
  BoolColumn get isWicketKeeper =>
      boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();
  TextColumn get syncStatus =>
      text().withDefault(const Constant('localOnly'))();

  @override
  Set<Column> get primaryKey => {id};
}

class TeamMembersTable extends Table {
  TextColumn get teamId => text()();
  TextColumn get playerId => text()();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get joinedAt => integer().withDefault(const Constant(0))();
  IntColumn get removedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {teamId, playerId};
}

class MatchesTable extends Table {
  TextColumn get id => text()();
  TextColumn get matchName => text().nullable()();
  TextColumn get tournamentId => text().nullable()();
  TextColumn get teamAId => text()();
  TextColumn get teamBId => text()();
  TextColumn get format => text().withDefault(const Constant('t20'))();
  IntColumn get totalOvers => integer().nullable()();
  IntColumn get ballsPerOver => integer().nullable()();
  IntColumn get maxOversPerBowler => integer().nullable()();
  BoolColumn get allowConsecutiveOvers => boolean().nullable()();
  BoolColumn get maxOversWasManuallyEdited => boolean().nullable()();
  TextColumn get venueName => text().nullable()();
  IntColumn get scheduledAt => integer()();
  IntColumn get startedAt => integer().nullable()();
  TextColumn get matchTimeZone => text().nullable()();
  TextColumn get tossWinnerTeamId => text().nullable()();
  TextColumn get tossDecision => text().nullable()(); // BAT, BOWL
  TextColumn get tossCallingTeamId => text().nullable()();
  TextColumn get tossCall => text().nullable()(); // HEADS, TAILS
  TextColumn get coinResult => text().nullable()(); // HEADS, TAILS
  TextColumn get teamASquadJson => text().nullable()(); // List of player IDs
  TextColumn get teamBSquadJson => text().nullable()(); // List of player IDs
  TextColumn get teamACaptainId => text().nullable()();
  TextColumn get teamBCaptainId => text().nullable()();
  TextColumn get teamAWicketkeeperId => text().nullable()();
  TextColumn get teamBWicketkeeperId => text().nullable()();
  TextColumn get status => text().withDefault(
      const Constant('draft'))(); // draft, live, completed, abandoned
  TextColumn get currentScorerDeviceId => text()();
  IntColumn get version => integer().withDefault(const Constant(1))();
  TextColumn get syncStatus =>
      text().withDefault(const Constant('localOnly'))();
  BoolColumn get privacyLocalOnly =>
      boolean().withDefault(const Constant(false))();
  TextColumn get stateJson => text().nullable()();
  TextColumn get setupDraftJson => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer().nullable()();
  TextColumn get endReasonCode => text().nullable()();
  TextColumn get endReasonText => text().nullable()();
  TextColumn get endNote => text().nullable()();
  BoolColumn get endedManually =>
      boolean().withDefault(const Constant(false))();
  IntColumn get endedAt => integer().nullable()();
  TextColumn get endedBy => text().nullable()();
  TextColumn get winnerTeamId => text().nullable()();
  TextColumn get loserTeamId => text().nullable()();
  TextColumn get resultType => text().nullable()();
  TextColumn get resultText => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

class DeliveriesTable extends Table {
  TextColumn get eventId => text()();
  TextColumn get matchId => text()();
  TextColumn get inningsId => text()();
  IntColumn get overNumber => integer()();
  IntColumn get legalBallNumber => integer()();
  IntColumn get eventSequence => integer()();
  IntColumn get sequenceInOver => integer().withDefault(const Constant(1))();
  TextColumn get scorerDeviceId => text()();
  TextColumn get strikerId => text()();
  TextColumn get nonStrikerId => text()();
  TextColumn get bowlerId => text()();
  IntColumn get runsBatter => integer().withDefault(const Constant(0))();
  TextColumn get extrasType => text().withDefault(const Constant('none'))();
  IntColumn get extrasRuns => integer().withDefault(const Constant(0))();
  IntColumn get wideRuns => integer().withDefault(const Constant(0))();
  IntColumn get additionalWideRuns =>
      integer().withDefault(const Constant(0))();
  IntColumn get noBallRuns => integer().withDefault(const Constant(0))();
  IntColumn get byeRuns => integer().withDefault(const Constant(0))();
  IntColumn get legByeRuns => integer().withDefault(const Constant(0))();
  IntColumn get penaltyRuns => integer().withDefault(const Constant(0))();
  BoolColumn get isLegal => boolean().withDefault(const Constant(true))();
  BoolColumn get isBoundaryFour =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get isBoundarySix =>
      boolean().withDefault(const Constant(false))();
  TextColumn get wicketType => text().nullable()();
  TextColumn get dismissedPlayerId => text().nullable()();
  TextColumn get fielderId => text().nullable()();
  BoolColumn get isReversed => boolean().withDefault(const Constant(false))();
  TextColumn get previousEventHash => text()();
  IntColumn get clientTimestamp => integer()();
  TextColumn get syncStatus =>
      text().withDefault(const Constant('localOnly'))();

  @override
  Set<Column> get primaryKey => {eventId};
}

class ScoringAuditTable extends Table {
  TextColumn get id => text()();
  TextColumn get matchId => text()();
  TextColumn get inningsId => text()();
  TextColumn get action => text()();
  TextColumn get payloadJson => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

class MatchSquadMembersTable extends Table {
  TextColumn get id => text()();
  TextColumn get matchId => text()();
  TextColumn get teamId => text()();
  TextColumn get playerId => text()();
  TextColumn get playerNameSnapshot => text()();
  BoolColumn get addedAfterMatchStart =>
      boolean().withDefault(const Constant(false))();
  IntColumn get joinedAt => integer()();
  TextColumn get joinedInningsId => text().nullable()();
  IntColumn get joinedOverNumber => integer().nullable()();
  IntColumn get joinedDeliverySequence => integer().nullable()();
  BoolColumn get isEligibleBowler =>
      boolean().withDefault(const Constant(true))();
  BoolColumn get isAvailable => boolean().withDefault(const Constant(true))();
  BoolColumn get addedToPermanentTeam =>
      boolean().withDefault(const Constant(false))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  IntColumn get removedAt => integer().nullable()();

  @override
  Set<Column> get primaryKey => {matchId, playerId};
}

class MatchAwardsTable extends Table {
  TextColumn get id => text()();
  TextColumn get matchId => text()();
  TextColumn get type => text()();
  TextColumn get playerId => text()();
  TextColumn get teamId => text()();
  TextColumn get playerNameSnapshot => text()();
  TextColumn get teamNameSnapshot => text()();
  TextColumn get summary => text()();
  TextColumn get secondarySummary => text().withDefault(const Constant(''))();
  RealColumn get rankingScore => real()();
  IntColumn get createdAt => integer()();
  BoolColumn get isManualOverride =>
      boolean().withDefault(const Constant(false))();
  TextColumn get overrideReason => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {matchId, type},
      ];
}

class SyncQueueTable extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get entityType => text().withDefault(const Constant(
      'delivery'))(); // profile, player, team, team_player, match, delivery
  TextColumn get entityId => text().withDefault(const Constant(''))();
  TextColumn get operation =>
      text().withDefault(const Constant('create'))(); // create, update, delete
  IntColumn get priority => integer().withDefault(const Constant(8))(); // 1..8
  TextColumn get dependencyEntityType => text().nullable()();
  TextColumn get dependencyEntityId => text().nullable()();
  TextColumn get eventId => text().nullable()();
  TextColumn get matchId => text().withDefault(const Constant(''))();
  TextColumn get payloadJson => text().withDefault(const Constant('{}'))();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  IntColumn get nextRetryAt => integer().nullable()();
  IntColumn get lastAttemptAt => integer().nullable()();
  TextColumn get status => text().withDefault(const Constant(
      'pending'))(); // pending, syncing, retry_pending, blocked, synced, permanent_failure
  TextColumn get errorMessage => text().nullable()();
  IntColumn get createdAt => integer().withDefault(const Constant(0))();
  IntColumn get updatedAt => integer().withDefault(const Constant(0))();
}

@DriftDatabase(tables: [
  TeamsTable,
  PlayersTable,
  TeamMembersTable,
  MatchesTable,
  DeliveriesTable,
  SyncQueueTable,
  ScoringAuditTable,
  MatchSquadMembersTable,
  MatchAwardsTable,
])
class AppDatabase extends _$AppDatabase {
  static const legacyFileName = 'cricket_local_scoring.sqlite';

  AppDatabase({String fileName = legacyFileName})
      : super(_openConnection(fileName));
  AppDatabase.forTesting(QueryExecutor executor) : super(executor);

  @override
  int get schemaVersion => 21;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
          await customStatement(_singleActiveMatchIndexSql);
        },
        onUpgrade: (m, from, to) async {
          try {
            Future<bool> tableExists(String tableName) async {
              final rows = await customSelect(
                "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
                variables: [Variable.withString(tableName)],
              ).get();
              return rows.isNotEmpty;
            }

            Future<bool> columnExists(
                String tableName, String columnName) async {
              final rows =
                  await customSelect('PRAGMA table_info($tableName)').get();
              return rows.any((row) => row.read<String>('name') == columnName);
            }

            Future<void> safeCreateTable(TableInfo table) async {
              final exists = await tableExists(table.actualTableName);
              if (!exists) {
                await m.createTable(table);
              }
            }

            Future<void> safeAddColumn(
                TableInfo table, GeneratedColumn column) async {
              final exists =
                  await columnExists(table.actualTableName, column.name);
              if (!exists) {
                try {
                  await m.addColumn(table, column);
                } catch (e) {
                  if (!e.toString().contains('duplicate column name')) {
                    rethrow;
                  }
                }
              }
            }

            if (from < 2) {
              await safeAddColumn(teamsTable, teamsTable.city);
              await safeAddColumn(teamsTable, teamsTable.color);
              await safeAddColumn(playersTable, playersTable.jerseyNumber);
              await safeAddColumn(playersTable, playersTable.role);
              await safeAddColumn(playersTable, playersTable.isCaptain);
              await safeAddColumn(playersTable, playersTable.isWicketKeeper);
              await safeCreateTable(teamMembersTable);
              await safeAddColumn(matchesTable, matchesTable.matchName);
              await safeAddColumn(matchesTable, matchesTable.teamASquadJson);
              await safeAddColumn(matchesTable, matchesTable.teamBSquadJson);
            }
            if (from < 3) {
              await safeAddColumn(matchesTable, matchesTable.stateJson);
              await safeAddColumn(deliveriesTable, deliveriesTable.wideRuns);
              await safeAddColumn(deliveriesTable, deliveriesTable.noBallRuns);
              await safeAddColumn(deliveriesTable, deliveriesTable.byeRuns);
              await safeAddColumn(deliveriesTable, deliveriesTable.legByeRuns);
              await safeAddColumn(deliveriesTable, deliveriesTable.penaltyRuns);
              await safeAddColumn(
                  deliveriesTable, deliveriesTable.sequenceInOver);
              await safeCreateTable(scoringAuditTable);
            }
            if (from < 4) {
              await safeAddColumn(teamsTable, teamsTable.defaultCaptainId);
              await safeAddColumn(matchesTable, matchesTable.teamACaptainId);
              await safeAddColumn(matchesTable, matchesTable.teamBCaptainId);
              await customStatement('''
              UPDATE teams_table
              SET default_captain_id = (
                SELECT p.id
                FROM players_table p
                INNER JOIN team_members_table tm ON tm.player_id = p.id
                WHERE tm.team_id = teams_table.id AND p.is_captain = 1
                ORDER BY p.created_at ASC
                LIMIT 1
              )
            ''');
              await customStatement('''
              UPDATE players_table
              SET is_captain = 0
              WHERE is_captain = 1
                AND EXISTS (
                  SELECT 1
                  FROM team_members_table tm
                  INNER JOIN teams_table t ON t.id = tm.team_id
                  WHERE tm.player_id = players_table.id
                    AND t.default_captain_id IS NOT players_table.id
                )
            ''');
            }
            if (from < 5) {
              await safeAddColumn(matchesTable, matchesTable.setupDraftJson);
            }
            if (from < 6) {
              await safeCreateTable(matchSquadMembersTable);
              await customStatement(
                'CREATE INDEX IF NOT EXISTS idx_match_squad_team '
                'ON match_squad_members_table(match_id, team_id)',
              );
            }
            if (from < 7) {
              await safeCreateTable(matchAwardsTable);
            }
            if (from < 8) {
              await safeAddColumn(teamMembersTable, teamMembersTable.isActive);
              await safeAddColumn(teamMembersTable, teamMembersTable.joinedAt);
              await safeAddColumn(teamMembersTable, teamMembersTable.removedAt);
              await safeAddColumn(
                  matchSquadMembersTable, matchSquadMembersTable.isActive);
              await safeAddColumn(
                  matchSquadMembersTable, matchSquadMembersTable.removedAt);
            }
            if (from < 9) {
              await customStatement('''
              UPDATE matches_table
              SET status = 'abandoned'
              WHERE status IN ($_activeStatusSqlList)
                AND id NOT IN (
                  SELECT id FROM matches_table
                  WHERE status IN ($_activeStatusSqlList)
                  ORDER BY created_at DESC
                  LIMIT 1
                )
            ''');
              await customStatement(_singleActiveMatchIndexSql);
            }
            if (from < 10) {
              await safeAddColumn(matchesTable, matchesTable.endReasonCode);
              await safeAddColumn(matchesTable, matchesTable.endReasonText);
              await safeAddColumn(matchesTable, matchesTable.endNote);
              await safeAddColumn(matchesTable, matchesTable.endedManually);
              await safeAddColumn(matchesTable, matchesTable.endedAt);
              await safeAddColumn(matchesTable, matchesTable.endedBy);
              await safeAddColumn(matchesTable, matchesTable.winnerTeamId);
              await safeAddColumn(matchesTable, matchesTable.loserTeamId);
              await safeAddColumn(matchesTable, matchesTable.resultType);
              await safeAddColumn(matchesTable, matchesTable.resultText);
            }
            if (from < 11) {
              await safeAddColumn(
                  matchesTable, matchesTable.teamAWicketkeeperId);
              await safeAddColumn(
                  matchesTable, matchesTable.teamBWicketkeeperId);
            }
            if (from < 12) {
              await safeAddColumn(matchesTable, matchesTable.totalOvers);
              await safeAddColumn(matchesTable, matchesTable.ballsPerOver);
              await safeAddColumn(matchesTable, matchesTable.maxOversPerBowler);
              await safeAddColumn(
                  matchesTable, matchesTable.allowConsecutiveOvers);
              await safeAddColumn(
                  matchesTable, matchesTable.maxOversWasManuallyEdited);
            }
            if (from < 13) {
              await safeAddColumn(
                  deliveriesTable, deliveriesTable.additionalWideRuns);
              await customStatement('''
              UPDATE deliveries_table
              SET additional_wide_runs = CASE
                WHEN extras_type = 'wide' AND wide_runs > 1
                  THEN wide_runs - 1
                ELSE 0
              END
            ''');
            }
            if (from < 14) {
              await safeAddColumn(matchesTable, matchesTable.startedAt);
              await safeAddColumn(matchesTable, matchesTable.matchTimeZone);
            }
            if (from < 15) {
              await customStatement('''
              UPDATE players_table
              SET batting_style = 'notSet'
              WHERE batting_style IS NULL OR TRIM(batting_style) = ''
            ''');
              await customStatement('''
              UPDATE players_table
              SET bowling_style = 'notSet'
              WHERE bowling_style IS NULL OR TRIM(bowling_style) = ''
            ''');
            }
            if (from < 16) {
              await customStatement(
                  'DROP INDEX IF EXISTS idx_single_active_match');
              await customStatement(_singleActiveMatchIndexSql);
            }
            if (from < 17) {
              await safeAddColumn(matchesTable, matchesTable.tossWinnerTeamId);
              await safeAddColumn(matchesTable, matchesTable.tossDecision);
              await safeAddColumn(matchesTable, matchesTable.tossCallingTeamId);
              await safeAddColumn(matchesTable, matchesTable.tossCall);
              await safeAddColumn(matchesTable, matchesTable.coinResult);
            }
            if (from < 18) {
              await safeAddColumn(matchesTable, matchesTable.updatedAt);
            }
            if (from < 19) {
              // These fields existed in the logical queue model but were not
              // guaranteed on older installed SQLite databases. They make the
              // queue durable enough to resume delivery tombstones safely.
              await safeCreateTable(syncQueueTable);
              await safeAddColumn(syncQueueTable, syncQueueTable.entityType);
              await safeAddColumn(syncQueueTable, syncQueueTable.entityId);
              await safeAddColumn(syncQueueTable, syncQueueTable.operation);
              await safeAddColumn(syncQueueTable, syncQueueTable.priority);
              await safeAddColumn(
                  syncQueueTable, syncQueueTable.dependencyEntityType);
              await safeAddColumn(
                  syncQueueTable, syncQueueTable.dependencyEntityId);
              await safeAddColumn(syncQueueTable, syncQueueTable.attempts);
              await safeAddColumn(syncQueueTable, syncQueueTable.nextRetryAt);
              await safeAddColumn(syncQueueTable, syncQueueTable.lastAttemptAt);
              await safeAddColumn(syncQueueTable, syncQueueTable.status);
              await safeAddColumn(syncQueueTable, syncQueueTable.errorMessage);
              await safeAddColumn(syncQueueTable, syncQueueTable.createdAt);
              await safeAddColumn(syncQueueTable, syncQueueTable.updatedAt);
            }
            if (from < 20) {
              await customStatement(
                  'DROP INDEX IF EXISTS idx_single_active_match');
              await customStatement(_singleActiveMatchIndexSql);
            }
            if (from < 21) {
              if (await tableExists(playersTable.actualTableName)) {
                await safeAddColumn(playersTable, playersTable.identityPrivacy);
              }
              final matchesExist =
                  await tableExists(matchesTable.actualTableName);
              if (matchesExist) {
                await safeAddColumn(
                    matchesTable, matchesTable.privacyLocalOnly);
              }
              // Preserve existing players, but hold matches whose identity
              // privacy value is unknown under the previous policy. The new
              // player flow uses `standard`; this upgrade never promotes legacy
              // records or queues their matches for upload. Historical migration
              // fixtures can intentionally omit local scoring tables.
              if (matchesExist &&
                  await tableExists(playersTable.actualTableName) &&
                  await tableExists(matchSquadMembersTable.actualTableName) &&
                  await tableExists(teamMembersTable.actualTableName)) {
                await customStatement('''
              UPDATE matches_table
              SET privacy_local_only = 1
              WHERE EXISTS (
                SELECT 1
                FROM match_squad_members_table squad
                JOIN players_table player ON player.id = squad.player_id
                WHERE squad.match_id = matches_table.id
                  AND player.identity_privacy <> 'adult'
              )
              OR (
                NOT EXISTS (
                  SELECT 1 FROM match_squad_members_table squad
                  WHERE squad.match_id = matches_table.id
                )
                AND EXISTS (
                  SELECT 1
                  FROM team_members_table membership
                  JOIN players_table player ON player.id = membership.player_id
                  WHERE membership.team_id IN (
                    matches_table.team_a_id, matches_table.team_b_id
                  )
                    AND player.identity_privacy <> 'adult'
                )
              )
            ''');
                await customStatement('''
              UPDATE sync_queue_table
              SET status = 'blocked', error_message = 'privacy_local_only'
              WHERE status IN ('pending', 'retry_pending', 'syncing', 'permanent_failure')
                AND match_id IN (
                  SELECT id FROM matches_table WHERE privacy_local_only = 1
                )
            ''');
              }
            }
          } catch (error, stackTrace) {
            CrashlyticsService.recordDatabaseError(
              error,
              stackTrace,
              'onUpgrade_${from}_to_$to',
            );
            rethrow;
          }
        },
      );

  // --- Teams & Players ---
  Future<int> createTeam(TeamsTableCompanion team) =>
      into(teamsTable).insert(team);

  Future<List<TeamsTableData>> getAllTeams() =>
      (select(teamsTable)..where((t) => t.syncStatus.equals('archived').not()))
          .get();

  Stream<List<TeamsTableData>> watchActiveTeams() =>
      (select(teamsTable)..where((t) => t.syncStatus.equals('archived').not()))
          .watch();

  Future<List<TeamsTableData>> searchTeams(String query) => (select(teamsTable)
        ..where((t) =>
            t.syncStatus.equals('archived').not() &
            (t.name.contains(query) | t.shortName.contains(query))))
      .get();

  Future<TeamsTableData?> getTeamById(String id) =>
      (select(teamsTable)..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<bool> updateTeam(TeamsTableCompanion team) =>
      update(teamsTable).replace(team);

  Future<int> archiveTeam(String id) =>
      (update(teamsTable)..where((t) => t.id.equals(id)))
          .write(const TeamsTableCompanion(syncStatus: Value('archived')));

  Future<int> deleteTeam(String id) =>
      (delete(teamsTable)..where((t) => t.id.equals(id))).go();

  Future<int> createPlayer(PlayersTableCompanion player) =>
      into(playersTable).insert(player);

  Future<PlayersTableData?> getPlayerById(String id) =>
      (select(playersTable)..where((p) => p.id.equals(id))).getSingleOrNull();

  Future<bool> updatePlayer(PlayersTableCompanion player) =>
      update(playersTable).replace(player);

  Future<void> archivePlayerFromTeam(String teamId, String playerId) async {
    await transaction(() async {
      await (update(teamMembersTable)
            ..where((tm) =>
                tm.teamId.equals(teamId) & tm.playerId.equals(playerId)))
          .write(TeamMembersTableCompanion(
        isActive: const Value(false),
        removedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ));
      await (update(teamsTable)
            ..where((team) =>
                team.id.equals(teamId) &
                team.defaultCaptainId.equals(playerId)))
          .write(const TeamsTableCompanion(defaultCaptainId: Value(null)));
      await (update(playersTable)..where((p) => p.id.equals(playerId))).write(
        const PlayersTableCompanion(isCaptain: Value(false)),
      );
    });
  }

  Future<void> restorePlayerToTeam(String teamId, String playerId) =>
      (update(teamMembersTable)
            ..where((tm) =>
                tm.teamId.equals(teamId) & tm.playerId.equals(playerId)))
          .write(const TeamMembersTableCompanion(
        isActive: Value(true),
        removedAt: Value(null),
      ));

  Future<void> addPlayerToTeam(String teamId, String playerId) =>
      into(teamMembersTable).insert(
          TeamMembersTableCompanion(
            teamId: Value(teamId),
            playerId: Value(playerId),
            joinedAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
          mode: InsertMode.insertOrReplace);

  Future<List<PlayersTableData>> getTeamPlayers(String teamId) async {
    final query = select(playersTable).join([
      innerJoin(teamMembersTable,
          teamMembersTable.playerId.equalsExp(playersTable.id)),
    ])
      ..where(teamMembersTable.teamId.equals(teamId) &
          teamMembersTable.isActive.equals(true));

    return query.map((row) => row.readTable(playersTable)).get();
  }

  Future<List<PlayersTableData>> getRemovedTeamPlayers(String teamId) {
    final query = select(playersTable).join([
      innerJoin(teamMembersTable,
          teamMembersTable.playerId.equalsExp(playersTable.id)),
    ])
      ..where(teamMembersTable.teamId.equals(teamId) &
          teamMembersTable.isActive.equals(false));
    return query.map((row) => row.readTable(playersTable)).get();
  }

  Future<void> setDefaultCaptain(String teamId, String playerId) async {
    await transaction(() async {
      final members = await getTeamPlayers(teamId);
      if (!members.any((player) => player.id == playerId)) {
        throw ArgumentError('Captain must belong to the selected team.');
      }
      for (final player in members) {
        final shouldBeCaptain = player.id == playerId;
        if (player.isCaptain != shouldBeCaptain) {
          await (update(playersTable)..where((row) => row.id.equals(player.id)))
              .write(
            PlayersTableCompanion(isCaptain: Value(shouldBeCaptain)),
          );
        }
      }
      await (update(teamsTable)..where((team) => team.id.equals(teamId)))
          .write(TeamsTableCompanion(defaultCaptainId: Value(playerId)));
    });
  }

  Stream<List<PlayersTableData>> watchTeamPlayers(String teamId) {
    final query = select(playersTable).join([
      innerJoin(teamMembersTable,
          teamMembersTable.playerId.equalsExp(playersTable.id)),
    ])
      ..where(teamMembersTable.teamId.equals(teamId) &
          teamMembersTable.isActive.equals(true));

    return query.map((row) => row.readTable(playersTable)).watch();
  }

  // --- Matches ---
  Expression<bool> _isActiveMatch(MatchesTable match) =>
      match.status.isIn(const [
        'setupCompleted',
        'ready',
        'tossCompleted',
        'live',
        'inningsReview',
        'inProgress',
        'inningsBreak',
        'matchReview',
        'awaitingNextBatter',
        'awaitingNextBowler',
        'paused',
        'secondInnings',
        'secondInningsSetup',
        'resultPending',
      ]) &
      match.currentScorerDeviceId
          .isNotValue(AppDatabase.participantReadOnlyScorerDeviceId);

  Future<int> createMatch(MatchesTableCompanion match) async {
    return transaction(() async {
      final status = match.status.present ? match.status.value : 'draft';
      final matchId = match.id.present ? match.id.value : null;
      if (matchId != null && (await deletedDraftIds([matchId])).isNotEmpty) {
        throw StateError('This match draft has been deleted.');
      }
      if (isActiveMatchStatus(status)) {
        final active = await (select(matchesTable)
              ..where((row) =>
                  _isActiveMatch(row) &
                  (matchId == null
                      ? const Constant(true)
                      : row.id.equals(matchId).not()))
              ..limit(1))
            .getSingleOrNull();
        if (active != null) {
          throw StateError(
            'Only one match can be active at a time. Finish the current match before starting another.',
          );
        }
      }
      return into(matchesTable).insertOnConflictUpdate(match);
    });
  }

  static bool isActiveMatchStatus(String status) =>
      activeMatchStatuses.contains(status);

  static const Set<String> activeMatchStatuses = {
    'setupCompleted',
    'ready',
    'tossCompleted',
    'live',
    'inningsReview',
    'inProgress',
    'inningsBreak',
    'matchReview',
    'awaitingNextBatter',
    'awaitingNextBowler',
    'paused',
    'secondInnings',
    'secondInningsSetup',
    'resultPending',
  };

  static const String participantReadOnlyScorerDeviceId =
      'participant_read_only';

  static const String _activeStatusSqlList =
      "'setupCompleted','ready','tossCompleted','live','inProgress',"
      "'inningsReview','inningsBreak','matchReview',"
      "'awaitingNextBatter','awaitingNextBowler','paused',"
      "'secondInnings','secondInningsSetup','resultPending'";
  static const String _singleActiveMatchIndexSql =
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_single_active_match '
      'ON matches_table ((1)) WHERE status IN ($_activeStatusSqlList) '
      "AND current_scorer_device_id != '$participantReadOnlyScorerDeviceId'";

  Future<List<MatchesTableData>> getAllMatches() => select(matchesTable).get();

  Stream<List<MatchesTableData>> watchAllMatches() =>
      select(matchesTable).watch();

  Future<MatchesTableData?> getActiveMatch({String? excludingMatchId}) =>
      (select(matchesTable)
            ..where((m) =>
                _isActiveMatch(m) &
                (excludingMatchId == null
                    ? const Constant(true)
                    : m.id.equals(excludingMatchId).not()))
            ..orderBy([(m) => OrderingTerm.desc(m.createdAt)])
            ..limit(1))
          .getSingleOrNull();

  Future<bool> hasActiveMatch({String? excludingMatchId}) async =>
      await getActiveMatch(excludingMatchId: excludingMatchId) != null;

  Future<void> _ensureCanSetMatchStatus(String matchId, String status) async {
    if (!isActiveMatchStatus(status)) return;
    if (await hasActiveMatch(excludingMatchId: matchId)) {
      throw StateError(
        'Only one match can be active at a time. Finish the current match before starting another.',
      );
    }
  }

  Stream<MatchesTableData?> watchActiveMatch() => (select(matchesTable)
        ..where(_isActiveMatch)
        ..orderBy([(m) => OrderingTerm.desc(m.createdAt)])
        ..limit(1))
      .watchSingleOrNull();

  Future<List<MatchesTableData>> getDraftMatches() =>
      (select(matchesTable)..where((m) => m.status.equals('draft'))).get();

  Stream<List<MatchesTableData>> watchDraftMatches() =>
      (select(matchesTable)..where((m) => m.status.equals('draft'))).watch();

  static const draftStatuses = ['draft', 'setupInProgress'];

  Future<Set<String>> deletedDraftIds(List<String> matchIds) async {
    if (matchIds.isEmpty) return {};
    final rows = await (select(syncQueueTable)
          ..where((row) =>
              row.entityType.equals('match') &
              row.operation.equals('delete') &
              row.matchId.isIn(matchIds)))
        .get();
    return rows.map((row) => row.matchId).toSet();
  }

  Future<List<SyncQueueTableData>> getDraftDeletionMarkers() =>
      (select(syncQueueTable)
            ..where((row) =>
                row.entityType.equals('match') &
                row.operation.equals('delete')))
          .get();

  Future<void> deleteDraftMatch(String matchId,
      {bool syncDeletion = false}) async {
    await transaction(() async {
      final match = await (select(matchesTable)
            ..where((m) => m.id.equals(matchId)))
          .getSingleOrNull();
      if (match == null) return;
      if (!draftStatuses.contains(match.status)) {
        throw StateError('Only draft matches can be deleted.');
      }

      await (delete(matchSquadMembersTable)
            ..where((s) => s.matchId.equals(matchId)))
          .go();
      await (delete(deliveriesTable)..where((d) => d.matchId.equals(matchId)))
          .go();
      await (delete(scoringAuditTable)..where((a) => a.matchId.equals(matchId)))
          .go();
      await (delete(matchAwardsTable)..where((a) => a.matchId.equals(matchId)))
          .go();
      await (delete(syncQueueTable)..where((sq) => sq.matchId.equals(matchId)))
          .go();

      await (delete(matchesTable)..where((m) => m.id.equals(matchId))).go();

      final deletedAt = DateTime.now().toUtc();
      await into(syncQueueTable).insert(SyncQueueTableCompanion.insert(
        entityType: const Value('match'),
        entityId: Value(matchId),
        operation: const Value('delete'),
        priority: const Value(5),
        status: Value(syncDeletion ? 'pending' : 'synced'),
        matchId: Value(matchId),
        payloadJson:
            Value(jsonEncode({'deleted_at': deletedAt.toIso8601String()})),
        createdAt: Value(deletedAt.millisecondsSinceEpoch),
        updatedAt: Value(deletedAt.millisecondsSinceEpoch),
      ));
    });
  }

  Future<List<MatchesTableData>> getRecentMatches() => (select(matchesTable)
        ..where((m) => m.status
            .isIn(const ['completed', 'abandoned', 'noResult', 'cancelled']))
        ..orderBy([
          (m) => OrderingTerm(expression: m.endedAt, mode: OrderingMode.desc),
          (m) => OrderingTerm(expression: m.createdAt, mode: OrderingMode.desc),
        ]))
      .get();

  Stream<List<MatchesTableData>> watchRecentMatches() => (select(matchesTable)
        ..where((m) => m.status
            .isIn(const ['completed', 'abandoned', 'noResult', 'cancelled']))
        ..orderBy([
          (m) => OrderingTerm(expression: m.endedAt, mode: OrderingMode.desc),
          (m) => OrderingTerm(expression: m.createdAt, mode: OrderingMode.desc),
        ]))
      .watch();

  Future<void> endMatchTransaction({
    required String matchId,
    required MatchesTableCompanion terminalFields,
    required String stateJson,
    required ScoringAuditTableCompanion audit,
    required SyncQueueTableCompanion syncItem,
  }) async {
    await transaction(() async {
      await (update(matchesTable)..where((match) => match.id.equals(matchId)))
          .write(terminalFields.copyWith(stateJson: Value(stateJson)));
      await into(scoringAuditTable)
          .insert(audit, mode: InsertMode.insertOrIgnore);
      final queued = await (select(syncQueueTable)
            ..where((item) => item.eventId.equals(syncItem.eventId.value!))
            ..limit(1))
          .getSingleOrNull();
      if (queued == null) await into(syncQueueTable).insert(syncItem);
    });
  }

  Future<MatchesTableData?> getMatchById(String id) =>
      (select(matchesTable)..where((m) => m.id.equals(id))).getSingleOrNull();

  Future<void> markMatchPrivacyLocalOnly(String matchId) async {
    await transaction(() async {
      await (update(matchesTable)..where((match) => match.id.equals(matchId)))
          .write(const MatchesTableCompanion(privacyLocalOnly: Value(true)));
      await (update(syncQueueTable)
            ..where((item) =>
                item.matchId.equals(matchId) &
                item.status.isIn(const [
                  'pending',
                  'retry_pending',
                  'syncing',
                  'permanent_failure',
                ])))
          .write(const SyncQueueTableCompanion(
        status: Value('blocked'),
        errorMessage: Value('privacy_local_only'),
      ));
    });
  }

  /// Final local guard before a durable operation is sent to the cloud.
  /// Legacy unknown identities and known-minor records stay protected.
  Future<bool> isCloudOperationPrivacyBlocked({
    required String entityType,
    required String entityId,
    required String matchId,
    String? dependencyEntityId,
    required Map<String, dynamic> payload,
  }) async {
    Future<bool> protectedPlayer(String? id) async {
      if (id == null || id.isEmpty) return false;
      final player = await getPlayerById(id);
      return player == null ||
          !PlayerIdentityPrivacy.isCloudEligible(player.identityPrivacy);
    }

    if (entityType == 'player') {
      return protectedPlayer(entityId);
    }
    if (entityType == 'team_player') {
      if (await protectedPlayer(payload['player_id'] as String?)) return true;
    }
    for (final key in const [
      'player_id',
      'striker_id',
      'non_striker_id',
      'bowler_id',
      'dismissed_player_id',
      'fielder_id',
    ]) {
      if (await protectedPlayer(payload[key] as String?)) return true;
    }

    final localMatchIds = <String>{
      if (entityType == 'match') entityId,
      if (matchId.isNotEmpty) matchId,
      if (dependencyEntityId != null && dependencyEntityId.isNotEmpty)
        dependencyEntityId,
    };
    for (final id in localMatchIds) {
      final match = await getMatchById(id);
      if (match?.privacyLocalOnly == true) return true;
    }
    return false;
  }

  Future<void> blockDurableSyncItemForPrivacy(int id) async {
    await updateSyncItemStatus(id, 'blocked', error: 'privacy_local_only');
  }

  Future<int> updateMatchStatus(String matchId, String status) async {
    return transaction(() async {
      await _ensureCanSetMatchStatus(matchId, status);
      return (update(matchesTable)..where((m) => m.id.equals(matchId)))
          .write(MatchesTableCompanion(status: Value(status)));
    });
  }

  Future<int> updateMatchSnapshot(
    String matchId,
    String status,
    String stateJson,
  ) async {
    return transaction(() async {
      await _ensureCanSetMatchStatus(matchId, status);
      return (update(matchesTable)..where((m) => m.id.equals(matchId))).write(
        MatchesTableCompanion(
          status: Value(status),
          stateJson: Value(stateJson),
        ),
      );
    });
  }

  Future<List<DeliveriesTableData>> getMatchDeliveries(String matchId) =>
      (select(deliveriesTable)
            ..where((d) => d.matchId.equals(matchId))
            ..orderBy([(d) => OrderingTerm.asc(d.eventSequence)]))
          .get();

  // --- Scoring Actions ---
  Future<void> saveDeliveryTransaction(
    DeliveriesTableCompanion delivery,
    SyncQueueTableCompanion syncItem,
    String matchId,
    String matchStatus,
    String stateJson,
  ) async {
    await transaction(() async {
      await into(deliveriesTable).insert(delivery);
      await into(syncQueueTable).insert(syncItem);
      await (update(matchesTable)..where((match) => match.id.equals(matchId)))
          .write(MatchesTableCompanion(
        status: Value(matchStatus),
        stateJson: Value(stateJson),
      ));
    });
  }

  /// Removes the local ledger row and atomically supersedes its durable upload
  /// with a tombstone.  A tombstone is retained even when the create has not
  /// yet been acknowledged: an in-flight HTTP request may still succeed.
  Future<void> undoDeliveryTransaction({
    required String eventId,
    required String matchId,
    required String tombstonePayloadJson,
    String? matchStatus,
    String? stateJson,
  }) async {
    await transaction(() async {
      final privacyLocalOnly = await (select(matchesTable)
                ..where((match) => match.id.equals(matchId)))
              .map((match) => match.privacyLocalOnly)
              .getSingleOrNull() ??
          false;
      final queueStatus = privacyLocalOnly ? 'blocked' : 'pending';
      final existing = await (select(syncQueueTable)
            ..where((item) =>
                item.entityType.equals('delivery') &
                (item.entityId.equals(eventId) | item.eventId.equals(eventId)) &
                item.matchId.equals(matchId) &
                item.status.equals('synced').not())
            ..orderBy([(item) => OrderingTerm.desc(item.id)])
            ..limit(1))
          .getSingleOrNull();

      // Previous clients could start an upload without recording that claim
      // in SQLite. Even a pending legacy create can require a tombstone.
      if (existing != null) {
        await (update(syncQueueTable)
              ..where((item) => item.id.equals(existing.id)))
            .write(
          SyncQueueTableCompanion(
            entityId: Value(eventId),
            operation: const Value('delete'),
            payloadJson: Value(tombstonePayloadJson),
            status: Value(queueStatus),
            attempts: const Value(0),
            nextRetryAt: const Value(null),
            errorMessage: Value(privacyLocalOnly ? 'privacy_local_only' : null),
            updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
          ),
        );
      } else {
        await into(syncQueueTable).insert(SyncQueueTableCompanion.insert(
          entityType: const Value('delivery'),
          entityId: Value(eventId),
          operation: const Value('delete'),
          priority: const Value(8),
          eventId: Value(eventId),
          matchId: Value(matchId),
          payloadJson: Value(tombstonePayloadJson),
          status: Value(queueStatus),
          errorMessage: Value(privacyLocalOnly ? 'privacy_local_only' : null),
          createdAt: Value(DateTime.now().millisecondsSinceEpoch),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        ));
      }
      await (delete(deliveriesTable)
            ..where((delivery) => delivery.eventId.equals(eventId)))
          .go();
      if (matchStatus != null && stateJson != null) {
        await (update(matchesTable)..where((m) => m.id.equals(matchId)))
            .write(MatchesTableCompanion(
          status: Value(matchStatus),
          stateJson: Value(stateJson),
        ));
      }
    });
  }

  Future<int> saveScoringAudit(ScoringAuditTableCompanion audit) =>
      into(scoringAuditTable).insert(audit);

  Future<void> saveLateSquadMemberTransaction(
    MatchSquadMembersTableCompanion member,
    ScoringAuditTableCompanion audit,
    SyncQueueTableCompanion syncItem,
  ) async {
    await transaction(() async {
      await into(matchSquadMembersTable).insert(member);
      await into(scoringAuditTable).insert(audit);
      await into(syncQueueTable).insert(syncItem);
    });
  }

  Future<List<MatchSquadMembersTableData>> getMatchSquadMembers(
    String matchId,
  ) =>
      (select(matchSquadMembersTable)
            ..where((member) => member.matchId.equals(matchId))
            ..orderBy([(member) => OrderingTerm.asc(member.joinedAt)]))
          .get();

  Future<void> saveSquadMemberStateTransaction({
    required String matchId,
    required String playerId,
    required bool isActive,
    required bool isAvailable,
    required int? removedAt,
    required ScoringAuditTableCompanion audit,
    required SyncQueueTableCompanion syncItem,
    required String matchStatus,
    required String stateJson,
  }) async {
    await transaction(() async {
      await (update(matchSquadMembersTable)
            ..where((member) =>
                member.matchId.equals(matchId) &
                member.playerId.equals(playerId)))
          .write(MatchSquadMembersTableCompanion(
        isActive: Value(isActive),
        isAvailable: Value(isAvailable),
        removedAt: Value(removedAt),
      ));
      await into(scoringAuditTable).insert(audit);
      await into(syncQueueTable).insert(syncItem);
      await (update(matchesTable)..where((match) => match.id.equals(matchId)))
          .write(MatchesTableCompanion(
        status: Value(matchStatus),
        stateJson: Value(stateJson),
      ));
    });
  }

  Future<void> replaceMatchAwards(
    String matchId,
    List<MatchAwardsTableCompanion> awards,
  ) async {
    await transaction(() async {
      await (delete(matchAwardsTable)
            ..where((award) => award.matchId.equals(matchId)))
          .go();
      for (final award in awards) {
        await into(matchAwardsTable).insert(award);
      }
    });
  }

  Future<void> saveCompletedSnapshotAndAwards(
    String matchId,
    String stateJson,
    int? endedAt,
    List<MatchAwardsTableCompanion> awards, {
    bool queueScoringCompletion = false,
  }) async {
    await transaction(() async {
      await (update(matchesTable)..where((match) => match.id.equals(matchId)))
          .write(MatchesTableCompanion(
        status: const Value('completed'),
        stateJson: Value(stateJson),
        endedAt: Value(endedAt),
      ));
      await (delete(matchAwardsTable)
            ..where((award) => award.matchId.equals(matchId)))
          .go();
      for (final award in awards) {
        await into(matchAwardsTable).insert(award);
      }
      if (queueScoringCompletion) {
        await _queueNormalMatchCompletion(
          matchId,
          endedAt,
          jsonDecode(stateJson) as Map<String, dynamic>,
        );
      }
    });
  }

  Future<List<MatchAwardsTableData>> getMatchAwards(String matchId) =>
      (select(matchAwardsTable)
            ..where((award) => award.matchId.equals(matchId))
            ..orderBy([(award) => OrderingTerm.asc(award.type)]))
          .get();

  Future<List<PlayersTableData>> getAllPlayers() => select(playersTable).get();
  Future<List<TeamMembersTableData>> getTeamMembers(String teamId) =>
      (select(teamMembersTable)..where((t) => t.teamId.equals(teamId))).get();
  Future<List<DeliveriesTableData>> getDeliveriesForMatch(String matchId) =>
      (select(deliveriesTable)..where((d) => d.matchId.equals(matchId))).get();

  Future<void> repairLegacyGuestMatchBackupPayloads() async {
    await customUpdate(
      r"""
      UPDATE sync_queue_table
      SET payload_json = json_remove(
            CASE WHEN json_extract(payload_json, '$.match_date') IS NOT NULL
              THEN json_set(payload_json, '$.created_at',
                coalesce(json_extract(payload_json, '$.created_at'),
                         json_extract(payload_json, '$.match_date')))
              ELSE payload_json END,
            '$.match_date', '$.batting_first_team_id'),
          status = 'pending', attempts = 0, next_retry_at = NULL,
          error_message = NULL
      WHERE entity_type = 'match' AND operation = 'create' AND status <> 'synced'
        AND json_valid(payload_json)
        AND json_extract(payload_json, '$._guest_backup') = 1
        AND (json_type(payload_json, '$.match_date') IS NOT NULL
          OR json_type(payload_json, '$.batting_first_team_id') IS NOT NULL)
      """,
      updates: {syncQueueTable},
    );
  }

  Future<List<int>> stageGuestBackupOperations(
    List<SyncQueueTableCompanion> operations, {
    Iterable<PlayersTableData> players = const [],
  }) =>
      transaction(() async {
        // The durable worker checks privacy in the destination account store.
        // Keep existing account identities and their restrictions authoritative.
        for (final player in players) {
          if (!PlayerIdentityPrivacy.isCloudEligible(player.identityPrivacy)) {
            throw StateError('Restricted guest player');
          }
          await into(playersTable).insert(player, mode: InsertMode.insertOrIgnore);
        }
        final ids = <int>[];
        for (final operation in operations) {
          final existing = await (select(syncQueueTable)
                ..where((row) =>
                    row.entityType.equals(operation.entityType.value) &
                    row.entityId.equals(operation.entityId.value) &
                    row.operation.equals(operation.operation.value))
                ..orderBy([(row) => OrderingTerm.desc(row.id)])
                ..limit(1))
              .getSingleOrNull();
          if (existing != null &&
              existing.status == 'blocked' &&
              existing.errorMessage == 'privacy_local_only' &&
              existing.payloadJson == operation.payloadJson &&
              jsonDecode(existing.payloadJson)['_guest_backup'] == true &&
              !await isCloudOperationPrivacyBlocked(
                entityType: existing.entityType,
                entityId: existing.entityId,
                matchId: existing.matchId,
                dependencyEntityId: existing.dependencyEntityId,
                payload: jsonDecode(existing.payloadJson),
              )) {
            await updateSyncItemStatus(existing.id, 'pending');
          }
          ids.add(existing?.id ?? await into(syncQueueTable).insert(operation));
        }
        return ids;
      });

  Future<bool> areSyncOperationsComplete(List<int> ids) async {
    for (var start = 0; start < ids.length; start += 500) {
      final count = await (select(syncQueueTable)
            ..where((row) =>
                row.id.isIn(ids.skip(start).take(500)) &
                row.status.equals('synced')))
          .get();
      if (count.length != ids.skip(start).take(500).toSet().length)
        return false;
    }
    return true;
  }

  Future<List<SyncQueueTableData>> getSyncQueueItemsForRecovery() {
    return (select(syncQueueTable)
          ..where((t) =>
              t.status.equals('pending') |
              t.status.equals('retry_pending') |
              t.status.equals('syncing') |
              t.status.equals('permanent_failure') |
              t.status.equals('blocked'))
          ..orderBy([
            (t) => OrderingTerm.asc(t.priority),
            (t) => OrderingTerm.asc(t.createdAt)
          ]))
        .get();
  }

  static Map<String, dynamic> manualMatchEndPayload(
    Map<String, dynamic> snapshot,
  ) {
    final events = (snapshot['events'] as List)
        .cast<Map<String, dynamic>>()
        .where((event) => event['isReversed'] != true)
        .toList()
      ..sort((a, b) =>
          (a['eventSequence'] as int).compareTo(b['eventSequence'] as int));
    return {
      'match_id': snapshot['matchId'],
      'status': snapshot['status'],
      'ended_at': DateTime.fromMillisecondsSinceEpoch(
        snapshot['endedAt'] as int,
        isUtc: true,
      ).toIso8601String(),
      'end_reason_code': snapshot['endReasonCode'],
      'end_reason_text': snapshot['endReasonText'],
      'end_note': snapshot['endNote'],
      'winner_team_id': (snapshot['result'] as Map?)?['winnerTeamId'],
      'loser_team_id': snapshot['loserTeamId'],
      'result_type': snapshot['resultType'],
      'result_text': snapshot['manualResultText'],
      'delivery_ids': events.map((event) => event['eventId']).toList(),
    };
  }

  Future<int> _queueNormalMatchCompletion(
    String matchId,
    int? endedAt,
    Map<String, dynamic> snapshot,
  ) async {
    final matchPrivacyLocalOnly = await (select(matchesTable)
              ..where((match) => match.id.equals(matchId)))
            .map((match) => match.privacyLocalOnly)
            .getSingleOrNull() ??
        false;
    if (matchPrivacyLocalOnly) return 0;
    final result = snapshot['result'];
    if (endedAt == null ||
        snapshot['matchId'] != matchId ||
        snapshot['endedAt'] != endedAt ||
        snapshot['status'] != 'completed' ||
        snapshot['endedManually'] == true ||
        result is! Map ||
        result['resultString'] is! String ||
        snapshot['events'] is! List) {
      return 0;
    }

    final eventId = 'normal_end_${matchId}_$endedAt';
    final existing = await (select(syncQueueTable)
          ..where((row) => row.eventId.equals(eventId))
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) return 0;

    final payload = manualMatchEndPayload(snapshot);
    final winner = result['winnerTeamId'];
    final teamA = (snapshot['teamA'] as Map?)?['id'];
    final teamB = (snapshot['teamB'] as Map?)?['id'];
    payload.addAll({
      'ended_manually': false,
      'loser_team_id': winner == teamA
          ? teamB
          : winner == teamB
              ? teamA
              : null,
      'result_type': result['isTie'] == true
          ? 'tie'
          : (result['winByWickets'] as int? ?? 0) > 0
              ? 'winByWickets'
              : 'winByRuns',
      'result_text': result['resultString'],
    });
    await into(syncQueueTable).insert(SyncQueueTableCompanion.insert(
      entityType: const Value('match_end'),
      entityId: Value(eventId),
      eventId: Value(eventId),
      matchId: Value(matchId),
      priority: const Value(9),
      dependencyEntityType: const Value('match'),
      dependencyEntityId: Value(matchId),
      payloadJson: Value(jsonEncode(payload)),
      createdAt: Value(endedAt),
      updatedAt: Value(endedAt),
    ));
    return 1;
  }

  /// Recover completed scorer-owned matches that were saved by older builds.
  Future<int> recoverNormalMatchCompletions(Set<String> ownedActiveMatchIds) =>
      transaction(() async {
        if (ownedActiveMatchIds.isEmpty) return 0;
        final matches = await (select(matchesTable)
              ..where((row) =>
                  row.id.isIn(ownedActiveMatchIds) &
                  row.status.equals('completed') &
                  row.endedManually.equals(false)))
            .get();
        var recovered = 0;
        for (final match in matches) {
          try {
            final snapshot = jsonDecode(match.stateJson ?? '');
            if (snapshot is! Map<String, dynamic>) continue;
            recovered += await _queueNormalMatchCompletion(
              match.id,
              match.endedAt,
              snapshot,
            );
          } on FormatException {
            continue;
          } on TypeError {
            continue;
          }
        }
        return recovered;
      });

  /// Upgrades the rejected audit entry only when the saved snapshot agrees.
  Future<int> recoverLegacyManualMatchEnds() => transaction(() async {
        final candidates = await (select(syncQueueTable)
              ..where((q) =>
                  q.entityType.equals('delivery') &
                  q.eventId.like('manual_end_%') &
                  q.status.equals('synced').not()))
            .get();
        var recovered = 0;
        for (final item in candidates) {
          final match = await getMatchById(item.matchId);
          final endedAt = match?.endedAt;
          if (match == null ||
              !match.endedManually ||
              endedAt == null ||
              item.eventId != 'manual_end_${match.id}_$endedAt') continue;
          try {
            final audit = jsonDecode(item.payloadJson);
            final snapshot = jsonDecode(match.stateJson ?? '');
            if (audit is! Map ||
                audit['type'] != 'MATCH_ENDED_MANUALLY' ||
                audit['eventId'] != item.eventId ||
                audit['endedAt'] != endedAt ||
                audit['matchId'] != match.id ||
                snapshot is! Map<String, dynamic> ||
                snapshot['matchId'] != match.id ||
                snapshot['endedAt'] != endedAt ||
                snapshot['status'] != match.status) continue;
            final payload = manualMatchEndPayload(snapshot);
            recovered += await (update(syncQueueTable)
                  ..where((row) => row.id.equals(item.id)))
                .write(SyncQueueTableCompanion(
              entityType: const Value('match_end'),
              entityId: Value(item.eventId!),
              priority: const Value(9),
              dependencyEntityType: const Value('match'),
              dependencyEntityId: Value(match.id),
              payloadJson: Value(jsonEncode(payload)),
              status: const Value('pending'),
              errorMessage: const Value(null),
              attempts: const Value(0),
              nextRetryAt: const Value(null),
            ));
          } on FormatException {
            continue;
          } on TypeError {
            continue;
          }
        }
        return recovered;
      });

  /// Called only after the server confirms the delivery migration is installed.
  Future<int> requeueLegacyDeliveryConflicts() => transaction(() async {
        final failed = await (select(syncQueueTable)
              ..where((q) =>
                  q.entityType.equals('delivery') &
                  q.operation.equals('create') &
                  q.status.isIn(['permanent_failure', 'retry_pending'])))
            .get();
        var recovered = 0;
        for (final item in failed) {
          final error = item.errorMessage?.toLowerCase() ?? '';
          final oldKey = RegExp(
            r'innings_id\s*,\s*over_number\s*,\s*ball_number|innings_id_over_number_ball_number|\buq_delivery_position\b',
          );
          if (!error.contains('23505') || !oldKey.hasMatch(error)) continue;
          final eventId = item.entityId.isEmpty ? item.eventId : item.entityId;
          if (eventId == null) continue;
          final event = await (select(deliveriesTable)
                ..where((d) =>
                    d.eventId.equals(eventId) & d.matchId.equals(item.matchId)))
              .getSingleOrNull();
          if (event == null || event.sequenceInOver <= 0) continue;

          Object? payload;
          try {
            payload = jsonDecode(item.payloadJson);
          } on FormatException {
            continue;
          }
          if (payload is! Map ||
              payload['id'] != event.eventId ||
              payload['match_id'] != event.matchId ||
              payload['over_number'] != event.overNumber ||
              payload['event_sequence'] != event.eventSequence ||
              payload['sequence_in_over'] != event.sequenceInOver) {
            continue;
          }
          recovered += await updateDurableSyncItem(
            item.id,
            operation: item.operation,
            payloadJson: item.payloadJson,
            status: 'retry_pending',
            attempts: 0,
          );
        }
        return recovered;
      });

  // Legacy callers use this to display newly pending local work.
  Future<List<SyncQueueTableData>> getPendingSyncItems() =>
      (select(syncQueueTable)..where((t) => t.status.equals('pending'))).get();

  Future<int> updateDurableSyncItem(
    int id, {
    required String operation,
    required String payloadJson,
    required String status,
    int? attempts,
    int? nextRetryAt,
    int? lastAttemptAt,
    String? error,
  }) =>
      (update(syncQueueTable)
            ..where((t) =>
                t.id.equals(id) &
                t.operation.equals(operation) &
                t.payloadJson.equals(payloadJson)))
          .write(
        SyncQueueTableCompanion(
          status: Value(status),
          attempts: attempts == null ? const Value.absent() : Value(attempts),
          nextRetryAt: Value(nextRetryAt),
          lastAttemptAt: lastAttemptAt == null
              ? const Value.absent()
              : Value(lastAttemptAt),
          errorMessage: Value(error),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

  Future<void> updateSyncItemStatus(int id, String status, {String? error}) {
    return (update(syncQueueTable)..where((t) => t.id.equals(id))).write(
      SyncQueueTableCompanion(
        status: Value(status),
        errorMessage: Value(error),
      ),
    );
  }

  /// The current database is shared by all sessions. Until it is scoped to
  /// an account, signing out with rows would expose them to the next session.
  Future<bool> hasLocalScoringData() async {
    for (final table in allTables) {
      final row = await (select(table)..limit(1)).getSingleOrNull();
      if (row != null) return true;
    }
    return false;
  }

  /// Clears all local SQLite data on sign out to ensure mode and identity isolation.
  Future<void> clearAllData() async {
    await transaction(() async {
      await delete(syncQueueTable).go();
      await delete(scoringAuditTable).go();
      await delete(deliveriesTable).go();
      await delete(matchAwardsTable).go();
      await delete(matchesTable).go();
      await delete(teamMembersTable).go();
      await delete(teamsTable).go();
      await delete(playersTable).go();
    });
  }
}

LazyDatabase _openConnection(String fileName) {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, fileName));
    return NativeDatabase.createInBackground(file);
  });
}
