import 'package:cricket_scorer/presentation/scoring/widgets/scoring_action_grid.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/repositories/match_repository.dart';
import 'package:cricket_scorer/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cricket_scorer/core/theme.dart';
import 'package:cricket_scorer/presentation/common/widgets/sports_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sports theme uses the product palette and Material 3', () {
    final theme = AppTheme.lightTheme;
    expect(theme.useMaterial3, isTrue);
    expect(theme.colorScheme.primary, const Color(0xFF344A61));
    expect(theme.colorScheme.secondary, const Color(0xFF806235));
    expect(theme.scaffoldBackgroundColor, const Color(0xFFF3F5F6));
  });

  test('all Material CTA families share the control specification', () {
    final theme = AppTheme.lightTheme;
    final states = <WidgetState>{};
    final filled = theme.filledButtonTheme.style!;
    final elevated = theme.elevatedButtonTheme.style!;
    final outlined = theme.outlinedButtonTheme.style!;

    for (final style in [filled, elevated, outlined]) {
      expect(style.minimumSize?.resolve(states)?.height, AppCtaStyle.height);
      expect(style.shape?.resolve(states), AppCtaStyle.shape);
      expect(style.textStyle?.resolve(states)?.fontWeight, FontWeight.w800);
    }
    expect(filled.backgroundColor?.resolve(states), AppColors.primary);
    expect(elevated.backgroundColor?.resolve(states), AppColors.primary);
    expect(outlined.backgroundColor?.resolve(states), Colors.white);
    expect(outlined.side?.resolve(states)?.color, AppColors.primary);
  });

  testWidgets('scoring controls share a 48 pixel height on a narrow phone',
      (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    int? recorded;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(
        bottomNavigationBar: ScoringActionGrid(
          onRunPressed: (runs) => recorded = runs,
          onWicketPressed: () {},
          onExtrasPressed: (_) {},
          onUndoPressed: () {},
          onMorePressed: () {},
        ),
      ),
    ));
    final runKey = find.widgetWithText(ElevatedButton, '4');
    final extraKey = find.widgetWithText(ElevatedButton, 'Wd');
    final undo = find.widgetWithText(OutlinedButton, 'Undo');
    expect(tester.getSize(runKey).height, AppCtaStyle.height);
    expect(tester.getSize(extraKey).height, AppCtaStyle.height);
    expect(tester.getSize(undo).height, AppCtaStyle.height);
    await tester.tap(runKey);
    expect(recorded, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('match history filters and sorting fit narrow phones',
      (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const match = MatchesTableData(
      id: 'finished',
      matchName: 'Harbour XI vs City CC',
      teamAId: 'harbour',
      teamBId: 'city',
      format: 'custom',
      scheduledAt: 1,
      status: 'completed',
      currentScorerDeviceId: 'test',
      version: 1,
      syncStatus: 'localOnly',
      privacyLocalOnly: false,
      createdAt: 1,
      endedManually: false,
    );

    await tester.pumpWidget(ProviderScope(
      overrides: [
        matchHistoryStreamProvider.overrideWith((ref) => Stream.value([match]))
      ],
      child:
          MaterialApp(theme: AppTheme.lightTheme, home: const MatchesScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Harbour XI vs City CC'), findsOneWidget);
    expect(find.byTooltip('Sort: Newest First'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Drafts / Active'));
    await tester.pumpAndSettle();
    expect(find.text('No results'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Harbour XI vs City CC'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shared controls and floating navigation fit compact phones',
      (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const AppCard(child: Text('Premium sports card')),
            const SizedBox(height: 8),
            PrimaryButton(label: 'Continue', onPressed: () {}),
            const SizedBox(height: 8),
            SecondaryButton(label: 'View scorecard', onPressed: () {}),
          ],
        ),
        bottomNavigationBar: PremiumBottomNavigation(
          selectedIndex: 0,
          onDestinationSelected: (_) {},
        ),
      ),
    ));

    expect(find.text('Premium sports card'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    final primarySize = tester.getSize(find.byType(FilledButton));
    final secondarySize = tester.getSize(find.byType(OutlinedButton));
    expect(primarySize.height, AppCtaStyle.height);
    expect(secondarySize.height, AppCtaStyle.height);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty and status components expose readable labels',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.lightTheme,
      home: const Scaffold(
        body: Column(
          children: [
            StatusBadge(label: 'Live', tone: StatusBadgeTone.live),
            Expanded(
              child: EmptyStateWidget(
                icon: Icons.sports_cricket,
                title: 'No live match',
                message: 'Create a match to begin scoring.',
              ),
            ),
          ],
        ),
      ),
    ));

    expect(find.text('LIVE'), findsOneWidget);
    expect(find.text('No live match'), findsOneWidget);
    expect(find.text('Create a match to begin scoring.'), findsOneWidget);
  });
}
