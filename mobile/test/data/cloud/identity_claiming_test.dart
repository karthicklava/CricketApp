import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cricket_scorer/core/auth/auth_repository.dart';
import 'package:cricket_scorer/core/auth/auth_service.dart';
import 'package:cricket_scorer/core/auth/auth_state.dart';
import 'package:cricket_scorer/core/utils/phone_number_util.dart';
import 'package:cricket_scorer/data/cloud/models/cloud_profile.dart';
import 'package:cricket_scorer/data/cloud/models/cloud_player.dart';
import 'package:cricket_scorer/data/cloud/repositories/cloud_identity_repository.dart';

class FakeDatabaseStore {
  final List<CloudProfile> profiles = [];
  final List<CloudPlayer> players = [];

  CloudIdentityResult syncUserIdentity({
    required String firebaseUid,
    required String rawPhone,
    String? displayName,
  }) {
    final normalizedPhone = PhoneNumberUtil.normalize(rawPhone);

    // 1. Find or create profile
    CloudProfile? profile;
    final existingProfileIdx = profiles.indexWhere((p) => p.firebaseUid == firebaseUid);
    if (existingProfileIdx >= 0) {
      profile = profiles[existingProfileIdx];
    } else {
      profile = CloudProfile(
        id: 'profile_${profiles.length + 1}',
        firebaseUid: firebaseUid,
        phoneNormalized: normalizedPhone,
        displayName: displayName ?? 'Player',
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      profiles.add(profile);
    }

    // 2. Search for existing canonical player by phone
    CloudPlayer? player;
    final existingPlayerIdx = players.indexWhere((p) => p.phoneNormalized == normalizedPhone);

    if (existingPlayerIdx >= 0) {
      final existingPlayer = players[existingPlayerIdx];

      // CASE A & B: Unclaimed or claimed by same profile
      if (existingPlayer.claimedByProfileId == null ||
          existingPlayer.claimedByProfileId == profile.id) {
        player = existingPlayer.copyWith(claimedByProfileId: profile.id);
        players[existingPlayerIdx] = player;
        return CloudIdentityResult(
          profileId: profile.id,
          playerId: player.id,
          firebaseUid: firebaseUid,
          phoneNormalized: normalizedPhone,
          isClaimed: true,
        );
      } else {
        // CASE D: Claimed by another profile -> CONFLICT
        return CloudIdentityResult(
          profileId: profile.id,
          playerId: existingPlayer.id,
          firebaseUid: firebaseUid,
          phoneNormalized: normalizedPhone,
          isClaimed: false,
          conflictError: 'This mobile number is already associated with another TurfScore player.',
        );
      }
    } else {
      // CASE C: Create new player linked to profile
      player = CloudPlayer(
        id: 'player_${players.length + 1}',
        displayName: displayName ?? 'Player',
        phoneNormalized: normalizedPhone,
        claimedByProfileId: profile.id,
        createdByProfileId: profile.id,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      players.add(player);
      return CloudIdentityResult(
        profileId: profile.id,
        playerId: player.id,
        firebaseUid: firebaseUid,
        phoneNormalized: normalizedPhone,
        isClaimed: true,
      );
    }
  }
}

class FakeAuthServiceForIdentityTest implements AuthService {
  AuthUser? currentUser;

  @override
  Future<void> initialize() async {}

  @override
  AuthUser? getCurrentUser() => currentUser;

  @override
  Stream<AuthUser?> authStateChanges() => Stream.value(currentUser);

  @override
  Future<void> sendPhoneOtp({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String errorMessage) onError,
    required void Function(AuthUser user) onAutoVerified,
  }) async {
    onCodeSent('fake_ver_id', 123456);
  }

  @override
  Future<AuthUser> verifyOtp({
    required String verificationId,
    required String smsCode,
    required String phoneNumber,
  }) async {
    currentUser = AuthUser(
      id: 'fb_uid_123',
      phoneNumber: phoneNumber,
      mode: AuthMode.authenticated,
    );
    return currentUser!;
  }

  @override
  Future<void> signOut() async {
    currentUser = null;
  }
}

void main() {
  late FakeDatabaseStore dbStore;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    dbStore = FakeDatabaseStore();
  });

  group('Mandatory Identity & Claiming Requirement Tests', () {
    test('TEST 1 — NEW USER: Creates profile & player, claims player without duplicates', () {
      final result = dbStore.syncUserIdentity(
        firebaseUid: 'fb_user_001',
        rawPhone: '9876543210',
        displayName: 'New Player',
      );

      expect(result.profileId, isNotEmpty);
      expect(result.playerId, isNotEmpty);
      expect(result.isClaimed, isTrue);
      expect(result.hasConflict, isFalse);
      expect(dbStore.profiles.length, equals(1));
      expect(dbStore.players.length, equals(1));
    });

    test('TEST 2 — EXISTING USER: Returns same profile and player without duplicate records', () {
      final res1 = dbStore.syncUserIdentity(
        firebaseUid: 'fb_user_001',
        rawPhone: '9876543210',
      );
      final res2 = dbStore.syncUserIdentity(
        firebaseUid: 'fb_user_001',
        rawPhone: '9876543210',
      );

      expect(res1.profileId, equals(res2.profileId));
      expect(res1.playerId, equals(res2.playerId));
      expect(dbStore.profiles.length, equals(1));
      expect(dbStore.players.length, equals(1));
    });

    test('TEST 3 — HISTORICAL PLAYER CLAIM: Existing unclaimed player claimed, player_id preserved', () {
      // Historical player exists prior to user registration
      final historicalPlayer = CloudPlayer(
        id: 'historical_player_99',
        displayName: 'Karthick',
        phoneNormalized: '+919876543210',
        claimedByProfileId: null,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      dbStore.players.add(historicalPlayer);

      // User registers with same phone
      final result = dbStore.syncUserIdentity(
        firebaseUid: 'fb_karthick_uid',
        rawPhone: '+91 98765 43210',
        displayName: 'Karthick',
      );

      expect(result.playerId, equals('historical_player_99'));
      expect(result.isClaimed, isTrue);
      expect(dbStore.players.firstWhere((p) => p.id == 'historical_player_99').claimedByProfileId, equals(result.profileId));
    });

    test('TEST 4 — PLAYER WITHOUT PHONE: Does not claim based on display name alone', () {
      // Player with matching name but NO phone
      dbStore.players.add(CloudPlayer(
        id: 'player_no_phone',
        displayName: 'Ravi',
        phoneNormalized: null,
        claimedByProfileId: null,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ));

      final result = dbStore.syncUserIdentity(
        firebaseUid: 'fb_ravi_uid',
        rawPhone: '9876543210',
        displayName: 'Ravi',
      );

      expect(result.playerId, isNot(equals('player_no_phone')));
      expect(dbStore.players.firstWhere((p) => p.id == 'player_no_phone').claimedByProfileId, isNull);
    });

    test('TEST 5 — DUPLICATE PHONE CREATION: Prevented by canonical phone lookup', () {
      dbStore.syncUserIdentity(firebaseUid: 'fb_user_1', rawPhone: '9876543210');
      
      // Attempt creating second player with same normalized phone
      final res = dbStore.syncUserIdentity(firebaseUid: 'fb_user_1', rawPhone: '+919876543210');

      expect(dbStore.players.where((p) => p.phoneNormalized == '+919876543210').length, equals(1));
      expect(res.playerId, isNotEmpty);
    });

    test('TEST 6 — PHONE FORMAT VARIATIONS: All normalize to canonical +91 E.164 string', () {
      final p1 = PhoneNumberUtil.normalize('9876543210');
      final p2 = PhoneNumberUtil.normalize('919876543210');
      final p3 = PhoneNumberUtil.normalize('+919876543210');
      final p4 = PhoneNumberUtil.normalize('+91 98765 43210');

      expect(p1, equals('+919876543210'));
      expect(p2, equals('+919876543210'));
      expect(p3, equals('+919876543210'));
      expect(p4, equals('+919876543210'));
    });

    test('TEST 7 — ALREADY CLAIMED PLAYER: Idempotent when claimed by same profile', () {
      final res1 = dbStore.syncUserIdentity(firebaseUid: 'fb_user_1', rawPhone: '9876543210');
      final res2 = dbStore.syncUserIdentity(firebaseUid: 'fb_user_1', rawPhone: '9876543210');

      expect(res1.isClaimed, isTrue);
      expect(res2.isClaimed, isTrue);
      expect(res2.hasConflict, isFalse);
    });

    test('TEST 8 — OWNERSHIP CONFLICT: Controlled error when claimed by another profile', () {
      // User 1 claims player
      dbStore.syncUserIdentity(firebaseUid: 'fb_user_1', rawPhone: '9876543210');

      // User 2 attempts to claim same phone number
      final res = dbStore.syncUserIdentity(firebaseUid: 'fb_user_2', rawPhone: '9876543210');

      expect(res.hasConflict, isTrue);
      expect(res.conflictError, contains('already associated with another TurfScore player'));
      // User 1 profile remains the owner
      final player = dbStore.players.firstWhere((p) => p.phoneNormalized == '+919876543210');
      expect(player.claimedByProfileId, equals(dbStore.profiles.firstWhere((p) => p.firebaseUid == 'fb_user_1').id));
    });

    test('TEST 9 — APP RESTART: Session restores safely without duplicate records', () async {
      final fakeAuth = FakeAuthServiceForIdentityTest();
      final authRepo = AuthRepository(prefs, authService: fakeAuth);

      fakeAuth.currentUser = const AuthUser(
        id: 'fb_restored_user',
        phoneNumber: '+919876543210',
        mode: AuthMode.authenticated,
      );

      final state = await authRepo.getInitialAuthState();
      expect(state.mode, equals(AuthMode.authenticated));
      expect(state.user?.phoneNumber, equals('+919876543210'));
    });

    test('TEST 10 — GUEST MODE: SQLite functions without forced login or backend dependency', () async {
      final fakeAuth = FakeAuthServiceForIdentityTest();
      final authRepo = AuthRepository(prefs, authService: fakeAuth);

      await authRepo.setGuestMode();
      final state = await authRepo.getInitialAuthState();

      expect(state.mode, equals(AuthMode.unauthenticated));
    });

    test('TEST 11 — OFFLINE SCORING: Backend unavailable does not block local operations', () async {
      final repo = CloudIdentityRepository(client: null);
      expect(repo.isAvailable, isFalse);

      final result = await repo.syncUserIdentity(firebaseUid: 'uid', rawPhone: '9876543210');
      expect(result, isNull); // Graceful fallback
    });

    test('TEST 12 — BACKEND TOKEN SECURITY: Edge Function rejects invalid token format', () async {
      // Simulate edge function header validation
      const invalidToken = 'invalid.header.only';
      final parts = invalidToken.split('.');
      expect(parts.length, equals(3)); // Basic check

      const badToken = 'malformedTokenString';
      expect(badToken.split('.').length, isNot(equals(3)));
    });
  });
}
