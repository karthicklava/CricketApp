import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/drift.dart' as drift;
import 'package:drift/native.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/guest_backup_service.dart';
import 'package:cricket_scorer/data/sync/sync_manager.dart';

class MockAuthForIsolation implements AuthService {
  AuthUser? _user;
  MockAuthForIsolation(this._user);

  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => _user;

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
  }) async => _user ?? AuthUser.unauthenticated();

  @override
  Future<void> signOut() async {
    _user = null;
  }

  @override
  Stream<AuthUser?> authStateChanges() => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Issue 5 & 6: Identity Isolation & Guest Data Separation Tests', () {
    late SharedPreferences prefs;
    late AppDatabase db;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test('GuestBackupService does NOT enqueue profile sync with "Guest User"', () async {
      // Create local guest player and team
      await db.createPlayer(
        PlayersTableCompanion(
          id: const drift.Value('p_guest_1'),
          name: const drift.Value('Dhoni'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value('team_guest_1'),
          name: const drift.Value('Guest XI'),
          shortName: const drift.Value('GXI'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      final syncManager = SyncManager(db);
      final backupService = GuestBackupService(db, syncManager);

      await backupService.startGuestBackup(
        'fb_uid_test',
        verifiedUserPhone: '+919876543210',
        resolvedProfileId: 'profile_test_123',
      );

      final queue = syncManager.engine.queue;
      final profileItem = queue.firstWhere((i) => i.entityType == 'profile');

      // The profile payload MUST NOT contain 'display_name': 'Guest User'
      expect(profileItem.payloadJson.contains('"display_name":"Guest User"'), isFalse);
    });

    test('SignOut clears local SQLite dataset to ensure Guest mode data isolation', () async {
      // 1. Authenticated user creates data in local DB
      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value('auth_team_1'),
          name: const drift.Value('Auth Team'),
          shortName: const drift.Value('AT'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      await db.createPlayer(
        PlayersTableCompanion(
          id: const drift.Value('auth_player_1'),
          name: const drift.Value('Karthick'),
          phone: const drift.Value('+919876543210'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      expect((await db.getAllTeams()).length, equals(1));
      expect((await db.getAllPlayers()).length, equals(1));

      // 2. Sign Out
      final mockAuth = MockAuthForIsolation(
        const AuthUser(id: 'fb_uid_1', phoneNumber: '+919876543210', displayName: 'Karthick', mode: AuthMode.authenticated),
      );
      final repo = AuthRepository(prefs, authService: mockAuth, db: db);
      await repo.signOut();

      // 3. Verify SQLite tables are cleared for guest mode
      expect((await db.getAllTeams()).isEmpty, isTrue);
      expect((await db.getAllPlayers()).isEmpty, isTrue);

      // 4. Guest mode creates a new guest team
      await db.createTeam(
        TeamsTableCompanion(
          id: const drift.Value('guest_team_1'),
          name: const drift.Value('Guest Only Team'),
          shortName: const drift.Value('GOT'),
          createdAt: drift.Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      final guestTeams = await db.getAllTeams();
      expect(guestTeams.length, equals(1));
      expect(guestTeams.first.name, equals('Guest Only Team'));
    });
  });
}
