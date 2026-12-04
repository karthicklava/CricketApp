import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'database.dart';

/// Keeps the pre-upgrade database in place, including SQLite sidecar files.
/// The persisted binding is established before any scoring provider opens it.
class ScoringStoreScope {
  static const guest = 'guest';
  static const _legacyBindingKey = 'scoring_legacy_store_binding';

  final String _namespace;
  final String _legacyBinding;

  String get guestBackupOwnerKey => 'guest_backup_owner_$_namespace';
  final Map<String, AppDatabase> _stores = {};
  final Map<String, ({Future<void> Function() pause, void Function() resume})>
      _accountSync = {};

  void Function() registerAccountSync(
    String uid, {
    required Future<void> Function() pause,
    required void Function() resume,
  }) {
    final registration = (pause: pause, resume: resume);
    _accountSync[uid] = registration;
    return () {
      if (_accountSync[uid] == registration) _accountSync.remove(uid);
    };
  }

  Future<void> pauseAccountSync(String? uid) async {
    await _accountSync[uid]?.pause();
  }

  void resumeAccountSync(String? uid) => _accountSync[uid]?.resume();
  final AppDatabase Function(String) _open;

  ScoringStoreScope._(this._namespace, this._legacyBinding, this._open);

  static String account(String uid) => 'account:$uid';

  static Future<ScoringStoreScope> initialize(
    SharedPreferences prefs, {
    required String? cachedOwner,
    required bool hadAuthenticatedSession,
    String? verifiedLegacyOwner,
    String namespace = 'local',
    AppDatabase Function(String)? openDatabase,
  }) async {
    var binding = prefs.getString(_legacyBindingKey);
    if (binding == null) {
      final owner = cachedOwner ?? verifiedLegacyOwner;
      final scope = owner != null && owner.isNotEmpty
          ? account(owner)
          : hadAuthenticatedSession
              ? 'unassigned'
              : guest;
      binding = '$namespace/$scope';
      if (!await prefs.setString(_legacyBindingKey, binding)) {
        throw StateError('Could not persist the local scoring database owner.');
      }
    }
    return ScoringStoreScope._(
      namespace, binding, openDatabase ?? (file) => AppDatabase(fileName: file),
    );
  }

  String fileFor(String scope) {
    final binding = '$_namespace/$scope';
    return binding == _legacyBinding
        ? AppDatabase.legacyFileName
        : 'scoring_${base64Url.encode(utf8.encode(binding))}.sqlite';
  }

  AppDatabase databaseFor(String scope) =>
      _stores.putIfAbsent(scope, () => _open(fileFor(scope)));
}
