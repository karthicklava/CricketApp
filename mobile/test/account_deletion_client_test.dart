import 'package:cricket_scorer/core/auth/account_deletion_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final endpoint = Uri.parse('https://example.invalid/deletion');

  AccountDeletionClient clientReturning(int status, Object? body) {
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        expect(options.method, 'POST');
        expect(options.uri, endpoint);
        expect(options.headers['Authorization'], 'Bearer test-token');
        expect(options.followRedirects, isFalse);
        handler.resolve(Response<Object?>(
          requestOptions: options,
          statusCode: status,
          data: body,
        ));
      },
    ));
    return AccountDeletionClient(dio, endpoint);
  }

  test('returns the ID of an accepted request', () async {
    final client = clientReturning(202, {'status': 'accepted', 'job_id': 'job'});
    expect(await client.request('test-token'), 'job');
  });

  test('asks for fresh authentication after a 401', () async {
    await expectLater(
      clientReturning(401, null).request('test-token'),
      throwsA(isA<AccountDeletionException>().having(
        (error) => error.reason,
        'reason',
        AccountDeletionFailure.freshAuthenticationRequired,
      )),
    );
  });

  test('rejects incomplete, unexpected and redirected responses', () async {
    for (final status in [202, 302, 503]) {
      await expectLater(
        clientReturning(status, {'status': 'accepted'}).request('test-token'),
        throwsA(isA<AccountDeletionException>().having(
          (error) => error.reason,
          'reason',
          AccountDeletionFailure.unavailable,
        )),
      );
    }
  });
}
