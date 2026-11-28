import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/presentation/teams/add_players_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Issue 2 & 3: Add Players Screen Defaults & Add from TurfScore Tests', () {
    late AppDatabase db;
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = AppDatabase.forTesting(NativeDatabase.memory());

      // Create a test team
      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value('team_default_test'),
          name: const drift.Value('Chennai Super Kings'),
          shortName: const drift.Value('CSK'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets('Add Players screen defaults to Add Guest Player flow', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: AddPlayersScreen(teamId: 'team_default_test'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify that "Add Guest Player" and "Add from TurfScore" are rendered
      expect(find.text('Add Guest Player'), findsWidgets);
      expect(find.text('Add from TurfScore'), findsOneWidget);

      // Verify the manual guest player form fields are visible
      expect(find.byType(TextField), findsWidgets);
      expect(find.text('Player Name *'), findsOneWidget);
    });

    testWidgets('Tapping Add from TurfScore opens the premium bottom sheet modal', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
          ],
          child: const MaterialApp(
            home: AddPlayersScreen(teamId: 'team_default_test'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap "Add from TurfScore"
      await tester.tap(find.text('Add from TurfScore'));
      await tester.pumpAndSettle();

      // Verify bottom sheet appears with header, phone input, and CTA
      expect(find.text('Add an existing TurfScore player using their registered phone number.'), findsOneWidget);
      expect(find.text('Find Player'), findsOneWidget);
      expect(find.text('+91 '), findsOneWidget);
    });
  });
}
