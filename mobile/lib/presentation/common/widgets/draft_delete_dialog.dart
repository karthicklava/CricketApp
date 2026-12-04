import 'package:flutter/material.dart';

import '../../../core/theme.dart';

Future<bool> showDeleteDraftConfirmationDialog(
  BuildContext context, {
  required String matchName,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      scrollable: true,
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text('Delete match draft?'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            matchName,
            style: Theme.of(dialogContext)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const Text(
            'The saved match setup will be permanently deleted.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ],
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Keep draft'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.wicketRed,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Delete draft'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
