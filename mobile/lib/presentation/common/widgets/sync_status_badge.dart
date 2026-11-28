import 'package:flutter/material.dart';
import '../../../data/sync/sync_manager.dart';

class SyncStatusBadge extends StatelessWidget {
  final SyncState state;
  final VoidCallback? onTapRetry;

  const SyncStatusBadge({
    super.key,
    required this.state,
    this.onTapRetry,
  });

  @override
  Widget build(BuildContext context) {
    switch (state) {
      case SyncState.synced:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.green.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.green.shade200),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_done, size: 14, color: Colors.green.shade700),
              const SizedBox(width: 4),
              Text(
                'Synced',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.green.shade800),
              ),
            ],
          ),
        );
      case SyncState.syncing:
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.blue.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.blue.shade200),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.blue.shade700),
              ),
              const SizedBox(width: 6),
              Text(
                'Syncing...',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.blue.shade800),
              ),
            ],
          ),
        );
      case SyncState.offline:
      case SyncState.error:
        return GestureDetector(
          onTap: onTapRetry,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.amber.shade300),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off, size: 14, color: Colors.amber.shade900),
                const SizedBox(width: 4),
                Text(
                  'Saved on this device',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.amber.shade900),
                ),
              ],
            ),
          ),
        );
    }
  }
}
