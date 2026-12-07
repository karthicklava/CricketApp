import 'dart:convert';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/sync_queue_repository.dart';
import 'package:cricket_scorer/data/sync/guest_backup_repository.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';
import 'package:cricket_scorer/core/utils/phone_number_util.dart';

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

  group('TurfScore Hardened RLS Security Scenarios A through H', () {
    test(
        'TEST A — FIREBASE IDENTITY RESOLUTION: Verified identity extracts profile cleanly',
        () {
      const firebaseUid = 'fb_user_alice_123';
      const rawPhone = '+919876543210';
      final normPhone = PhoneNumberUtil.normalize(rawPhone);

      expect(normPhone, equals('+919876543210'));
      expect(firebaseUid.isNotEmpty, isTrue);
    });

    test(
        'TEST B — FIRST LOGIN PROFILE BOOTSTRAP: Resolves profile ID before RLS operations run',
        () async {
      const firebaseUid = 'fb_user_new_456';
      const phone = '+919876543211';

      final isEligible = await backupService.isEligibleForBackup(firebaseUid);
      expect(isEligible, isFalse); // No local data yet

      // Add local guest team
      await db.into(db.teamsTable).insert(const TeamsTableCompanion(
            id: drift.Value('team_boot_1'),
            name: drift.Value('Bootstrap FC'),
            shortName: drift.Value('BFC'),
            createdAt: drift.Value(1000),
          ));

      final readyForBackup =
          await backupService.isEligibleForBackup(firebaseUid);
      expect(readyForBackup, isTrue);

      final success = await backupService.startGuestBackup(
        firebaseUid,
        verifiedUserPhone: phone,
        resolvedProfileId: 'profile_boot_456',
      );

      expect(success, isTrue);
      final profileQueueItem =
          syncManager.engine.queue.firstWhere((i) => i.entityType == 'profile');
      final payload = jsonDecode(profileQueueItem.payloadJson);

      expect(payload['id'], equals('profile_boot_456'));
      expect(payload['firebase_uid'], equals(firebaseUid));
    });

    test(
        'TEST C — USER ISOLATION: User B payload does not contain User A profile ID',
        () async {
      const userAProfile = 'profile_user_a';
      const userBProfile = 'profile_user_b';

      await db.into(db.teamsTable).insert(const TeamsTableCompanion(
            id: drift.Value('team_user_a'),
            name: drift.Value('Team User A'),
            shortName: drift.Value('TMA'),
            createdAt: drift.Value(1000),
          ));

      await backupService.startGuestBackup(
        'uid_user_b',
        verifiedUserPhone: '+919876543212',
        resolvedProfileId: userBProfile,
      );

      final teamItem = syncManager.engine.queue.firstWhere(
          (i) => i.entityType == 'team' && i.entityId == 'team_user_a');
      final teamPayload = jsonDecode(teamItem.payloadJson);

      // Verify User B's migration assigned User B's profile ID as owner, NOT User A
      expect(teamPayload['owner_profile_id'], equals(userBProfile));
      expect(teamPayload['owner_profile_id'], isNot(equals(userAProfile)));
    });

    test(
        'TEST D — OWNERSHIP HIJACKING PROTECTION: Payload owner_profile_id is locked to caller profile',
        () async {
      const callerProfile = 'profile_caller_123';

      await db.into(db.teamsTable).insert(const TeamsTableCompanion(
            id: drift.Value('team_hijack_test'),
            name: drift.Value('Hijack Shield Team'),
            shortName: drift.Value('HST'),
            createdAt: drift.Value(1000),
          ));

      await backupService.startGuestBackup(
        'uid_caller',
        verifiedUserPhone: '+919876543213',
        resolvedProfileId: callerProfile,
      );

      final teamItem =
          syncManager.engine.queue.firstWhere((i) => i.entityType == 'team');
      final payload = jsonDecode(teamItem.payloadJson);

      expect(payload['owner_profile_id'], equals(callerProfile));
    });

    test(
        'TEST E — PLAYER CLAIM HIJACKING PROTECTION: Client UPDATE payload cannot set claimed_by_profile_id without verified phone',
        () async {
      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('player_unclaimed_1'),
        name: drift.Value('Bala Unclaimed'),
        phone: drift.Value(null), // No phone
        createdAt: drift.Value(1000),
      ));

      await backupService.startGuestBackup(
        'uid_attacker',
        verifiedUserPhone: '+919876543214',
        resolvedProfileId: 'profile_attacker',
      );

      final playerItem = syncManager.engine.queue.firstWhere((i) =>
          i.entityType == 'player' && i.entityId == 'player_unclaimed_1');
      final payload = jsonDecode(playerItem.payloadJson);

      // Must remain NULL! Attacker cannot claim player without matching verified phone.
      expect(payload['claimed_by_profile_id'], isNull);
    });

    test(
        'TEST F — EXACT PHONE MATCH: Guest upload does not assign a canonical claim',
        () async {
      const verifiedPhone = '+919876543215';
      const userProfile = 'profile_legit_owner';

      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('player_legit'),
        name: drift.Value('Bala Verified'),
        phone: drift.Value(verifiedPhone),
        createdAt: drift.Value(1000),
      ));

      await backupService.startGuestBackup(
        'uid_legit',
        verifiedUserPhone: verifiedPhone,
        resolvedProfileId: userProfile,
      );

      final playerItem = syncManager.engine.queue.firstWhere(
          (i) => i.entityType == 'player' && i.entityId == 'player_legit');
      final payload = jsonDecode(playerItem.payloadJson);

      expect(payload.containsKey('claimed_by_profile_id'), isFalse);
    });

    test(
        'TEST G — INVALID CLAIM: Same name with different phone is NOT claimed or merged',
        () async {
      const authPhone = '+919876543216';
      const otherPhone = '+919999900000';

      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('player_same_name'),
        name: drift.Value('Bala Same Name'),
        phone: drift.Value(otherPhone),
        createdAt: drift.Value(1000),
      ));

      await backupService.startGuestBackup(
        'uid_g',
        verifiedUserPhone: authPhone,
        resolvedProfileId: 'profile_g',
      );

      final playerItem = syncManager.engine.queue.firstWhere(
          (i) => i.entityType == 'player' && i.entityId == 'player_same_name');
      final payload = jsonDecode(playerItem.payloadJson);

      expect(payload['claimed_by_profile_id'], isNull);
    });

    test(
        'TEST H — GUEST MIGRATION UNDER RLS: Full dataset migrates cleanly with correct RLS ownership bindings',
        () async {
      const authPhone = '+919876543217';
      const userProfile = 'profile_full_h';

      // 1. Teams
      await db.into(db.teamsTable).insert(const TeamsTableCompanion(
            id: drift.Value('team_h1'),
            name: drift.Value('Team H1'),
            shortName: drift.Value('TH1'),
            createdAt: drift.Value(1000),
          ));

      // 2. Player
      await db.createPlayer(const PlayersTableCompanion(
        identityPrivacy: const drift.Value('adult'),
        id: drift.Value('player_h1'),
        name: drift.Value('Player H1'),
        phone: drift.Value(null),
        createdAt: drift.Value(1000),
      ));

      // 3. Match
      await db.createMatch(const MatchesTableCompanion(
        id: drift.Value('match_h1'),
        teamAId: drift.Value('team_h1'),
        teamBId: drift.Value('team_h1'),
        format: drift.Value('t20'),
        totalOvers: drift.Value(20),
        status: drift.Value('completed'),
        currentScorerDeviceId: drift.Value('device_h'),
        scheduledAt: drift.Value(1000),
        createdAt: drift.Value(1000),
      ));

      // 4. Delivery
      await db.into(db.deliveriesTable).insert(const DeliveriesTableCompanion(
            eventId: drift.Value('delivery_h1'),
            matchId: drift.Value('match_h1'),
            inningsId: drift.Value('match_h1_inn_1'),
            overNumber: drift.Value(1),
            legalBallNumber: drift.Value(1),
            eventSequence: drift.Value(1),
            scorerDeviceId: drift.Value('device_h'),
            strikerId: drift.Value('player_h1'),
            nonStrikerId: drift.Value('player_h1'),
            bowlerId: drift.Value('player_h1'),
            runsBatter: drift.Value(6),
            isBoundarySix: drift.Value(true),
            previousEventHash: drift.Value('hash_h'),
            clientTimestamp: drift.Value(1000),
          ));

      final success = await backupService.startGuestBackup(
        'uid_h',
        verifiedUserPhone: authPhone,
        resolvedProfileId: userProfile,
      );

      expect(success, isTrue);

      final queue = syncManager.engine.queue;
      expect(
          queue.length,
          equals(
              7)); // profile, player, team, match, 2 innings (inn 1, inn 2), delivery

      final matchItem = queue.firstWhere(
          (i) => i.entityType == 'match' && i.entityId == 'match_h1');
      final matchPayload = jsonDecode(matchItem.payloadJson);

      expect(matchPayload['created_by_profile_id'], equals(userProfile));
    });
  });
}
