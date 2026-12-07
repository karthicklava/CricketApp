import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/auth/auth_notifier.dart';
import '../../core/services/analytics_service.dart';
import '../../core/theme.dart';
import '../common/widgets/sports_ui.dart';
import '../profile/profile_notifier.dart';

class ProfileSetupScreen extends ConsumerStatefulWidget {
  const ProfileSetupScreen({super.key});

  @override
  ConsumerState<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends ConsumerState<ProfileSetupScreen> {
  final _nameController = TextEditingController();
  final _formKey = GlobalKey<FormState>();

  String _selectedRole = 'allRounder'; // 'batter', 'bowler', 'allRounder', 'wicketKeeper'
  String _selectedBattingHand = 'rightHanded'; // 'rightHanded', 'leftHanded'
  String _selectedBowlingType = 'pace'; // 'pace', 'spin'

  bool _loadingGuestProfile = true;
  bool _guestLookupFailed = false;
  bool _nameLocked = false;
  String? _guestBowlingStyle;

  @override
  void initState() {
    super.initState();
    AnalyticsService.logOnboardingStarted();
    _loadGuestProfile();
  }

  Future<void> _loadGuestProfile() async {
    final accountId = ref.read(authNotifierProvider).user?.id;
    try {
      final guest =
          await ref.read(authNotifierProvider.notifier).fetchGuestProfileSetup();
      if (!mounted || ref.read(authNotifierProvider).user?.id != accountId) return;
      setState(() {
        _loadingGuestProfile = false;
        _guestLookupFailed = false;
        if (guest == null) return;
        _nameController.text = guest['name'] as String;
        _nameLocked = true;
        _selectedRole = switch (guest['role']) {
          'batter' => 'batter',
          'bowler' => 'bowler',
          'wicketKeeper' || 'wicketKeeperBatter' => 'wicketKeeper',
          _ => 'allRounder',
        };
        _selectedBattingHand =
            guest['batting_style'] == 'leftHand' ? 'leftHanded' : 'rightHanded';
        _guestBowlingStyle = guest['bowling_style'] as String?;
        _selectedBowlingType =
            _guestBowlingStyle?.endsWith('Spin') == true ? 'spin' : 'pace';
      });
    } catch (_) {
      if (!mounted || ref.read(authNotifierProvider).user?.id != accountId) return;
      setState(() {
        _loadingGuestProfile = false;
        _guestLookupFailed = true;
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submitProfile() async {
    if (!_formKey.currentState!.validate()) return;

    final name = _nameController.text.trim();
    final success = await ref
        .read(authNotifierProvider.notifier)
        .completeProfileSetup(name, playingDetails: {
          'p_role': _selectedRole,
          'p_batting_style':
              _selectedBattingHand == 'leftHanded' ? 'leftHand' : 'rightHand',
          'p_bowling_style':
              '${_guestBowlingStyle?.startsWith('left') == true ? 'left' : 'right'}Arm${_selectedBowlingType == 'spin' ? 'Spin' : 'Fast'}',
        });

    if (mounted && success) {
      // Sync display name to ProfileNotifier as well
      final profileState = ref.read(profileNotifierProvider);
      await ref.read(profileNotifierProvider.notifier).updateProfile(
            userName: ref.read(authNotifierProvider).user?.displayName ?? name,
            jerseyNumberDisplay: profileState.jerseyNumberDisplay,
            iconStyle: profileState.iconStyle,
            primaryColorHex: profileState.primaryColorHex,
            includeProfileInPdf: profileState.includeProfileInPdf,
          );

      if (mounted) context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authNotifierProvider);

    final accountAction = TextButton(
      onPressed: authState.isLoading
          ? null
          : () async {
              final signedOut = await ref.read(authNotifierProvider.notifier).signOut();
              if (!context.mounted) return;
              if (signedOut) {
                context.go('/welcome');
              } else {
                final message = ref.read(authNotifierProvider).errorMessage;
                if (message != null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(message)),
                  );
                }
              }
            },
      child: const Text('Switch account'),
    );

    if (_loadingGuestProfile || _guestLookupFailed) {
      return Scaffold(
        appBar: AppBar(title: const Text('Create Profile'), actions: [accountAction]),
        body: Center(
          child: _loadingGuestProfile
              ? const CircularProgressIndicator()
              : TextButton(
                  onPressed: () {
                    setState(() => _loadingGuestProfile = true);
                    _loadGuestProfile();
                  },
                  child: const Text('Retry loading profile details'),
                ),
        ),
      );
    }

    final showBattingHand = _selectedRole == 'batter' ||
        _selectedRole == 'allRounder' ||
        _selectedRole == 'wicketKeeper';
    final showBowlingType = _selectedRole == 'bowler' || _selectedRole == 'allRounder';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Create Profile'),
        actions: [accountAction],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 12),
                const Icon(
                  Icons.sports_cricket_rounded,
                  size: 64,
                  color: AppColors.primary,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Create your TurfScore profile',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Tell us a little about your game. You can edit your playing preferences from your profile.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 24),

                // Error Message Banner
                if (authState.errorMessage != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.red.shade200),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline, color: Colors.red),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            authState.errorMessage!,
                            style: const TextStyle(color: Colors.red, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                ],

                // Display Name Text Field
                TextFormField(
                  controller: _nameController,
                  autofocus: !_nameLocked,
                  readOnly: _nameLocked,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: 'Your name *',
                    hintText: 'e.g. Virat Kohli',
                    helperText: _nameLocked ? 'From your previous matches' : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    prefixIcon: const Icon(Icons.person_outline),
                  ),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Please enter your name';
                    }
                    if (!_nameLocked && val.trim().length < 2) {
                      return 'Name must be at least 2 characters';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 24),

                // Playing Role Selection
                const Text(
                  'What do you play?',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _buildRoleChip('Batter', 'batter', Icons.sports_baseball),
                    _buildRoleChip('Bowler', 'bowler', Icons.sports_handball),
                    _buildRoleChip('All-rounder', 'allRounder', Icons.star_rounded),
                    _buildRoleChip('Wicketkeeper', 'wicketKeeper', Icons.shield_outlined),
                  ],
                ),
                const SizedBox(height: 20),

                // Batting Hand Selection (Conditionally Visible)
                if (showBattingHand) ...[
                  const Text(
                    'Batting Hand',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _buildChoiceCard(
                          label: 'Right-hand',
                          value: 'rightHanded',
                          selectedValue: _selectedBattingHand,
                          onSelected: (val) => setState(() => _selectedBattingHand = val),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildChoiceCard(
                          label: 'Left-hand',
                          value: 'leftHanded',
                          selectedValue: _selectedBattingHand,
                          onSelected: (val) => setState(() => _selectedBattingHand = val),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],

                // Bowling Type Selection (Conditionally Visible)
                if (showBowlingType) ...[
                  const Text(
                    'Bowling Type',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _buildChoiceCard(
                          label: 'Pace',
                          value: 'pace',
                          selectedValue: _selectedBowlingType,
                          onSelected: (val) => setState(() => _selectedBowlingType = val),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildChoiceCard(
                          label: 'Spin',
                          value: 'spin',
                          selectedValue: _selectedBowlingType,
                          onSelected: (val) => setState(() => _selectedBowlingType = val),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],

                const SizedBox(height: 12),
                PrimaryButton(
                  label: 'Continue',
                  loading: authState.isLoading,
                  onPressed: authState.isLoading ? null : _submitProfile,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRoleChip(String label, String value, IconData icon) {
    final isSelected = _selectedRole == value;
    return ChoiceChip(
      avatar: Icon(
        icon,
        size: 18,
        color: isSelected ? Colors.white : AppColors.primary,
      ),
      label: Text(label),
      selected: isSelected,
      selectedColor: AppColors.primary,
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : Colors.black87,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
      ),
      onSelected: (selected) {
        if (selected) {
          setState(() {
            _selectedRole = value;
          });
        }
      },
    );
  }

  Widget _buildChoiceCard({
    required String label,
    required String value,
    required String selectedValue,
    required ValueChanged<String> onSelected,
  }) {
    final isSelected = value == selectedValue;
    return InkWell(
      onTap: () => onSelected(value),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary.withValues(alpha: 0.1) : Colors.grey.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? AppColors.primary : Colors.grey.shade300,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              color: isSelected ? AppColors.primary : Colors.black87,
            ),
          ),
        ),
      ),
    );
  }
}
