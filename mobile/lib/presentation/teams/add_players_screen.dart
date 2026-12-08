import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/repositories/team_repository.dart';
import '../../data/local/database.dart';
import '../../core/theme.dart';
import '../common/widgets/sports_ui.dart';
import '../../core/utils/phone_number_util.dart';
import '../../core/privacy/player_identity_privacy.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import 'package:uuid/uuid.dart';
import '../../main.dart';
import '../../core/auth/auth_notifier.dart';
import '../../data/cloud/repositories/cloud_player_repository.dart';

class AddPlayersScreen extends ConsumerStatefulWidget {
  final String teamId;
  final bool returnToMatchSetup;

  const AddPlayersScreen({
    super.key,
    required this.teamId,
    this.returnToMatchSetup = false,
  });

  @override
  ConsumerState<AddPlayersScreen> createState() => _AddPlayersScreenState();
}

class _AddPlayersScreenState extends ConsumerState<AddPlayersScreen> {
  TeamsTableData? _team;
  List<PlayersTableData> _players = [];
  List<PlayersTableData> _removedPlayers = [];
  bool _isLoading = true;

  // Form Controllers
  final _nameController = TextEditingController();
  final _jerseyController = TextEditingController();
  final _phoneController = TextEditingController();
  String _selectedRole =
      'allRounder'; // batter, bowler, allRounder, wicketKeeper, wicketKeeperBatter
  String _battingStyle = 'notSet';
  String _bowlingStyle = 'notSet';
  bool _isCaptain = false;
  bool _isWicketKeeper = false;
  String _identityPrivacy = PlayerIdentityPrivacy.standard;

  String? _editingPlayerId;

  @override
  void initState() {
    super.initState();
    _loadTeamData();
  }

  Future<void> _loadTeamData() async {
    final repo = ref.read(teamRepositoryProvider);
    _team = await repo.getTeamById(widget.teamId);
    _players = await repo.getTeamPlayers(widget.teamId);
    _removedPlayers = await repo.getRemovedTeamPlayers(widget.teamId);
    if (mounted) setState(() => _isLoading = false);
  }

  String _displayPlayerName(PlayersTableData player) =>
      PlayerIdentityPrivacy.isKnownMinor(player.identityPrivacy)
          ? 'Private Player'
          : player.name;

  @override
  void dispose() {
    _nameController.dispose();
    _jerseyController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  void _clearForm() {
    _nameController.clear();
    _jerseyController.clear();
    _phoneController.clear();
    _selectedRole = 'allRounder';
    _battingStyle = 'notSet';
    _bowlingStyle = 'notSet';
    _isCaptain = false;
    _isWicketKeeper = false;
    _identityPrivacy = PlayerIdentityPrivacy.standard;
    _editingPlayerId = null;
  }

  Future<void> _savePlayer() async {
    final isCloudEligible =
        PlayerIdentityPrivacy.isCloudEligible(_identityPrivacy);
    final name = isCloudEligible ? _nameController.text.trim() : '';
    if (isCloudEligible && name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Player name is required')),
      );
      return;
    }

    final showBatting = _selectedRole == 'batter' ||
        _selectedRole == 'allRounder' ||
        _selectedRole == 'wicketKeeper' ||
        _selectedRole == 'wicketKeeperBatter';
    final showBowling =
        _selectedRole == 'bowler' || _selectedRole == 'allRounder';

    if (showBatting && _battingStyle == 'notSet') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a batting hand.')),
      );
      return;
    }
    if (showBowling && _bowlingStyle == 'notSet') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a bowling type.')),
      );
      return;
    }

    final finalBattingStyle = showBatting ? _battingStyle : 'rightHand';
    final finalBowlingStyle = showBowling ? _bowlingStyle : 'none';

    final jersey = _jerseyController.text.trim();
    if (jersey.isNotEmpty) {
      final duplicate = _players
          .any((p) => p.id != _editingPlayerId && p.jerseyNumber == jersey);
      if (duplicate) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Jersey number $jersey is already assigned to another player in this team.')),
        );
        return;
      }
    }

    final repo = ref.read(teamRepositoryProvider);
    if (_editingPlayerId != null) {
      await repo.updatePlayer(
        teamId: widget.teamId,
        playerId: _editingPlayerId!,
        name: name,
        role: _selectedRole,
        battingStyle: finalBattingStyle,
        bowlingStyle: finalBowlingStyle,
        jerseyNumber: _jerseyController.text.trim(),
        phone: _phoneController.text.trim(),
        identityPrivacy: _identityPrivacy,
        isCaptain: _isCaptain,
        isWicketKeeper: _isWicketKeeper,
      );
    } else {
      await repo.addPlayerToTeam(
        teamId: widget.teamId,
        name: name,
        role: _selectedRole,
        battingStyle: finalBattingStyle,
        bowlingStyle: finalBowlingStyle,
        jerseyNumber: _jerseyController.text.trim(),
        phone: _phoneController.text.trim(),
        identityPrivacy: _identityPrivacy,
        isCaptain: _isCaptain,
        isWicketKeeper: _isWicketKeeper,
      );
    }

    _clearForm();
    await _loadTeamData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.returnToMatchSetup
                ? 'Player added to ${_team?.name ?? "team"}.'
                : 'Player added to squad',
          ),
        ),
      );
      if (widget.returnToMatchSetup && _editingPlayerId == null) {
        final addAnother = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Player Added'),
            content: Text(
              'Add another player to ${_team?.name ?? "this team"}?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Add Another Player'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Done'),
              ),
            ],
          ),
        );
        if (addAnother == false && mounted) {
          context.pop(true);
        }
      }
    }
  }

  void _editPlayer(PlayersTableData player) {
    setState(() {
      _editingPlayerId = player.id;
      _identityPrivacy = player.identityPrivacy;
      final showIdentity =
          PlayerIdentityPrivacy.isCloudEligible(_identityPrivacy);
      _nameController.text = showIdentity ? player.name : '';
      _jerseyController.text = showIdentity ? player.jerseyNumber ?? '' : '';
      _phoneController.text = showIdentity ? player.phone ?? '' : '';
      _selectedRole = player.role;
      _battingStyle =
          BattingStyle.values.any((e) => e.name == player.battingStyle)
              ? player.battingStyle
              : 'notSet';
      _bowlingStyle = player.bowlingStyle != BowlingStyle.none.name &&
              BowlingStyle.values.any((e) => e.name == player.bowlingStyle)
          ? player.bowlingStyle
          : 'notSet';
      _isCaptain = player.isCaptain;
      _isWicketKeeper = player.isWicketKeeper;
    });
  }

  Future<void> _removePlayer(PlayersTableData player) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
            'Remove ${_displayPlayerName(player)} from ${_team?.name ?? 'team'}?'),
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
        .removePlayerFromTeam(widget.teamId, player.id);
    await _loadTeamData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          '${_displayPlayerName(player)} was removed from ${_team?.name ?? 'the team'}.',
        ),
      ));
    }
  }

  Future<void> _restorePlayer(PlayersTableData player) async {
    await ref
        .read(teamRepositoryProvider)
        .restorePlayerToTeam(widget.teamId, player.id);
    await _loadTeamData();
  }

  Future<void> _showAddMyselfSheet() async {
    final teamRepo = ref.read(teamRepositoryProvider);
    final authState = ref.read(authNotifierProvider);

    // If guest / unauthenticated, prompt to sign in
    if (!authState.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Please sign in to TurfScore to add your personal profile to teams.'),
        ),
      );
      return;
    }

    // Resolve canonical player
    final myPlayer = await teamRepo.getCurrentUserCanonicalPlayer();
    if (myPlayer == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Unable to load your profile. Please check profile setup or login.'),
            backgroundColor: AppColors.wicketRed,
          ),
        );
      }
      return;
    }

    bool addAsCaptain = false;
    bool addAsWicketKeeper = false;
    bool isAdding = false;

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final alreadyInSquad = _players.any((p) => p.id == myPlayer.id);

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 20,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: AppColors.primaryTint,
                                child: Icon(Icons.person_rounded,
                                    color: AppColors.primary, size: 20),
                              ),
                              SizedBox(width: 10),
                              Text(
                                'Add Myself',
                                style: TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Add your TurfScore profile to ${_team?.name ?? "this team"}.',
                        style: const TextStyle(
                            fontSize: 13, color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 16),

                      // Profile Preview Card
                      Card(
                        elevation: 0,
                        color: AppColors.primaryTint,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                          side: const BorderSide(
                              color: AppColors.primary, width: 1.5),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 26,
                                    backgroundColor: AppColors.primary,
                                    child: Text(
                                      myPlayer.name.isNotEmpty
                                          ? myPlayer.name[0].toUpperCase()
                                          : 'P',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 20,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          myPlayer.name,
                                          style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${_formatRole(myPlayer.role)} • ${_formatStyle(myPlayer.battingStyle)}',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.primaryTint,
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            'Your Canonical Player Identity ✓',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                              color: AppColors.primaryDark,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      if (alreadyInSquad) ...[
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.amber.shade300),
                          ),
                          child: const Row(
                            children: [
                              Icon(Icons.info_outline,
                                  color: Colors.amber, size: 20),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'You are already part of this team.',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black87,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                      ] else ...[
                        // Role in team controls
                        Row(
                          children: [
                            Expanded(
                              child: CheckboxListTile(
                                title: const Text(
                                  'Captain [C]',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                value: addAsCaptain,
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                onChanged: (val) => setModalState(
                                    () => addAsCaptain = val ?? false),
                              ),
                            ),
                            Expanded(
                              child: CheckboxListTile(
                                title: const Text(
                                  'Wicket-Keeper [WK]',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                value: addAsWicketKeeper,
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                onChanged: (val) => setModalState(
                                    () => addAsWicketKeeper = val ?? false),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: isAdding
                              ? null
                              : () async {
                                  setModalState(() => isAdding = true);
                                  try {
                                    final result =
                                        await teamRepo.addCurrentUserToTeam(
                                      teamId: widget.teamId,
                                      isCaptain: addAsCaptain,
                                      isWicketKeeper: addAsWicketKeeper,
                                    );

                                    if (result.success) {
                                      await _loadTeamData();
                                      if (mounted) {
                                        Navigator.pop(ctx);
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              result.alreadyAdded
                                                  ? 'You are already part of this team.'
                                                  : 'Added yourself to ${_team?.name ?? "the team"}!',
                                            ),
                                          ),
                                        );
                                      }
                                    } else {
                                      setModalState(() => isAdding = false);
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              result.errorMessage ??
                                                  'Failed to add yourself to team.',
                                            ),
                                            backgroundColor:
                                                AppColors.wicketRed,
                                          ),
                                        );
                                      }
                                    }
                                  } catch (e) {
                                    setModalState(() => isAdding = false);
                                    if (mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text('Error: $e'),
                                          backgroundColor: AppColors.wicketRed,
                                        ),
                                      );
                                    }
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: isAdding
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.person_add_rounded),
                          label: Text(
                            isAdding ? 'Adding to Team...' : 'Add to Team',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showAddRegisteredPlayerSheet() {
    if (!ref.read(authNotifierProvider).isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Sign in to search registered players.'),
          action: SnackBarAction(
            label: 'Sign in',
            onPressed: () {
              ref.read(authNotifierProvider.notifier).clearError();
              context.push('/auth/phone');
            },
          ),
        ),
      );
      return;
    }

    final phoneSearchController = TextEditingController();
    Map<String, dynamic>? searchResult;
    bool isSearching = false;
    bool isAdding = false;
    String? searchError;
    bool addAsCaptain = false;
    bool addAsWicketKeeper = false;
    bool adultPermissionConfirmed = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final alreadyInSquad = searchResult != null &&
                _players.any((p) => p.id == searchResult!['player_id']);

            final canSearch = adultPermissionConfirmed &&
                phoneSearchController.text.trim().length >= 10 &&
                !isSearching;

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 20,
                  right: 20,
                  top: 20,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 16,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: AppColors.primaryTint,
                                child: Icon(Icons.person_search_rounded,
                                    color: AppColors.primary, size: 20),
                              ),
                              SizedBox(width: 10),
                              Text(
                                'Add from TurfScore',
                                style: TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => Navigator.pop(ctx),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Search only with an adult player’s permission. Never enter a child’s phone number.',
                        style: TextStyle(
                            fontSize: 13, color: AppColors.textSecondary),
                      ),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: adultPermissionConfirmed,
                        title: const Text(
                            'This is an adult player and I have permission to look them up.'),
                        onChanged: (value) => setModalState(() {
                          adultPermissionConfirmed = value ?? false;
                          searchResult = null;
                          searchError = null;
                        }),
                      ),
                      const SizedBox(height: 16),

                      // Phone Input + Find Player Button
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: phoneSearchController,
                              keyboardType: TextInputType.phone,
                              decoration: const InputDecoration(
                                labelText: 'Phone Number',
                                hintText: '98765 43210',
                                prefixText: '+91 ',
                                prefixStyle: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black87),
                                border: OutlineInputBorder(
                                  borderRadius:
                                      BorderRadius.all(Radius.circular(12)),
                                ),
                                prefixIcon: Icon(Icons.phone_outlined),
                              ),
                              onChanged: (_) => setModalState(() {}),
                            ),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 18, vertical: 16),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            onPressed: !canSearch
                                ? null
                                : () async {
                                    final rawPhone =
                                        phoneSearchController.text.trim();
                                    final normalized =
                                        PhoneNumberUtil.normalize(rawPhone);
                                    if (normalized.isEmpty ||
                                        normalized.length < 10) {
                                      setModalState(() {
                                        searchError =
                                            'Enter a valid 10-digit phone number.';
                                        searchResult = null;
                                      });
                                      return;
                                    }

                                    setModalState(() {
                                      isSearching = true;
                                      searchError = null;
                                      searchResult = null;
                                    });

                                    try {
                                      final cloudPlayerRepo =
                                          CloudPlayerRepository();
                                      final res = await cloudPlayerRepo
                                          .findRegisteredPlayerByPhone(
                                              normalized);

                                      setModalState(() {
                                        isSearching = false;
                                        if (res != null) {
                                          searchResult = res;
                                          addAsCaptain = false;
                                          addAsWicketKeeper = false;
                                        } else {
                                          searchError =
                                              'Make sure the player is registered with this phone number.';
                                        }
                                      });
                                    } catch (e) {
                                      setModalState(() {
                                        isSearching = false;
                                        searchError =
                                            'Unable to search right now. Check your connection and try again.';
                                      });
                                    }
                                  },
                            child: isSearching
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Find Player',
                                    style:
                                        TextStyle(fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Error / Not Found State
                      if (searchError != null) ...[
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.amber.shade50,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.amber.shade300),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.info_outline_rounded,
                                      color: Colors.amber.shade900, size: 20),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Player not found',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                      color: Colors.amber.shade900,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                searchError!,
                                style: TextStyle(
                                    fontSize: 13, color: Colors.amber.shade900),
                              ),
                              const SizedBox(height: 14),
                              Row(
                                children: [
                                  Expanded(
                                    child: ElevatedButton.icon(
                                      icon: const Icon(
                                          Icons.person_add_alt_1_rounded,
                                          size: 18),
                                      label: const Text('Add as Guest Player'),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppColors.primary,
                                        foregroundColor: Colors.white,
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                      ),
                                      onPressed: () {
                                        Navigator.pop(ctx);
                                        _phoneController.text =
                                            phoneSearchController.text.trim();
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    onPressed: () {
                                      setModalState(() {
                                        searchError = null;
                                        phoneSearchController.clear();
                                      });
                                    },
                                    child: const Text('Try again'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Found Player Result Card
                      if (searchResult != null) ...[
                        if (alreadyInSquad) ...[
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.blue.shade50,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.blue.shade300),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.check_circle_rounded,
                                    color: Colors.blue.shade800),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (searchResult!['display_name']
                                                as String?) ??
                                            (searchResult!['name']
                                                as String?) ??
                                            'Player',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16),
                                      ),
                                      const SizedBox(height: 2),
                                      const Text(
                                        'Already in this team.',
                                        style: TextStyle(
                                            fontSize: 13,
                                            color: AppColors.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else ...[
                          Card(
                            elevation: 0,
                            color: AppColors.primaryTint,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                              side: const BorderSide(
                                  color: AppColors.primary, width: 1.5),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 26,
                                        backgroundColor: AppColors.primary,
                                        child: Text(
                                          ((searchResult!['display_name']
                                                      as String?) ??
                                                  (searchResult!['name']
                                                      as String?) ??
                                                  'P')
                                              .trim()
                                              .characters
                                              .first
                                              .toUpperCase(),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 20,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              (searchResult!['display_name']
                                                      as String?) ??
                                                  (searchResult!['name']
                                                      as String?) ??
                                                  'Player',
                                              style: const TextStyle(
                                                  fontSize: 18,
                                                  fontWeight: FontWeight.bold),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '${_formatRole(searchResult!['role'] as String? ?? 'allRounder')} • ${_formatStyle(searchResult!['batting_style'] as String? ?? 'notSet')}',
                                              style: const TextStyle(
                                                  fontSize: 13,
                                                  color:
                                                      AppColors.textSecondary),
                                            ),
                                            const SizedBox(height: 4),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                color: AppColors.primaryTint,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                'Registered TurfScore Player ✓',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.bold,
                                                  color: AppColors.primaryDark,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 24),
                                  const Text(
                                    'Team Role',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: CheckboxListTile(
                                          title: const Text('Captain [C]',
                                              style: TextStyle(fontSize: 13)),
                                          value: addAsCaptain,
                                          dense: true,
                                          contentPadding: EdgeInsets.zero,
                                          onChanged: (val) => setModalState(
                                              () =>
                                                  addAsCaptain = val ?? false),
                                        ),
                                      ),
                                      Expanded(
                                        child: CheckboxListTile(
                                          title: const Text('Wicketkeeper [WK]',
                                              style: TextStyle(fontSize: 13)),
                                          value: addAsWicketKeeper,
                                          dense: true,
                                          contentPadding: EdgeInsets.zero,
                                          onChanged: (val) => setModalState(
                                              () => addAsWicketKeeper =
                                                  val ?? false),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: SizedBox(
                                          height: 48,
                                          child: ElevatedButton.icon(
                                            icon: isAdding
                                                ? const SizedBox(
                                                    width: 18,
                                                    height: 18,
                                                    child:
                                                        CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                            color:
                                                                Colors.white),
                                                  )
                                                : const Icon(
                                                    Icons.group_add_rounded),
                                            label: Text(
                                              isAdding
                                                  ? 'Adding...'
                                                  : 'Add to Team',
                                              style: const TextStyle(
                                                  fontWeight: FontWeight.bold),
                                            ),
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor:
                                                  AppColors.primary,
                                              foregroundColor: Colors.white,
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                            ),
                                            onPressed: isAdding
                                                ? null
                                                : () async {
                                                    setModalState(
                                                        () => isAdding = true);
                                                    final pId = (searchResult![
                                                                'player_id']
                                                            as String?) ??
                                                        const Uuid().v4();
                                                    final pName = (searchResult![
                                                                'display_name']
                                                            as String?) ??
                                                        (searchResult!['name']
                                                            as String?) ??
                                                        'Player';
                                                    final pData =
                                                        PlayersTableData(
                                                      id: pId,
                                                      name: pName,
                                                      role:
                                                          searchResult!['role']
                                                                  as String? ??
                                                              'allRounder',
                                                      battingStyle: searchResult![
                                                                  'batting_style']
                                                              as String? ??
                                                          'notSet',
                                                      bowlingStyle: searchResult![
                                                                  'bowling_style']
                                                              as String? ??
                                                          'notSet',
                                                      jerseyNumber: searchResult![
                                                              'jersey_number']
                                                          as String?,
                                                      phone:
                                                          phoneSearchController
                                                              .text
                                                              .trim(),
                                                      isCaptain: addAsCaptain,
                                                      isWicketKeeper:
                                                          addAsWicketKeeper,
                                                      createdAt: DateTime.now()
                                                          .millisecondsSinceEpoch,
                                                      syncStatus: 'synced',
                                                      identityPrivacy:
                                                          PlayerIdentityPrivacy
                                                              .adult,
                                                    );

                                                    await ref
                                                        .read(
                                                            teamRepositoryProvider)
                                                        .linkExistingPlayerToTeam(
                                                          teamId: widget.teamId,
                                                          player: pData,
                                                          isCaptain:
                                                              addAsCaptain,
                                                          isWicketKeeper:
                                                              addAsWicketKeeper,
                                                          identityPrivacy:
                                                              PlayerIdentityPrivacy
                                                                  .adult,
                                                        );

                                                    await _loadTeamData();
                                                    if (mounted) {
                                                      Navigator.pop(ctx);
                                                      ScaffoldMessenger.of(
                                                              context)
                                                          .showSnackBar(
                                                        SnackBar(
                                                          content: Text(
                                                              '✓ ${pData.name} has been added to ${_team?.name ?? "the team"}.'),
                                                          backgroundColor:
                                                              Colors.green
                                                                  .shade800,
                                                        ),
                                                      );
                                                    }
                                                  },
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 16, vertical: 14),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                        ),
                                        onPressed: () => Navigator.pop(ctx),
                                        child: const Text('Cancel'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _finishSquadSetup() {
    if (widget.returnToMatchSetup) {
      if (_players.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '${_team?.name ?? "This team"} needs at least one player.'),
          ),
        );
        return;
      }
      context.pop(true);
      return;
    }
    final hasCaptain = _players.any((p) => p.isCaptain);
    final hasWicketKeeper = _players.any((p) => p.isWicketKeeper);

    if (!hasCaptain || !hasWicketKeeper) {
      final missing = [
        if (!hasCaptain) 'a captain',
        if (!hasWicketKeeper) 'a wicketkeeper',
      ].join(' and ');

      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Complete squad setup'),
          content: Text('Assign $missing before continuing.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    if (_team != null) {
      context.pushReplacement('/teams/details', extra: _team);
    } else {
      context.pop();
    }
  }

  String _formatRole(String role) {
    switch (role) {
      case 'batter':
        return 'Batter';
      case 'bowler':
        return 'Bowler';
      case 'allRounder':
        return 'All-Rounder';
      case 'wicketKeeper':
        return 'Wicketkeeper';
      case 'wicketKeeperBatter':
        return 'Wicketkeeper-Batter';
      default:
        return role;
    }
  }

  String _formatStyle(String style) {
    switch (style) {
      case 'rightHand':
        return 'Right-hand bat';
      case 'leftHand':
        return 'Left-hand bat';
      case 'rightArmFast':
        return 'Right-arm pace';
      case 'rightArmSpin':
        return 'Right-arm spin';
      default:
        return style;
    }
  }

  Widget _buildSquadRole(String role, IconData icon, PlayersTableData? player) {
    final needsAssignment = player == null && !widget.returnToMatchSetup;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: AppColors.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(role, style: textTheme.labelMedium),
              const SizedBox(height: 2),
              Text(
                player?.name ??
                    (needsAssignment ? 'Needs assignment' : 'Not assigned'),
                style: textTheme.bodyMedium?.copyWith(
                  color: needsAssignment
                      ? AppColors.accent
                      : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final captain = _players.where((player) => player.isCaptain).firstOrNull;
    final wicketkeeper =
        _players.where((player) => player.isWicketKeeper).firstOrNull;
    final playerCount = _players.length;
    final isGuest = ref.watch(
      authNotifierProvider.select((state) => state.isGuest),
    );

    final showBatting = _selectedRole == 'batter' ||
        _selectedRole == 'allRounder' ||
        _selectedRole == 'wicketKeeper' ||
        _selectedRole == 'wicketKeeperBatter';
    final showBowling =
        _selectedRole == 'bowler' || _selectedRole == 'allRounder';

    return Scaffold(
      appBar: AppBar(title: const Text('Team Squad')),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.outline)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: PrimaryButton(
            label: 'Done',
            onPressed: _finishSquadSetup,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppCard(
              elevated: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _team?.name ?? 'Team',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$playerCount ${playerCount == 1 ? 'player' : 'players'}',
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                  const Divider(height: 24, color: AppColors.outline),
                  _buildSquadRole('Captain', Icons.stars_outlined, captain),
                  const SizedBox(height: 12),
                  _buildSquadRole(
                    'Wicketkeeper',
                    Icons.sports_cricket_outlined,
                    wicketkeeper,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Guest mode has no TurfScore account profile to add to a team.
            // Keep the account-specific shortcut available after sign-in.
            const Text(
              'Add Players',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              isGuest
                  ? 'Add players to this squad.'
                  : 'Choose how you want to add a player to this squad:',
              style:
                  const TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),

            if (!isGuest) ...[
              InkWell(
                onTap: _showAddMyselfSheet,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    borderRadius: BorderRadius.circular(12),
                    border:
                        Border.all(color: const Color(0xFF334155), width: 1.5),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 18,
                        backgroundColor: AppColors.primary,
                        child: Icon(Icons.person_rounded,
                            color: Colors.white, size: 20),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Add Myself',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                                color: Colors.white,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Add your TurfScore profile to this team',
                              style: TextStyle(
                                  fontSize: 12, color: Color(0xFF94A3B8)),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_forward_ios_rounded,
                          size: 14, color: Color(0xFF94A3B8)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],

            // Option 2 & 3: Add Guest Player & Add from TurfScore
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => setState(_clearForm),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border:
                            Border.all(color: AppColors.primary, width: 1.5),
                      ),
                      child: const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.person_add_alt_1_rounded,
                                  color: AppColors.primary, size: 20),
                              SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Add Guest Player',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Add someone without a TurfScore account',
                            style: TextStyle(
                                fontSize: 11, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!isGuest) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      onTap: _showAddRegisteredPlayerSheet,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: Colors.grey.shade300, width: 1.5),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.person_search_rounded,
                                    color: Colors.black87, size: 20),
                                SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Add from TurfScore',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: Colors.black87,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Search registered player by phone',
                              style: TextStyle(
                                  fontSize: 11, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),

            // Guest / Manual Player Form Card (Add/Edit)
            Card(
              elevation: 2,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _editingPlayerId != null
                              ? 'Edit Player'
                              : 'Add Guest Player',
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary),
                        ),
                        if (_editingPlayerId != null)
                          TextButton(
                            onPressed: () => setState(() => _clearForm()),
                            child: const Text('Cancel Edit'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (PlayerIdentityPrivacy.isKnownMinor(
                        _identityPrivacy)) ...[
                      const Text(
                        'This player is marked as a known minor. Identifying details are not saved, and their match stays on this device until a verified guardian-consent flow is available.',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ] else if (!PlayerIdentityPrivacy.isCloudEligible(
                        _identityPrivacy)) ...[
                      const Text(
                        'This existing player record was previously kept private. It remains excluded from cloud backup until its eligibility is reviewed.',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ] else ...[
                      const Text(
                        'Get permission before adding someone’s details. For a minor, select the option below before entering any personal information. Avoid identifying them in team or match names.',
                        style: TextStyle(
                            fontSize: 12, color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                            labelText: 'Player Name *',
                            border: OutlineInputBorder()),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _jerseyController,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(3),
                              ],
                              decoration: const InputDecoration(
                                  labelText: 'Jersey #',
                                  helperText: 'Numbers only; up to 3 digits',
                                  border: OutlineInputBorder()),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _phoneController,
                              keyboardType: TextInputType.phone,
                              decoration: const InputDecoration(
                                  labelText: 'Phone (Optional)',
                                  border: OutlineInputBorder()),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (_editingPlayerId == null ||
                        PlayerIdentityPrivacy.isCloudEligible(_identityPrivacy))
                      SwitchListTile.adaptive(
                        contentPadding: EdgeInsets.zero,
                        value: PlayerIdentityPrivacy.isKnownMinor(
                            _identityPrivacy),
                        title: const Text('This is a known minor'),
                        subtitle: const Text(
                          'Use a neutral local identity; do not enter a name or phone.',
                        ),
                        onChanged: (isMinor) {
                          setState(() {
                            _identityPrivacy = isMinor
                                ? PlayerIdentityPrivacy.knownMinor
                                : PlayerIdentityPrivacy.standard;
                            if (isMinor) {
                              _nameController.clear();
                              _phoneController.clear();
                              _jerseyController.clear();
                            }
                          });
                        },
                      ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      value: _selectedRole,
                      decoration: const InputDecoration(
                          labelText: 'Player Primary Role',
                          border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(
                            value: 'batter', child: Text('Batter')),
                        DropdownMenuItem(
                            value: 'bowler', child: Text('Bowler')),
                        DropdownMenuItem(
                            value: 'allRounder', child: Text('All-Rounder')),
                        DropdownMenuItem(
                            value: 'wicketKeeper', child: Text('Wicketkeeper')),
                        DropdownMenuItem(
                            value: 'wicketKeeperBatter',
                            child: Text('Wicketkeeper-Batter')),
                      ],
                      onChanged: (val) => setState(() => _selectedRole = val!),
                    ),
                    if (showBatting) ...[
                      const SizedBox(height: 12),
                      const Text('Batting Hand',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                                value: 'rightHand', label: Text('Right Hand')),
                            ButtonSegment(
                                value: 'leftHand', label: Text('Left Hand')),
                          ],
                          selected: _battingStyle == 'notSet'
                              ? <String>{}
                              : {_battingStyle},
                          emptySelectionAllowed: true,
                          onSelectionChanged: (value) =>
                              setState(() => _battingStyle = value.first),
                        ),
                      ),
                    ],
                    if (showBowling) ...[
                      const SizedBox(height: 12),
                      const Text('Bowling Type',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                                value: 'rightArmFast', label: Text('Fast')),
                            ButtonSegment(
                                value: 'rightArmSpin', label: Text('Spinner')),
                          ],
                          selected: _bowlingStyle == 'notSet'
                              ? <String>{}
                              : {_bowlingStyle},
                          emptySelectionAllowed: true,
                          onSelectionChanged: (value) =>
                              setState(() => _bowlingStyle = value.first),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),

                    // Leadership controls
                    Material(
                      color: Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade300),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        padding: const EdgeInsets.all(8),
                        child: Row(
                          children: [
                            Expanded(
                              child: RadioListTile<bool>(
                                title: const Text('Default Captain [C]',
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold)),
                                value: true,
                                groupValue: _isCaptain ? true : null,
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                onChanged: (_) =>
                                    setState(() => _isCaptain = true),
                              ),
                            ),
                            Expanded(
                              child: CheckboxListTile(
                                title: const Text('Wicket-Keeper [WK]',
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold)),
                                value: _isWicketKeeper,
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                onChanged: (val) => setState(
                                    () => _isWicketKeeper = val ?? false),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    SizedBox(
                      width: double.infinity,
                      height: AppCtaStyle.height,
                      child: ElevatedButton.icon(
                        icon: Icon(_editingPlayerId != null
                            ? Icons.save
                            : Icons.person_add),
                        label: Text(
                            _editingPlayerId != null
                                ? 'UPDATE PLAYER'
                                : 'ADD PLAYER TO SQUAD',
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white),
                        onPressed: _savePlayer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),

            const Text(
              'Squad Players',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),

            if (_players.isEmpty)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('No players added yet. Add players above.',
                      style: TextStyle(color: Colors.grey)),
                ),
              ),

            ListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _players.length,
              itemBuilder: (context, index) {
                final player = _players[index];
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: player.isCaptain
                          ? AppColors.accent
                          : AppColors.primary,
                      foregroundColor: Colors.white,
                      child: Text(player.jerseyNumber != null &&
                              player.jerseyNumber!.isNotEmpty
                          ? '#${player.jerseyNumber}'
                          : '${index + 1}'),
                    ),
                    title: Row(
                      children: [
                        Text(_displayPlayerName(player),
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        if (player.isCaptain) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                                color: AppColors.accent,
                                borderRadius: BorderRadius.circular(4)),
                            child: const Text('C',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold)),
                          ),
                        ],
                        if (player.isWicketKeeper) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                                color: Colors.blueGrey,
                                borderRadius: BorderRadius.circular(4)),
                            child: const Text('WK',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(
                        '${_formatRole(player.role)} • ${_formatStyle(player.battingStyle)} • ${_formatStyle(player.bowlingStyle)}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 20),
                          tooltip: 'Edit Player',
                          onPressed: () => _editPlayer(player),
                        ),
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline,
                              size: 20, color: Colors.red),
                          tooltip: 'Remove from Team',
                          onPressed: () => _removePlayer(player),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),

            if (_removedPlayers.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text(
                'Inactive / Removed (${_removedPlayers.length})',
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: _removedPlayers.length,
                itemBuilder: (context, index) {
                  final player = _removedPlayers[index];
                  return Card(
                    color: Colors.grey.shade100,
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(_displayPlayerName(player),
                          style: const TextStyle(color: Colors.grey)),
                      subtitle: Text(_formatRole(player.role),
                          style: const TextStyle(color: Colors.grey)),
                      trailing: TextButton.icon(
                        icon: const Icon(Icons.restore, size: 18),
                        label: const Text('Restore'),
                        onPressed: () => _restorePlayer(player),
                      ),
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }
}
