import 'dart:convert';
import 'package:flutter/foundation.dart';

class SyncQueueItem {
  final int id;
  final String entityType;
  final String entityId;
  final String operation; // create, update, delete
  final int priority; // 1..8
  final String? dependencyEntityType;
  final String? dependencyEntityId;
  final String matchId;
  final String payloadJson;
  final int attempts;
  final int? nextRetryAt;
  final int? lastAttemptAt;
  final String status; // pending, syncing, retry_pending, blocked, synced, permanent_failure
  final String? lastError;
  final int createdAt;
  final int updatedAt;

  const SyncQueueItem({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.operation,
    required this.priority,
    this.dependencyEntityType,
    this.dependencyEntityId,
    required this.matchId,
    required this.payloadJson,
    this.attempts = 0,
    this.nextRetryAt,
    this.lastAttemptAt,
    this.status = 'pending',
    this.lastError,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isPending => status == 'pending' || status == 'retry_pending';
  bool get isBlocked => status == 'blocked';
  bool get isPermanentFailure => status == 'permanent_failure';

  SyncQueueItem copyWith({
    int? id,
    String? entityType,
    String? entityId,
    String? operation,
    int? priority,
    String? dependencyEntityType,
    String? dependencyEntityId,
    String? matchId,
    String? payloadJson,
    int? attempts,
    int? nextRetryAt,
    int? lastAttemptAt,
    String? status,
    String? lastError,
    int? createdAt,
    int? updatedAt,
  }) {
    return SyncQueueItem(
      id: id ?? this.id,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      operation: operation ?? this.operation,
      priority: priority ?? this.priority,
      dependencyEntityType: dependencyEntityType ?? this.dependencyEntityType,
      dependencyEntityId: dependencyEntityId ?? this.dependencyEntityId,
      matchId: matchId ?? this.matchId,
      payloadJson: payloadJson ?? this.payloadJson,
      attempts: attempts ?? this.attempts,
      nextRetryAt: nextRetryAt ?? this.nextRetryAt,
      lastAttemptAt: lastAttemptAt ?? this.lastAttemptAt,
      status: status ?? this.status,
      lastError: lastError ?? this.lastError,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Queue Coalescing Helper Engine
class QueueCoalescer {
  /// Priority map for topological entity order
  static int getPriority(String entityType) {
    switch (entityType.toLowerCase()) {
      case 'profile':
        return 1;
      case 'player':
        return 2;
      case 'team':
        return 3;
      case 'team_player':
        return 4;
      case 'match':
        return 5;
      case 'innings':
        return 6;
      case 'match_player':
        return 7;
      case 'delivery':
        return 8;
      default:
        return 8;
    }
  }

  /// Appends or coalesces incoming sync operation into pending queue list
  static List<SyncQueueItem> coalesce({
    required List<SyncQueueItem> currentQueue,
    required String entityType,
    required String entityId,
    required String operation,
    required String matchId,
    required String payloadJson,
    String? dependencyEntityType,
    String? dependencyEntityId,
  }) {
    final list = List<SyncQueueItem>.from(currentQueue);
    final idx = list.indexWhere(
      (item) => item.entityType == entityType && item.entityId == entityId && item.status != 'synced',
    );

    final now = DateTime.now().millisecondsSinceEpoch;
    final priority = getPriority(entityType);

    if (idx < 0) {
      // New operation (including cloud delete tombstones)
      list.add(SyncQueueItem(
        id: list.fold<int>(0, (lowest, item) =>
            item.id < lowest ? item.id : lowest) - 1,
        entityType: entityType,
        entityId: entityId,
        operation: operation,
        priority: priority,
        dependencyEntityType: dependencyEntityType,
        dependencyEntityId: dependencyEntityId,
        matchId: matchId,
        payloadJson: payloadJson,
        status: 'pending',
        createdAt: now,
        updatedAt: now,
      ));
      return list;
    }

    final existing = list[idx];

    // CASE 3: CREATE -> DELETE before sync => REMOVE completely!
    if (existing.operation == 'create' && operation == 'delete') {
      list.removeAt(idx);
      return list;
    }

    // CASE 1 & 2: CREATE -> UPDATE or UPDATE -> UPDATE => Maintain operation with latest payload
    if ((existing.operation == 'create' && operation == 'update') ||
        (existing.operation == 'update' && operation == 'update')) {
      list[idx] = existing.copyWith(
        payloadJson: payloadJson,
        updatedAt: now,
        status: 'pending', // Re-enable if was failed/blocked
      );
      return list;
    }

    // CASE 4: UPDATE -> DELETE => Replace with DELETE operation
    if (existing.operation == 'update' && operation == 'delete') {
      list[idx] = existing.copyWith(
        operation: 'delete',
        payloadJson: payloadJson,
        updatedAt: now,
        status: 'pending',
      );
      return list;
    }

    return list;
  }
}
