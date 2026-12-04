import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_notifier.dart';
import '../../core/theme.dart';
import '../../data/cloud/models/notification_preferences.dart';
import '../../data/cloud/repositories/notification_repository.dart';
import '../common/widgets/sports_ui.dart';

class NotificationPreferencesScreen extends ConsumerStatefulWidget {
  const NotificationPreferencesScreen({super.key});

  @override
  ConsumerState<NotificationPreferencesScreen> createState() =>
      _NotificationPreferencesScreenState();
}

class _NotificationPreferencesScreenState
    extends ConsumerState<NotificationPreferencesScreen> {
  bool _loading = true;
  int _loadGeneration = 0;
  NotificationPreferences _preferences = const NotificationPreferences(profileId: '');

  @override
  void initState() {
    super.initState();
    ref.listenManual(authNotifierProvider, (previous, next) {
      if (previous?.mode == next.mode && previous?.user?.id == next.user?.id) {
        return;
      }
      final generation = ++_loadGeneration;
      if (next.isAuthenticated) {
        setState(() {
          _preferences = const NotificationPreferences(profileId: '');
          _loading = true;
        });
        _loadPreferences(generation);
      }
    }, fireImmediately: true);
  }

  Future<void> _loadPreferences(int generation) async {
    final prefs = await ref.read(notificationRepositoryProvider).getPreferences();
    if (!mounted || generation != _loadGeneration) return;
    setState(() {
      if (prefs != null) _preferences = prefs;
      _loading = false;
    });
  }

  Future<void> _updatePreference({
    bool? team,
    bool? match,
    bool? reminders,
    bool? activity,
  }) async {
    final updated = _preferences.copyWith(
      teamNotifications: team,
      matchNotifications: match,
      matchReminders: reminders,
      playerActivityNotifications: activity,
      updatedAt: DateTime.now(),
    );

    setState(() => _preferences = updated);

    final repo = ref.read(notificationRepositoryProvider);
    final success = await repo.updatePreferences(updated);

    if (mounted && !success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to save preferences. Try again.'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authNotifierProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notification Settings'),
      ),
      body: !authState.isAuthenticated
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.lock_outline_rounded,
                        size: 48, color: Colors.grey),
                    const SizedBox(height: 16),
                    const Text(
                      'Sign in required',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Notification preferences are saved to your TurfScore account.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            )
          : _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const Text(
                      'Push Alert Categories',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Team Notifications Card
                    AppCard(
                      padding: EdgeInsets.zero,
                      child: SwitchListTile(
                        contentPadding: const EdgeInsets.all(16),
                        secondary: CircleAvatar(
                          backgroundColor:
                              const Color(0xFF0D6EFD).withOpacity(0.12),
                          child: const Icon(Icons.group_add_rounded,
                              color: Color(0xFF0D6EFD)),
                        ),
                        title: const Text(
                          'Team Invitations & Roster Alerts',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: const Text(
                          'Get notified when you are added to a cricket team.',
                        ),
                        value: _preferences.teamNotifications,
                        onChanged: (val) => _updatePreference(team: val),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Match Completed Card
                    AppCard(
                      padding: EdgeInsets.zero,
                      child: SwitchListTile(
                        contentPadding: const EdgeInsets.all(16),
                        secondary: CircleAvatar(
                          backgroundColor:
                              const Color(0xFF2E7D32).withOpacity(0.12),
                          child: const Icon(Icons.emoji_events_rounded,
                              color: Color(0xFF2E7D32)),
                        ),
                        title: const Text(
                          'Match Results & Summaries',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: const Text(
                          'Receive notifications when matches you played in conclude.',
                        ),
                        value: _preferences.matchNotifications,
                        onChanged: (val) => _updatePreference(match: val),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Match Reminders Card
                    AppCard(
                      padding: EdgeInsets.zero,
                      child: SwitchListTile(
                        contentPadding: const EdgeInsets.all(16),
                        secondary: CircleAvatar(
                          backgroundColor:
                              const Color(0xFFED6C02).withOpacity(0.12),
                          child: const Icon(Icons.alarm_rounded,
                              color: Color(0xFFED6C02)),
                        ),
                        title: const Text(
                          'Match Reminders',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: const Text(
                          'Reminders for scheduled and live match sessions.',
                        ),
                        value: _preferences.matchReminders,
                        onChanged: (val) => _updatePreference(reminders: val),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Player Activity Card
                    AppCard(
                      padding: EdgeInsets.zero,
                      child: SwitchListTile(
                        contentPadding: const EdgeInsets.all(16),
                        secondary: CircleAvatar(
                          backgroundColor:
                              const Color(0xFF9C27B0).withOpacity(0.12),
                          child: const Icon(Icons.military_tech_rounded,
                              color: Color(0xFF9C27B0)),
                        ),
                        title: const Text(
                          'Milestones & Career Updates',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: const Text(
                          'Personal cricket milestones, 50s, 5-wicket hauls, and badges.',
                        ),
                        value: _preferences.playerActivityNotifications,
                        onChanged: (val) => _updatePreference(activity: val),
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Informational note
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.security_rounded,
                              color: AppColors.textSecondary, size: 20),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Device tokens are secured with Supabase RLS and are never shared with external services.',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }
}

