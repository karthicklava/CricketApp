import 'package:dio/dio.dart';

enum AccountDeletionFailure { freshAuthenticationRequired, unavailable }

class AccountDeletionException implements Exception {
  const AccountDeletionException(this.reason);
  final AccountDeletionFailure reason;
}

class AccountDeletionClient {
  AccountDeletionClient(this._http, this._endpoint);

  final Dio _http;
  final Uri _endpoint;

  /// The job ID confirms acceptance after phone reauthentication.
  Future<String> request(String firebaseIdToken) async {
    if (_endpoint.scheme != 'https' || _endpoint.host.isEmpty) {
      throw const AccountDeletionException(AccountDeletionFailure.unavailable);
    }
    if (firebaseIdToken.trim().isEmpty) {
      throw const AccountDeletionException(
        AccountDeletionFailure.freshAuthenticationRequired,
      );
    }

    final Response<Object?> response;
    try {
      response = await _http.postUri<Object?>(
        _endpoint,
        options: Options(
          headers: {'Authorization': 'Bearer $firebaseIdToken'},
          followRedirects: false,
          validateStatus: (status) => status == 202 || status == 401,
        ),
      );
    } on DioException {
      throw const AccountDeletionException(AccountDeletionFailure.unavailable);
    }

    if (response.statusCode == 401) {
      throw const AccountDeletionException(
        AccountDeletionFailure.freshAuthenticationRequired,
      );
    }

    final data = response.data;
    if (response.statusCode == 202 &&
        data is Map<String, dynamic> &&
        data['status'] == 'accepted') {
      final jobId = data['job_id'];
      if (jobId is String && jobId.trim().isNotEmpty) return jobId;
    }
    throw const AccountDeletionException(AccountDeletionFailure.unavailable);
  }
}
