import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/core/utils/phone_number_util.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Issue 4: Canonical Player & Self-Phone Lookup Tests', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test('PhoneNumberUtil normalizes various input formats correctly for lookup', () {
      expect(PhoneNumberUtil.normalize('9876543210'), equals('+919876543210'));
      expect(PhoneNumberUtil.normalize('+919876543210'), equals('+919876543210'));
      expect(PhoneNumberUtil.normalize('+91 98765 43210'), equals('+919876543210'));
      expect(PhoneNumberUtil.normalize('919876543210'), equals('+919876543210'));
    });

    test('Canonical player ID is reused when linking to Team A and Team B', () async {
      const canonicalPlayerId = 'canonical_player_uuid_456';
      const teamAId = 'team_alpha';
      const teamBId = 'team_beta';

      // 1. Create Teams
      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value(teamAId),
          name: const drift.Value('Team Alpha'),
          shortName: const drift.Value('TA'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value(teamBId),
          name: const drift.Value('Team Beta'),
          shortName: const drift.Value('TB'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      // 2. Insert Canonical Player
      await db.createPlayer(
        PlayersTableCompanion(
          id: const drift.Value(canonicalPlayerId),
          name: const drift.Value('Karthick'),
          phone: const drift.Value('+919876543210'),
          role: const drift.Value('allRounder'),
          battingStyle: const drift.Value('rightHand'),
          bowlingStyle: const drift.Value('rightArmFast'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
          syncStatus: const drift.Value('synced'),
        ),
      );

      // 3. Link Canonical Player to Team A
      await db.addPlayerToTeam(teamAId, canonicalPlayerId);

      // 4. Link same Canonical Player to Team B
      await db.addPlayerToTeam(teamBId, canonicalPlayerId);

      // 5. Verify Team A players and Team B players both return same player record
      final teamAPlayers = await db.getTeamPlayers(teamAId);
      final teamBPlayers = await db.getTeamPlayers(teamBId);

      expect(teamAPlayers.length, equals(1));
      expect(teamBPlayers.length, equals(1));
      expect(teamAPlayers.first.id, equals(canonicalPlayerId));
      expect(teamBPlayers.first.id, equals(canonicalPlayerId));
      expect(teamAPlayers.first.name, equals('Karthick'));
      expect(teamBPlayers.first.name, equals('Karthick'));

      // Total player count across database remains exactly 1 (no duplicate player row created)
      final allPlayers = await db.getAllPlayers();
      expect(allPlayers.length, equals(1));
    });
  });
}
