import 'dart:io';

import 'package:cricket_scorer/core/auth/auth_notifier.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/local/scoring_store_scope.dart';
import 'package:cricket_scorer/main.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAuthService implements AuthService {
  @override
  Future<void> signOut() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('claimed guest stores rotate and retries remain owner specific', () async {
    SharedPreferences.setMockInitialValues({
      'guest_backup_owner_local': 'old',
      'guest_backup_requested_old': true,
    });
    final prefs = await SharedPreferences.getInstance();
    Future<ScoringStoreScope> open() => ScoringStoreScope.initialize(
        prefs, cachedOwner: null, hadAuthenticatedSession: false);
    final stores = await open();
    expect(await stores.requestBackup('new'), isFalse);
    await stores.prepareGuest();
    final fresh = stores.activeGuest;
    expect(fresh, isNot(ScoringStoreScope.guest));
    final restarted = await open();
    await restarted.prepareGuest();
    expect(restarted.activeGuest, fresh);
    expect(await restarted.requestBackup('new'), isTrue);
    await restarted.prepareGuest();
    expect(restarted.activeGuest, isNot(fresh));
    expect(restarted.pendingBackups('old').values, ['guest']);
    expect(restarted.pendingBackups('new').values, [fresh]);
    expect(restarted.pendingBackups('other'), isEmpty);
    expect(await restarted.requestBackup('new'), isTrue);
    expect(restarted.pendingBackups('new').length, 2);
  });

  test('an in-place upgrade preserves the original account queue across switches',
      () async {
    final directory = await Directory.systemTemp.createTemp('turfscore-stores-');
    final databases = <AppDatabase>[];
    addTearDown(() async {
      for (final db in databases) {
        await db.close();
      }
      await directory.delete(recursive: true);
    });

    AppDatabase openDatabase(String name) {
      final db = AppDatabase.forTesting(
        NativeDatabase(File('${directory.path}/$name')),
      );
      databases.add(db);
      return db;
    }

    final legacy = openDatabase(AppDatabase.legacyFileName);
    await legacy.createTeam(const TeamsTableCompanion(
      id: Value('team-a'),
      name: Value('Team A'),
      shortName: Value('A'),
      createdAt: Value(0),
    ));
    await legacy.into(legacy.syncQueueTable).insert(
          const SyncQueueTableCompanion(
            entityId: Value('original-delivery'),
            operation: Value('delete'),
            status: Value('permanent_failure'),
          ),
        );
    await databases.removeLast().close();

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final stores = await ScoringStoreScope.initialize(
      prefs,
      cachedOwner: 'A',
      hadAuthenticatedSession: true,
      openDatabase: openDatabase,
    );
    final container = ProviderContainer(overrides: [
      scoringStoreScopeProvider.overrideWithValue(stores),
      authRepositoryProvider.overrideWithValue(AuthRepository(
        prefs,
        authService: _TestAuthService(),
        usesAccountScopedStorage: true,
      )),
      authNotifierProvider.overrideWith((ref) => AuthNotifier(
            ref.read(authRepositoryProvider),
            AuthState.unauthenticated(),
            ref,
          )),
      sharedPrefsProvider.overrideWithValue(prefs),
    ]);
    addTearDown(container.dispose);
    final auth = container.read(authNotifierProvider.notifier);

    void selectAccount(String uid) {
      // Simulates publication of the verified Firebase auth state in production.
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      auth.state = AuthState.authenticated(AuthUser(
        id: uid,
        mode: AuthMode.authenticated,
      ));
    }

    selectAccount('A');
    final a = container.read(databaseProvider);
    expect((await a.getAllTeams()).single.id, 'team-a');
    expect((await a.getSyncQueueItemsForRecovery()).single.operation, 'delete');
    expect(await auth.signOut(), isTrue);

    selectAccount('B');
    final b = container.read(databaseProvider);
    expect(await b.getAllTeams(), isEmpty);
    expect(await b.getSyncQueueItemsForRecovery(), isEmpty);
    await auth.continueAsGuest();
    final guest = container.read(databaseProvider);
    expect(await guest.getAllTeams(), isEmpty);
    expect(await guest.getSyncQueueItemsForRecovery(), isEmpty);

    selectAccount('A');
    expect(container.read(databaseProvider), same(a));
    expect((await a.getSyncQueueItemsForRecovery()).single.entityId, 'original-delivery');

    final reopened = await ScoringStoreScope.initialize(
      prefs,
      cachedOwner: 'B',
      hadAuthenticatedSession: true,
      openDatabase: openDatabase,
    );
    expect(reopened.fileFor(ScoringStoreScope.account('A')), AppDatabase.legacyFileName);
    expect(reopened.fileFor(ScoringStoreScope.account('B')), isNot(AppDatabase.legacyFileName));
  });

  test('unattributed former account data is preserved without granting guest access',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final stores = await ScoringStoreScope.initialize(
      prefs,
      cachedOwner: null,
      hadAuthenticatedSession: true,
    );
    expect(stores.fileFor(ScoringStoreScope.guest), isNot(AppDatabase.legacyFileName));
    expect(stores.fileFor(ScoringStoreScope.account('new-user')),
        isNot(AppDatabase.legacyFileName));
  });
}
