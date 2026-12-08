import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:uuid/uuid.dart';

import 'database.dart';

/// Keeps the pre-upgrade database in place, including SQLite sidecar files.
/// The persisted binding is established before any scoring provider opens it.
class ScoringStoreScope {
  static const guest = 'guest';
  static const _legacyBindingKey = 'scoring_legacy_store_binding';

  final String _namespace;
  final String _legacyBinding;

  String get guestBackupOwnerKey => 'guest_backup_owner_$_namespace';
  final SharedPreferences _prefs;
  String get _activeKey => 'active_guest_$_namespace';
  String get activeGuest => _prefs.getString(_activeKey) ?? guest;
  String _owner(String scope) =>
      scope == guest ? guestBackupOwnerKey : '${guestBackupOwnerKey}_$scope';

  // Never let a new guest append records to another account's backup source.
  Future<void> prepareGuest() async {
    if (_prefs.containsKey(_owner(activeGuest))) {
      if (!await _prefs.setString(_activeKey, 'guest:${const Uuid().v4()}')) {
        throw StateError('Unable to open a separate guest store.');
      }
    }
  }

  Future<bool> requestBackup(String uid) async {
    final scope = activeGuest;
    final key = _owner(scope);
    final owner = _prefs.getString(key);
    if (owner != null && owner != uid) return false;
    if (owner == null && !await _prefs.setString(key, uid)) return false;
    return _prefs.setBool('pending_$key', true);
  }

  Map<String, String> pendingBackups(String uid) {
    final result = <String, String>{};
    for (final key in _prefs.getKeys()) {
      if (key != guestBackupOwnerKey &&
          !key.startsWith('${guestBackupOwnerKey}_guest:')) continue;
      if (_prefs.getString(key) != uid) continue;
      final scope = key == guestBackupOwnerKey
          ? guest
          : key.substring(guestBackupOwnerKey.length + 1);
      if (_prefs.getBool('pending_$key') == true) result['pending_$key'] = scope;
      final legacy = 'guest_backup_requested_$uid';
      if (scope == guest && _prefs.getBool(legacy) == true) result[legacy] = scope;
    }
    return result;
  }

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

  ScoringStoreScope._(this._namespace, this._legacyBinding, this._open, this._prefs);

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
      namespace, binding, openDatabase ?? (file) => AppDatabase(fileName: file), prefs,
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
