import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/presentation/teams/add_players_screen.dart';

class _UnusedAuthRepository extends Fake implements AuthRepository {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Issue 2 & 3: Add Players Screen Defaults & Add from TurfScore Tests',
      () {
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

    testWidgets('New player form defaults to normal player details',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
            authNotifierProvider.overrideWith((ref) => AuthNotifier(
                  _UnusedAuthRepository(),
                  AuthState.guest(),
                )),
          ],
          child: const MaterialApp(
            home: AddPlayersScreen(teamId: 'team_default_test'),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Team Squad'), findsOneWidget);
      expect(find.text('Needs assignment'), findsNWidgets(2));
      expect(find.text('Done'), findsOneWidget);

      // Guests can add local players, while profile and directory actions
      // remain authenticated-only.
      expect(find.text('Add Guest Player'), findsWidgets);
      expect(find.text('Add Myself'), findsNothing);
      expect(find.text('Add from TurfScore'), findsNothing);

      expect(find.text('Player Name *'), findsOneWidget);
      expect(find.text('Phone (Optional)'), findsOneWidget);
      expect(find.text('Jersey #'), findsOneWidget);
      expect(find.text('This is a known minor'), findsOneWidget);
      expect(find.text('Adult 18+'), findsNothing);
      expect(find.text('Youth / unsure'), findsNothing);
    });

    testWidgets(
        'Tapping Add from TurfScore opens the premium bottom sheet modal',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
            authNotifierProvider.overrideWith((ref) => AuthNotifier(
                  _UnusedAuthRepository(),
                  AuthState.authenticated(const AuthUser(
                    id: 'scorer',
                    mode: AuthMode.authenticated,
                  )),
                )),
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
      expect(
          find.text(
              'Search only with an adult player’s permission. Never enter a child’s phone number.'),
          findsOneWidget);
      expect(find.text('Find Player'), findsOneWidget);
      expect(find.text('+91 '), findsOneWidget);
    });
    testWidgets('Guest cannot access registered player lookup', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(prefs),
            databaseProvider.overrideWithValue(db),
            authNotifierProvider.overrideWith((ref) => AuthNotifier(
                  _UnusedAuthRepository(),
                  AuthState.guest(),
                )),
          ],
          child: const MaterialApp(
            home: AddPlayersScreen(teamId: 'team_default_test'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Add from TurfScore'), findsNothing);
      expect(find.text('Add Myself'), findsNothing);
      expect(find.text('Sign in to search registered players.'), findsNothing);
      expect(find.text('Player Name *'), findsOneWidget);
    });
  });
}
