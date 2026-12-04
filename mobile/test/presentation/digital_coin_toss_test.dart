import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import 'package:cricket_scorer/presentation/matches/widgets/digital_coin_toss_widget.dart';
import 'package:cricket_scorer/presentation/matches/widgets/turfscore_coin_widget.dart';

void main() {
  const teamAId = 'team_a_123';
  const teamAName = 'Shield11';
  const teamBId = 'team_b_456';
  const teamBName = 'Rag Kings';

  group('DigitalCoinTossWidget Tests', () {
    testWidgets('renders initial Who Will Call state',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DigitalCoinTossWidget(
              teamAId: teamAId,
              teamAName: teamAName,
              teamBId: teamBId,
              teamBName: teamBName,
            ),
          ),
        ),
      );

      expect(find.text('Who will call?'), findsOneWidget);
      expect(find.text(teamAName), findsOneWidget);
      expect(find.text(teamBName), findsOneWidget);
    });

    testWidgets('transitions to Choose Your Call when team selected',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DigitalCoinTossWidget(
              teamAId: teamAId,
              teamAName: teamAName,
              teamBId: teamBId,
              teamBName: teamBName,
            ),
          ),
        ),
      );

      await tester.tap(find.text(teamAName));
      await tester.pumpAndSettle();

      expect(find.text('Choose your call'), findsOneWidget);
      expect(find.text('Heads'), findsOneWidget);
      expect(find.text('Tails'), findsOneWidget);
    });

    testWidgets('displays interactive coin when call is selected',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DigitalCoinTossWidget(
              teamAId: teamAId,
              teamAName: teamAName,
              teamBId: teamBId,
              teamBName: teamBName,
            ),
          ),
        ),
      );

      // Select Calling Team
      await tester.tap(find.text(teamAName));
      await tester.pumpAndSettle();

      // Select Call
      await tester.tap(find.text('Heads'));
      await tester.pumpAndSettle();

      expect(find.text('Flip coin'), findsOneWidget);
      expect(find.byType(TurfScoreCoinWidget), findsOneWidget);
    });

    testWidgets('flips coin, completes toss and allows BAT/BOWL decision',
        (WidgetTester tester) async {
      DigitalCoinTossResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DigitalCoinTossWidget(
              teamAId: teamAId,
              teamAName: teamAName,
              teamBId: teamBId,
              teamBName: teamBName,
              onTossCompleted: (r) => result = r,
            ),
          ),
        ),
      );

      // Step 1: Select Team
      await tester.tap(find.text(teamAName));
      await tester.pumpAndSettle();

      // Step 2: Select HEADS
      await tester.tap(find.text('Heads'));
      await tester.pumpAndSettle();

      // Step 3: Tap Flip Button
      await tester.tap(find.text('Flip coin'));
      await tester.pump(); // Start animation

      // Fast forward flip animation (1.3s)
      await tester.pump(const Duration(milliseconds: 1400));
      await tester.pumpAndSettle();

      expect(find.textContaining('won the toss'), findsOneWidget);
      expect(find.text('Bat first'), findsOneWidget);
      expect(find.text('Bowl first'), findsOneWidget);
      expect(result, isNotNull);
      expect(result!.tossCallingTeamId, equals(teamAId));
      expect(result!.tossCall, equals('HEADS'));
      expect(result!.coinResult, isNotNull);
      expect(result!.tossWinnerTeamId, isNotEmpty);
    });

    testWidgets('re-toss button prompts dialog and resets toss state',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DigitalCoinTossWidget(
              teamAId: teamAId,
              teamAName: teamAName,
              teamBId: teamBId,
              teamBName: teamBName,
              initialCallingTeamId: teamAId,
              initialTossCall: 'HEADS',
              initialCoinResult: 'HEADS',
              initialTossWinnerId: teamAId,
              initialTossDecision: 'BAT',
            ),
          ),
        ),
      );

      expect(find.text('Re-toss'), findsOneWidget);

      // Scroll to & tap Re-toss
      await tester.ensureVisible(find.text('Re-toss'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Re-toss'));
      await tester.pumpAndSettle();

      // Verify Confirmation Dialog appears
      expect(find.text('Re-toss coin?'), findsOneWidget);
      expect(find.textContaining('This clears the current toss result.'),
          findsOneWidget);

      // Tap Re-toss bottom sheet button
      await tester.tap(find.widgetWithText(FilledButton, 'Re-toss'));
      await tester.pumpAndSettle();

      // Verify reset back to Who Will Call state
      expect(find.text('Who will call?'), findsOneWidget);
    });

    testWidgets('records a physical toss and restores its decision',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      DigitalCoinTossResult? result;

      Widget buildToss({DigitalCoinTossResult? saved}) => MaterialApp(
            home: Scaffold(
              body: DigitalCoinTossWidget(
                key: ValueKey(saved != null),
                teamAId: teamAId,
                teamAName: teamAName,
                teamBId: teamBId,
                teamBName: teamBName,
                initialTossWinnerId: saved?.tossWinnerTeamId,
                initialTossDecision: saved?.tossDecision,
                onTossCompleted: (outcome) => result = outcome,
              ),
            ),
          );

      await tester.pumpWidget(buildToss());
      await tester.tap(find.text('Record physical toss'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(teamAName));
      await tester.pumpAndSettle();
      expect(result, isNull);
      await tester.tap(find.text('Bowl first'));
      await tester.pumpAndSettle();

      expect(result!.tossWinnerTeamId, teamAId);
      expect(result!.tossDecision, 'BOWL');
      expect(result!.tossCallingTeamId, isNull);
      expect(result!.tossCall, isNull);
      expect(result!.coinResult, isNull);
      expect(find.text('Batting first'), findsOneWidget);
      expect(find.text(teamBName), findsOneWidget);

      await tester.pumpWidget(buildToss(saved: result));
      await tester.pumpAndSettle();
      expect(find.text('$teamAName won the toss'), findsOneWidget);
      expect(find.text('Recorded from the physical toss'), findsOneWidget);
      expect(find.text(teamBName), findsOneWidget);
      expect(find.byType(TurfScoreCoinWidget), findsNothing);
    });

    testWidgets('coin graphic side matches resolved toss result TAILS outcome',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DigitalCoinTossWidget(
              teamAId: teamAId,
              teamAName: teamAName,
              teamBId: teamBId,
              teamBName: teamBName,
              initialCallingTeamId: teamAId,
              initialTossCall: 'HEADS',
              initialCoinResult: 'TAILS',
              initialTossWinnerId: teamBId,
              initialTossDecision: 'BAT',
            ),
          ),
        ),
      );

      final coinWidgetFinder = find.byType(TurfScoreCoinWidget);
      expect(coinWidgetFinder, findsOneWidget);

      final coinWidget = tester.widget<TurfScoreCoinWidget>(coinWidgetFinder);
      expect(coinWidget.side, equals('TAILS'));
    });
  });

  group('MatchState Digital Toss Serialization', () {
    test('serializes and deserializes digital toss fields correctly', () {
      final teamA =
          Team(id: 'a', name: 'Team A', shortName: 'TMA', players: const []);
      final teamB =
          Team(id: 'b', name: 'Team B', shortName: 'TMB', players: const []);
      final state = MatchState(
        matchId: 'm1',
        config: const MatchConfig(
            format: MatchFormat.t20, totalOvers: 20, maxOversPerBowler: 4),
        teamA: teamA,
        teamB: teamB,
        tossWinnerTeamId: 'a',
        tossDecision: 'BAT',
        tossCallingTeamId: 'a',
        tossCall: 'HEADS',
        coinResult: 'HEADS',
        innings: const [],
      );

      final json = state.toJson();
      expect(json['tossCallingTeamId'], equals('a'));
      expect(json['tossCall'], equals('HEADS'));
      expect(json['coinResult'], equals('HEADS'));

      final restored = MatchState.fromJson(json);
      expect(restored.tossCallingTeamId, equals('a'));
      expect(restored.tossCall, equals('HEADS'));
      expect(restored.coinResult, equals('HEADS'));
    });
  });
}
