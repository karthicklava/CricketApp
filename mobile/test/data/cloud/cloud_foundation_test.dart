import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/data/cloud/models/cloud_profile.dart';
import 'package:cricket_scorer/data/cloud/models/cloud_player.dart';
import 'package:cricket_scorer/data/cloud/models/cloud_team.dart';
import 'package:cricket_scorer/data/cloud/models/cloud_team_player.dart';
import 'package:cricket_scorer/data/cloud/repositories/cloud_profile_repository.dart';
import 'package:cricket_scorer/data/cloud/repositories/cloud_player_repository.dart';
import 'package:cricket_scorer/data/cloud/repositories/cloud_team_repository.dart';

void main() {
  group('Milestone 3 — Cloud Foundation DTO & Repository Requirements Tests', () {
    final now = DateTime(2026, 8, 25, 12, 0, 0);

    test('1 & 2. Authenticated user profile creation and serialization', () {
      final profile = CloudProfile(
        id: 'user_uuid_1234',
        firebaseUid: 'fb_user_1234',
        phoneNormalized: '+919999999999',
        displayName: 'Lavanya Karthick',
        avatarUrl: 'https://example.com/avatar.jpg',
        createdAt: now,
        updatedAt: now,
      );

      final json = profile.toJson();
      expect(json['id'], equals('user_uuid_1234'));
      expect(json['display_name'], equals('Lavanya Karthick'));
      expect(json['avatar_url'], equals('https://example.com/avatar.jpg'));

      final restored = CloudProfile.fromJson(json);
      expect(restored.id, equals(profile.id));
      expect(restored.displayName, equals(profile.displayName));
      expect(restored.avatarUrl, equals(profile.avatarUrl));
    });

    test('3. Player creation (independent player with phone number)', () {
      final player = CloudPlayer(
        id: 'player_uuid_001',
        displayName: 'Karthick',
        phoneNormalized: '+919999999999',
        createdByProfileId: 'captain_user_uuid',
        role: 'batter',
        battingStyle: 'rightHandBatter',
        bowlingStyle: 'rightArmFast',
        jerseyNumber: '7',
        createdAt: now,
        updatedAt: now,
      );

      final json = player.toJson();
      expect(json['id'], equals('player_uuid_001'));
      expect(json['display_name'], equals('Karthick'));
      expect(json['phone_normalized'], equals('+919999999999'));
      expect(player.hasPhoneNumber, isTrue);
      expect(player.isRegisteredUser, isFalse);

      final restored = CloudPlayer.fromJson(json);
      expect(restored.phoneNormalized, equals('+919999999999'));
      expect(restored.jerseyNumber, equals('7'));
    });

    test('4. Player without phone number', () {
      final player = CloudPlayer(
        id: 'player_uuid_002',
        displayName: 'Unregistered Player',
        phoneNormalized: null,
        createdByProfileId: 'captain_user_uuid',
        role: 'bowler',
        createdAt: now,
        updatedAt: now,
      );

      final json = player.toJson();
      expect(json['phone_normalized'], isNull);
      expect(player.hasPhoneNumber, isFalse);

      final restored = CloudPlayer.fromJson(json);
      expect(restored.phoneNormalized, isNull);
      expect(restored.displayName, equals('Unregistered Player'));
    });

    test('5. Team creation with cloud identifiers and ownership', () {
      final team = CloudTeam(
        id: 'team_uuid_999',
        name: 'Royal Strikers',
        shortName: 'RS',
        city: 'Chennai',
        color: '#FF0000',
        createdByUserId: 'user_uuid_1234',
        createdAt: now,
        updatedAt: now,
      );

      final json = team.toJson();
      expect(json['name'], equals('Royal Strikers'));
      expect(json['short_name'], equals('RS'));
      expect(json['city'], equals('Chennai'));
      expect(json['created_by_user_id'], equals('user_uuid_1234'));

      final restored = CloudTeam.fromJson(json);
      expect(restored.name, equals(team.name));
      expect(restored.shortName, equals(team.shortName));
    });

    test('6. Player belongs to multiple teams via team_players junction model', () {
      final membership1 = CloudTeamPlayer(
        teamId: 'team_uuid_001',
        playerId: 'player_uuid_001',
        isCaptain: false,
        role: 'batter',
        joinedAt: now,
      );

      final membership2 = CloudTeamPlayer(
        teamId: 'team_uuid_002',
        playerId: 'player_uuid_001',
        isCaptain: true,
        role: 'allRounder',
        joinedAt: now,
      );

      expect(membership1.teamId, equals('team_uuid_001'));
      expect(membership2.teamId, equals('team_uuid_002'));
      expect(membership1.playerId, equals(membership2.playerId));
      expect(membership1.isCaptain, isFalse);
      expect(membership2.isCaptain, isTrue);
    });

    test('7. Captain designation on team membership', () {
      final captainMembership = CloudTeamPlayer(
        teamId: 'team_uuid_001',
        playerId: 'player_uuid_captain',
        isCaptain: true,
        role: 'allRounder',
        joinedAt: now,
      );

      final json = captainMembership.toJson();
      expect(json['is_captain'], isTrue);

      final restored = CloudTeamPlayer.fromJson(json);
      expect(restored.isCaptain, isTrue);
    });

    test('8. Offline safety guarantees for Cloud Repositories', () async {
      final profileRepo = CloudProfileRepository(client: null);
      final playerRepo = CloudPlayerRepository(client: null);
      final teamRepo = CloudTeamRepository(client: null);

      expect(profileRepo.isAvailable, isFalse);
      expect(playerRepo.isAvailable, isFalse);
      expect(teamRepo.isAvailable, isFalse);

      // Operations return null / empty lists safely when offline
      final fetchedProfile = await profileRepo.getProfile('any_id');
      expect(fetchedProfile, isNull);

      final userPlayers = await playerRepo.getPlayersForUser('any_id');
      expect(userPlayers, isEmpty);

      final teamRoster = await teamRepo.getTeamRoster('any_id');
      expect(teamRoster, isEmpty);
    });
  });
}
