import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'sync_queue_repository.dart';

enum SyncEngineState { offline, syncing, synced, error }

class CloudSyncEngine {
  bool _isSyncing = false;
  bool _needsAnotherPass = false;
  Timer? _retryTimer;
  void Function({required String reason})? onRetryWakeup;
  SyncEngineState _state = SyncEngineState.offline;
  final List<SyncQueueItem> _inMemoryQueue = [];
  final StreamController<SyncEngineState> _stateController =
      StreamController<SyncEngineState>.broadcast();

  SyncEngineState get state => _state;
  Stream<SyncEngineState> get stateStream => _stateController.stream;
  List<SyncQueueItem> get queue => List.unmodifiable(_inMemoryQueue);

  /// The SQLite queue is authoritative. SyncManager uses this only to hydrate
  /// the worker after launch; it never invents operations from memory.
  void replaceQueueFromDurableStore(List<SyncQueueItem> items) {
    if (_isSyncing) return;
    final volatileOnly = _inMemoryQueue
        .where((existing) =>
            existing.id < 0 &&
            !items.any(
              (durable) =>
                  durable.entityType == existing.entityType &&
                  durable.entityId == existing.entityId,
            ))
        .toList();
    _inMemoryQueue
      ..clear()
      ..addAll(items)
      // Guest migration still queues work during its discovery pass. Preserve
      // those process-local items until their durable counterpart is present.
      ..addAll(volatileOnly);
  }

  /// Single-flight lock check
  bool get isSyncing => _isSyncing;

  void blockQueueItem(int id, {String reason = 'privacy_local_only'}) {
    final index = _inMemoryQueue.indexWhere((item) => item.id == id);
    if (index < 0) return;
    _inMemoryQueue[index] = _inMemoryQueue[index].copyWith(
      status: 'blocked',
      lastError: reason,
    );
  }

  bool get needsAnotherPass => _needsAnotherPass;

  void _cancelRetryTimer({required String reason}) {
    if (_retryTimer != null) {
      debugPrint('[TurfScore][SYNC][RETRY_TIMER_CANCELLED] reason=$reason');
      _retryTimer!.cancel();
      _retryTimer = null;
    }
  }

  /// Resets stale 'syncing' items on app startup back to 'retry_pending'
  void recoverStaleSyncingItems(int timeoutMs) {
    _isSyncing = false;
    _needsAnotherPass = false;
    _cancelRetryTimer(reason: 'recover_stale_syncing_items');
    final now = DateTime.now().millisecondsSinceEpoch;
    for (int i = 0; i < _inMemoryQueue.length; i++) {
      final item = _inMemoryQueue[i];
      if (item.status == 'syncing') {
        final lastAttempt = item.lastAttemptAt ?? 0;
        if (now - lastAttempt >= timeoutMs) {
          _inMemoryQueue[i] = item.copyWith(
            status: 'retry_pending',
            lastError: 'Recovered from stale syncing state on restart.',
          );
        }
      }
    }
  }

  /// Resets backoff retry timers so retries execute immediately
  void resetNextRetryTimestamps() {
    _cancelRetryTimer(reason: 'reset_next_retry_timestamps');
    for (int i = 0; i < _inMemoryQueue.length; i++) {
      if (_inMemoryQueue[i].status == 'retry_pending') {
        _inMemoryQueue[i] = _inMemoryQueue[i].copyWith(nextRetryAt: 0);
      }
    }
  }

  /// Immediately accelerates all retry_pending items when network reconnects
  void accelerateRetries({required String reason}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    int count = 0;
    for (int i = 0; i < _inMemoryQueue.length; i++) {
      if (_inMemoryQueue[i].status == 'retry_pending') {
        _inMemoryQueue[i] = _inMemoryQueue[i].copyWith(nextRetryAt: now);
        count++;
      }
    }
    if (count > 0) {
      debugPrint(
          '[TurfScore][SYNC][RETRIES_ACCELERATED] reason=$reason count=$count');
    }
  }

  /// Logs detailed queue breakdown
  void logQueueState() {
    final total = _inMemoryQueue.length;
    final pending = _inMemoryQueue.where((i) => i.status == 'pending').length;
    final syncing = _inMemoryQueue.where((i) => i.status == 'syncing').length;
    final retryPending =
        _inMemoryQueue.where((i) => i.status == 'retry_pending').length;
    final synced = _inMemoryQueue.where((i) => i.status == 'synced').length;
    final blocked = _inMemoryQueue.where((i) => i.status == 'blocked').length;
    final permanentFailure =
        _inMemoryQueue.where((i) => i.status == 'permanent_failure').length;

    debugPrint('''[TurfScore][QUEUE][STATE]
total=$total
pending=$pending
syncing=$syncing
retryPending=$retryPending
synced=$synced
blocked=$blocked
permanentFailure=$permanentFailure''');
  }

  /// Flags that a concurrent operation arrived while worker was active
  void requestAnotherPass({required String reason}) {
    _needsAnotherPass = true;
    debugPrint('''[TurfScore][SYNC][COALESCED]
reason=$reason
needsAnotherPass=true''');
  }

  /// Adds or coalesces an item into the queue inside atomic local SQLite write operations.
  void enqueueOperation({
    required String entityType,
    required String entityId,
    required String operation,
    required String matchId,
    required String payloadJson,
    String? dependencyEntityType,
    String? dependencyEntityId,
  }) {
    final updatedQueue = QueueCoalescer.coalesce(
      currentQueue: _inMemoryQueue,
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      matchId: matchId,
      payloadJson: payloadJson,
      dependencyEntityType: dependencyEntityType,
      dependencyEntityId: dependencyEntityId,
    );

    _inMemoryQueue.clear();
    _inMemoryQueue.addAll(updatedQueue);
  }

  /// For test verification only: resets retry backoff timestamps so items are immediately actionable
  void resetBackoffForTesting() {
    for (int i = 0; i < _inMemoryQueue.length; i++) {
      if (_inMemoryQueue[i].status == 'retry_pending') {
        _inMemoryQueue[i] = _inMemoryQueue[i].copyWith(
          nextRetryAt: DateTime.now().millisecondsSinceEpoch - 1000,
        );
      }
    }
  }

  /// Handles Undo Last Ball: Removes unsynced delivery CREATE item or queues cloud DELETE
  void handleUndoDelivery(String deliveryId) {
    final idx = _inMemoryQueue.indexWhere(
      (item) => item.entityType == 'delivery' && item.entityId == deliveryId,
    );

    if (idx >= 0) {
      final item = _inMemoryQueue[idx];
      if (item.status == 'pending' || item.status == 'retry_pending') {
        _inMemoryQueue.removeAt(idx);
        debugPrint(
            '[TurfScore:SyncEngine] Undo: Removed unsynced delivery $deliveryId from queue.');
        return;
      } else {
        _inMemoryQueue[idx] = item.copyWith(
          operation: 'delete',
          payloadJson: '{"id": "$deliveryId", "is_deleted": true}',
          status: 'pending',
        );
        debugPrint(
            '[TurfScore:SyncEngine] Undo: Queued cloud DELETE tombstone for synced delivery $deliveryId.');
        return;
      }
    }

    enqueueOperation(
      entityType: 'delivery',
      entityId: deliveryId,
      operation: 'delete',
      matchId: '',
      payloadJson: '{"id": "$deliveryId", "is_deleted": true}',
    );
    debugPrint(
        '[TurfScore:SyncEngine] Undo: Queued cloud DELETE tombstone for delivery $deliveryId.');
  }

  /// Evaluates whether a queue item is actionable at the current timestamp
  bool _isItemActionable(SyncQueueItem item, int now) {
    if (!item.isPending) return false;

    // Check backoff window
    if (item.nextRetryAt != null && now < item.nextRetryAt!) {
      return false;
    }

    // Wait for the match's undo operations, including those in backoff.
    if (item.entityType == 'delivery' &&
        item.operation != 'delete' &&
        _inMemoryQueue.any((other) =>
            other.entityType == 'delivery' &&
            other.operation == 'delete' &&
            other.matchId == item.matchId &&
            other.status != 'synced')) {
      return false;
    }

    // Dependency check
    if (item.dependencyEntityId != null) {
      final parent = _inMemoryQueue.firstWhere(
        (p) =>
            p.entityType == (item.dependencyEntityType ?? '') &&
            p.entityId == item.dependencyEntityId,
        orElse: () => const SyncQueueItem(
          id: -1,
          entityType: '',
          entityId: '',
          operation: '',
          priority: 0,
          matchId: '',
          payloadJson: '',
          createdAt: 0,
          updatedAt: 0,
          status:
              'synced', // Assume synced on remote if parent not in local queue
        ),
      );

      if (parent.status == 'blocked' || parent.isPermanentFailure) {
        final idx = _inMemoryQueue.indexWhere((i) => i.id == item.id);
        if (idx >= 0) {
          _inMemoryQueue[idx] = item.copyWith(
            status: 'blocked',
            lastError:
                'Parent entity ${item.dependencyEntityId} failed or is blocked.',
          );
        }
        return false;
      }

      // If parent is still pending or syncing in local queue, child cannot be processed yet
      if (parent.status != 'synced') {
        return false;
      }
    }

    return true;
  }

  /// Single-flight processing of pending queue in topological priority order with continuous draining
  Future<void> processQueue({
    required Future<bool> Function(SyncQueueItem item) syncItemHandler,
    bool isOnline = true,
    String? reason,
  }) async {
    // Single-Flight Mutex: Ensure only ONE sync engine worker runs at a time
    if (_isSyncing) {
      requestAnotherPass(reason: reason ?? 'already_processing');
      return;
    }

    if (!isOnline) {
      _state = SyncEngineState.offline;
      if (!_stateController.isClosed) {
        _stateController.add(_state);
      }
      debugPrint('''[TurfScore][SYNC][RETURN]
reason=offline''');
      return;
    }

    _isSyncing = true;
    _cancelRetryTimer(reason: 'worker_started');
    _state = SyncEngineState.syncing;
    if (!_stateController.isClosed) {
      _stateController.add(_state);
    }

    debugPrint(
        '[TurfScore][SYNC][WORKER_START] reason=${reason ?? "manual_or_queue"}');

    int passNumber = 0;

    try {
      while (true) {
        passNumber++;
        _needsAnotherPass = false;
        final now = DateTime.now().millisecondsSinceEpoch;

        final allPending = _inMemoryQueue.where((i) => i.isPending).toList();

        for (final item in allPending) {
          if (item.status == 'retry_pending' &&
              item.nextRetryAt != null &&
              item.nextRetryAt! <= now) {
            debugPrint(
                '[TurfScore][SYNC][RETRY_ELIGIBLE] entityType=${item.entityType} entityId=${item.entityId} nextRetryAt=${item.nextRetryAt} now=$now');
          }
        }

        final actionableItems =
            allPending.where((item) => _isItemActionable(item, now)).toList()
              ..sort((a, b) {
                final p = a.priority.compareTo(b.priority);
                if (p != 0) return p;
                return a.createdAt.compareTo(b.createdAt);
              });

        debugPrint('''[TurfScore][SYNC][PASS]
pass=$passNumber
actionable=${actionableItems.length}
pending=${allPending.length}''');
        logQueueState();

        if (actionableItems.isNotEmpty) {
          for (final item in actionableItems) {
            final currentIdx =
                _inMemoryQueue.indexWhere((i) => i.id == item.id);
            if (currentIdx < 0 || !_inMemoryQueue[currentIdx].isPending) {
              continue;
            }

            // Re-verify parent status in case it changed during earlier items in this pass
            if (item.dependencyEntityId != null) {
              final parent = _inMemoryQueue.firstWhere(
                (p) =>
                    p.entityType == (item.dependencyEntityType ?? '') &&
                    p.entityId == item.dependencyEntityId,
                orElse: () => const SyncQueueItem(
                  id: -1,
                  entityType: '',
                  entityId: '',
                  operation: '',
                  priority: 0,
                  matchId: '',
                  payloadJson: '',
                  createdAt: 0,
                  updatedAt: 0,
                  status: 'synced',
                ),
              );

              if (parent.status == 'blocked' || parent.isPermanentFailure) {
                _inMemoryQueue[currentIdx] = item.copyWith(
                  status: 'blocked',
                  lastError:
                      'Parent entity ${item.dependencyEntityId} failed or is blocked.',
                );
                continue;
              }

              if (parent.status != 'synced') {
                continue;
              }
            }

            // Mark as syncing
            _inMemoryQueue[currentIdx] = item.copyWith(
              status: 'syncing',
              lastAttemptAt: now,
            );

            debugPrint(
                '[TurfScore][SYNC][ITEM_BEGIN] entityType=${item.entityType} entityId=${item.entityId}');
            final itemStopwatch = Stopwatch()..start();

            try {
              final success = await syncItemHandler(item);
              final updatedIdx =
                  _inMemoryQueue.indexWhere((i) => i.id == item.id);
              if (updatedIdx >= 0) {
                final current = _inMemoryQueue[updatedIdx];
                // An undo may have replaced this operation while its HTTP
                // request was in flight. Never let that acknowledgement turn
                // a newer tombstone back into a synced create.
                if (current.operation != item.operation ||
                    current.payloadJson != item.payloadJson) {
                  debugPrint(
                      '[TurfScore][SYNC][ACK_SUPERSEDED] entityType=${item.entityType} entityId=${item.entityId} completedOperation=${item.operation} currentOperation=${current.operation}');
                  continue;
                }
                // A sync handler can block an operation after its final local
                // privacy check. Preserve that terminal state instead of
                // acknowledging the item as synced.
                if (current.status == 'blocked') continue;
                if (success) {
                  _inMemoryQueue[updatedIdx] = item.copyWith(
                    status: 'synced',
                    lastError: null,
                  );
                } else {
                  final attempts = item.attempts + 1;
                  final backoffMs = _calculateBackoffMs(attempts);
                  _inMemoryQueue[updatedIdx] = item.copyWith(
                    attempts: attempts,
                    status: 'retry_pending',
                    nextRetryAt: now + backoffMs,
                    lastError: 'Temporary network or server failure.',
                  );
                }
                itemStopwatch.stop();
                debugPrint(
                    '[TurfScore][SYNC][ITEM_END] entityType=${item.entityType} entityId=${item.entityId} status=${_inMemoryQueue[updatedIdx].status} elapsedMs=${itemStopwatch.elapsedMilliseconds}');
              }
            } catch (e) {
              final updatedIdx =
                  _inMemoryQueue.indexWhere((i) => i.id == item.id);
              if (updatedIdx >= 0) {
                final current = _inMemoryQueue[updatedIdx];
                if (current.operation != item.operation ||
                    current.payloadJson != item.payloadJson) {
                  continue;
                }
                final errorStr = e.toString();
                final errLower = errorStr.toLowerCase();
                final isNetwork = errLower.contains('socketexception') ||
                    errLower.contains('failed host lookup') ||
                    errLower.contains('connection refused') ||
                    errLower.contains('connection reset') ||
                    errLower.contains('timed out') ||
                    errLower.contains('unreachable') ||
                    errLower.contains('clientexception') ||
                    errLower.contains('handshake') ||
                    errLower.contains('os error');

                final isPermanent = !isNetwork &&
                    (errLower.contains('400') ||
                        errLower.contains('validation') ||
                        errLower.contains('22p02') ||
                        errLower.contains('23502') ||
                        // A different delivery at an active event position is a
                        // reconciliation conflict, never a retryable outage.
                        errLower.contains('23505') ||
                        errLower.contains('23514') ||
                        errLower.contains('22000'));

                _inMemoryQueue[updatedIdx] = item.copyWith(
                  attempts: item.attempts + 1,
                  status: isPermanent ? 'permanent_failure' : 'retry_pending',
                  nextRetryAt: isPermanent
                      ? null
                      : now + _calculateBackoffMs(item.attempts + 1),
                  lastError: errorStr,
                );
                itemStopwatch.stop();
                debugPrint(
                    '[TurfScore][SYNC][ITEM_END] entityType=${item.entityType} entityId=${item.entityId} status=${_inMemoryQueue[updatedIdx].status} elapsedMs=${itemStopwatch.elapsedMilliseconds}');
              }
            }
          }
        }

        // Post-pass check: are there remaining actionable items or was another pass requested?
        final remainingNow = DateTime.now().millisecondsSinceEpoch;
        final remainingPending =
            _inMemoryQueue.where((i) => i.isPending).toList();
        final hasMoreActionable =
            remainingPending.any((i) => _isItemActionable(i, remainingNow));

        if (hasMoreActionable || _needsAnotherPass) {
          continue;
        }

        // No immediate actionable items. Check if any items are waiting on future retry backoff.
        final futureRetries = remainingPending
            .where(
                (i) => i.nextRetryAt != null && i.nextRetryAt! > remainingNow)
            .map((i) => i.nextRetryAt!)
            .toList();

        if (futureRetries.isNotEmpty) {
          futureRetries.sort();
          final earliestWakeup = futureRetries.first;
          final delayMs = (earliestWakeup - remainingNow).clamp(100, 300000);
          _cancelRetryTimer(reason: 'rescheduling_retry_timer');
          debugPrint(
              '[TurfScore][SYNC][RETRY_TIMER_CREATED] delayMs=$delayMs nextWakeupAt=$earliestWakeup retryItems=${futureRetries.length}');
          debugPrint(
              '[TurfScore][SYNC][RETRY_SCHEDULED] delayMs=$delayMs nextWakeupInSec=${delayMs ~/ 1000} waitingItems=${futureRetries.length}');
          _retryTimer = Timer(Duration(milliseconds: delayMs), () {
            debugPrint(
                '[TurfScore][SYNC][RETRY_WAKEUP] reason=retry_timer_fired timestamp=${DateTime.now().millisecondsSinceEpoch}');
            debugPrint(
                '[TurfScore][SYNC][RETRY_WAKEUP_TRIGGER] triggered=true');
            onRetryWakeup?.call(reason: 'retry_wakeup');
          });
        }

        break;
      }

      final hasErrors = _inMemoryQueue.any((i) => i.isPermanentFailure);
      final hasPending = _inMemoryQueue.any((i) => i.isPending);
      _state = hasErrors
          ? SyncEngineState.error
          : (hasPending ? SyncEngineState.syncing : SyncEngineState.synced);
      if (!_stateController.isClosed) {
        _stateController.add(_state);
      }
    } finally {
      _isSyncing = false;
      final total = _inMemoryQueue.length;
      final pending = _inMemoryQueue.where((i) => i.status == 'pending').length;
      final retryPending =
          _inMemoryQueue.where((i) => i.status == 'retry_pending').length;
      final blocked = _inMemoryQueue.where((i) => i.status == 'blocked').length;
      final permanentFailure =
          _inMemoryQueue.where((i) => i.status == 'permanent_failure').length;
      final retryTimerActive = _retryTimer != null && _retryTimer!.isActive;

      debugPrint(
          '[TurfScore][SYNC][WORKER_IDLE] total=$total pending=$pending retryPending=$retryPending blocked=$blocked permanentFailure=$permanentFailure retryTimerActive=$retryTimerActive needsAnotherPass=$_needsAnotherPass');
      logQueueState();

      if (_needsAnotherPass) {
        scheduleMicrotask(() => onRetryWakeup?.call(reason: 'final_race_pass'));
      }
    }
  }

  int _calculateBackoffMs(int attempt) {
    if (attempt <= 1) return 1000;
    if (attempt == 2) return 5000;
    if (attempt == 3) return 15000;
    if (attempt == 4) return 60000;
    return 300000; // 5 minutes cap
  }

  void dispose() {
    _cancelRetryTimer(reason: 'dispose');
    _stateController.close();
  }
}
