import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme.dart';
import '../../data/local/database.dart';
import '../../data/repositories/team_repository.dart';
import '../common/widgets/sports_ui.dart';
import 'widgets/team_card.dart';

class TeamsListScreen extends ConsumerStatefulWidget {
  const TeamsListScreen({super.key});

  @override
  ConsumerState<TeamsListScreen> createState() => _TeamsListScreenState();
}

class _TeamsListScreenState extends ConsumerState<TeamsListScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final teamsAsync = ref.watch(activeTeamsStreamProvider);
    final query = _searchController.text.trim().toLowerCase();
    final compact = MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    void createTeam() => context.push('/teams/create');
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Teams'),
        actions: [
          if (teamsAsync.valueOrNull?.isNotEmpty == true)
            if (compact)
              IconButton(
                tooltip: 'Create Team',
                icon: const Icon(Icons.group_add_outlined),
                onPressed: createTeam,
              )
            else
              TextButton.icon(
                icon: const Icon(Icons.add_rounded),
                label: const Text('Create Team'),
                onPressed: createTeam,
              ),
          const SizedBox(width: 8),
        ],
      ),
      body: teamsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => EmptyStateWidget(
          icon: Icons.error_outline_rounded,
          title: 'Couldn’t load teams',
          message: 'Try loading your teams again.',
          actionIcon: Icons.refresh_rounded,
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(activeTeamsStreamProvider),
        ),
        data: (teams) {
          if (teams.isEmpty) {
            return EmptyStateWidget(
              icon: Icons.groups_rounded,
              title: 'Build your first team',
              message: 'Create a team and add your playing squad.',
              actionLabel: 'Create Team',
              onAction: () => context.push('/teams/create'),
            );
          }

          final visible = teams
              .where((team) =>
                  team.name.toLowerCase().contains(query) ||
                  team.shortName.toLowerCase().contains(query))
              .toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: PremiumSearchBar(
                  controller: _searchController,
                  hintText: 'Search teams or short codes',
                  onChanged: (_) => setState(() {}),
                  onClear: _clearSearch,
                ),
              ),
              Expanded(
                child: visible.isEmpty
                    ? EmptyStateWidget(
                        icon: Icons.search_off_rounded,
                        title: 'No teams found',
                        message: 'Try a different team name or short code.',
                        actionLabel: 'Clear search',
                        actionIcon: Icons.close_rounded,
                        onAction: _clearSearch,
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final team = visible[index];
                          return _TeamListEntry(
                              key: ValueKey(team.id), team: team);
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TeamListEntry extends ConsumerWidget {
  const _TeamListEntry({super.key, required this.team});

  final TeamsTableData team;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final players =
        ref.watch(teamRosterStreamProvider(team.id)).valueOrNull ?? [];
    return TeamCard(
      team: team,
      players: players,
      onTap: () => context.push('/teams/details', extra: team),
      customActions: [
        IconButton(
          icon: const Icon(Icons.person_add_rounded, color: AppColors.primary),
          tooltip: 'Add Players',
          onPressed: () => context.push('/teams/add-players/${team.id}'),
        ),
        PopupMenuButton<String>(
          tooltip: 'Team options',
          onSelected: (action) async {
            final repository = ref.read(teamRepositoryProvider);
            switch (action) {
              case 'edit':
                context.push('/teams/create?id=${team.id}');
              case 'archive':
                await repository.archiveTeam(team.id);
              case 'delete':
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (dialog) => AlertDialog(
                    title: const Text('Delete team?'),
                    content: Text('Remove ${team.name} from your teams?'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog, false),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(dialog, true),
                        child: const Text('Delete Team',
                            style: TextStyle(color: AppColors.wicketRed)),
                      ),
                    ],
                  ),
                );
                if (confirmed == true) await repository.deleteTeam(team.id);
            }
          },
          itemBuilder: (context) => const [
            PopupMenuItem(value: 'edit', child: Text('Edit Team')),
            PopupMenuItem(value: 'archive', child: Text('Archive Team')),
            PopupMenuItem(
                value: 'delete',
                child: Text('Delete Team',
                    style: TextStyle(color: AppColors.wicketRed))),
          ],
        ),
      ],
    );
  }
}
