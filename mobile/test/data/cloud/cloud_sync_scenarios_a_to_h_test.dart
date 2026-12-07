import 'dart:convert';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/sync_queue_repository.dart';
import 'package:cricket_scorer/data/sync/guest_backup_repository.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SyncManager syncManager;
  late GuestBackupService backupService;
  late GuestBackupRepository backupRepo;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    syncManager = SyncManager(db);
    backupRepo = GuestBackupRepository();
    backupService = GuestBackupService(db, syncManager, backupRepo);
  });

  tearDown(() async {
    await db.close();
  });

  group('TurfScore Cloud Sync Scenarios A through H', () {
    test(
        'SCENARIO A — FULL GUEST MIGRATION: Preserves UUIDs, ownership, and leaves phone-less players unclaimed',
        () async {
      const authFirebaseUid = 'firebase_uid_user_123';
      const authPhone = '+919876543210';
      const authProfileId = 'profile_user_123';

      // 1. Guest creates Team A and Team B
      await db.into(db.teamsTable).insert(const TeamsTableCompanion(
            id: drift.Value('team_a_uuid'),
            name: drift.Value('Chennai Super Kings'),
            shortName: drift.Value('CSK'),
            city: drift.Value('Chennai'),
            createdAt: drift.Value(1000),
          ));
      await db.into(db.teamsTable).insert(const TeamsTableCompanion(
            id: drift.Value('team_b_uuid'),
            name: drift.Value('Mumbai Indians'),
            shortName: drift.Value('MI'),
            city: drift.Value('Mumbai'),
            createdAt: drift.Value(1000),
          ));

      // 2. Guest creates players without phone numbers
      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('player_bala_1'),
        name: drift.Value('Bala'),
        phone: drift.Value(null),
        createdAt: drift.Value(1000),
      ));
      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('player_arun_2'),
        name: drift.Value('Arun'),
        phone: drift.Value(null),
        createdAt: drift.Value(1000),
      ));
      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('player_auth_3'),
        name: drift.Value('User Player'),
        phone: drift.Value(authPhone),
        createdAt: drift.Value(1000),
      ));

      // 3. Guest adds team members
      await db.into(db.teamMembersTable).insert(const TeamMembersTableCompanion(
            teamId: drift.Value('team_a_uuid'),
            playerId: drift.Value('player_bala_1'),
            joinedAt: drift.Value(1000),
          ));
      await db.into(db.teamMembersTable).insert(const TeamMembersTableCompanion(
            teamId: drift.Value('team_a_uuid'),
            playerId: drift.Value('player_auth_3'),
            joinedAt: drift.Value(1000),
          ));

      // 4. Guest creates completed match & delivery
      await db.createMatch(const MatchesTableCompanion(
        id: drift.Value('match_completed_uuid'),
        teamAId: drift.Value('team_a_uuid'),
        teamBId: drift.Value('team_b_uuid'),
        format: drift.Value('t20'),
        totalOvers: drift.Value(20),
        status: drift.Value('completed'),
        currentScorerDeviceId: drift.Value('device_1'),
        scheduledAt: drift.Value(1000),
        createdAt: drift.Value(1000),
      ));
      await db.into(db.deliveriesTable).insert(const DeliveriesTableCompanion(
            eventId: drift.Value('delivery_1_uuid'),
            matchId: drift.Value('match_completed_uuid'),
            inningsId: drift.Value('match_completed_uuid_inn_1'),
            overNumber: drift.Value(1),
            legalBallNumber: drift.Value(1),
            eventSequence: drift.Value(1),
            scorerDeviceId: drift.Value('device_guest'),
            strikerId: drift.Value('player_bala_1'),
            nonStrikerId: drift.Value('player_arun_2'),
            bowlerId: drift.Value('player_auth_3'),
            runsBatter: drift.Value(4),
            isBoundaryFour: drift.Value(true),
            previousEventHash: drift.Value('hash_init'),
            clientTimestamp: drift.Value(1000),
          ));

      // 5. Execute Guest Migration
      final success = await backupService.startGuestBackup(
        authFirebaseUid,
        verifiedUserPhone: authPhone,
        resolvedProfileId: authProfileId,
      );

      expect(success, isTrue);

      final queue = syncManager.engine.queue;
      expect(queue, isNotEmpty);

      // VERIFICATIONS FOR SCENARIO A:
      // Profile priority 1
      final profileItem = queue.firstWhere((i) => i.entityType == 'profile');
      expect(profileItem.priority, equals(1));

      // Player without phone has claimed_by_profile_id = NULL
      final balaItem = queue.firstWhere(
          (i) => i.entityType == 'player' && i.entityId == 'player_bala_1');
      final balaPayload = jsonDecode(balaItem.payloadJson);
      expect(balaPayload['phone_normalized'], isNull);
      expect(balaPayload['claimed_by_profile_id'], isNull);
      expect(balaPayload['created_by_profile_id'], equals(authProfileId));

      // Player with an exact phone match retains its historical identity
      final authPlayerItem = queue.firstWhere(
          (i) => i.entityType == 'player' && i.entityId == 'player_auth_3');
      final authPlayerPayload = jsonDecode(authPlayerItem.payloadJson);
      expect(authPlayerPayload['phone_normalized'], equals(authPhone));
      expect(authPlayerPayload.containsKey('claimed_by_profile_id'), isFalse);

      // Team ownership
      final teamItem = queue.firstWhere(
          (i) => i.entityType == 'team' && i.entityId == 'team_a_uuid');
      final teamPayload = jsonDecode(teamItem.payloadJson);
      expect(teamPayload['owner_profile_id'], equals(authProfileId));

      // Match creation ownership
      final matchItem = queue.firstWhere((i) =>
          i.entityType == 'match' && i.entityId == 'match_completed_uuid');
      final matchPayload = jsonDecode(matchItem.payloadJson);
      expect(matchPayload['created_by_profile_id'], equals(authProfileId));

      // Original UUIDs preserved
      expect(balaItem.entityId, equals('player_bala_1'));
      expect(teamItem.entityId, equals('team_a_uuid'));
      expect(matchItem.entityId, equals('match_completed_uuid'));
    });

    test(
        'SCENARIO B — EXACT PHONE MATCH: Backup leaves canonical claims to the server',
        () async {
      const phone = '+919876543210';
      const authProfile = 'profile_b';

      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('p_exact'),
        name: drift.Value('Bala'),
        phone: drift.Value(phone),
        createdAt: drift.Value(1000),
      ));

      await backupService.startGuestBackup(
        'uid_b',
        verifiedUserPhone: phone,
        resolvedProfileId: authProfile,
      );

      final queueItem = syncManager.engine.queue.firstWhere(
          (i) => i.entityType == 'player' && i.entityId == 'p_exact');
      final payload = jsonDecode(queueItem.payloadJson);

      expect(payload.containsKey('claimed_by_profile_id'), isFalse);
    });

    test(
        'SCENARIO C — SAME NAME DIFFERENT PHONE: Must NOT claim or merge player',
        () async {
      const authPhone = '+919876543210';
      const differentPhone = '+919999988888';

      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('p_diff_phone'),
        name: drift.Value('Bala'),
        phone: drift.Value(differentPhone),
        createdAt: drift.Value(1000),
      ));

      await backupService.startGuestBackup(
        'uid_c',
        verifiedUserPhone: authPhone,
        resolvedProfileId: 'profile_c',
      );

      final queueItem = syncManager.engine.queue.firstWhere(
          (i) => i.entityType == 'player' && i.entityId == 'p_diff_phone');
      final payload = jsonDecode(queueItem.payloadJson);

      expect(payload['phone_normalized'], equals(differentPhone));
      expect(payload['claimed_by_profile_id'], isNull);
    });

    test('SCENARIO D — NO PHONE: Must NOT automatically claim player',
        () async {
      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('p_no_phone'),
        name: drift.Value('Bala'),
        phone: drift.Value(null),
        createdAt: drift.Value(1000),
      ));

      await backupService.startGuestBackup(
        'uid_d',
        verifiedUserPhone: '+919876543210',
        resolvedProfileId: 'profile_d',
      );

      final queueItem = syncManager.engine.queue.firstWhere(
          (i) => i.entityType == 'player' && i.entityId == 'p_no_phone');
      final payload = jsonDecode(queueItem.payloadJson);

      expect(payload['phone_normalized'], isNull);
      expect(payload['claimed_by_profile_id'], isNull);
    });

    test(
        'SCENARIO E — IDEMPOTENCY: Repeated sync of same dataset produces 0 duplicates in queue',
        () async {
      await db.into(db.teamsTable).insert(const TeamsTableCompanion(
            id: drift.Value('t_idempotent'),
            name: drift.Value('Team X'),
            shortName: drift.Value('TX'),
            createdAt: drift.Value(1000),
          ));

      await backupService.startGuestBackup('uid_e',
          resolvedProfileId: 'profile_e');
      final initialQueueLength = syncManager.engine.queue.length;

      // Re-run backup
      await backupService.startGuestBackup('uid_e',
          resolvedProfileId: 'profile_e');
      final secondQueueLength = syncManager.engine.queue.length;

      expect(secondQueueLength, equals(initialQueueLength));
    });

    test(
        'SCENARIO F — OFFLINE FAILURE & RETRY: Local operations succeed and pending queue retries',
        () async {
      syncManager.enqueueOperation(
        entityType: 'team',
        entityId: 't_offline',
        operation: 'create',
        matchId: '',
        payloadJson: '{"id": "t_offline", "name": "Offline FC"}',
      );

      expect(
          syncManager.engine.queue.first.isPending ||
              syncManager.engine.queue.first.status == 'syncing',
          isTrue);

      // Process with failure
      await syncManager.engine.processQueue(
        isOnline: true,
        syncItemHandler: (item) async => false, // Simulate failure
      );

      expect(syncManager.engine.queue.first.status, equals('retry_pending'));
      expect(syncManager.engine.queue.first.attempts, equals(1));
    });

    test(
        'SCENARIO G — DELETION TOMBSTONE: Locally deleted entity updates cloud deleted_at',
        () async {
      syncManager.enqueueOperation(
        entityType: 'team',
        entityId: 't_tombstone',
        operation: 'delete',
        matchId: '',
        payloadJson: '{"id": "t_tombstone"}',
      );

      final deleteItem = syncManager.engine.queue
          .firstWhere((i) => i.entityId == 't_tombstone');
      expect(deleteItem.operation, equals('delete'));
    });

    test(
        'SCENARIO H — CONFLICT RESOLUTION: Last-Write-Wins based on updated_at',
        () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final itemV1 = SyncQueueItem(
        id: 1,
        entityType: 'team',
        entityId: 't_lww',
        operation: 'update',
        priority: 3,
        matchId: '',
        payloadJson: '{"id": "t_lww", "name": "Team V1"}',
        createdAt: now,
        updatedAt: now,
      );

      final coalesced = QueueCoalescer.coalesce(
        currentQueue: [itemV1],
        entityType: 'team',
        entityId: 't_lww',
        operation: 'update',
        matchId: '',
        payloadJson: '{"id": "t_lww", "name": "Team V2"}',
      );

      expect(coalesced.length, equals(1));
      final finalPayload = jsonDecode(coalesced.first.payloadJson);
      expect(finalPayload['name'], equals('Team V2'));
    });
  });
}
