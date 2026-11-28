import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/team_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Issue 7: Team Player Count Reactive Stream Tests', () {
    late AppDatabase db;
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = AppDatabase.forTesting(NativeDatabase.memory());

      // Create test team
      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value('team_reactive_count_test'),
          name: const drift.Value('Royal Challengers'),
          shortName: const drift.Value('RCB'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets('Team card reactively updates player count when players are added and removed', (tester) async {
      final teamRepo = TeamRepository(db);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
            teamRepositoryProvider.overrideWithValue(teamRepo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: StreamBuilder<List<PlayersTableData>>(
                stream: teamRepo.watchTeamPlayers('team_reactive_count_test'),
                builder: (context, snapshot) {
                  final players = snapshot.data ?? [];
                  return Center(
                    child: Text('Player Count: ${players.length}'),
                  );
                },
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Player Count: 0'), findsOneWidget);

      // Add 3 players to team
      for (int i = 1; i <= 3; i++) {
        await teamRepo.addPlayerToTeam(
          teamId: 'team_reactive_count_test',
          name: 'Player $i',
          role: 'batter',
          battingStyle: 'rightHand',
          bowlingStyle: 'none',
        );
      }

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Verify count immediately updates to 3
      expect(find.text('Player Count: 3'), findsOneWidget);

      // Remove 1 player
      final players = await db.getTeamPlayers('team_reactive_count_test');
      await teamRepo.removePlayerFromTeam('team_reactive_count_test', players.first.id);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Verify count immediately updates to 2
      expect(find.text('Player Count: 2'), findsOneWidget);

      // Clean up widget tree to allow Drift StreamBuilder timers to unmount cleanly
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
    });
  });
}
