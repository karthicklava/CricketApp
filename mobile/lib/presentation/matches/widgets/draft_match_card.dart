import 'package:flutter/material.dart';
import '../../../core/theme.dart';
import '../../../core/utils/match_datetime_formatter.dart';
import '../../../data/local/database.dart';
import '../../common/widgets/draft_delete_dialog.dart';
import '../../common/widgets/sports_ui.dart';

class DraftMatchCard extends StatelessWidget {
  final MatchesTableData match;
  final VoidCallback onResume;
  final Future<void> Function() onDelete;

  const DraftMatchCard({
    super.key,
    required this.match,
    required this.onResume,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final lastUpdated = DateTime.fromMillisecondsSinceEpoch(
      match.updatedAt ?? match.createdAt,
    );
    final updatedText = MatchDateTimeFormatter.smartUpdatedTime(lastUpdated);
    final venue = match.venueName?.trim();
    final details = [
      if (match.totalOvers case final overs?)
        '$overs ${overs == 1 ? 'over' : 'overs'}',
      if (match.format.trim().isNotEmpty)
        match.format.toLowerCase() == 'custom'
            ? 'Custom'
            : match.format.toUpperCase(),
      if (venue != null && venue.isNotEmpty) venue,
    ];
    final title = match.matchName ?? 'Match Setup';
    final textTheme = Theme.of(context).textTheme;

    return AppCard(
      margin: const EdgeInsets.only(bottom: 10),
      padding: EdgeInsets.zero,
      elevated: false,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Semantics(
              button: true,
              child: InkWell(
                onTap: onResume,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        backgroundColor: AppColors.primaryTint,
                        foregroundColor: AppColors.primary,
                        child: Icon(Icons.edit_calendar_outlined, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                style: textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 3),
                            if (details.isNotEmpty)
                              Text(details.join(' · '),
                                  style: textTheme.bodySmall?.copyWith(
                                      color: AppColors.textSecondary)),
                            Text('Updated $updatedText',
                                style: textTheme.bodySmall
                                    ?.copyWith(color: AppColors.textSecondary)),
                            const SizedBox(height: 6),
                            Text('Resume draft →',
                                style: textTheme.labelLarge
                                    ?.copyWith(color: AppColors.primary)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Draft options',
            icon: const Icon(Icons.more_vert_rounded,
                color: AppColors.textSecondary),
            onSelected: (_) async {
              final confirmed = await showDeleteDraftConfirmationDialog(context,
                  matchName: title);
              if (confirmed) await onDelete();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete draft',
                      style: TextStyle(color: AppColors.wicketRed))),
            ],
          ),
        ],
      ),
    );
  }
}
