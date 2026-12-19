import 'privacy_policy_screen.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/auth/account_deletion_client.dart';
import '../../core/auth/auth_notifier.dart';
import '../../core/auth/auth_state.dart';
import '../../core/config/feature_flags.dart';
import '../../core/theme.dart';
import '../../core/utils/match_datetime_formatter.dart';
import '../common/widgets/brand_logo.dart';
import '../common/widgets/cricket_badge_widget.dart';
import '../common/widgets/sports_ui.dart';
import 'profile_notifier.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  static const _supportEmail = 'hello.vi2ai@gmail.com';

  Future<void> _contactSupport(BuildContext context) async {
    final uri = Uri(scheme: 'mailto', path: _supportEmail);
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // Copy the address if this device has no available mail handler.
    }

    await Clipboard.setData(const ClipboardData(text: _supportEmail));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Support email copied')),
    );
  }

  Future<void> _deleteAccount(BuildContext context, WidgetRef ref) async {
    const endpoint = String.fromEnvironment('ACCOUNT_DELETION_URL');
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Account deletion is not available yet.')),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete TurfScore account?'),
        content: const SingleChildScrollView(
          child: Text(
            'This permanently deletes your account, phone link, profile, preferences and notification settings. '
            'Eligible completed matches may remain, and the player name recorded in those scorecards may still be visible to authorized participants. '
            'Your account link, phone number, playing preferences and jersey details are removed from the retained player record. '
            'Drafts, incomplete matches and matches without another verified participant are removed. '
            'Unsynced guest data stays on this device. Backing it up is optional. '
            'You will verify your phone again before submitting this request.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.wicketRed),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final phone = FirebaseAuth.instance.currentUser?.phoneNumber;
    if (phone == null || phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Sign in with a verified phone to continue.')),
      );
      return;
    }

    final jobId = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DeletionOtpDialog(phoneNumber: phone, endpoint: uri),
    );
    if (!context.mounted || jobId == null) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Deletion request received'),
        content: Text(
          'Your request is queued for secure processing. You will be signed out on this device now. '
          'This does not mean deletion is complete. Verified requests are processed within 30 calendar days. '
          'Request reference: $jobId',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (!context.mounted) return;

    final signedOut =
        await ref.read(authNotifierProvider.notifier).signOutAfterDeletion();
    if (!context.mounted) return;
    context.go('/welcome');
    if (!signedOut) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'You have been signed out locally. Account deletion is still processing.',
          ),
        ),
      );
    }
  }

  Future<void> _openPrivacyPolicy(BuildContext context) async {
    const policyUrl = String.fromEnvironment(
      'PRIVACY_POLICY_URL',
      defaultValue: 'https://karthicklava.github.io/turfscore-support/privacy/',
    );
    final uri = Uri.tryParse(policyUrl.trim());
    final configured =
        uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
    if (configured) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } on PlatformException {
        // Show the same fallback when the device cannot open the link.
      }
    }
    if (!context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()),
    );
  }

  Future<void> _promptForStatistics(BuildContext context) async {
    final signIn = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Sign in to track your statistics'),
        content: const Text(
          'Sign in so TurfScore can match your player profile to your batting, '
          'bowling and fielding records. You can still view match scorecards as a guest.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Sign In'),
          ),
        ],
      ),
    );
    if (signIn == true && context.mounted) context.push('/auth/phone');
  }

  Color _parseColor(String hex) {
    try {
      return Color(int.parse(hex.replaceFirst('#', '0xFF')));
    } catch (_) {
      return const Color(0xFF0D6EFD);
    }
  }

  void _showEditProfileDialog(
      BuildContext context, WidgetRef ref, String currentName) {
    String selectedRole = 'allRounder';
    String selectedBattingHand = 'rightHanded';
    String selectedBowlingType = 'pace';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          final showBatting = selectedRole == 'batter' ||
              selectedRole == 'allRounder' ||
              selectedRole == 'wicketKeeper';
          final showBowling =
              selectedRole == 'bowler' || selectedRole == 'allRounder';

          return AlertDialog(
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            title: const Text('Edit Playing Details'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Immutable Name Card
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text(
                              'Player Name',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade300,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.lock_outline_rounded,
                                      size: 11, color: Colors.black87),
                                  SizedBox(width: 3),
                                  Text(
                                    'Cannot be changed',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.black87,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          currentName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Your player name is your permanent TurfScore identity and is used across teams, matches and historical scorecards.',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'What do you play?',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: selectedRole,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'batter', child: Text('Batter')),
                      DropdownMenuItem(value: 'bowler', child: Text('Bowler')),
                      DropdownMenuItem(
                          value: 'allRounder', child: Text('All-rounder')),
                      DropdownMenuItem(
                          value: 'wicketKeeper', child: Text('Wicketkeeper')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() => selectedRole = val);
                      }
                    },
                  ),
                  if (showBatting) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'Batting Hand',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    const SizedBox(height: 8),
                    _playingChoices(
                      [
                        ('rightHanded', 'Right-hand'),
                        ('leftHanded', 'Left-hand')
                      ],
                      selectedBattingHand,
                      (value) =>
                          setDialogState(() => selectedBattingHand = value),
                    ),
                  ],
                  if (showBowling) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'Bowling Type',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    const SizedBox(height: 8),
                    _playingChoices(
                      [('pace', 'Pace'), ('spin', 'Spin')],
                      selectedBowlingType,
                      (value) =>
                          setDialogState(() => selectedBowlingType = value),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final profileState = ref.read(profileNotifierProvider);
                  await ref
                      .read(profileNotifierProvider.notifier)
                      .updateProfile(
                        userName: currentName,
                        jerseyNumberDisplay: profileState.jerseyNumberDisplay,
                        iconStyle: profileState.iconStyle,
                        primaryColorHex: profileState.primaryColorHex,
                        includeProfileInPdf: profileState.includeProfileInPdf,
                      );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Playing details updated successfully.'),
                      ),
                    );
                  }
                },
                child: const Text('Save Changes'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _playingChoices(
    List<(String, String)> options,
    String selected,
    ValueChanged<String> onSelected,
  ) =>
      Row(
        children: [
          for (final (value, label) in options)
            Expanded(
              child: Padding(
                padding:
                    EdgeInsets.only(right: value == options.first.$1 ? 8 : 0),
                child: Semantics(
                  selected: selected == value,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 8),
                      backgroundColor: selected == value
                          ? AppColors.primaryTint
                          : AppColors.surface,
                      foregroundColor: selected == value
                          ? AppColors.primaryDark
                          : AppColors.textPrimary,
                      side: BorderSide(
                          color: selected == value
                              ? AppColors.primary
                              : AppColors.outline),
                    ),
                    onPressed: () => onSelected(value),
                    child: Text(label, textAlign: TextAlign.center),
                  ),
                ),
              ),
            ),
        ],
      );

  void _showSignOutDialog(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.logout_rounded, color: Colors.red),
            SizedBox(width: 10),
            Text('Sign Out'),
          ],
        ),
        content: const Text(
          'Sign out of your TurfScore account on this device?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final signedOut =
                  await ref.read(authNotifierProvider.notifier).signOut();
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
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final typography = Theme.of(context).textTheme;
    final profile = ref.watch(profileNotifierProvider);
    final authState = ref.watch(authNotifierProvider);
    final primaryColor = _parseColor(profile.primaryColorHex);

    final isGuest = authState.mode == AuthMode.guest;
    final isAuthenticated = authState.mode == AuthMode.authenticated;
    final joinedAt = isAuthenticated ? authState.user?.createdAt : null;
    final displayName = isAuthenticated && authState.user?.displayName != null
        ? authState.user!.displayName!
        : (isGuest ? 'Guest Player' : profile.userName);

    return Scaffold(
      appBar: AppBar(
        titleTextStyle: typography.titleMedium?.copyWith(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w800,
        ),
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandLogo(size: 27),
            SizedBox(width: 10),
            Flexible(
                child: Text('Profile & Personalization',
                    overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          AppCard(
            padding: const EdgeInsets.all(14),
            color: AppColors.heroInk,
            elevated: false,
            child: Row(
              children: [
                CricketBadgeWidget(
                  jerseyNumber: profile.jerseyNumberDisplay,
                  style: profile.iconStyle,
                  primaryColor: primaryColor,
                  size: 54,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(displayName,
                          style: typography.titleMedium?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          )),
                      const SizedBox(height: 4),
                      Text(
                        isAuthenticated
                            ? 'Verified player'
                            : isGuest
                                ? 'Guest Mode'
                                : 'Player profile',
                        style: typography.bodySmall
                            ?.copyWith(color: AppColors.heroLabel),
                      ),
                      if (joinedAt != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Member since ${MatchDateTimeFormatter.date(joinedAt.toLocal())}',
                          style: typography.bodySmall
                              ?.copyWith(color: AppColors.heroLabel),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Guest Mode Backup CTA Banner
          if (isGuest) ...[
            AppCard(
              padding: const EdgeInsets.all(16),
              color: Colors.amber.shade50,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.sd_card_alert_rounded, color: Colors.amber),
                      SizedBox(width: 10),
                      Text(
                        'Device Storage Mode',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Your cricket data is currently saved on this device.',
                    style: TextStyle(fontSize: 13, color: Colors.black87),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: PrimaryButton(
                      label: 'Sign In to Back Up',
                      icon: Icons.phone_android_rounded,
                      onPressed: () => context.push('/auth/phone'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          AppCard(
            padding: EdgeInsets.zero,
            elevated: false,
            child: Column(
              children: [
                _profileOption(
                    Icons.bar_chart_rounded,
                    'My Statistics',
                    isGuest
                        ? 'Sign in to track your statistics'
                        : 'Batting, bowling and fielding',
                    isGuest
                        ? () => _promptForStatistics(context)
                        : () => context.push('/profile/stats')),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _profileOption(
                    Icons.sports_cricket_rounded,
                    'Edit Playing Details',
                    'Role, batting hand and bowling type',
                    () => _showEditProfileDialog(context, ref, displayName)),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _profileOption(
                    Icons.palette_rounded,
                    'Personalize identity',
                    'Jersey, badge and colours',
                    () => context.push('/profile/personalize')),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text('Preferences',
              style: typography.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              )),
          const SizedBox(height: 8),
          AppCard(
            padding: EdgeInsets.zero,
            elevated: false,
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  visualDensity: VisualDensity.compact,
                  secondary: const Icon(Icons.picture_as_pdf_outlined,
                      color: AppColors.primary),
                  title: Text(
                    'Profile in PDF scorecards',
                    style: typography.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    profile.includeProfileInPdf
                        ? 'Shown on PDF exports.'
                        : 'Hidden from PDF exports.',
                    style: typography.bodySmall
                        ?.copyWith(color: AppColors.textSecondary),
                  ),
                  value: profile.includeProfileInPdf,
                  onChanged: (value) => ref
                      .read(profileNotifierProvider.notifier)
                      .setPdfPrivacy(value),
                ),
                if (ref
                    .watch(featureFlagsProvider)
                    .enableLauncherIconPreview) ...[
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  _profileOption(
                      Icons.app_shortcut,
                      'Launcher Icon',
                      'Put your jersey number on the app icon',
                      () => context.push('/profile/launcher-icon')),
                ],
                if (isAuthenticated) ...[
                  const Divider(height: 1, indent: 16, endIndent: 16),
                  _profileOption(
                      Icons.notifications_outlined,
                      'Notification Settings',
                      'Team invites and match alerts',
                      () => context.push('/profile/notifications/preferences')),
                ],
              ],
            ),
          ),

          const SizedBox(height: 20),
          Text(
            'Support',
            style: typography.titleSmall?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          AppCard(
            padding: EdgeInsets.zero,
            elevated: false,
            child: Column(
              children: [
                _profileOption(
                  Icons.mail_outline_rounded,
                  'Contact support',
                  _supportEmail,
                  () => _contactSupport(context),
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                _profileOption(
                  Icons.privacy_tip_outlined,
                  'Privacy Policy',
                  'How TurfScore handles your data',
                  () => _openPrivacyPolicy(context),
                ),
              ],
            ),
          ),
          if (isAuthenticated) ...[
            const SizedBox(height: 20),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.wicketRed,
                side: const BorderSide(color: AppColors.wicketRed),
                minimumSize: const Size(double.infinity, AppCtaStyle.height),
              ),
              icon: const Icon(Icons.delete_forever_outlined, size: 18),
              label: const Text('Delete Account'),
              onPressed: () => _deleteAccount(context, ref),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.wicketRed,
                side: const BorderSide(color: AppColors.wicketRed),
                minimumSize: const Size(double.infinity, AppCtaStyle.height),
              ),
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: const Text('Sign Out'),
              onPressed: () => _showSignOutDialog(context, ref),
            ),
          ],
          const SizedBox(height: 28),
          const _VersionWatermark(),
        ],
      ),
    );
  }

  Widget _profileOption(
      IconData icon, String title, String subtitle, VoidCallback onTap) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      visualDensity: VisualDensity.compact,
      leading: CircleAvatar(
        radius: 17,
        backgroundColor: AppColors.primaryTint,
        foregroundColor: AppColors.primary,
        child: Icon(icon, size: 20),
      ),
      title: Text(title),
      titleTextStyle: const TextStyle(
        color: AppColors.textPrimary,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
      subtitle: Text(subtitle),
      subtitleTextStyle: const TextStyle(
        color: AppColors.textSecondary,
        fontSize: 12,
        height: 1.35,
      ),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

class _VersionWatermark extends StatefulWidget {
  const _VersionWatermark();

  @override
  State<_VersionWatermark> createState() => _VersionWatermarkState();
}

class _VersionWatermarkState extends State<_VersionWatermark> {
  late final Future<PackageInfo?> _packageInfo = _loadPackageInfo();

  Future<PackageInfo?> _loadPackageInfo() async {
    try {
      return await PackageInfo.fromPlatform();
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo?>(
      future: _packageInfo,
      builder: (context, snapshot) {
        final packageInfo = snapshot.data;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            children: [
              ColorFiltered(
                colorFilter: ColorFilter.mode(
                  AppColors.textSecondary.withOpacity(0.28),
                  BlendMode.srcIn,
                ),
                child: const BrandLogo(size: 54),
              ),
              const SizedBox(height: 3),
              Text(
                'TurfScore',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: AppColors.textSecondary.withOpacity(0.55),
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                    ),
              ),
              if (packageInfo != null) ...[
                const SizedBox(height: 2),
                Text(
                  'Version ${packageInfo.version} (${packageInfo.buildNumber})',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary.withOpacity(0.55),
                      ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _DeletionOtpDialog extends StatefulWidget {
  const _DeletionOtpDialog({required this.phoneNumber, required this.endpoint});

  final String phoneNumber;
  final Uri endpoint;

  @override
  State<_DeletionOtpDialog> createState() => _DeletionOtpDialogState();
}

class _DeletionOtpDialogState extends State<_DeletionOtpDialog> {
  final _code = TextEditingController();
  String? _verificationId;
  String? _error;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sendCode());
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _sendCode() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: widget.phoneNumber,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (credential) => _submitCredential(credential),
        verificationFailed: (exception) {
          if (!mounted) return;
          setState(() {
            _sending = false;
            _error = exception.message ?? 'Phone verification could not start.';
          });
        },
        codeSent: (id, _) {
          if (!mounted) return;
          setState(() {
            _verificationId = id;
            _sending = false;
          });
        },
        codeAutoRetrievalTimeout: (id) {
          if (mounted && _verificationId == null) {
            setState(() => _verificationId = id);
          }
        },
      );
    } on FirebaseAuthException catch (exception) {
      if (mounted)
        setState(() {
          _sending = false;
          _error = exception.message ?? 'Phone verification could not start.';
        });
    }
  }

  Future<void> _verifyCode() async {
    final id = _verificationId;
    if (id == null || _code.text.trim().isEmpty) {
      setState(
          () => _error = 'Enter the verification code sent to your phone.');
      return;
    }
    final credential = PhoneAuthProvider.credential(
      verificationId: id,
      smsCode: _code.text.trim(),
    );
    await _submitCredential(credential);
  }

  Future<void> _submitCredential(PhoneAuthCredential credential) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw FirebaseAuthException(code: 'user-not-found');
      await user.reauthenticateWithCredential(credential);
      final token = await user.getIdToken(true);
      if (token == null || token.isEmpty) {
        throw FirebaseAuthException(code: 'invalid-user-token');
      }
      final client = AccountDeletionClient(Dio(), widget.endpoint);
      final jobId = await client.request(token);
      if (mounted) Navigator.pop(context, jobId);
    } on AccountDeletionException catch (exception) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = exception.reason ==
                AccountDeletionFailure.freshAuthenticationRequired
            ? 'Verification expired. Request a new code and try again.'
            : 'The request could not be submitted. Please try again later.';
      });
    } on FirebaseAuthException catch (exception) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = exception.message ?? 'Phone verification failed.';
      });
    } on DioException {
      if (mounted)
        setState(() {
          _sending = false;
          _error = 'Network unavailable. Check your connection and try again.';
        });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Verify your phone'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('We will send a code to ${widget.phoneNumber}.'),
            const SizedBox(height: 12),
            TextField(
              controller: _code,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              decoration: const InputDecoration(
                labelText: 'Verification code',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (_sending)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Center(child: CircularProgressIndicator()),
              ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _sending ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: _sending ? null : _sendCode,
                  child: const Text('Resend'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            FilledButton(
              style:
                  FilledButton.styleFrom(backgroundColor: AppColors.wicketRed),
              onPressed: _sending ? null : _verifyCode,
              child: const Text('Verify & Delete', textAlign: TextAlign.center),
            ),
          ],
        ),
      );
}
