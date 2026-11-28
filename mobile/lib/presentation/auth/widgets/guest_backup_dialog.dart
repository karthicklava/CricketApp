import 'package:flutter/material.dart';

class GuestBackupDialog extends StatefulWidget {
  final Future<void> Function() onBackup;
  final VoidCallback onDismiss;

  const GuestBackupDialog({
    super.key,
    required this.onBackup,
    required this.onDismiss,
  });

  static Future<void> show(
    BuildContext context, {
    required Future<void> Function() onBackup,
    required VoidCallback onDismiss,
  }) {
    return showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => GuestBackupDialog(
        onBackup: onBackup,
        onDismiss: onDismiss,
      ),
    );
  }

  @override
  State<GuestBackupDialog> createState() => _GuestBackupDialogState();
}

class _GuestBackupDialogState extends State<GuestBackupDialog> {
  bool _isBackingUp = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text(
        'Back up your TurfScore data?',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Save your teams and match history to your TurfScore account.',
            style: TextStyle(fontSize: 14, color: Colors.black87),
          ),
          if (_isBackingUp) ...[
            const SizedBox(height: 16),
            const Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 12),
                Text(
                  'Preparing your backup...',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.blue),
                ),
              ],
            ),
          ],
        ],
      ),
      actions: [
        if (!_isBackingUp)
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              widget.onDismiss();
            },
            child: const Text(
              'Not Now',
              style: TextStyle(color: Colors.grey, fontWeight: FontWeight.w600),
            ),
          ),
        ElevatedButton(
          onPressed: _isBackingUp
              ? null
              : () async {
                  setState(() {
                    _isBackingUp = true;
                  });
                  await widget.onBackup();
                  if (mounted) {
                    Navigator.of(context).pop();
                  }
                },
          style: ElevatedButton.styleFrom(
            backgroundColor: Theme.of(context).primaryColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          child: const Text('Back Up My Data'),
        ),
      ],
    );
  }
}
