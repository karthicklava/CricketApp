import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'milestone_2_auth_test.dart';

void main() {
  testWidgets('Cricket App smoke test', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final fakeRepo = AuthRepository(prefs, authService: FakeAuthService());

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPrefsProvider.overrideWithValue(prefs),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
        child: const CricketApp(),
      ),
    );

    expect(find.byType(CricketApp), findsOneWidget);
  });
}
