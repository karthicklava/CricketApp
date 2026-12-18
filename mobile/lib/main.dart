import 'presentation/profile/privacy_policy_screen.dart';
import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cricket_scoring_engine/cricket_scoring_engine.dart';
import 'core/theme.dart';
import 'core/config/feature_flags.dart';
import 'core/config/env_config.dart';
import 'core/navigation/match_destination.dart';
import 'core/services/launcher_icon_service.dart';
import 'data/cloud/repositories/cloud_identity_repository.dart';
import 'data/local/database.dart';
import 'data/local/scoring_store_scope.dart';
import 'core/auth/auth_repository.dart';
import 'core/auth/firebase_role_claim_service.dart';
import 'core/utils/phone_number_util.dart';
import 'data/repositories/team_repository.dart';
import 'data/repositories/match_repository.dart';
import 'data/repositories/completed_scorecard_repository.dart';
import 'presentation/home/home_dashboard_state.dart';
import 'presentation/home/home_dashboard_notifier.dart';
import 'presentation/scoring/scoring_screen.dart';
import 'presentation/scoring/widgets/match_result_view.dart';
import 'presentation/scorecard/scorecard_screen.dart';
import 'presentation/teams/create_team_screen.dart';
import 'presentation/teams/teams_list_screen.dart';
import 'presentation/teams/team_details_screen.dart';
import 'presentation/teams/add_players_screen.dart';
import 'presentation/teams/widgets/team_card.dart';
import 'presentation/matches/match_setup_wizard.dart';
import 'presentation/matches/widgets/draft_match_card.dart';
import 'presentation/common/widgets/draft_delete_dialog.dart';
import 'core/utils/match_datetime_formatter.dart';
import 'presentation/demo/demo_scoring_screen.dart';
import 'presentation/matches/completed_match_details_screen.dart';
import 'presentation/matches/pdf_preview_screen.dart';
import 'presentation/matches/live_match_recovery_screen.dart';
import 'presentation/profile/personalization_screen.dart';
import 'presentation/profile/profile_screen.dart';
import 'presentation/profile/launcher_icon_screen.dart';
import 'presentation/profile/profile_notifier.dart';
import 'presentation/notifications/notifications_screen.dart';
import 'presentation/profile/notification_preferences_screen.dart';
import 'presentation/common/widgets/notification_badge_icon.dart';
import 'core/services/push_notification_service.dart';
import 'data/cloud/repositories/notification_repository.dart';
import 'presentation/common/widgets/cricket_badge_widget.dart';
import 'presentation/common/widgets/brand_logo.dart';
import 'presentation/common/widgets/live_match_header.dart';
import 'presentation/common/widgets/sports_ui.dart';
import 'presentation/splash/turf_score_splash_screen.dart';

import 'core/auth/auth_state.dart';
import 'core/auth/auth_notifier.dart';
import 'core/services/supabase_service.dart';
import 'core/services/analytics_service.dart';
import 'core/services/crashlytics_service.dart';
import 'presentation/auth/phone_login_screen.dart';
import 'presentation/auth/otp_verification_screen.dart';
import 'presentation/auth/profile_setup_screen.dart';
import 'presentation/profile/my_statistics_screen.dart';
import 'data/stats/player_stats_calculator.dart';
import 'data/sync/guest_backup_service.dart';
import 'data/sync/cloud_restore_service.dart';

// Global Providers
final scoringStoreScopeProvider = Provider<ScoringStoreScope?>((ref) => null);

final Provider<AppDatabase> databaseProvider = Provider<AppDatabase>((ref) {
  final stores = ref.watch(scoringStoreScopeProvider);
  if (stores == null) {
    final db = AppDatabase();
    ref.onDispose(db.close);
    return db;
  }
  final scope = ref.watch(authNotifierProvider.select((state) {
    final uid = state.user?.id;
    if (state.isAuthenticated && uid != null)
      return ScoringStoreScope.account(uid);
    return state.isGuest ? stores.activeGuest : 'inactive';
  }));
  return stores.databaseFor(scope);
});
final sharedPrefsProvider =
    Provider<SharedPreferences>((ref) => throw UnimplementedError());

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  debugPrint('[TurfScore][APP_START] Application process started.');
  final prefs = await SharedPreferences.getInstance();

  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('[TurfScore:Main] Firebase initialization warning: $e');
  }

  await CrashlyticsService.initialize();
  unawaited(AnalyticsService.initialize());

  User? firebaseUser;
  try {
    firebaseUser = FirebaseAuth.instance.currentUser;
    if (firebaseUser != null) {
      await FirebaseRoleClaimService(
        readIdToken: (forceRefresh) => firebaseUser!.getIdToken(forceRefresh),
      ).ensureAuthenticatedRole();
    }
  } catch (e) {
    // Keep guest/offline scoring available, but do not query cloud data with an
    // anonymous-role Firebase token. AuthRepository retries after sign-in.
    debugPrint(
        '[TurfScore:Main] Firebase role setup unavailable: ${e.runtimeType}');
  }

  // Asynchronously initialize Supabase client
  await SupabaseService.initialize();

  // Asynchronously initialize Push Notification Service
  try {
    final pushService = PushNotificationService(
      repo: NotificationRepository(),
      preferences: prefs,
    );
    await pushService.initialize();
  } catch (e) {
    debugPrint('[TurfScore:Main] Push notification initialization warning: $e');
  }

  final hadAuthenticatedSession =
      prefs.getString(AuthRepository.keyUserMode) == 'authenticated';
  final samePhone = hadAuthenticatedSession &&
      PhoneNumberUtil.areEqual(
        firebaseUser?.phoneNumber,
        prefs.getString(AuthRepository.keyUserPhone),
      );
  final stores = await ScoringStoreScope.initialize(
    prefs,
    cachedOwner: prefs.getString(AuthRepository.keyUserDisplayNameOwner),
    hadAuthenticatedSession: hadAuthenticatedSession,
    verifiedLegacyOwner: samePhone ? firebaseUser?.uid : null,
    namespace: Uri.parse(EnvConfig.supabaseUrl).authority,
  );

  runApp(
    ProviderScope(
      overrides: [
        sharedPrefsProvider.overrideWithValue(prefs),
        scoringStoreScopeProvider.overrideWithValue(stores),
      ],
      child: const CricketApp(),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    LauncherIconService(prefs).normalizePersistedState();
  });
}

class RouterNotifier extends ChangeNotifier {
  final Ref _ref;

  RouterNotifier(this._ref) {
    _ref.listen<AuthState>(
      authNotifierProvider,
      (_, __) => notifyListeners(),
    );
    _ref.listen<FeatureFlags>(
      featureFlagsProvider,
      (_, __) => notifyListeners(),
    );
  }
}

final routerListenableProvider = Provider((ref) => RouterNotifier(ref));

class CricketApp extends ConsumerWidget {
  const CricketApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'TurfScore',
      theme: AppTheme.lightTheme,
      routerConfig: router,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => TurfScoreStartupGate(
        child: child ?? const SizedBox.shrink(),
      ),
    );
  }
}

// Navigation Key setup
final _rootNavigatorKey = GlobalKey<NavigatorState>();
final _shellNavigatorKey = GlobalKey<NavigatorState>();

final routerProvider = Provider<GoRouter>((ref) {
  final listenable = ref.watch(routerListenableProvider);

  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: '/',
    refreshListenable: listenable,
    redirect: (context, state) {
      final authState = ref.read(authNotifierProvider);
      final currentLoc = state.uri.toString();
      final isAuthPage = currentLoc == '/welcome' ||
          currentLoc.startsWith('/auth/phone') ||
          currentLoc.startsWith('/auth/otp') ||
          currentLoc.startsWith('/auth/profile-setup');

      // While initializing, avoid pushing to /welcome to prevent login flash
      if (authState.mode == AuthMode.initializing) {
        return null;
      }

      if (authState.mode == AuthMode.unauthenticated && !isAuthPage) {
        return '/welcome';
      }
      if (authState.isAuthenticated) {
        final requiresSetup = authState.user?.requiresProfileSetup;
        if (requiresSetup == true && currentLoc != '/auth/profile-setup') {
          return '/auth/profile-setup';
        }
        if (requiresSetup == false && isAuthPage) return '/';
      }
      if (authState.mode != AuthMode.unauthenticated &&
          currentLoc == '/welcome') {
        return '/';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/welcome',
        builder: (context, state) => const WelcomeScreen(),
      ),
      GoRoute(
        path: '/auth/phone',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const PhoneLoginScreen(),
      ),
      GoRoute(
        path: '/auth/otp',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const OtpVerificationScreen(),
      ),
      GoRoute(
        path: '/auth/profile-setup',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const ProfileSetupScreen(),
      ),
      GoRoute(
        path: '/demo-scoring',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const DemoScoringScreen(),
      ),
      ShellRoute(
        navigatorKey: _shellNavigatorKey,
        builder: (context, state, child) => MainScaffold(child: child),
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const HomeScreen(),
          ),
          GoRoute(
            path: '/matches',
            builder: (context, state) => const MatchesScreen(),
          ),
          GoRoute(
            path: '/score',
            builder: (context, state) => const ScoreTabScreen(),
          ),
          GoRoute(
            path: '/teams',
            builder: (context, state) => const TeamsListScreen(),
          ),
          GoRoute(
            path: '/profile',
            builder: (context, state) => const ProfileScreen(),
          ),
        ],
      ),
      GoRoute(
        path: '/teams/create',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final id = state.uri.queryParameters['id'];
          return CreateTeamScreen(initialTeamId: id);
        },
      ),
      GoRoute(
        path: '/teams/details',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) =>
            TeamDetailsScreen(team: state.extra as TeamsTableData),
      ),
      GoRoute(
        path: '/teams/add-players/:teamId',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => AddPlayersScreen(
          teamId: state.pathParameters['teamId']!,
          returnToMatchSetup:
              state.uri.queryParameters['returnToMatchSetup'] == 'true',
        ),
      ),
      GoRoute(
        path: '/matches/create',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final preselectId = state.uri.queryParameters['preselectTeamId'];
          final draftId = state.uri.queryParameters['draftId'];
          return MatchSetupWizard(
            preselectTeamId: preselectId,
            draftId: draftId,
          );
        },
      ),
      GoRoute(
        path: '/matches/:matchId/scoring',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final matchId = state.pathParameters['matchId']!;
          final matchState = state.extra as MatchState?;
          if (matchState != null) {
            if (_isTerminalMatch(matchState)) {
              return _terminalMatchScreen(matchState);
            }
            final validation =
                MatchDestinationResolver.validateLiveState(matchState);
            if (validation != null) {
              return LiveMatchRecoveryScreen(
                  matchId: matchId, reason: validation);
            }
            return LiveScoringScreen(
                initialMatchState: matchState, deviceId: 'device_123');
          }
          return FutureBuilder<MatchState?>(
            future: ref.read(matchRepositoryProvider).getMatchState(matchId),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Scaffold(
                    body: Center(child: CircularProgressIndicator()));
              }
              if (snapshot.hasError || snapshot.data == null) {
                return LiveMatchRecoveryScreen(
                  matchId: matchId,
                  reason: snapshot.hasError
                      ? snapshot.error.toString()
                      : 'The saved match state could not be found.',
                );
              }
              if (_isTerminalMatch(snapshot.data!)) {
                return _terminalMatchScreen(snapshot.data!);
              }
              final validation = MatchDestinationResolver.validateLiveState(
                snapshot.data,
              );
              if (validation != null) {
                return LiveMatchRecoveryScreen(
                  matchId: matchId,
                  reason: validation,
                );
              }
              return LiveScoringScreen(
                  initialMatchState: snapshot.data!, deviceId: 'device_123');
            },
          );
        },
      ),
      GoRoute(
        path: '/matches/:matchId/live-scorecard',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final matchId = state.pathParameters['matchId']!;
          return FutureBuilder<MatchState?>(
            future: ref.read(matchRepositoryProvider).getMatchState(matchId),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Scaffold(
                    body: Center(child: CircularProgressIndicator()));
              }
              final matchState = snapshot.data;
              if (snapshot.hasError || matchState == null) {
                return const Scaffold(
                    body:
                        Center(child: Text('Couldn’t load this live score.')));
              }
              return ScorecardScreen(
                engine: CricketScoringEngine(matchState),
                onRefreshLive: () async {
                  await refreshAuthenticatedCloudData(ref.container);
                  return ref
                      .read(matchRepositoryProvider)
                      .getMatchState(matchId);
                },
              );
            },
          );
        },
      ),
      GoRoute(
        path: '/scoring',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final matchState = state.extra as MatchState?;
          if (matchState != null) {
            return LiveScoringScreen(
              initialMatchState: matchState,
              deviceId: 'device_123',
            );
          }
          return FutureBuilder<MatchesTableData?>(
            future: ref.read(matchRepositoryProvider).getActiveMatch(),
            builder: (context, snapshot) {
              final active = snapshot.data;
              if (active == null) {
                return const Scaffold(
                    body: Center(child: Text('No active match found.')));
              }
              return FutureBuilder<MatchState?>(
                future:
                    ref.read(matchRepositoryProvider).getMatchState(active.id),
                builder: (context, snap2) {
                  if (!snap2.hasData) {
                    return const Scaffold(
                        body: Center(child: CircularProgressIndicator()));
                  }
                  if (_isTerminalMatch(snap2.data!)) {
                    return _terminalMatchScreen(snap2.data!);
                  }
                  return LiveScoringScreen(
                      initialMatchState: snap2.data!, deviceId: 'device_123');
                },
              );
            },
          );
        },
      ),
      GoRoute(
        path: '/scorecard',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final engine = state.extra as CricketScoringEngine;
          return ScorecardScreen(engine: engine);
        },
      ),
      GoRoute(
        path: '/matches/history/:matchId',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final matchId = state.pathParameters['matchId']!;
          final repository = CompletedScorecardRepository(
            ref.read(matchRepositoryProvider),
          );
          return FutureBuilder<CompletedMatchScorecard>(
            future: repository.loadCompletedScorecard(matchId),
            builder: (context, snapshot) {
              if (!snapshot.hasData) {
                return const Scaffold(
                    body: Center(child: CircularProgressIndicator()));
              }
              return CompletedMatchDetailsScreen(
                matchState: snapshot.data!.matchState,
              );
            },
          );
        },
      ),
      GoRoute(
        path: '/matches/history/:matchId/pdf',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          final matchId = state.pathParameters['matchId']!;
          final repository = CompletedScorecardRepository(
            ref.read(matchRepositoryProvider),
          );
          return FutureBuilder<CompletedMatchScorecard>(
            future: repository.loadCompletedScorecard(matchId),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Scaffold(
                  appBar: AppBar(title: const Text('PDF Scorecard')),
                  body: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        snapshot.error.toString(),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }
              return PdfPreviewScreen(
                matchState: snapshot.data!.matchState,
              );
            },
          );
        },
      ),
      GoRoute(
        path: '/profile/personalize',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const PersonalizationScreen(),
      ),
      GoRoute(
        path: '/profile/launcher-icon',
        parentNavigatorKey: _rootNavigatorKey,
        redirect: (context, state) {
          final enabled =
              ref.read(featureFlagsProvider).enableLauncherIconPreview;
          if (!enabled) {
            return '/profile';
          }
          return null;
        },
        builder: (context, state) => const LauncherIconScreen(),
      ),
      GoRoute(
        path: '/profile/stats',
        redirect: (context, state) =>
            ref.read(authNotifierProvider).isGuest ? '/auth/phone' : null,
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) {
          AnalyticsService.logMyStatisticsViewed();
          final stats = state.extra as PlayerCareerStats?;
          return MyStatisticsScreen(
            stats: stats,
          );
        },
      ),
      GoRoute(
        path: '/notifications',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: '/profile/notifications/preferences',
        parentNavigatorKey: _rootNavigatorKey,
        builder: (context, state) => const NotificationPreferencesScreen(),
      ),
    ],
  );
});

bool _isTerminalMatch(MatchState state) =>
    MatchDestinationResolver.isReadOnlyStatus(state.status);

Widget _terminalMatchScreen(MatchState state) {
  if (state.status == MatchStatus.completed) {
    final engine = CricketScoringEngine(state);
    return MatchResultView(matchState: state, engine: engine);
  }
  return CompletedMatchDetailsScreen(matchState: state);
}

class MainScaffold extends ConsumerStatefulWidget {
  final Widget child;
  const MainScaffold({super.key, required this.child});

  @override
  ConsumerState<MainScaffold> createState() => _MainScaffoldState();
}

class _MainScaffoldState extends ConsumerState<MainScaffold>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkAndStartSync();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAndStartSync();
  }

  bool _syncingAccount = false;
  bool _accountSyncRequested = false;

  Future<void> _checkAndStartSync() async {
    if (!mounted) return;
    _accountSyncRequested = true;
    if (_syncingAccount) return;
    _syncingAccount = true;
    try {
      while (mounted && _accountSyncRequested) {
        _accountSyncRequested = false;
        await _syncAccount();
      }
    } finally {
      _syncingAccount = false;
    }
  }

  Future<void> _syncAccount() async {
    final authState = ref.read(authNotifierProvider);
    if (authState.mode == AuthMode.authenticated &&
        authState.user != null &&
        authState.user?.requiresProfileSetup != true) {
      final user = authState.user!;
      final uid = user.id ?? '';
      final phone = user.phoneNumber ?? '';
      if (uid.isNotEmpty) {
        if (!SupabaseService.isInitialized) return;
        if (!await ref.read(authNotifierProvider.notifier).verifyActiveAccount(uid)) return;
        if (!mounted || ref.read(authNotifierProvider).user?.id != uid) return;
        String? profileId = await SupabaseService.resolveCurrentProfileId();
        if (!mounted || ref.read(authNotifierProvider).user?.id != uid) return;
        final identityRepository = CloudIdentityRepository();
        final profileName = AuthUser.usableDisplayName(user.displayName);
        final canonicalExists = profileId == null
            ? false
            : await identityRepository.hasCanonicalPlayer(profileId);
        if (!mounted || ref.read(authNotifierProvider).user?.id != uid) return;
        if (profileName != null &&
            (profileId == null || canonicalExists == false)) {
          try {
            final identity = await identityRepository.syncUserIdentity(
              firebaseUid: uid,
              rawPhone: phone,
              displayName: profileName,
            );
            if (identity != null &&
                identity.profileId.isNotEmpty &&
                !identity.hasConflict) {
              profileId = identity.profileId;
            }
          } catch (error) {
            debugPrint(
                '[TurfScore:Main] Profile bootstrap unavailable: $error');
          }
        }
        if (!mounted || ref.read(authNotifierProvider).user?.id != uid) return;
        final prefs = ref.read(sharedPrefsProvider);
        final skippedKey = 'cloud_restore_skipped_$uid';
        final previousSkipped = prefs.getInt(skippedKey) ?? 0;
        ref.read(matchesAwaitingCloudReconciliationProvider.notifier).state =
            previousSkipped;
        if (profileId == null || profileId.isEmpty) return;

        bool isCurrentAccount() {
          if (!mounted) return false;
          final current = ref.read(authNotifierProvider);
          return current.isAuthenticated && current.user?.id == uid;
        }

        if (ref.read(authNotifierProvider.notifier).takeGuestBackupConflict(uid)) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
            duration: Duration(seconds: 9),
            content: Text(
              'Guest backup skipped. These records are linked to another account. '
              'They remain on this device. Sign in with the original account to back them up.',
            ),
          ));
        }
        final stores = ref.read(scoringStoreScopeProvider);
        final legacyKey = 'guest_backup_requested_$uid';
        final pending = stores?.pendingBackups(uid) ?? {
          if (prefs.getBool(legacyKey) == true) legacyKey: ScoringStoreScope.guest,
        };
        for (final entry in pending.entries) {
          if (!isCurrentAccount()) return;
          final guestBackupKey = entry.key;
          final backupService = ref.read(guestBackupServiceProvider(entry.value));
          final completed = await backupService.startGuestBackup(uid,
              verifiedUserPhone: phone, resolvedProfileId: profileId);
          if (completed) await prefs.remove(guestBackupKey);
          if (completed &&
              backupService.lastExcludedPrivateDataCount > 0 &&
              mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
              content: Text(
                'Some records have privacy restrictions and remain on this device.',
              ),
            ));
          }
        }
        if (!isCurrentAccount()) return;

        try {
          await ref
              .read(syncManagerProvider)
              .triggerSync(reason: 'account_refresh');
        } catch (error) {
          debugPrint('[TurfScore:Main] Queue processing unavailable: $error');
        }
        if (!isCurrentAccount()) return;
        try {
          final reconciled = await SupabaseService.client
              ?.rpc('reconcile_my_historical_players_rpc');
          if (!isCurrentAccount()) return;
          if (reconciled is Map &&
              reconciled['historical_player_ids'] is List) {
            final historicalIds =
                List<String>.from(reconciled['historical_player_ids'] as List);
            final canonicalId = reconciled['canonical_player_id'] as String?;
            await prefs.setStringList(historicalPlayerIdsPreferenceKey(uid),
                [if (canonicalId != null) canonicalId, ...historicalIds]);
            debugPrint('[TurfScore:Main] Historical player links accepted='
                '${historicalIds.length} unresolved=${reconciled['unresolved_count'] ?? 0}');
            if (isCurrentAccount()) ref.invalidate(playerCareerStatsProvider);
          }
        } catch (error) {
          // Keep the last server-confirmed identities for offline scoring.
          debugPrint(
              '[TurfScore:Main] Historical player refresh unavailable: ${error.runtimeType}');
        }
        if (!isCurrentAccount()) return;
        final result =
            await ref.read(cloudRestoreServiceProvider).restoreUserData(
                  profileId,
                  isCurrentAccount: isCurrentAccount,
                );
        if (!isCurrentAccount()) return;
        if (result.isSuccess || result.isPartial) {
          final skipped = result.skippedMatches.length;
          ref.read(matchesAwaitingCloudReconciliationProvider.notifier).state =
              skipped;
          ref.invalidate(playerCareerStatsProvider);
          await prefs.setInt(skippedKey, skipped);
          if (result.isPartial && mounted && previousSkipped != skipped) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
              content: Text('Available data restored. $skipped '
                  '${skipped == 1 ? 'match is' : 'matches are'} still awaiting cloud reconciliation.'),
            ));
          }
        } else {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
            content: const Text('Cloud restore could not finish.'),
            action:
                SnackBarAction(label: 'Retry', onPressed: _checkAndStartSync),
          ));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AuthState>(authNotifierProvider, (previous, next) {
      if (previous?.user?.id != next.user?.id ||
          next.mode != AuthMode.authenticated) {
        ref.read(matchesAwaitingCloudReconciliationProvider.notifier).state = 0;
      }
      if (next.mode == AuthMode.authenticated && next.user != null) {
        _checkAndStartSync();
      }
    });

    final location = GoRouterState.of(context).uri.toString();

    int getIndex() {
      if (location == '/') return 0;
      if (location.startsWith('/matches')) return 1;
      if (location.startsWith('/score')) return 2;
      if (location.startsWith('/teams')) return 3;
      if (location.startsWith('/profile')) return 4;
      return 0;
    }

    return Scaffold(
      body: widget.child,
      bottomNavigationBar: PremiumBottomNavigation(
        selectedIndex: getIndex(),
        onDestinationSelected: (index) {
          switch (index) {
            case 0:
              context.go('/');
              break;
            case 1:
              context.go('/matches');
              break;
            case 2:
              context.go('/score');
              break;
            case 3:
              context.go('/teams');
              break;
            case 4:
              context.go('/profile');
              break;
          }
        },
      ),
    );
  }
}

// --- Welcome Screen ---

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28.0),
          child: Center(child: SingleChildScrollView(child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const BrandLogo(size: 96),
              const SizedBox(height: 32),
              const Text(
                'Every Match.\nYour Cricket Story.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Score your turf matches, track your journey, and keep your cricket history with you.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 48),
              PrimaryButton(
                label: 'Continue with Mobile Number',
                icon: Icons.phone_android_rounded,
                onPressed: () {
                  AnalyticsService.logMobileLoginSelected();
                  ref.read(authNotifierProvider.notifier).clearError();
                  context.push('/auth/phone');
                },
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: () async {
                  AnalyticsService.logGuestContinueSelected();
                  await ref
                      .read(authNotifierProvider.notifier)
                      .continueAsGuest();
                  AnalyticsService.logGuestSessionStarted();
                  if (context.mounted) context.go('/');
                },
                icon: const Icon(Icons.person_outline),
                label: const Text('Continue as Guest'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const WelcomeLegalNotice(),
            ],
          ))),
        ),
      ),
    );
  }
}

// --- Reactive Home Screen Dashboard ---

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final homeState = ref.watch(homeDashboardStateProvider);

    // 1. Loading State: Do NOT prematurely display 0-team empty state
    if (homeState.isLoading) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    final profile = ref.watch(profileNotifierProvider);
    Color primaryColor = const Color(0xFF0D6EFD);
    try {
      primaryColor =
          Color(int.parse(profile.primaryColorHex.replaceFirst('#', '0xFF')));
    } catch (_) {}

    // 2. Stage 1: No Teams (0 teams in SQLite)
    if (homeState.stage == HomeStage.noTeams) {
      return Scaffold(
        appBar: AppBar(
          title: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              BrandLogo(size: 34),
              SizedBox(width: 10),
              Text('TurfScore'),
            ],
          ),
          actions: [
            const NotificationBadgeIcon(),
            IconButton(
              icon: CricketBadgeWidget(
                jerseyNumber: profile.jerseyNumberDisplay,
                style: profile.iconStyle,
                primaryColor: primaryColor,
                size: 32,
              ),
              tooltip: 'Profile & Settings',
              onPressed: () => context.push('/profile'),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const BrandLogo(size: 80),
                const SizedBox(height: 24),
                const Text(
                  'Create Your First Team',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Add players and set up your team to begin scoring turf cricket matches.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 36),
                PrimaryButton(
                  label: 'Create Your First Team',
                  icon: Icons.add_circle_outline_rounded,
                  onPressed: () => context.push('/teams/create'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandLogo(size: 34),
            SizedBox(width: 10),
            Text('TurfScore'),
          ],
        ),
        actions: [
          const NotificationBadgeIcon(),
          IconButton(
            icon: CricketBadgeWidget(
              jerseyNumber: profile.jerseyNumberDisplay,
              style: profile.iconStyle,
              primaryColor: primaryColor,
              size: 32,
            ),
            tooltip: 'Profile & Settings',
            onPressed: () => context.push('/profile'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          // Active Match / Resume Banner if present
          if (homeState.activeMatch != null) ...[
            AppCard(
              color: AppColors.primary,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FutureBuilder<MatchState?>(
                    future: ref
                        .read(matchRepositoryProvider)
                        .getMatchState(homeState.activeMatch!.id),
                    builder: (context, snapshot) {
                      final matchState = snapshot.data;
                      if (matchState == null || matchState.innings.isEmpty) {
                        return const Text('Match ready to resume',
                            style: TextStyle(color: Colors.white70));
                      }
                      final issue = MatchDestinationResolver.validateLiveState(
                          matchState);
                      if (issue != null) {
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          textColor: Colors.white,
                          iconColor: Colors.white,
                          title: const Text('Live match needs review'),
                          subtitle: Text(issue),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => context.push(
                            MatchDestinationResolver.routeFor(
                              matchId: homeState.activeMatch!.id,
                              status: homeState.activeMatch!.status,
                            ),
                          ),
                        );
                      }
                      return LiveMatchSummaryCard.fromMatchState(
                        matchState,
                        variant: LiveMatchCardVariant.homeFeatured,
                        darkSurface: true,
                        onResume: () => context.push(
                          MatchDestinationResolver.routeFor(
                            matchId: homeState.activeMatch!.id,
                            status: homeState.activeMatch!.status,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // Stage 2: Exactly 1 Team Created
          if (homeState.stage == HomeStage.oneTeam) ...[
            Card(
              color: AppColors.primary,
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Your first team is ready!',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Create one more team to set up your first match.',
                      style: TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: AppCtaStyle.height,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: AppColors.primary),
                        icon: const Icon(Icons.group_add),
                        label: const Text('CREATE SECOND TEAM',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: () => context.push('/teams/create'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Display Created Team Card
            if (homeState.teams.isNotEmpty) ...[
              _buildSectionHeader(
                title: 'My Teams',
                count: homeState.teams.length,
                showViewAll: homeState.teams.length > 3,
                onViewAll: () => context.go('/teams'),
              ),
              const SizedBox(height: 10),
              _buildTeamCard(homeState.teams.first),
              const SizedBox(height: 16),
            ],

            // Restricted Match Creation Warning
            Card(
              color: Colors.orange.shade50,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  children: const [
                    Icon(Icons.info_outline, color: Colors.orange),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'You need at least two teams to create a match.',
                        style: TextStyle(
                            color: Colors.orange,
                            fontWeight: FontWeight.bold,
                            fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          // Stage 3 & Match Ready Dashboard
          if (homeState.stage == HomeStage.readyForMatch ||
              homeState.stage == HomeStage.matchInProgress) ...[
            if (homeState.activeMatch == null)
              Row(
                children: [
                  Expanded(
                    child: _buildActionCard(
                      context,
                      title: 'Create Match',
                      icon: Icons.stadium_rounded,
                      featured: true,
                      onTap: () => context.push('/matches/create'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildActionCard(
                      context,
                      title: 'Create Team',
                      icon: Icons.groups_3_rounded,
                      onTap: () => context.push('/teams/create'),
                    ),
                  ),
                ],
              )
            else
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'New match creation is unavailable while this match is live.',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const SizedBox(height: 24),

            // Teams Overview
            _buildSectionHeader(
              title: 'My Teams',
              count: homeState.teams.length,
              showViewAll: homeState.teams.length > 3,
              onViewAll: () => context.go('/teams'),
            ),
            const SizedBox(height: 10),
            ...homeState.teams.take(3).map((team) => _buildTeamCard(team)),
            const SizedBox(height: 24),
          ],

          // Draft Matches Section
          if (homeState.activeMatch == null && homeState.drafts.isNotEmpty) ...[
            _buildSectionHeader(
              title: 'Draft Matches',
              count: homeState.drafts.length,
              showViewAll: homeState.drafts.length > 2,
              onViewAll: () => context.go('/matches'),
            ),
            const SizedBox(height: 10),
            ...homeState.drafts.take(2).map((m) => DraftMatchCard(
                  key: ValueKey('home-draft-card-${m.id}'),
                  match: m,
                  onResume: () =>
                      context.push('/matches/create?draftId=${m.id}'),
                  onDelete: () async {
                    try {
                      await ref
                          .read(matchRepositoryProvider)
                          .deleteDraftMatch(m.id);
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Draft deleted'),
                            duration: Duration(seconds: 2),
                          ),
                        );
                      }
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Failed to delete draft: $e')),
                        );
                      }
                    }
                  },
                )),
            const SizedBox(height: 24),
          ],

          // Recent Matches Section
          if (homeState.stage == HomeStage.readyForMatch ||
              homeState.stage == HomeStage.matchInProgress) ...[
            Builder(
              builder: (context) {
                final sortedRecent =
                    List<MatchesTableData>.from(homeState.recentMatches)
                      ..sort((a, b) {
                        final timeA = a.endedAt ?? a.startedAt ?? a.createdAt;
                        final timeB = b.endedAt ?? b.startedAt ?? b.createdAt;
                        return timeB.compareTo(timeA);
                      });
                final hasMoreThan3 = sortedRecent.length > 3;
                final displayMatches = sortedRecent.take(3).toList();

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildSectionHeader(
                      title: 'Recent Matches',
                      showViewAll: hasMoreThan3,
                      onViewAll: () => context.go('/matches'),
                    ),
                    const SizedBox(height: 10),
                    if (sortedRecent.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            vertical: 24, horizontal: 16),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFE5E7EB)),
                        ),
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: AppColors.primary.withOpacity(0.08),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.sports_cricket_rounded,
                                color: AppColors.primary,
                                size: 28,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'No matches yet',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF111827),
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Create your first match and start scoring.',
                              style: TextStyle(
                                fontSize: 13,
                                color: Color(0xFF6B7280),
                              ),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 14),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.primary,
                                side:
                                    const BorderSide(color: AppColors.primary),
                                shape: const StadiumBorder(),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 8),
                              ),
                              icon: const Icon(Icons.add_rounded, size: 18),
                              label: const Text(
                                'Create Match',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              onPressed: () => context.push('/matches/create'),
                            ),
                          ],
                        ),
                      )
                    else
                      ...displayMatches
                          .map((m) => _buildRecentMatchCard(context, m)),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
          ],
        ],
      ),
    );
  }

  Widget _buildTeamCard(TeamsTableData team) {
    return Consumer(
      builder: (context, ref, _) {
        final players =
            ref.watch(teamRosterStreamProvider(team.id)).valueOrNull ?? [];
        return TeamCard(
          team: team,
          players: players,
          onTap: () => context.push('/teams/details', extra: team),
          onAddPlayers: () => context.push('/teams/add-players/${team.id}'),
          onEditTeam: () => context.push('/teams/create?id=${team.id}'),
        );
      },
    );
  }

  Widget _buildActionCard(BuildContext context,
      {required String title,
      required IconData icon,
      required VoidCallback onTap,
      bool featured = false}) {
    final foreground = featured ? Colors.white : AppColors.textPrimary;
    return Semantics(
      button: true,
      label: title,
      excludeSemantics: true,
      onTap: onTap,
      child: AppCard(
        onTap: onTap,
        color: featured ? AppColors.heroInk : AppColors.surface,
        elevated: false,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: featured
                      ? Colors.white.withValues(alpha: .14)
                      : AppColors.primaryTint,
                  radius: 18,
                  child: Icon(icon,
                      color:
                          featured ? AppColors.heroAccent : AppColors.primary,
                      size: 21),
                ),
                const Spacer(),
                Icon(Icons.arrow_outward_rounded,
                    size: 17,
                    color: featured
                        ? AppColors.heroLabel
                        : AppColors.textSecondary),
              ],
            ),
            const SizedBox(height: 14),
            Text(title,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: foreground,
                      fontWeight: FontWeight.w800,
                    )),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader({
    required String title,
    int? count,
    required bool showViewAll,
    required VoidCallback onViewAll,
  }) {
    return Row(
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: Color(0xFF111827),
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF6B7280),
              ),
            ),
          ),
        ],
        const Spacer(),
        if (showViewAll)
          InkWell(
            onTap: onViewAll,
            borderRadius: BorderRadius.circular(6),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'View All',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                  SizedBox(width: 2),
                  Icon(
                    Icons.arrow_forward_rounded,
                    size: 14,
                    color: AppColors.primary,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRecentMatchCard(BuildContext context, MatchesTableData m) {
    final dateMillis = m.endedAt ?? m.startedAt ?? m.createdAt;
    final dateStr = MatchDateTimeFormatter.date(
      DateTime.fromMillisecondsSinceEpoch(dateMillis),
    );
    final destination = MatchDestinationResolver.resolveStatus(m.status);
    final isCompleted = destination == MatchDestination.completedScorecard;
    final statusLabel = m.status == 'completed'
        ? 'Completed'
        : m.status == 'noResult'
            ? 'No result'
            : m.resultType == 'teamForfeit'
                ? 'Forfeit'
                : m.status;

    final statusTone = isCompleted
        ? StatusBadgeTone.success
        : m.status == 'abandoned' || m.status == 'cancelled'
            ? StatusBadgeTone.danger
            : StatusBadgeTone.warning;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: ValueKey('recent-match-card-${m.id}'),
          onTap: () => context.push(
            MatchDestinationResolver.routeFor(
              matchId: m.id,
              status: m.status,
              readOnlyLive: m.currentScorerDeviceId ==
                  AppDatabase.participantReadOnlyScorerDeviceId,
            ),
          ),
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        m.matchName ?? 'Match ${m.id}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: Color(0xFF111827),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusBadge(
                      label: statusLabel,
                      tone: statusTone,
                    ),
                  ],
                ),
                if (m.resultText != null && m.resultText!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    m.resultText!,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  [
                    m.format.toUpperCase(),
                    if (m.totalOvers != null) '${m.totalOvers} overs',
                    dateStr,
                    if (m.venueName?.trim().isNotEmpty == true)
                      m.venueName!.trim(),
                  ].join(' • '),
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MatchesScreen extends ConsumerStatefulWidget {
  const MatchesScreen({super.key});

  @override
  ConsumerState<MatchesScreen> createState() => _MatchesScreenState();
}

class _MatchesScreenState extends ConsumerState<MatchesScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _selectedFilter = 'all';
  bool _sortNewestFirst = true;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshMatches() async {
    try {
      final result = await refreshAuthenticatedCloudData(
        ProviderScope.containerOf(ref.context, listen: false),
      );
      ref.invalidate(matchHistoryStreamProvider);
      if (result != null && !result.isSuccess && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Could not refresh cloud match history.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not refresh match history.')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final matchesAsync = ref.watch(matchHistoryStreamProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Match History'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh match history',
            onPressed: _refreshMatches,
          ),
          IconButton(
            icon: Icon(
                _sortNewestFirst ? Icons.south_rounded : Icons.north_rounded),
            tooltip:
                _sortNewestFirst ? 'Sort: Newest First' : 'Sort: Oldest First',
            onPressed: () =>
                setState(() => _sortNewestFirst = !_sortNewestFirst),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: matchesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => EmptyStateWidget(
          icon: Icons.error_outline_rounded,
          title: 'Couldn’t load matches',
          message: 'Try loading match history again.',
          actionLabel: 'Try again',
          onAction: () => ref.invalidate(matchHistoryStreamProvider),
        ),
        data: (data) {
          var matches = data.toList();

          // Filtering
          if (_selectedFilter == 'completed') {
            matches = matches.where((m) => m.status == 'completed').toList();
          } else if (_selectedFilter == 'draft') {
            matches = matches
                .where((m) =>
                    MatchDestinationResolver.resolveStatus(m.status) ==
                        MatchDestination.setup ||
                    MatchDestinationResolver.resolveStatus(m.status) ==
                        MatchDestination.liveScoring ||
                    MatchDestinationResolver.resolveStatus(m.status) ==
                        MatchDestination.inningsBreak)
                .toList();
          }

          // Search query
          final query = _searchController.text.trim().toLowerCase();
          if (query.isNotEmpty) {
            matches = matches.where((m) {
              final name = (m.matchName ?? '').toLowerCase();
              final venue = (m.venueName ?? '').toLowerCase();
              return name.contains(query) || venue.contains(query);
            }).toList();
          }

          // Sorting
          matches.sort((a, b) => _sortNewestFirst
              ? b.createdAt.compareTo(a.createdAt)
              : a.createdAt.compareTo(b.createdAt));

          return Column(
            children: [
              // Search & Filter Header
              Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  children: [
                    PremiumSearchBar(
                      controller: _searchController,
                      hintText: 'Search matches, teams, or venues',
                      onChanged: (val) => setState(() {}),
                      onClear: () {
                        _searchController.clear();
                        setState(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        children: [
                          for (final (value, label) in const [
                            ('all', 'All'),
                            ('completed', 'Completed'),
                            ('draft', 'Drafts / Active'),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              showCheckmark: false,
                              selected: _selectedFilter == value,
                              onSelected: (_) =>
                                  setState(() => _selectedFilter = value),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              Expanded(
                child: matches.isEmpty
                    ? EmptyStateWidget(
                        icon: Icons.calendar_month_rounded,
                        title: query.isEmpty && _selectedFilter == 'all'
                            ? 'No matches yet'
                            : 'No results',
                        message: query.isEmpty && _selectedFilter == 'all'
                            ? 'Create a match to start scoring.'
                            : 'Try another search or view all matches.',
                        actionLabel: query.isEmpty && _selectedFilter == 'all'
                            ? 'Create Match'
                            : 'Clear filters',
                        actionIcon: query.isEmpty && _selectedFilter == 'all'
                            ? Icons.add_rounded
                            : Icons.filter_alt_off_outlined,
                        onAction: () {
                          if (query.isEmpty && _selectedFilter == 'all') {
                            context.push('/matches/create');
                          } else {
                            _searchController.clear();
                            setState(() => _selectedFilter = 'all');
                          }
                        },
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        itemCount: matches.length,
                        itemBuilder: (ctx, idx) {
                          final m = matches[idx];
                          if (m.status == 'draft') {
                            return DraftMatchCard(
                              key: ValueKey('draft-list-card-${m.id}'),
                              match: m,
                              onResume: () => context
                                  .push('/matches/create?draftId=${m.id}'),
                              onDelete: () async {
                                try {
                                  await ref
                                      .read(matchRepositoryProvider)
                                      .deleteDraftMatch(m.id);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Draft deleted'),
                                        duration: Duration(seconds: 2),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content: Text(
                                              'Failed to delete draft: $e')),
                                    );
                                  }
                                }
                              },
                            );
                          }
                          final dateStr = MatchDateTimeFormatter.date(
                            DateTime.fromMillisecondsSinceEpoch(
                                m.endedAt ?? m.startedAt ?? m.scheduledAt),
                          );
                          final destination =
                              MatchDestinationResolver.resolveStatus(m.status);
                          final isLive =
                              destination == MatchDestination.liveScoring ||
                                  destination == MatchDestination.inningsBreak;
                          final isCompleted = destination ==
                              MatchDestination.completedScorecard;
                          final statusLabel = isLive
                              ? (destination == MatchDestination.inningsBreak
                                  ? 'Innings break'
                                  : 'Live')
                              : m.status == 'noResult'
                                  ? 'No result'
                                  : m.resultType == 'teamForfeit'
                                      ? 'Forfeit'
                                      : m.status;
                          final statusTone = isLive
                              ? StatusBadgeTone.live
                              : isCompleted
                                  ? StatusBadgeTone.success
                                  : m.status == 'abandoned' ||
                                          m.status == 'cancelled'
                                      ? StatusBadgeTone.danger
                                      : StatusBadgeTone.warning;

                          final route = MatchDestinationResolver.routeFor(
                            matchId: m.id,
                            status: m.status,
                            readOnlyLive: m.currentScorerDeviceId ==
                                AppDatabase.participantReadOnlyScorerDeviceId,
                          );
                          final isParticipantLive = m.currentScorerDeviceId ==
                              AppDatabase.participantReadOnlyScorerDeviceId;
                          return AppCard(
                            margin: const EdgeInsets.only(bottom: 10),
                            elevated: false,
                            onTap: () => context.push(route),
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        m.matchName ?? 'Match',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    StatusBadge(
                                        label: statusLabel, tone: statusTone),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                    [
                                      m.format.toUpperCase(),
                                      if (m.totalOvers != null)
                                        '${m.totalOvers} overs',
                                      dateStr,
                                      if (m.venueName?.trim().isNotEmpty ==
                                          true)
                                        m.venueName!.trim(),
                                    ].join(' • '),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: AppColors.textSecondary,
                                        )),
                                if (m.resultText?.trim().isNotEmpty == true ||
                                    m.endedManually)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(
                                        [
                                          m.resultText ?? 'Match ended',
                                          if (m.endReasonText
                                                  ?.trim()
                                                  .isNotEmpty ==
                                              true)
                                            m.endReasonText!,
                                        ].join(' — '),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w700)),
                                  ),
                                if (isLive) _ActiveMatchPreview(matchId: m.id),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        MatchDestinationResolver.actionLabel(
                                          m.status,
                                          readOnlyLive: isParticipantLive,
                                        ),
                                        style: const TextStyle(
                                            color: AppColors.primary,
                                            fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    const Icon(Icons.chevron_right_rounded,
                                        color: AppColors.primary),
                                  ],
                                ),
                              ],
                            ),
                          );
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

final _matchPreviewStateProvider =
    FutureProvider.autoDispose.family<MatchState?, String>(
  (ref, matchId) {
    ref.watch(activeMatchStreamProvider);
    return ref.watch(matchRepositoryProvider).getMatchState(matchId);
  },
);

class _ActiveMatchPreview extends ConsumerWidget {
  const _ActiveMatchPreview({required this.matchId});

  final String matchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(_matchPreviewStateProvider(matchId)).valueOrNull;
    if (live == null || live.innings.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LiveMatchSummaryCard.fromMatchState(
        live,
        variant: LiveMatchCardVariant.historyCompact,
        darkSurface: false,
      ),
    );
  }
}

class ScoreTabScreen extends ConsumerWidget {
  const ScoreTabScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeMatch = ref.watch(activeMatchStreamProvider);
    final active = activeMatch.valueOrNull;
    final matchState = active == null
        ? null
        : ref.watch(_matchPreviewStateProvider(active.id));
    final liveState = matchState?.valueOrNull;
    if (active != null && liveState != null) {
      return ScorecardScreen(
        engine: CricketScoringEngine(liveState),
        onResumeScoring: () => context.push(MatchDestinationResolver.routeFor(
          matchId: active.id,
          status: active.status,
        )),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Live Score')),
      body: activeMatch.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) =>
            const Center(child: Text('Couldn’t load live scoring.')),
        data: (active) {
          if (active != null) {
            return matchState?.isLoading == true
                ? const Center(child: CircularProgressIndicator())
                : const Center(child: Text('Couldn’t load this scorecard.'));
          }

          final drafts = ref.watch(draftMatchesStreamProvider).valueOrNull;
          final draft = drafts == null || drafts.isEmpty ? null : drafts.first;
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppCard(
                  color: AppColors.heroInk,
                  elevated: false,
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.scoreboard_outlined,
                          color: AppColors.heroAccent, size: 30),
                      const SizedBox(height: 14),
                      Text('No live match',
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                              )),
                      const SizedBox(height: 6),
                      Text(
                          draft?.matchName ??
                              'Set up a match to start ball-by-ball scoring.',
                          style: const TextStyle(color: AppColors.heroLabel)),
                      const SizedBox(height: 20),
                      PrimaryButton(
                        label: draft == null ? 'Create Match' : 'Resume draft',
                        icon: draft == null
                            ? Icons.add_rounded
                            : Icons.play_arrow_rounded,
                        onPressed: () => context.push(draft == null
                            ? '/matches/create'
                            : '/matches/create?draftId=${draft.id}'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                AppCard(
                  padding: EdgeInsets.zero,
                  elevated: false,
                  child: ListTile(
                    leading: const Icon(Icons.history_rounded,
                        color: AppColors.primary),
                    title: const Text('Match History'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => context.go('/matches'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
