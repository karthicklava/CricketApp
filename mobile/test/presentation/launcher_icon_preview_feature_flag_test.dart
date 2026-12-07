import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/config/feature_flags.dart';
import 'package:cricket_scorer/core/services/launcher_icon_service.dart';
import 'package:cricket_scorer/main.dart';
import 'package:cricket_scorer/presentation/profile/launcher_icon_screen.dart';
import 'package:cricket_scorer/presentation/profile/profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthService implements AuthService {
  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => null;

  @override
  Stream<AuthUser?> authStateChanges() => Stream.value(null);

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {}

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    return AuthUser.guest();
  }

  @override
  Future<void> signOut() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(LauncherIconService.channelName);
  const packageInfoChannel =
      MethodChannel('dev.fluttercommunity.plus/package_info');
  late SharedPreferences preferences;
  late AuthRepository authRepository;
  final methodCalls = <MethodCall>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      LauncherIconService.selectedJerseyNumberKey: 18,
    });
    preferences = await SharedPreferences.getInstance();
    authRepository =
        AuthRepository(preferences, authService: _FakeAuthService());
    methodCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      methodCalls.add(call);
      if (call.method == 'isSupported') return true;
      if (call.method == 'setLauncherIcon') return true;
      if (call.method == 'restoreDefaultIcon') return true;
      return null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(packageInfoChannel, (call) async {
      if (call.method == 'getAll') {
        return {
          'appName': 'TurfScore',
          'packageName': 'com.cric.turf_score',
          'version': '1.0.0',
          'buildNumber': '1',
          'buildSignature': '',
        };
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(packageInfoChannel, null);
  });

  group('Local Compile-Time Feature Flag Unit Tests', () {
    test('ENABLE_LAUNCHER_ICON_PREVIEW defaults to false in standard build',
        () {
      expect(FeatureFlags.defaultEnableLauncherIconPreview, isFalse);

      const flags = FeatureFlags();
      expect(flags.enableLauncherIconPreview, isFalse);
    });

    test('FeatureFlagsNotifier initializes with default and toggles reactively',
        () {
      final notifier = FeatureFlagsNotifier();
      expect(notifier.state.enableLauncherIconPreview, isFalse);

      notifier.setLauncherIconPreviewEnabled(true);
      expect(notifier.state.enableLauncherIconPreview, isTrue);

      notifier.reset();
      expect(notifier.state.enableLauncherIconPreview, isFalse);
    });

    test('FeatureFlags copyWith creates immutable copies correctly', () {
      const initial = FeatureFlags(enableLauncherIconPreview: false);
      final updated = initial.copyWith(enableLauncherIconPreview: true);

      expect(initial.enableLauncherIconPreview, isFalse);
      expect(updated.enableLauncherIconPreview, isTrue);
    });
  });

  group('Launcher Icon UI Visibility via Local Feature Flag', () {
    testWidgets(
        'ProfileScreen hides launcher icon tile when flag is disabled (default)',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
            featureFlagsProvider.overrideWith(
              (ref) => FeatureFlagsNotifier(
                const FeatureFlags(enableLauncherIconPreview: false),
              ),
            ),
            authNotifierProvider.overrideWith(
              (ref) => AuthNotifier(
                authRepository,
                const AuthState(mode: AuthMode.guest),
              ),
            ),
          ],
          child: const MaterialApp(
            home: ProfileScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Check that Launcher Icon card is NOT present
      expect(find.text('Launcher Icon'), findsNothing);
      expect(find.text('Put your jersey number on the app icon'), findsNothing);
      expect(find.text('TurfScore'), findsOneWidget);
      expect(find.text('Version 1.0.0 (1)'), findsOneWidget);
    });

    testWidgets(
        'ProfileScreen shows launcher icon tile when flag is enabled (--dart-define=ENABLE_LAUNCHER_ICON_PREVIEW=true)',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
            featureFlagsProvider.overrideWith(
              (ref) => FeatureFlagsNotifier(
                const FeatureFlags(enableLauncherIconPreview: true),
              ),
            ),
            authNotifierProvider.overrideWith(
              (ref) => AuthNotifier(
                authRepository,
                const AuthState(mode: AuthMode.guest),
              ),
            ),
          ],
          child: const MaterialApp(
            home: ProfileScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Check that Launcher Icon card IS present
      expect(find.text('Launcher Icon'), findsOneWidget);
      expect(
          find.text('Put your jersey number on the app icon'), findsOneWidget);
    });

    testWidgets(
        'Guest and Authenticated parity: both access feature when enabled',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // Authenticated user
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
            featureFlagsProvider.overrideWith(
              (ref) => FeatureFlagsNotifier(
                const FeatureFlags(enableLauncherIconPreview: true),
              ),
            ),
            authNotifierProvider.overrideWith(
              (ref) => AuthNotifier(
                authRepository,
                const AuthState(
                  mode: AuthMode.authenticated,
                  user: AuthUser(id: 'auth_123', mode: AuthMode.authenticated),
                ),
              ),
            ),
          ],
          child: const MaterialApp(
            home: ProfileScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.text('Launcher Icon'), findsOneWidget);
    });
  });

  group('Launcher Icon Route Guard', () {
    testWidgets(
        'Direct navigation to /profile/launcher-icon is blocked and redirected to /profile when flag is false',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(preferences),
          featureFlagsProvider.overrideWith(
            (ref) => FeatureFlagsNotifier(
              const FeatureFlags(enableLauncherIconPreview: false),
            ),
          ),
          authNotifierProvider.overrideWith(
            (ref) => AuthNotifier(
              authRepository,
              const AuthState(mode: AuthMode.guest),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final router = GoRouter(
        initialLocation: '/profile/launcher-icon',
        routes: [
          GoRoute(
            path: '/profile',
            builder: (context, state) =>
                const Scaffold(body: Text('Profile Screen Root')),
          ),
          GoRoute(
            path: '/profile/launcher-icon',
            redirect: (context, state) {
              final enabled = container
                  .read(featureFlagsProvider)
                  .enableLauncherIconPreview;
              if (!enabled) {
                return '/profile';
              }
              return null;
            },
            builder: (context, state) => const LauncherIconScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Should be redirected to /profile, not LauncherIconScreen
      expect(find.byType(LauncherIconScreen), findsNothing);
      expect(find.text('Profile Screen Root'), findsOneWidget);
    });

    testWidgets(
        'Direct navigation to /profile/launcher-icon succeeds when flag is true',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final container = ProviderContainer(
        overrides: [
          sharedPrefsProvider.overrideWithValue(preferences),
          featureFlagsProvider.overrideWith(
            (ref) => FeatureFlagsNotifier(
              const FeatureFlags(enableLauncherIconPreview: true),
            ),
          ),
          authNotifierProvider.overrideWith(
            (ref) => AuthNotifier(
              authRepository,
              const AuthState(mode: AuthMode.guest),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final router = GoRouter(
        initialLocation: '/profile/launcher-icon',
        routes: [
          GoRoute(
            path: '/profile',
            builder: (context, state) =>
                const Scaffold(body: Text('Profile Screen Root')),
          ),
          GoRoute(
            path: '/profile/launcher-icon',
            redirect: (context, state) {
              final enabled = container
                  .read(featureFlagsProvider)
                  .enableLauncherIconPreview;
              if (!enabled) {
                return '/profile';
              }
              return null;
            },
            builder: (context, state) => const LauncherIconScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
          ),
        ),
      );

      await tester.pumpAndSettle();

      // LauncherIconScreen must be rendered
      expect(find.byType(LauncherIconScreen), findsOneWidget);
      expect(find.text('Launcher Icon Preview'), findsOneWidget);
    });
  });

  group('Launcher Icon Preview Screen Rendering & Interactions', () {
    testWidgets('renders phone mockup, comparison card, presets and actions',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
          ],
          child: const MaterialApp(
            home: LauncherIconScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Mockup elements
      expect(find.text('9:41'), findsOneWidget);
      expect(find.text('HOME SCREEN PREVIEW'), findsOneWidget);
      expect(find.text('TurfScore'), findsOneWidget);

      // Comparison card
      expect(find.text('ACTIVE ON DEVICE'), findsOneWidget);
      expect(find.text('PREVIEWING'), findsOneWidget);

      // Preset chips
      expect(find.widgetWithText(ActionChip, 'Default Icon'), findsOneWidget);
      expect(find.text('#7'), findsOneWidget);
      expect(find.text('#10'), findsOneWidget);
      expect(find.text('#18'), findsOneWidget);
      expect(find.text('#45'), findsOneWidget);

      // Apply button
      expect(find.text('Apply Jersey #18 to Phone'), findsOneWidget);
      expect(find.text('Restore Default Icon'), findsOneWidget);
    });

    testWidgets('tapping preset chip updates preview reactively',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
          ],
          child: const MaterialApp(
            home: LauncherIconScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap preset #7
      await tester.tap(find.text('#7'));
      await tester.pumpAndSettle();

      // Preview should now show Jersey #7 and apply button should update
      expect(find.text('Jersey #7'), findsOneWidget);
      expect(find.text('Apply Jersey #7 to Phone'), findsOneWidget);

      // Tap 'Default Icon' preset
      await tester.tap(find.widgetWithText(ActionChip, 'Default Icon'));
      await tester.pumpAndSettle();

      // Preview should now show Default Icon
      expect(find.text('Apply Default Icon to Phone'), findsOneWidget);
    });

    testWidgets('stepper increments and decrements jersey number',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
          ],
          child: const MaterialApp(
            home: LauncherIconScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap decrement
      await tester.tap(find.byTooltip('Previous jersey number'));
      await tester.pumpAndSettle();
      expect(find.text('Apply Jersey #17 to Phone'), findsOneWidget);

      // Tap increment twice
      await tester.tap(find.byTooltip('Next jersey number'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Next jersey number'));
      await tester.pumpAndSettle();
      expect(find.text('Apply Jersey #19 to Phone'), findsOneWidget);
    });

    testWidgets('tapping apply calls platform channel with success snackbar',
        (tester) async {
      tester.view.physicalSize = const Size(800, 2200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPrefsProvider.overrideWithValue(preferences),
          ],
          child: const MaterialApp(
            home: LauncherIconScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Tap apply
      await tester.tap(find.text('Apply Jersey #18 to Phone'));
      await tester.pumpAndSettle();

      expect(
          methodCalls.any((call) => call.method == 'setLauncherIcon'), isTrue);
      expect(
          find.text(
              'Launcher icon updated to Jersey #18. It may take a few seconds for your home screen to refresh.'),
          findsOneWidget);
    });
  });
}
