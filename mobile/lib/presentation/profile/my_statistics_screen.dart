import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../data/sync/cloud_restore_service.dart';
import '../../data/stats/player_stats_calculator.dart';
import '../common/widgets/sports_ui.dart';

class MyStatisticsScreen extends ConsumerStatefulWidget {
  const MyStatisticsScreen({super.key, this.stats});

  final PlayerCareerStats? stats;

  @override
  ConsumerState<MyStatisticsScreen> createState() => _MyStatisticsScreenState();
}

class _MyStatisticsScreenState extends ConsumerState<MyStatisticsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  bool _useInitialStats = true;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _refreshStats() async {
    if (_isRefreshing) return;
    setState(() {
      _isRefreshing = true;
      _useInitialStats = false;
    });
    try {
      final cloudResult = await refreshAuthenticatedCloudData(
        ProviderScope.containerOf(ref.context, listen: false),
      );
      if (cloudResult != null && !cloudResult.isSuccess && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Could not refresh cloud match history.')),
        );
      }
      await ref.refresh(playerCareerStatsProvider.future);
    } catch (_) {
      // The provider renders the retry state.
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pendingMatches =
        ref.watch(matchesAwaitingCloudReconciliationProvider);
    final initial = _useInitialStats ? widget.stats : null;
    final state = initial != null && initial.isNotEmpty
        ? AsyncData(initial)
        : ref.watch(playerCareerStatsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('My Statistics'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh Stats',
            onPressed: _isRefreshing ? null : _refreshStats,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: state.when(
          data: (stats) => stats.isEmpty
              ? RefreshIndicator(
                  onRefresh: _refreshStats,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: EmptyStateWidget(
                          icon: Icons.insights_rounded,
                          title: pendingMatches > 0
                              ? 'Match history is still pending'
                              : 'No cricket history yet',
                          message: pendingMatches > 0
                              ? 'Some cloud matches need reconciliation. Statistics use completed matches with verified scorecards.'
                              : 'Your stats appear after you play a completed match.',
                        ),
                      ),
                    ],
                  ),
                )
              : _buildDashboard(stats),
          loading: () => const Center(
              child: CircularProgressIndicator(
            semanticsLabel: 'Calculating career statistics',
          )),
          error: (error, stack) => EmptyStateWidget(
            icon: Icons.error_outline_rounded,
            title: 'Couldn’t load statistics',
            message: 'Try refreshing your career statistics.',
            actionLabel: 'Try again',
            onAction: _refreshStats,
          ),
        ),
      ),
    );
  }

  Widget _buildDashboard(PlayerCareerStats stats) {
    final batting = stats.batting;
    final bowling = stats.bowling;
    final fielding = stats.fielding;
    return NestedScrollView(
      headerSliverBuilder: (context, _) => [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          sliver: SliverToBoxAdapter(child: _CareerSummary(stats: stats)),
        ),
        SliverOverlapAbsorber(
          handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
          sliver: SliverPersistentHeader(
            pinned: true,
            delegate: _StatisticsTabHeader(controller: _tabs),
          ),
        ),
      ],
      body: TabBarView(
        controller: _tabs,
        children: [
          _buildTab('batting', [
            _StatGroup(
              title: 'Batting performance',
              icon: Icons.show_chart_rounded,
              stats: [
                ('Batting average', batting.averageString),
                ('Strike rate', batting.strikeRateString),
                ('Runs', batting.runs.toString()),
                ('Highest score', batting.highestScoreString),
                ('Innings', batting.innings.toString()),
                ('Balls faced', batting.ballsFaced.toString()),
                ('Not outs', batting.notOuts.toString()),
              ],
            ),
            _StatGroup(
              title: 'Boundaries & milestones',
              icon: Icons.flag_outlined,
              stats: [
                ('Fours', batting.fours.toString()),
                ('Sixes', batting.sixes.toString()),
                ('Fifties', batting.fifties.toString()),
                ('Centuries', batting.hundreds.toString()),
              ],
            ),
          ]),
          _buildTab('bowling', [
            _StatGroup(
              title: 'Bowling performance',
              icon: Icons.adjust_rounded,
              stats: [
                ('Best bowling', bowling.bestFiguresString),
                ('Economy', bowling.economyString),
                ('Average', bowling.averageString),
                ('Strike rate', bowling.strikeRateString),
              ],
            ),
            _StatGroup(
              title: 'Bowling totals',
              icon: Icons.stacked_bar_chart_rounded,
              stats: [
                ('Matches bowled', bowling.matches.toString()),
                ('Overs', bowling.oversFormatted),
                ('Runs conceded', bowling.runsConceded.toString()),
                ('Wickets', bowling.wickets.toString()),
              ],
            ),
          ]),
          _buildTab('fielding', [
            _StatGroup(
              title: 'Fielding dismissals',
              icon: Icons.sports_handball_rounded,
              stats: [
                ('Catches', fielding.catches.toString()),
                ('Run outs', fielding.runOuts.toString()),
                ('Stumpings', fielding.stumpings.toString()),
              ],
            ),
          ]),
        ],
      ),
    );
  }

  Widget _buildTab(String key, List<Widget> groups) {
    return Builder(
      builder: (context) => RefreshIndicator(
        onRefresh: _refreshStats,
        child: CustomScrollView(
          key: PageStorageKey(key),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverOverlapInjector(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              sliver: SliverList.separated(
                itemCount: groups.length,
                separatorBuilder: (context, index) =>
                    const SizedBox(height: 12),
                itemBuilder: (context, index) => groups[index],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CareerSummary extends StatelessWidget {
  const _CareerSummary({required this.stats});

  final PlayerCareerStats stats;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final metrics = [
      ('Matches', stats.batting.matches.toString()),
      ('Runs', stats.batting.runs.toString()),
      ('Wickets', stats.bowling.wickets.toString()),
      ('High Score', stats.batting.highestScoreString),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.heroInk, AppColors.primaryDark],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.insights_rounded,
                      size: 19, color: AppColors.heroAccent),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Career overview',
                    style: text.titleMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final largeText =
                    MediaQuery.textScalerOf(context).scale(12) > 15;
                final columns =
                    constraints.maxWidth >= 290 && !largeText ? 4 : 2;
                const gap = 6.0;
                final width =
                    (constraints.maxWidth - (columns - 1) * gap) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final (label, value) in metrics)
                      Container(
                        width: width,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(value,
                                style: text.titleLarge?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ],
                                )),
                            const SizedBox(height: 3),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(label,
                                  style: text.labelSmall?.copyWith(
                                    color: AppColors.heroLabel,
                                    fontWeight: FontWeight.w600,
                                  )),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _StatisticsTabHeader extends SliverPersistentHeaderDelegate {
  const _StatisticsTabHeader({required this.controller});

  final TabController controller;

  @override
  double get minExtent => 56;

  @override
  double get maxExtent => 56;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: AppColors.outline),
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: TabBar(
              controller: controller,
              labelPadding: EdgeInsets.zero,
              labelColor: AppColors.primaryDark,
              unselectedLabelColor: AppColors.textSecondary,
              labelStyle: theme.textTheme.labelLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
              unselectedLabelStyle: theme.textTheme.labelLarge
                  ?.copyWith(fontWeight: FontWeight.w600),
              dividerHeight: 0,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: AppColors.primaryTint,
                borderRadius: BorderRadius.circular(11),
              ),
              tabs: const [
                Tab(
                    child: FittedBox(
                        fit: BoxFit.scaleDown, child: Text('Batting'))),
                Tab(
                    child: FittedBox(
                        fit: BoxFit.scaleDown, child: Text('Bowling'))),
                Tab(
                    child: FittedBox(
                        fit: BoxFit.scaleDown, child: Text('Fielding'))),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _StatisticsTabHeader oldDelegate) =>
      controller != oldDelegate.controller;
}

class _StatGroup extends StatelessWidget {
  const _StatGroup(
      {required this.title, required this.icon, required this.stats});

  final String title;
  final IconData icon;
  final List<(String, String)> stats;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AppCard(
      elevated: false,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Column(
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: AppColors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title,
                      style: text.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final (label, value) in stats) ...[
            const Divider(height: 1, color: AppColors.outline),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Expanded(
                      child: Text(label,
                          style: text.bodyMedium
                              ?.copyWith(color: AppColors.textSecondary))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
