import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/launcher_icon_service.dart';
import '../../core/theme.dart';
import '../../main.dart';
import 'profile_notifier.dart';

class LauncherIconScreen extends ConsumerStatefulWidget {
  const LauncherIconScreen({super.key});

  @override
  ConsumerState<LauncherIconScreen> createState() => _LauncherIconScreenState();
}

class _LauncherIconScreenState extends ConsumerState<LauncherIconScreen> {
  late final TextEditingController _controller;
  bool _applying = false;
  bool? _supported;
  String? _appliedIconId;
  String? _error;
  bool _previewingDefault = false;

  static const List<int> _popularJerseyNumbers = [7, 10, 18, 45, 77, 99];

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(sharedPrefsProvider);
    final storedNumber = prefs.get(LauncherIconService.selectedJerseyNumberKey);
    final validStoredNumber = storedNumber is int &&
            storedNumber >= LauncherIconService.minimumJerseyNumber &&
            storedNumber <= LauncherIconService.maximumJerseyNumber
        ? storedNumber
        : null;

    final initialNumber = validStoredNumber ??
        ref.read(profileNotifierProvider).jerseyNumberValue;
    _controller = TextEditingController(text: '$initialNumber');
    _loadState();
  }

  LauncherIconService get _service =>
      LauncherIconService(ref.read(sharedPrefsProvider));

  Future<void> _loadState() async {
    final prefs = ref.read(sharedPrefsProvider);
    final showMigration =
        prefs.getBool(LauncherIconService.launcherIconMigrationPromptKey) ??
            false;
    final supported = await _service.isSupported();
    final selected = await _service.getSelectedIcon();
    if (mounted) {
      setState(() {
        _supported = supported;
        _appliedIconId = selected;
        if (showMigration) {
          _error =
              'Your previous launcher-icon number is no longer supported. Choose a jersey number between 1 and 99.';
        }
      });
      if (showMigration) {
        await prefs.remove(LauncherIconService.launcherIconMigrationPromptKey);
      }
    }
  }

  String? get _display {
    if (_previewingDefault) return null;
    try {
      return LauncherIconService.normalizeJerseyNumber(_controller.text);
    } on FormatException {
      return null;
    }
  }

  void _step(int delta) {
    final current = int.tryParse(_controller.text) ?? 18;
    final next = (current + delta).clamp(1, 99);
    setState(() {
      _previewingDefault = false;
      _controller.text = '$next';
      _error = null;
    });
  }

  void _selectJersey(int number) {
    setState(() {
      _previewingDefault = false;
      _controller.text = '$number';
      _error = null;
    });
  }

  void _selectDefaultPreview() {
    setState(() {
      _previewingDefault = true;
      _error = null;
    });
  }

  Future<void> _apply() async {
    if (_previewingDefault) {
      await _restore();
      return;
    }

    final display = _display;
    if (display == null) {
      setState(() => _error = _validationMessage(_controller.text));
      return;
    }
    setState(() {
      _applying = true;
      _error = null;
    });

    final profile = ref.read(profileNotifierProvider);
    await ref.read(profileNotifierProvider.notifier).updateProfile(
          userName: profile.userName,
          jerseyNumberDisplay: display,
          iconStyle: profile.iconStyle,
          primaryColorHex: profile.primaryColorHex,
          includeProfileInPdf: profile.includeProfileInPdf,
        );

    final result = await _service.applyJerseyIcon(display);
    if (!mounted) return;
    setState(() {
      _applying = false;
      _appliedIconId = result.success ? result.iconId : _appliedIconId;
      _error = result.error;
    });

    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(result.success
          ? 'Launcher icon updated to Jersey #$display. It may take a few seconds for your home screen to refresh.'
          : 'We could not update the launcher icon on this device. Your in-app jersey badge is still saved.'),
      backgroundColor: result.success ? AppColors.primary : Colors.red.shade700,
    ));
  }

  Future<void> _restore() async {
    setState(() {
      _applying = true;
      _error = null;
    });
    final result = await _service.restoreDefaultIcon();
    if (!mounted) return;
    setState(() {
      _applying = false;
      if (result.success) {
        _appliedIconId = null;
        _previewingDefault = true;
      }
      _error = result.error;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(result.success
          ? 'Default TurfScore launcher icon restored.'
          : 'We could not restore the default launcher icon.'),
      backgroundColor: result.success ? AppColors.primary : Colors.red.shade700,
    ));
  }

  String? _validationMessage(String input) {
    try {
      LauncherIconService.parseJerseyNumber(input);
      return null;
    } on FormatException catch (error) {
      return error.message;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final display = _display;
    final isPreviewingDefault = _previewingDefault;
    final activeNumber = _appliedIconId != null
        ? _appliedIconId!.replaceFirst('jersey_', '')
        : null;
    final isCurrentlyActive = isPreviewingDefault
        ? _appliedIconId == null
        : (_appliedIconId != null && activeNumber == display);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Launcher Icon'),
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          // Section Title & Description
          const Text(
            'Launcher Icon Preview',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          const Text(
            'Preview how your custom jersey icon looks on a mobile home screen before applying it to your phone.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 16),

          // Unsupported Platform Warning Banner
          if (_supported == false) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.amber.shade300),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline_rounded, color: Colors.amber, size: 20),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Launcher icon switching is not supported on this platform/device. You can still preview alternate designs below.',
                      style: TextStyle(fontSize: 12, color: Colors.black87),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Realistic Phone Home Screen Mockup
          Center(
            child: _PhoneHomeScreenMockup(
              previewingDefault: isPreviewingDefault,
              jerseyNumber: display ?? '--',
            ),
          ),
          const SizedBox(height: 20),

          // Active vs Previewed Comparison Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.04),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              children: [
                // Active on device
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ACTIVE ON DEVICE',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textSecondary,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          _SmallIconThumbnail(
                            isDefault: _appliedIconId == null,
                            jerseyNumber: activeNumber ?? '1',
                            size: 28,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _appliedIconId == null
                                  ? 'Default Icon'
                                  : 'Jersey #$activeNumber',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(
                  height: 36,
                  width: 1,
                  color: Colors.grey.shade300,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                ),
                // Currently previewing
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'PREVIEWING',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          _SmallIconThumbnail(
                            isDefault: isPreviewingDefault,
                            jerseyNumber: display ?? '--',
                            size: 28,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              isPreviewingDefault
                                  ? 'Default Icon'
                                  : 'Jersey #${display ?? '--'}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isCurrentlyActive)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                borderRadius: BorderRadius.circular(4),
                                border:
                                    Border.all(color: Colors.green.shade300),
                              ),
                              child: const Text(
                                'Applied',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: Colors.green,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Alternate Designs / Popular Numbers
          const Text(
            'Popular Jersey Numbers',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ActionChip(
                  avatar: const Icon(Icons.shield_rounded, size: 16),
                  label: const Text('Default Icon'),
                  backgroundColor: isPreviewingDefault
                      ? AppColors.primary.withOpacity(0.15)
                      : null,
                  side: BorderSide(
                    color: isPreviewingDefault
                        ? AppColors.primary
                        : Colors.grey.shade300,
                  ),
                  onPressed: _selectDefaultPreview,
                ),
                const SizedBox(width: 8),
                ..._popularJerseyNumbers.map((num) {
                  final isSelected = !isPreviewingDefault && display == '$num';
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text('#$num'),
                      selected: isSelected,
                      selectedColor: AppColors.primary.withOpacity(0.2),
                      side: BorderSide(
                        color:
                            isSelected ? AppColors.primary : Colors.grey.shade300,
                      ),
                      onSelected: (_) => _selectJersey(num),
                    ),
                  );
                }),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Custom Jersey Number Selector (1 - 99)
          const Text(
            'Custom Jersey Number',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const Text(
            'Select any jersey number between 1 and 99:',
            style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'Previous jersey number',
                onPressed: () => _step(-1),
                icon: const Icon(Icons.remove),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _controller,
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(2),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Jersey Number',
                    errorText: _error,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                  ),
                  onChanged: (value) {
                    setState(() {
                      _previewingDefault = false;
                      _error = _validationMessage(value);
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Next jersey number',
                onPressed: () => _step(1),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Primary Action: Apply
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _applying ||
                    _supported == false ||
                    (!isPreviewingDefault && display == null)
                ? null
                : _apply,
            icon: _applying
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check_circle_outline_rounded),
            label: Text(
              isPreviewingDefault
                  ? 'Apply Default Icon to Phone'
                  : 'Apply Jersey #${display ?? '--'} to Phone',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
          ),
          const SizedBox(height: 10),

          // Secondary Action: Restore Default Icon
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _applying || _supported == false ? null : _restore,
            icon: const Icon(Icons.restore_rounded),
            label: const Text('Restore Default Icon'),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

/// Realistic mobile device home screen mockup with status bar, wallpaper, and app grid.
class _PhoneHomeScreenMockup extends StatelessWidget {
  final bool previewingDefault;
  final String jerseyNumber;

  const _PhoneHomeScreenMockup({
    required this.previewingDefault,
    required this.jerseyNumber,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 260,
      height: 380,
      decoration: BoxDecoration(
        color: const Color(0xFF1E232A),
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: const Color(0xFF333B44), width: 4),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 18,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: Stack(
          children: [
            // Wallpaper: Sports stadium dusk gradient
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF0F2027),
                    Color(0xFF203A43),
                    Color(0xFF2C5364),
                  ],
                ),
              ),
            ),

            // Top Status Bar (9:41, Cellular, Wi-Fi, Battery)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '9:41',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.signal_cellular_alt_rounded,
                            size: 12, color: Colors.white),
                        SizedBox(width: 4),
                        Icon(Icons.wifi_rounded, size: 12, color: Colors.white),
                        SizedBox(width: 4),
                        Icon(Icons.battery_5_bar_rounded,
                            size: 14, color: Colors.white),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Preview Pill Tag
            Positioned(
              top: 36,
              left: 0,
              right: 0,
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withOpacity(0.2),
                      width: 0.5,
                    ),
                  ),
                  child: const Text(
                    'HOME SCREEN PREVIEW',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ),
            ),

            // App Grid (Phone, Messages, Camera, TurfScore)
            Positioned(
              top: 80,
              left: 16,
              right: 16,
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      _DummyAppIcon(
                        icon: Icons.phone_rounded,
                        label: 'Phone',
                        color: const Color(0xFF34C759),
                      ),
                      _DummyAppIcon(
                        icon: Icons.chat_bubble_rounded,
                        label: 'Messages',
                        color: const Color(0xFF007AFF),
                      ),
                      _DummyAppIcon(
                        icon: Icons.camera_alt_rounded,
                        label: 'Camera',
                        color: const Color(0xFF8E8E93),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  // Centered TurfScore Preview Icon
                  Semantics(
                    label:
                        'Launcher icon preview, ${previewingDefault ? "Default TurfScore Icon" : "Jersey number $jerseyNumber"}',
                    image: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(15),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.4),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(15),
                            child: previewingDefault
                                ? Image.asset(
                                    'assets/branding/cricket_scorer_icon_1024.png',
                                    fit: BoxFit.cover,
                                  )
                                : jerseyNumber == '--'
                                    ? const ColoredBox(
                                        color: Color(0xFF043F30),
                                        child: Center(
                                          child: Text(
                                            '--',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 22,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      )
                                    : Image.asset(
                                        'assets/branding/launcher_previews/jersey_$jerseyNumber.png',
                                        fit: BoxFit.cover,
                                        filterQuality: FilterQuality.high,
                                      ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'TurfScore',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            shadows: [
                              Shadow(
                                color: Colors.black,
                                blurRadius: 4,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Bottom App Dock
            Positioned(
              bottom: 12,
              left: 14,
              right: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _DockIcon(icon: Icons.call_rounded, color: Colors.green),
                    _DockIcon(icon: Icons.language_rounded, color: Colors.blue),
                    _DockIcon(icon: Icons.mail_rounded, color: Colors.blueAccent),
                    _DockIcon(icon: Icons.music_note_rounded, color: Colors.pink),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DummyAppIcon extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _DummyAppIcon({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: Colors.white, size: 26),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

class _DockIcon extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _DockIcon({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: Colors.white, size: 22),
    );
  }
}

class _SmallIconThumbnail extends StatelessWidget {
  final bool isDefault;
  final String jerseyNumber;
  final double size;

  const _SmallIconThumbnail({
    required this.isDefault,
    required this.jerseyNumber,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: isDefault
            ? Image.asset(
                'assets/branding/cricket_scorer_icon_1024.png',
                fit: BoxFit.cover,
              )
            : jerseyNumber == '--'
                ? const ColoredBox(color: AppColors.primary)
                : Image.asset(
                    'assets/branding/launcher_previews/jersey_$jerseyNumber.png',
                    fit: BoxFit.cover,
                  ),
      ),
    );
  }
}
