import 'guest_backup_service.dart';
import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide User;
import '../../core/services/crashlytics_service.dart';
import '../../core/services/supabase_service.dart';
import '../cloud/repositories/cloud_identity_repository.dart';
import '../local/database.dart';
import 'cloud_sync_engine.dart';
import 'sync_queue_repository.dart';

enum SyncState { offline, syncing, synced, error }

class SyncManager {
  final AppDatabase _db;
  final Dio? _dio;
  final String serverBaseUrl;
  final CloudSyncEngine _engine;
  final String? _storeOwnerUid;
  bool _paused = false;
  bool _disposed = false;

  bool _maySyncAs(String? uid) =>
      !_paused &&
      !_disposed &&
      (_storeOwnerUid == null ||
          (_storeOwnerUid != '' && _storeOwnerUid == uid));

  StreamSubscription? _connectivitySub;
  ConnectivityResult _networkStatus = ConnectivityResult.wifi;

  SyncManager(
    this._db, [
    this._dio,
    this.serverBaseUrl = 'http://localhost:3000/api/v1',
    this._storeOwnerUid,
  ]) : _engine = CloudSyncEngine() {
    _engine.onRetryWakeup =
        ({required String reason}) => triggerSync(reason: reason);
    _initConnectivityListener();
    _engine.recoverStaleSyncingItems(60000); // 60s timeout recovery
  }

  SyncState get state {
    switch (_engine.state) {
      case SyncEngineState.offline:
        return SyncState.offline;
      case SyncEngineState.syncing:
        return SyncState.syncing;
      case SyncEngineState.synced:
        return SyncState.synced;
      case SyncEngineState.error:
        return SyncState.error;
    }
  }

  CloudSyncEngine get engine => _engine;

  void _initConnectivityListener() {
    try {
      _networkStatus = ConnectivityResult.wifi;
      Connectivity().checkConnectivity().then((dynamic result) {
        if (result is List<ConnectivityResult>) {
          _networkStatus =
              result.contains(ConnectivityResult.none) && result.length == 1
                  ? ConnectivityResult.none
                  : ConnectivityResult.wifi;
        } else if (result is ConnectivityResult) {
          _networkStatus = result;
        }
        if (_networkStatus != ConnectivityResult.none) {
          triggerSync(reason: 'connectivity_check');
        }
      }).catchError((_) {
        _networkStatus = ConnectivityResult.wifi;
        triggerSync(reason: 'connectivity_fallback');
      });

      _connectivitySub =
          Connectivity().onConnectivityChanged.listen((dynamic result) {
        if (result is List<ConnectivityResult>) {
          _networkStatus =
              result.contains(ConnectivityResult.none) && result.length == 1
                  ? ConnectivityResult.none
                  : ConnectivityResult.wifi;
        } else if (result is ConnectivityResult) {
          _networkStatus = result;
        }
        if (_networkStatus != ConnectivityResult.none) {
          _engine.accelerateRetries(reason: 'connectivity_changed');
          triggerSync(reason: 'connectivity_changed');
        }
      }, onError: (_) {});
    } catch (_) {
      _networkStatus = ConnectivityResult.wifi;
      triggerSync(reason: 'connectivity_catch');
    }
  }

  bool _hasRunDirectTest = false;
  bool _hasVerifiedAuth = false;
  String? _deliveryRecoveryUser;

  Future<void> _hydrateDurableQueue() async {
    if (_engine.isSyncing) return;
    List<SyncQueueTableData> rows;
    try {
      if (_storeOwnerUid != null)
        await _db.repairLegacyGuestMatchBackupPayloads();
      rows = await _db.getSyncQueueItemsForRecovery();
      for (final row in rows) {
        if (row.entityType != 'player' || row.status != 'blocked' ||
            row.errorMessage != 'privacy_local_only') continue;
        final data = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        if (data['_guest_backup'] != true || data['id'] != row.entityId) continue;
        final player = await _db.getPlayerById(row.entityId);
        if (player == null || player.identityPrivacy != data['identity_privacy']) continue;
        if (!await _db.isCloudOperationPrivacyBlocked(
            entityType: row.entityType, entityId: row.entityId,
            matchId: row.matchId, payload: data)) {
          await _db.updateSyncItemStatus(row.id, 'pending');
        }
      }
      if (rows.any((r) => r.entityType == 'player' && r.status == 'blocked')) {
        rows = await _db.getSyncQueueItemsForRecovery();
      }
    } catch (error) {
      // A disposed database during application/test teardown is not a sync
      // failure and must not create an unhandled background future.
      debugPrint('[TurfScore][SYNC][DURABLE_QUEUE_UNAVAILABLE] $error');
      return;
    }
    _engine.replaceQueueFromDurableStore(rows
        .where((row) => row.entityId.isNotEmpty || row.eventId != null)
        .map((row) => SyncQueueItem(
              id: row.id,
              entityType: row.entityType,
              entityId: row.entityId.isNotEmpty ? row.entityId : row.eventId!,
              operation: row.operation,
              priority: row.priority,
              dependencyEntityType: row.dependencyEntityType,
              dependencyEntityId: row.dependencyEntityId,
              matchId: row.matchId,
              payloadJson: row.payloadJson,
              attempts: row.attempts,
              nextRetryAt: row.nextRetryAt,
              lastAttemptAt: row.lastAttemptAt,
              status: row.status == 'syncing' ? 'retry_pending' : row.status,
              lastError: row.errorMessage,
              createdAt: row.createdAt,
              updatedAt: row.updatedAt,
            ))
        .toList());
  }

  Future<void> _persistWorkerState() async {
    for (final item in _engine.queue) {
      // Queue ids from the durable hydration are SQLite row ids. Synthetic
      // in-memory test items are intentionally ignored here.
      if (item.id <= 0) continue;
      try {
        await _db.updateDurableSyncItem(
          item.id,
          operation: item.operation,
          payloadJson: item.payloadJson,
          status: item.status,
          attempts: item.attempts,
          nextRetryAt: item.isPermanentFailure ? null : item.nextRetryAt,
          lastAttemptAt: item.lastAttemptAt,
          error: item.lastError,
        );
      } catch (error) {
        debugPrint(
            '[TurfScore][SYNC][DURABLE_QUEUE_PERSIST_UNAVAILABLE] $error');
        return;
      }
    }
  }

  Future<void>? _activeSync;
  String? _nextSyncReason;

  /// Serializes hydration, sending and persistence. A trigger during a pass
  /// schedules another read of SQLite after that pass has persisted.
  Future<void> triggerSync({String reason = 'manual'}) {
    if (_paused || _disposed || _storeOwnerUid == '') return Future.value();
    _nextSyncReason = reason;
    return _activeSync ??= Future<void>.microtask(() async {
      try {
        while (_nextSyncReason != null) {
          final nextReason = _nextSyncReason!;
          _nextSyncReason = null;
          await _runSync(nextReason);
        }
      } finally {
        _activeSync = null;
      }
    });
  }

  Future<void> _runSync(String reason) async {
    if (_paused || _disposed) return;
    if (_storeOwnerUid != null) {
      try {
        if (!_maySyncAs(FirebaseAuth.instance.currentUser?.uid)) return;
      } catch (_) {
        return;
      }
    }
    await _hydrateDurableQueue();
    final isProcessing = _engine.isSyncing;
    final pendingCount = _engine.queue.where((i) => i.isPending).length;

    if (reason.contains('connectivity') ||
        reason.contains('network') ||
        reason == 'manual_retry' ||
        reason == 'retry_wakeup') {
      _engine.accelerateRetries(reason: reason);
    }

    debugPrint('''[TurfScore][SYNC][TRIGGER]
reason=$reason
isSyncing=$isProcessing
needsAnotherPass=${_engine.needsAnotherPass}
queuePending=$pendingCount''');

    if (isProcessing) {
      _engine.requestAnotherPass(reason: reason);
      return;
    }

    bool isOnline = _networkStatus != ConnectivityResult.none;
    if (!isOnline && SupabaseService.isInitialized) {
      isOnline = await SupabaseService.checkConnection();
    }

    User? fbUser;
    try {
      fbUser = FirebaseAuth.instance.currentUser;
    } catch (_) {}

    if (!_maySyncAs(fbUser?.uid)) return;

    if (!_hasVerifiedAuth &&
        fbUser != null &&
        SupabaseService.isInitialized &&
        SupabaseService.client != null) {
      try {
        final rpcResult =
            await SupabaseService.client!.rpc('verify_firebase_jwt_auth_rpc');
        debugPrint('[TurfScore][AUTH][RPC] result=$rpcResult');
        _hasVerifiedAuth = true;
      } catch (rpcErr) {
        debugPrint('[TurfScore][AUTH][RPC] result=ERROR: $rpcErr');
      }
    }

    final client = SupabaseService.client;
    if (isOnline &&
        fbUser != null &&
        client != null &&
        _deliveryRecoveryUser != fbUser.uid) {
      try {
        // This relation is created atomically with the replacement index.
        await client.from('delivery_tombstones').select('match_id').limit(0);
        final count = await _db.requeueLegacyDeliveryConflicts();
        _deliveryRecoveryUser = fbUser.uid;
        debugPrint('[TurfScore][SYNC][LEGACY_DELIVERY_RECOVERY] count=$count');
        if (count > 0) await _hydrateDurableQueue();
      } on PostgrestException catch (error) {
        debugPrint(
            '[TurfScore][SYNC][LEGACY_DELIVERY_RECOVERY] code=${error.code}');
      } catch (error) {
        debugPrint(
            '[TurfScore][SYNC][LEGACY_DELIVERY_RECOVERY] errorType=${error.runtimeType}');
      }
    }

    if (isOnline &&
        fbUser != null &&
        await _db.recoverLegacyManualMatchEnds() > 0) {
      await _hydrateDurableQueue();
    }
    if (isOnline &&
        fbUser != null &&
        client != null &&
        reason == 'account_refresh') {
      try {
        final profileId = await SupabaseService.resolveCurrentProfileId();
        if (profileId != null) {
          final ownedMatches = await client
              .from('matches')
              .select('id')
              .eq('created_by_profile_id', profileId)
              .inFilter('status', AppDatabase.activeMatchStatuses.toList())
              .filter('deleted_at', 'is', null);
          final activeIds =
              ownedMatches.map((match) => match['id'] as String).toSet();
          if (await _db.recoverNormalMatchCompletions(activeIds) > 0) {
            await _hydrateDurableQueue();
          }
        }
      } on PostgrestException catch (error) {
        debugPrint(
            '[TurfScore][SYNC][NORMAL_COMPLETION_RECOVERY] code=${error.code}');
      } catch (error) {
        debugPrint(
            '[TurfScore][SYNC][NORMAL_COMPLETION_RECOVERY] errorType=${error.runtimeType}');
      }
    }
    await _engine.processQueue(
      isOnline: isOnline,
      reason: reason,
      syncItemHandler: (item) async {
        if (!SupabaseService.isInitialized || SupabaseService.client == null) {
          debugPrint('[TurfScore][SYNC][RETURN] reason=not_initialized');
          return false;
        }

        // PHASE 6 — VERIFY FIREBASE TOKEN
        User? user;
        try {
          user = FirebaseAuth.instance.currentUser;
        } catch (_) {}

        if (user == null || !_maySyncAs(user.uid)) {
          debugPrint(
              '[TurfScore][SYNC][RETURN] reason=no_authenticated_firebase_user');
          return false;
        }

        final token = await user.getIdToken();
        debugPrint(
            '[TurfScore][AUTH] firebaseUser=true firebaseUid=${user.uid} tokenPresent=${token != null && token.isNotEmpty} tokenLength=${token?.length ?? 0}');

        final client = SupabaseService.client;
        if (client == null) {
          debugPrint('[TurfScore][SYNC][RETURN] reason=client_unavailable');
          return false;
        }

        final Map<String, dynamic> payload = jsonDecode(item.payloadJson);
        if (await _db.isCloudOperationPrivacyBlocked(
          entityType: item.entityType,
          entityId: item.entityId,
          matchId: item.matchId,
          dependencyEntityId: item.dependencyEntityId,
          payload: payload,
        )) {
          await _db.blockDurableSyncItemForPrivacy(item.id);
          _engine.blockQueueItem(item.id);
          debugPrint(
              '[TurfScore][SYNC][ITEM_BLOCKED] reason=privacy_local_only entityType=${item.entityType}');
          return true;
        }
        final guestBackup = payload.remove('_guest_backup') == true;
        if (guestBackup && item.entityType == 'match') {
          final legacyMatchDate = payload.remove('match_date');
          payload.remove('batting_first_team_id');
          if (legacyMatchDate != null) {
            payload.putIfAbsent('created_at', () => legacyMatchDate);
          }
        }

        // PHASE 13 — PROFILE SPECIAL HANDLING
        if (item.entityType == 'profile') {
          final profileStopwatch = Stopwatch()..start();
          try {
            debugPrint(
                '[TurfScore][E2E_SYNC][START] phase=guest_migration entityType=profile entityId=${item.entityId} table=profiles operation=sync_user_identity_rpc attempt=${item.attempts + 1}');
            debugPrint(
                '[TurfScore][CLOUD][REQUEST] table=profiles entityType=profile entityId=${item.entityId} operation=sync_user_identity_rpc payloadKeys=${payload.keys.toList()}');

            final identityRepo = CloudIdentityRepository();
            final result = await identityRepo.syncUserIdentity(
              rawPhone: payload['phone_normalized'] as String?,
              displayName: payload['display_name'] as String?,
            );
            final success = result?.profileId.isNotEmpty ?? false;
            profileStopwatch.stop();

            debugPrint(
                '[TurfScore][E2E_SYNC][RESULT] status=SUCCESS entityType=profile entityId=${item.entityId} table=profiles operation=sync_user_identity_rpc');
            debugPrint(
                '[TurfScore][CLOUD][SUCCESS] table=profiles entityType=profile entityId=${item.entityId}');
            debugPrint(
                '[TurfScore][QUEUE][COMPLETE] entityType=profile entityId=${item.entityId}');
            return success;
          } catch (e) {
            profileStopwatch.stop();
            String code = 'UNKNOWN';
            String message = e.toString();
            String details = 'NONE';
            String hint = 'NONE';
            if (e is PostgrestException) {
              code = e.code ?? 'UNKNOWN';
              message = e.message;
              details = e.details?.toString() ?? 'NONE';
              hint = e.hint?.toString() ?? 'NONE';
            }

            final errLower = message.toLowerCase();
            final isNetworkError = errLower.contains('socketexception') ||
                errLower.contains('failed host lookup') ||
                errLower.contains('connection refused') ||
                errLower.contains('connection reset') ||
                errLower.contains('timed out') ||
                errLower.contains('unreachable') ||
                errLower.contains('clientexception') ||
                errLower.contains('handshake') ||
                errLower.contains('os error');

            if (isNetworkError) {
              debugPrint(
                  '[TurfScore][SYNC][NETWORK_ERROR] entityType=profile entityId=${item.entityId} attempt=${item.attempts + 1} networkError=true errorType=${e.runtimeType} message="$message"');
            }

            debugPrint(
                '[TurfScore][E2E_SYNC][RESULT] status=ERROR entityType=profile entityId=${item.entityId} table=profiles operation=sync_user_identity_rpc errorType=${e.runtimeType} errorCode=$code errorMessage="$message" errorDetails="$details" errorHint="$hint"');
            debugPrint(
                '[TurfScore][CLOUD][ERROR] table=profiles entityType=profile entityId=${item.entityId} operation=sync_user_identity_rpc code=$code message="$message" details="$details" hint="$hint"');
            return false;
          }
        }

        String tableName;
        if (item.entityType == 'player') {
          tableName = 'players';
        } else if (item.entityType == 'team') {
          tableName = 'teams';
        } else if (item.entityType == 'team_player') {
          tableName = 'team_players';
        } else if (item.entityType == 'match' ||
            item.entityType == 'match_end') {
          tableName = 'matches';
        } else if (item.entityType == 'innings' ||
            item.entityType == 'innings_opening') {
          tableName = 'innings';
        } else if (item.entityType == 'match_player') {
          tableName = 'match_players';
        } else if (item.entityType == 'delivery') {
          tableName = 'deliveries';
        } else {
          tableName = '${item.entityType}s';
        }

        // Diagnostic timing and host logging
        final stopwatch = Stopwatch()..start();
        final host =
            Uri.tryParse(SupabaseService.client?.rest.url ?? '')?.host ??
                'qhrelkrwaqubekbluqlv.supabase.co';
        debugPrint(
            '[TurfScore][CLOUD][REQUEST_BEGIN] host=$host table=$tableName entityId=${item.entityId} attempt=${item.attempts + 1}');

        if (item.entityType == 'delivery' && item.id > 0) {
          final claimed = await _db.updateDurableSyncItem(
            item.id,
            operation: item.operation,
            payloadJson: item.payloadJson,
            status: 'syncing',
            lastAttemptAt: DateTime.now().millisecondsSinceEpoch,
          );
          if (claimed == 0) return true;
        }

        // Older builds queued derived awards as deliveries. Awards stay in
        // the local scorecard and can be derived again from the score ledger.
        final award = payload['award'];
        if (item.entityType == 'delivery' &&
            item.operation == 'create' &&
            payload['type'] == 'MATCH_AWARD_UPSERTED' &&
            award is Map &&
            award['id'] == item.entityId &&
            !payload.containsKey('id')) {
          return true;
        }

        // PHASE 10 — VERIFY ACTUAL CLOUD OPERATION
        debugPrint(
            '[TurfScore][E2E_SYNC][START] phase=sync entityType=${item.entityType} entityId=${item.entityId} table=$tableName operation=${item.operation} attempt=${item.attempts + 1}');
        debugPrint(
            '[TurfScore][CLOUD][REQUEST] table=$tableName entityType=${item.entityType} entityId=${item.entityId} operation=${item.operation} payloadKeys=${payload.keys.toList()}');

        Future<void> performOperation() async {
          if (!_maySyncAs(FirebaseAuth.instance.currentUser?.uid)) {
            throw StateError('Scoring account changed during sync.');
          }
          if (item.operation == 'delete') {
            if (item.entityType == 'delivery') {
              // The RPC records the delete intent before considering the
              // active row, so an upload which completes after this request
              // cannot resurrect the delivery.
              await client.rpc('tombstone_delivery_rpc', params: {
                'p_delivery_id': item.entityId,
                'p_match_id': item.matchId,
              });
            } else if (item.entityType == 'match') {
              await client.rpc('delete_owned_match_draft_rpc', params: {
                'p_match_id':
                    GuestBackupService.cloudMatchUuidFor(item.entityId),
                'p_deleted_at': payload['deleted_at'],
              });
            } else {
              await client.from(tableName).update({
                'deleted_at': DateTime.now().toIso8601String(),
              }).eq('id', item.entityId);
            }
          } else {
            if (item.entityType == 'match' &&
                (await _db.deletedDraftIds([item.entityId, item.matchId]))
                    .isNotEmpty) {
              return;
            }
            if (item.entityType == 'delivery') {
              final result =
                  await client.rpc('upsert_delivery_event_rpc', params: {
                'p_delivery': payload,
              });
              if (result is Map && result['status'] == 'tombstoned') {
                debugPrint(
                    '[TurfScore][SYNC][DELIVERY_SUPERSEDED] operation=create');
                throw const PostgrestException(
                  code: '22000',
                  message: 'Delivery is tombstoned',
                );
              }
            } else if (item.entityType == 'match_end') {
              if (guestBackup &&
                  _engine.queue.any((pending) =>
                      pending.id != item.id &&
                      pending.matchId == item.matchId &&
                      pending.status != 'synced')) {
                throw const PostgrestException(
                  code: '40001',
                  message: 'Guest match records have not synced',
                );
              }
              final rpc = payload['ended_manually'] == false
                  ? 'complete_scoring_match_rpc'
                  : 'end_scoring_match_rpc';
              await client.rpc(rpc, params: {'p_end': payload});
            } else if (item.entityType == 'innings_opening') {
              await client.rpc('save_innings_opening_players_rpc', params: {
                'p_setup': payload,
              });
            } else if (guestBackup && item.entityType == 'match') {
              // A repeated backup must not reopen an already finalized match.
              await client
                  .from(tableName)
                  .upsert(payload, ignoreDuplicates: true);
            } else if (tableName == 'innings' && item.operation == 'create') {
              // Seed new guest innings without overwriting existing cloud totals.
              await client
                  .from(tableName)
                  .upsert(payload, ignoreDuplicates: true);
            } else if (tableName == 'match_players') {
              await client
                  .from(tableName)
                  .upsert(payload, onConflict: 'match_id,player_id');
            } else if (tableName == 'team_players') {
              await client
                  .from(tableName)
                  .upsert(payload, onConflict: 'team_id,player_id');
            } else {
              await client.from(tableName).upsert(payload);
            }
          }
        }

        try {
          await performOperation();
          stopwatch.stop();

          debugPrint(
              '[TurfScore][CLOUD][REQUEST_END] table=$tableName entityId=${item.entityId} success=true elapsedMs=${stopwatch.elapsedMilliseconds}');
          debugPrint(
              '[TurfScore][E2E_SYNC][RESULT] status=SUCCESS entityType=${item.entityType} entityId=${item.entityId} table=$tableName operation=${item.operation}');
          debugPrint(
              '[TurfScore][CLOUD][SUCCESS] table=$tableName entityType=${item.entityType} entityId=${item.entityId}');
          debugPrint(
              '[TurfScore][QUEUE][COMPLETE] entityType=${item.entityType} entityId=${item.entityId}');

          return true;
        } catch (e, stack) {
          stopwatch.stop();
          String code = 'UNKNOWN';
          String message = e.toString();
          String details = 'NONE';
          String hint = 'NONE';
          if (e is PostgrestException) {
            code = e.code ?? 'UNKNOWN';
            message = e.message;
            details = e.details?.toString() ?? 'NONE';
            hint = e.hint?.toString() ?? 'NONE';
          }

          if (item.entityType == 'delivery' &&
              const {'23505', '23514', '22000'}.contains(code)) {
            final kind = switch (code) {
              '23505' => message.contains('uq_deliveries_active_position')
                  ? 'active_position_conflict'
                  : 'unique_constraint_conflict',
              '22000' when message == 'Delivery is tombstoned' =>
                'remote_tombstone',
              '22000' when message == 'Match event order conflict' =>
                'match_event_order_conflict',
              '22000' => 'event_id_payload_conflict',
              _ => 'invalid_delivery_sequence',
            };
            debugPrint(
                '[TurfScore][SYNC][DELIVERY_CONFLICT] code=$code kind=$kind operation=${item.operation}');
            CrashlyticsService.recordSyncError(
              e,
              stack,
              entityType: item.entityType,
              operation: item.operation,
              errorCode: code,
            );
            throw Exception(
                'Deterministic delivery conflict (code=$code, kind=$kind)');
          }

          final errStr = message.toLowerCase();
          final isNetworkError = errStr.contains('socketexception') ||
              errStr.contains('failed host lookup') ||
              errStr.contains('connection refused') ||
              errStr.contains('connection reset') ||
              errStr.contains('timed out') ||
              errStr.contains('unreachable') ||
              errStr.contains('clientexception') ||
              errStr.contains('handshake') ||
              errStr.contains('os error');

          if (!isNetworkError) {
            CrashlyticsService.recordSyncError(
              e,
              stack,
              entityType: item.entityType,
              operation: item.operation,
              errorCode: code,
            );
          }

          debugPrint(
              '[TurfScore][CLOUD][REQUEST_END] table=$tableName entityId=${item.entityId} success=false elapsedMs=${stopwatch.elapsedMilliseconds}');

          if (isNetworkError) {
            debugPrint(
                '[TurfScore][SYNC][NETWORK_ERROR] entityType=${item.entityType} entityId=${item.entityId} attempt=${item.attempts + 1} networkError=true errorType=${e.runtimeType} message="$message"');
            debugPrint(
                '[TurfScore][CLOUD][NETWORK_FAILURE] host=$host table=$tableName entityId=${item.entityId} elapsedMs=${stopwatch.elapsedMilliseconds} error="$message"');
          }

          debugPrint(
              '[TurfScore][E2E_SYNC][RESULT] status=ERROR entityType=${item.entityType} entityId=${item.entityId} table=$tableName operation=${item.operation} errorType=${e.runtimeType} errorCode=$code errorMessage="$message" errorDetails="$details" errorHint="$hint"');
          debugPrint(
              '[TurfScore][CLOUD][ERROR] table=$tableName entityType=${item.entityType} entityId=${item.entityId} operation=${item.operation} code=$code message="$message" details="$details" hint="$hint"');

          // The cloud match already has a terminal state. Preserve this
          // operation for reconciliation and stop sending the same request.
          if (item.entityType == 'match_end' &&
              code == '22000' &&
              message == 'Match is no longer active') {
            rethrow;
          }

          // Handle genuine JWT expiration (strictly excluding PostgreSQL 42501 permission denied)
          final isPermissionDenied =
              errStr.contains('42501') || errStr.contains('permission denied');
          final isJwtExpired = !isPermissionDenied &&
              (errStr.contains('jwt expired') ||
                  (errStr.contains('401') && !errStr.contains('42501')));
          if (isJwtExpired) {
            debugPrint(
                '[TurfScore][AUTH] JWT expiration caught for entity=${item.entityType}. Force-refreshing Firebase token once...');
            try {
              final fbUser = FirebaseAuth.instance.currentUser;
              await fbUser?.getIdToken(true);
              await performOperation();

              debugPrint(
                  '[TurfScore][E2E_SYNC][RESULT] status=SUCCESS entityType=${item.entityType} entityId=${item.entityId} table=$tableName operation=${item.operation}');
              debugPrint(
                  '[TurfScore][CLOUD][SUCCESS] table=$tableName entityType=${item.entityType} entityId=${item.entityId}');
              debugPrint(
                  '[TurfScore][QUEUE][COMPLETE] entityType=${item.entityType} entityId=${item.entityId}');
              return true;
            } catch (retryErr) {
              debugPrint(
                  '[TurfScore][AUTH] Token refresh retry failed: $retryErr');
            }
          }

          final isDeterministic = code == '22P02' ||
              code == '23502' ||
              code == '23505' ||
              errStr.contains('invalid input syntax') ||
              errStr.contains('not_null_violation');
          if (isDeterministic) {
            throw Exception(
                'Deterministic PostgreSQL failure (code=$code): $message');
          }

          return false;
        }
      },
    );
    await _persistWorkerState();
  }

  /// Helper for backward compatibility
  Future<void> processPendingQueue() async {
    await triggerSync(reason: 'processPendingQueue');
  }

  /// Enqueue operation helper
  void enqueueOperation({
    required String entityType,
    required String entityId,
    required String operation,
    required String matchId,
    required String payloadJson,
    String? dependencyEntityType,
    String? dependencyEntityId,
  }) {
    debugPrint('''[TurfScore][QUEUE][ADD]
entityType=$entityType
entityId=$entityId
operation=$operation''');

    _engine.enqueueOperation(
      entityType: entityType,
      entityId: entityId,
      operation: operation,
      matchId: matchId,
      payloadJson: payloadJson,
      dependencyEntityType: dependencyEntityType,
      dependencyEntityId: dependencyEntityId,
    );
    triggerSync(reason: 'enqueueOperation_$entityType');
  }

  /// User-friendly error message formatter
  String getUserFacingErrorMessage() {
    if (state == SyncState.offline || state == SyncState.error) {
      return 'Your changes are safely saved on this device and will sync when possible.';
    }
    return 'All changes synced.';
  }

  Future<void> pauseAndDrain() async {
    _paused = true;
    _nextSyncReason = null;
    try {
      await _activeSync;
    } catch (_) {
      // Pending queue rows remain in their account store.
    }
  }

  void resume() {
    if (_disposed) return;
    _paused = false;
    triggerSync(reason: 'sign_out_failed');
  }

  void dispose() {
    _disposed = true;
    _nextSyncReason = null;
    _connectivitySub?.cancel();
    _engine.dispose();
  }
}
