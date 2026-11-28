import 'dart:async';
import 'package:flutter/foundation.dart';

enum MigrationStatus {
  notStarted,
  promptDismissed,
  inProgress,
  completed,
  failedAttentionRequired,
}

class GuestMigrationSession {
  final String migrationId;
  final String accountUid; // Authenticated Firebase UID
  final MigrationStatus status;
  final int totalItems;
  final int syncedItems;
  final int failedItems;
  final DateTime startedAt;
  final DateTime? completedAt;
  final String? lastError;

  const GuestMigrationSession({
    required this.migrationId,
    required this.accountUid,
    required this.status,
    this.totalItems = 0,
    this.syncedItems = 0,
    this.failedItems = 0,
    required this.startedAt,
    this.completedAt,
    this.lastError,
  });

  bool get isCompleted => status == MigrationStatus.completed;
  bool get isDismissed => status == MigrationStatus.promptDismissed;
  bool get isInProgress => status == MigrationStatus.inProgress;
  bool get hasFailed => status == MigrationStatus.failedAttentionRequired;

  GuestMigrationSession copyWith({
    String? migrationId,
    String? accountUid,
    MigrationStatus? status,
    int? totalItems,
    int? syncedItems,
    int? failedItems,
    DateTime? startedAt,
    DateTime? completedAt,
    String? lastError,
  }) {
    return GuestMigrationSession(
      migrationId: migrationId ?? this.migrationId,
      accountUid: accountUid ?? this.accountUid,
      status: status ?? this.status,
      totalItems: totalItems ?? this.totalItems,
      syncedItems: syncedItems ?? this.syncedItems,
      failedItems: failedItems ?? this.failedItems,
      startedAt: startedAt ?? this.startedAt,
      completedAt: completedAt ?? this.completedAt,
      lastError: lastError ?? this.lastError,
    );
  }
}

class GuestBackupRepository {
  GuestMigrationSession? _activeSession;

  GuestMigrationSession? get activeSession => _activeSession;

  /// Loads or initializes migration session for active authenticated user
  GuestMigrationSession getOrCreateSession(String firebaseUid) {
    if (_activeSession != null) {
      // Wrong Account Protection Check
      if (_activeSession!.accountUid != firebaseUid) {
        debugPrint('[TurfScore:GuestBackupRepo] Account mismatch detected! Active session belongs to ${_activeSession!.accountUid}, current user is $firebaseUid.');
        // Isolate previous session and create new clean session context
        _activeSession = GuestMigrationSession(
          migrationId: 'mig_${DateTime.now().millisecondsSinceEpoch}',
          accountUid: firebaseUid,
          status: MigrationStatus.notStarted,
          startedAt: DateTime.now(),
        );
      }
      return _activeSession!;
    }

    _activeSession = GuestMigrationSession(
      migrationId: 'mig_${DateTime.now().millisecondsSinceEpoch}',
      accountUid: firebaseUid,
      status: MigrationStatus.notStarted,
      startedAt: DateTime.now(),
    );
    return _activeSession!;
  }

  /// Mark prompt dismissed for this account
  void dismissPrompt(String firebaseUid) {
    final session = getOrCreateSession(firebaseUid);
    _activeSession = session.copyWith(status: MigrationStatus.promptDismissed);
    debugPrint('[TurfScore:GuestBackupRepo] Dismissed backup prompt for account $firebaseUid.');
  }

  /// Start backup session
  void startBackup(String firebaseUid, int totalItems) {
    final session = getOrCreateSession(firebaseUid);
    _activeSession = session.copyWith(
      status: MigrationStatus.inProgress,
      totalItems: totalItems,
      syncedItems: 0,
      failedItems: 0,
    );
    debugPrint('[TurfScore:GuestBackupRepo] Started guest backup session ${_activeSession!.migrationId} for account $firebaseUid ($totalItems items).');
  }

  /// Update backup progress
  void updateProgress({required int syncedItems, required int failedItems, String? lastError}) {
    if (_activeSession == null) return;

    final isAllSynced = syncedItems >= _activeSession!.totalItems && failedItems == 0;
    final hasPermanentFailures = failedItems > 0;

    _activeSession = _activeSession!.copyWith(
      syncedItems: syncedItems,
      failedItems: failedItems,
      status: isAllSynced
          ? MigrationStatus.completed
          : (hasPermanentFailures
              ? MigrationStatus.failedAttentionRequired
              : MigrationStatus.inProgress),
      completedAt: isAllSynced ? DateTime.now() : null,
      lastError: lastError,
    );
  }

  /// Validates whether active account matches session ownership
  bool validateAccountOwnership(String currentFirebaseUid) {
    if (_activeSession == null) return true;
    return _activeSession!.accountUid == currentFirebaseUid;
  }
}
