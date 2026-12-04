import 'dart:convert';

import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/match_repository.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/presentation/matches/match_setup_wizard.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('a physical toss persists through Openers and the compact review',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    for (final teamId in ['A', 'B']) {
      await db.createTeam(TeamsTableCompanion(
        id: drift.Value(teamId),
        name: drift.Value('Team $teamId'),
        shortName: drift.Value(teamId),
        createdAt: const drift.Value(0),
      ));
      for (var i = 1; i <= 3; i++) {
        final playerId = '$teamId$i';
        await db.createPlayer(PlayersTableCompanion(
          id: drift.Value(playerId),
          name: drift.Value('Player $playerId'),
          createdAt: const drift.Value(0),
        ));
        await db.addPlayerToTeam(teamId, playerId);
      }
    }
    await MatchRepository(db).saveMatch(
      id: 'draft-physical-toss',
      teamAId: 'A',
      teamBId: 'B',
      format: 'custom',
      scheduledAt: 0,
      currentScorerDeviceId: 'test-device',
      setupDraftJson: jsonEncode({
        'teamAId': 'A',
        'teamBId': 'B',
        'currentStep': 3,
        'overs': 2,
        'teamACaptainId': 'A1',
        'teamBCaptainId': 'B1',
      }),
    );

    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(
            onPressed: () => context.push('/draft'),
            child: const Text('Resume draft'),
          ),
        ),
      ),
      GoRoute(
        path: '/draft',
        builder: (context, state) => const MatchSetupWizard(draftId: 'draft-physical-toss'),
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
    await tester.tap(find.text('Resume draft'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record physical toss'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team A'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
            .onPressed,
        isNull);

    await tester.tap(find.text('Bowl first'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.text('Team B')).dy,
        lessThan(tester.getTopLeft(find.text('Team A')).dy));
    expect(find.text('Batting first'), findsOneWidget);
    expect(find.text('Bowling first'), findsOneWidget);
    expect(find.text('Opening striker'), findsOneWidget);
    expect(find.text('Opening bowler'), findsOneWidget);

    final draft =
        await MatchRepository(db).getMatchRecord('draft-physical-toss');
    expect(draft!.tossWinnerTeamId, 'A');
    expect(draft.tossDecision, 'BOWL');
    expect(draft.tossCallingTeamId, isNull);
    expect(draft.tossCall, isNull);
    expect(draft.coinResult, isNull);
    expect(jsonDecode(draft.setupDraftJson!)['currentStep'], 4);

    Future<void> selectPlayer(String label, String name) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    await selectPlayer('Opening striker', 'Player B1');
    await selectPlayer('Opening non-striker', 'Player B2');
    await selectPlayer('Opening bowler', 'Player A1');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Opening lineup'), findsOneWidget);
    final banner = find.byKey(const ValueKey('review-match-banner'));
    final versus = tester.getCenter(
      find.descendant(of: banner, matching: find.text('vs')),
    );
    expect(versus.dx, closeTo(tester.getCenter(banner).dx, 0.5));
    expect(find.text('Player B1'), findsOneWidget);
    expect(find.text('Player B2'), findsOneWidget);
    expect(find.text('Player A1'), findsOneWidget);
    expect(find.text('Ready Status'), findsNothing);
    expect(find.text('Player A3'), findsNothing);
    expect(find.text('Consecutive overs'), findsNothing);
    final start = find.widgetWithText(FilledButton, 'Start Match');
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);

    await tester.ensureVisible(find.text('Squads'));
    await tester.tap(find.text('Squads'));
    await tester.pumpAndSettle();
    expect(find.text('Player A3'), findsOneWidget);

    await tester.ensureVisible(find.text('Bowling rules'));
    await tester.tap(find.text('Bowling rules'));
    await tester.pumpAndSettle();
    expect(find.text('Consecutive overs'), findsOneWidget);

    await tester.tap(find.text('Save Draft'));
    await tester.pumpAndSettle();
    expect(find.text('Resume draft'), findsOneWidget);
    await tester.tap(find.text('Resume draft'));
    await tester.pumpAndSettle();

    expect(find.text('Step 6 of 6 · Review'), findsOneWidget);
    expect(find.text('Player B1'), findsOneWidget);
    expect(find.text('Player B2'), findsOneWidget);
    expect(find.text('Player A1'), findsOneWidget);
    expect(find.text('Not assigned'), findsNothing);
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
  });
}
