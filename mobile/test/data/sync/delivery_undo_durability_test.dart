import 'dart:async';
import 'dart:io';

import 'package:cricket_scorer/data/local/database.dart';
import 'package:cricket_scorer/data/sync/cloud_sync_engine.dart';
import 'package:cricket_scorer/data/sync/sync_queue_repository.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const createPayload = '{"id":"delivery-a"}';
  const deletePayload = '{"id":"delivery-a","match_id":"match"}';
  const queueEntry = SyncQueueTableCompanion(
    entityType: Value('delivery'),
    entityId: Value('delivery-a'),
    eventId: Value('delivery-a'),
    operation: Value('create'),
    matchId: Value('match'),
    payloadJson: Value(createPayload),
  );

  for (final uploaded in [false, true]) {
    test(
        'undo survives SQLite restart after ${uploaded ? 'synced' : 'claimed'} upload',
        () async {
      final directory = await Directory.systemTemp.createTemp('delivery-undo');
      final file = File('${directory.path}/queue.sqlite');
      var db = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(() async {
        await db.close();
        await directory.delete(recursive: true);
      });
      final id = await db.into(db.syncQueueTable).insert(queueEntry);
      expect(
          await db.updateDurableSyncItem(
            id,
            operation: 'create',
            payloadJson: createPayload,
            status: uploaded ? 'synced' : 'syncing',
          ),
          1);

      await db.undoDeliveryTransaction(
        eventId: 'delivery-a',
        matchId: 'match',
        tombstonePayloadJson: deletePayload,
      );
      expect(
          await db.updateDurableSyncItem(
            id,
            operation: 'create',
            payloadJson: createPayload,
            status: 'synced',
          ),
          uploaded ? 1 : 0);
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(file));
      final tombstone = (await db.getSyncQueueItemsForRecovery()).single;
      expect(tombstone.operation, 'delete');
      expect(tombstone.entityId, 'delivery-a');
      expect(tombstone.matchId, 'match');
      expect(tombstone.status, 'pending');
    });
  }

  test('undo supersedes even an apparently unclaimed legacy upload', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final id = await db.into(db.syncQueueTable).insert(queueEntry);
    await db.undoDeliveryTransaction(
      eventId: 'delivery-a',
      matchId: 'match',
      tombstonePayloadJson: deletePayload,
    );
    expect(
        await db.updateDurableSyncItem(
          id,
          operation: 'create',
          payloadJson: createPayload,
          status: 'syncing',
        ),
        0);
    expect(
        (await db.getSyncQueueItemsForRecovery()).single.operation, 'delete');
  });

  test('only matching legacy unique-key failures are requeued', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await db.into(db.deliveriesTable).insert(DeliveriesTableCompanion.insert(
          eventId: 'delivery-a',
          matchId: 'match',
          inningsId: 'match_inn_1',
          overNumber: 0,
          legalBallNumber: 1,
          eventSequence: 7,
          sequenceInOver: const Value(2),
          strikerId: 'a',
          nonStrikerId: 'b',
          bowlerId: 'c',
          scorerDeviceId: 'device',
          previousEventHash: 'previous',
          clientTimestamp: 1,
        ));
    const payload =
        '{"id":"delivery-a","match_id":"match","over_number":0,"event_sequence":7,"sequence_in_over":2}';
    const oldError =
        '23505 duplicate key violates unique constraint "uq_delivery_position"';
    await db.into(db.syncQueueTable).insert(queueEntry.copyWith(
          payloadJson: const Value(payload),
          status: const Value('permanent_failure'),
          errorMessage: const Value(oldError),
        ));
    await db.into(db.syncQueueTable).insert(queueEntry.copyWith(
          entityId: const Value('undone-delivery'),
          status: const Value('permanent_failure'),
          errorMessage: const Value(oldError),
        ));
    expect(await db.requeueLegacyDeliveryConflicts(), 1);
    expect(await db.requeueLegacyDeliveryConflicts(), 0);
    final queue = await db.getSyncQueueItemsForRecovery();
    final recovered =
        queue.singleWhere((item) => item.entityId == 'delivery-a');
    expect(recovered.payloadJson, payload);
    expect(recovered.status, 'retry_pending');
    expect(
        queue.singleWhere((item) => item.entityId == 'undone-delivery').status,
        'permanent_failure');
  });

  test('replacement waits while the tombstone is offline or backing off',
      () async {
    final engine = CloudSyncEngine();
    addTearDown(engine.dispose);
    const replacement = SyncQueueItem(
      id: 2,
      entityType: 'delivery',
      entityId: 'delivery-b',
      operation: 'create',
      priority: 8,
      matchId: 'match',
      payloadJson: '{}',
      createdAt: 1,
      updatedAt: 1,
    );
    final tombstone = replacement.copyWith(
      id: 3,
      entityId: 'delivery-a',
      operation: 'delete',
      createdAt: 2,
    );
    engine.replaceQueueFromDurableStore([replacement, tombstone]);
    final sent = <String>[];
    Future<bool> send(SyncQueueItem item) async {
      sent.add(item.entityId);
      return item.operation == 'create' || sent.length > 1;
    }

    await engine.processQueue(isOnline: false, syncItemHandler: send);
    expect(sent, isEmpty);
    await engine.processQueue(syncItemHandler: send);
    expect(sent, ['delivery-a']);
    engine.accelerateRetries(reason: 'test_reconnect');
    await engine.processQueue(syncItemHandler: send);
    expect(sent, ['delivery-a', 'delivery-a', 'delivery-b']);
  });

  test('late upload error cannot overwrite a superseding operation', () async {
    final engine = CloudSyncEngine();
    addTearDown(engine.dispose);
    engine.enqueueOperation(
        entityType: 'delivery',
        entityId: 'delivery-a',
        operation: 'create',
        matchId: 'match',
        payloadJson: createPayload);
    final began = Completer<void>();
    final upload = Completer<bool>();
    final sent = <String>[];
    final run = engine.processQueue(syncItemHandler: (item) async {
      sent.add(item.operation);
      if (item.operation == 'delete') return true;
      began.complete();
      return upload.future;
    });
    await began.future;
    engine.handleUndoDelivery('delivery-a');
    upload.completeError(StateError('23505'));
    await run;
    expect(sent, ['create', 'delete']);
    expect(engine.queue.single.status, 'synced');
  });
}
