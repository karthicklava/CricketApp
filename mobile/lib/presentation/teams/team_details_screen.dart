import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/repositories/team_repository.dart';
import '../../data/local/database.dart';
import '../../core/theme.dart';
import '../../core/privacy/player_identity_privacy.dart';
import '../../core/utils/player_sorting.dart';
import '../common/widgets/sports_ui.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';

class TeamDetailsScreen extends ConsumerStatefulWidget {
  final TeamsTableData team;

  const TeamDetailsScreen({super.key, required this.team});

  @override
  ConsumerState<TeamDetailsScreen> createState() => _TeamDetailsScreenState();
}

class _TeamDetailsScreenState extends ConsumerState<TeamDetailsScreen> {
  List<PlayersTableData> _players = [];
  List<PlayersTableData> _removedPlayers = [];
  bool _isLoading = true;

  BattingStyle _battingStyle(String value) => BattingStyle.values.firstWhere(
        (style) => style.name == value,
        orElse: () => BattingStyle.notSet,
      );

  BowlingStyle _bowlingStyle(String value) => BowlingStyle.values.firstWhere(
        (style) => style.name == value,
        orElse: () => BowlingStyle.notSet,
      );

  @override
  void initState() {
    super.initState();
    _loadPlayers();
  }

  Future<void> _loadPlayers() async {
    final repo = ref.read(teamRepositoryProvider);
    final players = await repo.getTeamPlayers(widget.team.id);
    final removedPlayers = await repo.getRemovedTeamPlayers(widget.team.id);
    if (mounted) {
      setState(() {
        _players = sortPlayerItemsByName(
          players,
          nameOf: (player) =>
              PlayerIdentityPrivacy.isCloudEligible(player.identityPrivacy)
                  ? player.name
                  : 'Private Player',
          idOf: (player) => player.id,
          jerseyNumberOf: (player) => player.jerseyNumber,
        );
        _removedPlayers = sortPlayerItemsByName(
          removedPlayers,
          nameOf: (player) =>
              PlayerIdentityPrivacy.isCloudEligible(player.identityPrivacy)
                  ? player.name
                  : 'Private Player',
          idOf: (player) => player.id,
          jerseyNumberOf: (player) => player.jerseyNumber,
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _removeFromTeam(PlayersTableData player) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${_displayName(player)} from ${widget.team.name}?'),
        content: const Text(
          'The player will no longer appear in future match squads. Existing completed match scorecards will not be affected.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove from Team'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref
        .read(teamRepositoryProvider)
        .removePlayerFromTeam(widget.team.id, player.id);
    await _loadPlayers();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              '${_displayName(player)} was removed from ${widget.team.name}.'),
        ),
      );
    }
  }

  Future<void> _restore(PlayersTableData player) async {
    await ref
        .read(teamRepositoryProvider)
        .restorePlayerToTeam(widget.team.id, player.id);
    await _loadPlayers();
  }

  String _displayName(PlayersTableData player) =>
      PlayerIdentityPrivacy.isCloudEligible(player.identityPrivacy)
          ? player.name
          : 'Private Player';

  @override
  Widget build(BuildContext context) {
    final storedColor = int.tryParse(
      widget.team.color?.replaceFirst('#', '') ?? '',
      radix: 16,
    );
    final teamColor = storedColor == null
        ? AppColors.primary
        : Color(storedColor | 0xFF000000);
    final badgeText =
        ThemeData.estimateBrightnessForColor(teamColor) == Brightness.dark
            ? Colors.white
            : AppColors.textPrimary;

    final captain = _players.firstWhere((p) => p.isCaptain,
        orElse: () => PlayersTableData(
            id: '',
            name: 'Not assigned',
            role: '',
            battingStyle: '',
            bowlingStyle: '',
            isCaptain: false,
            isWicketKeeper: false,
            identityPrivacy: PlayerIdentityPrivacy.unclassified,
            createdAt: 0,
            syncStatus: ''));
    final keeper = _players.firstWhere((p) => p.isWicketKeeper,
        orElse: () => PlayersTableData(
            id: '',
            name: 'Not assigned',
            role: '',
            battingStyle: '',
            bowlingStyle: '',
            isCaptain: false,
            isWicketKeeper: false,
            identityPrivacy: PlayerIdentityPrivacy.unclassified,
            createdAt: 0,
            syncStatus: ''));

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.team.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            tooltip: 'Edit Team',
            onPressed: () => context.push('/teams/create?id=${widget.team.id}'),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppCard(
                    elevated: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 25,
                              backgroundColor: teamColor,
                              foregroundColor: badgeText,
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: FittedBox(
                                    child: Text(widget.team.shortName,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w800))),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(widget.team.name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge),
                                  if (widget.team.city?.trim().isNotEmpty ==
                                      true)
                                    Text(widget.team.city!,
                                        style: const TextStyle(
                                            color: AppColors.textSecondary)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(height: 1),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final (label, value) in [
                              ('Captain', captain.name),
                              ('Wicketkeeper', keeper.name),
                              ('Players', _players.length.toString()),
                            ])
                              Expanded(
                                  child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(label,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(
                                            color: AppColors.textSecondary,
                                          )),
                                  const SizedBox(height: 2),
                                  Text(value,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700)),
                                ],
                              )),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: PrimaryButton(
                          icon: Icons.person_add_outlined,
                          label: 'Add Players',
                          onPressed: () async {
                            await context
                                .push('/teams/add-players/${widget.team.id}');
                            if (mounted) await _loadPlayers();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SecondaryButton(
                          icon: Icons.sports_cricket_outlined,
                          label: 'Create Match',
                          onPressed: () => context.push(
                              '/matches/create?preselectTeamId=${widget.team.id}'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // Player Roster List
                  const Text('Player Roster',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  _players.isEmpty
                      ? const Card(
                          child: Padding(
                            padding: EdgeInsets.all(24.0),
                            child: Center(
                                child: Text(
                                    'No players added yet. Click "Add Players" to manage squad.')),
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: _players.length,
                          itemBuilder: (ctx, idx) {
                            final p = _players[idx];
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: AppColors.primaryTint,
                                  child: Text(p.jerseyNumber ?? '${idx + 1}',
                                      style: const TextStyle(
                                          color: AppColors.primaryDark)),
                                ),
                                title: Text(
                                  '${_displayName(p)} ${p.isCaptain ? "(C)" : ""} ${p.isWicketKeeper ? "(WK)" : ""}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold),
                                ),
                                subtitle: Text(
                                  playerStyleSummary(
                                    _battingStyle(p.battingStyle),
                                    _bowlingStyle(p.bowlingStyle),
                                  ),
                                ),
                                trailing: IconButton(
                                  tooltip:
                                      'Remove ${_displayName(p)} from team',
                                  icon: const Icon(Icons.person_remove,
                                      color: AppColors.wicketRed),
                                  onPressed: () => _removeFromTeam(p),
                                ),
                              ),
                            );
                          },
                        ),
                  if (_removedPlayers.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Text('Removed Players',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    ..._removedPlayers.map((player) => ListTile(
                          leading: const Icon(Icons.person_off),
                          title: Text(_displayName(player)),
                          trailing: TextButton(
                            onPressed: () => _restore(player),
                            child: const Text('Restore to Team'),
                          ),
                        )),
                  ],
                ],
              ),
            ),
    );
  }
}
