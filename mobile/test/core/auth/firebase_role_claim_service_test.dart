import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:cricket_scorer/core/auth/firebase_role_claim_service.dart';

String tokenWithRole(String? role) {
  final claims = <String, Object?>{};
  if (role != null) claims['role'] = role;
  return 'header.${base64Url.encode(utf8.encode(jsonEncode(claims)))}.signature';
}

void main() {
  test('skips the endpoint when the Firebase token is already authenticated',
      () async {
    var requests = 0;
    var refreshes = 0;
    final service = FirebaseRoleClaimService(
      endpoint: 'https://stage.example.test/role-claim',
      readIdToken: (forceRefresh) async {
        if (forceRefresh) refreshes++;
        return tokenWithRole('authenticated');
      },
      requestRoleClaim: (_) async {
        requests++;
      },
    );

    await service.ensureAuthenticatedRole();

    expect(requests, 0);
    expect(refreshes, 0);
  });

  test('requests a missing role and requires a refreshed authenticated token',
      () async {
    var role = <String, Object?>{};
    var requestCount = 0;
    final service = FirebaseRoleClaimService(
      endpoint: 'https://stage.example.test/role-claim',
      readIdToken: (forceRefresh) async => tokenWithRole(
        forceRefresh ? role['role'] as String? : null,
      ),
      requestRoleClaim: (_) async {
        requestCount++;
        role = {'role': 'authenticated'};
      },
    );

    await service.ensureAuthenticatedRole();

    expect(requestCount, 1);
  });

  test('does not overwrite an existing non-authenticated role', () async {
    var requests = 0;
    final service = FirebaseRoleClaimService(
      endpoint: 'https://stage.example.test/role-claim',
      readIdToken: (_) async => tokenWithRole('admin'),
      requestRoleClaim: (_) async {
        requests++;
      },
    );

    await expectLater(service.ensureAuthenticatedRole(), throwsStateError);
    expect(requests, 0);
  });

  test('fails closed when a role claim is absent and no endpoint is configured',
      () async {
    final service = FirebaseRoleClaimService(
      endpoint: '',
      readIdToken: (_) async => tokenWithRole(null),
      requestRoleClaim: (_) async {},
    );

    await expectLater(service.ensureAuthenticatedRole(), throwsStateError);
  });
}
