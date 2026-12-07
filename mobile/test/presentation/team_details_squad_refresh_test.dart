import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/presentation/teams/team_details_screen.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final useDeviceBack in [false, true]) {
    testWidgets(
        'team refreshes after ${useDeviceBack ? 'device' : 'toolbar'} Back',
        (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await db.createTeam(TeamsTableCompanion.insert(
        id: 'team',
        name: 'Team One',
        shortName: 'T1',
        createdAt: 1,
      ));
      final team = (await db.getTeamById('team'))!;
      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => TeamDetailsScreen(team: team),
        ),
        GoRoute(
          path: '/teams/add-players/:teamId',
          builder: (_, __) =>
              Scaffold(appBar: AppBar(title: const Text('Team Squad'))),
        ),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          sharedPrefsProvider.overrideWithValue(prefs),
        ],
        child: MaterialApp.router(routerConfig: router),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('New Player'), findsNothing);

      await tester.tap(find.text('Add Players'));
      await tester.pumpAndSettle();
      expect(find.text('Team Squad'), findsOneWidget);
      await db.createPlayer(PlayersTableCompanion.insert(
        id: 'new-player',
        name: 'New Player',
        identityPrivacy: const Value('adult'),
        createdAt: 1,
      ));
      await db.addPlayerToTeam('team', 'new-player');

      if (useDeviceBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.byType(BackButton));
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('New Player'), findsOneWidget);
    });
  }
}
