// lib/features/home/medical_card.dart  (FULL REPLACEMENT)
//
// Takes the store's whole state instead of a bare list, so it can say four different things:
//   * nothing known yet           -> skeleton
//   * saved list, server asked    -> summary (+ "Saved 5 min ago" when the refresh failed)
//   * could not ask, nothing saved -> the reason, with Retry (NOT the "no records" copy)
//   * really empty                -> the "ready for first responders" copy
import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/features/medical/medical_documents.dart';
import 'package:tourist_safety/features/medical/medical_records_store.dart';
import 'package:tourist_safety/services/medical_service.dart';
import 'package:tourist_safety/utils/app_colors.dart';

import '../../app/theme/tokens.dart';
import '../../widgets/loading_skeleton.dart';

/// "2 documents · 1 analyzed": how many records there are and how far their analysis is.
String medicalSummary(List<Map<String, dynamic>> records) {
  final n = records.length;
  final analyzed = records.where((r) => r['has_analysis'] == true).length;
  final docs = n == 1 ? '1 document' : '$n documents';
  if (analyzed == 0) return '$docs · being analyzed';
  if (analyzed == n)
    return n == 1 ? '$docs · analyzed' : '$docs · all analyzed';
  return '$docs · $analyzed analyzed';
}

/// Home's medical records: what is stored, and adding or sharing one without leaving home.
class MedicalCard extends StatelessWidget {
  const MedicalCard({
    super.key,
    required this.state,
    required this.onOpen,
    required this.onAdd,
    required this.onShare,
    required this.onRetry,
    this.onOpenId,
  });

  final MedicalRecordsState state;
  final VoidCallback onOpen;
  final VoidCallback onAdd;
  final VoidCallback onShare;
  final VoidCallback onRetry;

  /// Opens the offline Medical ID; the button shows only when this is given.
  final VoidCallback? onOpenId;

  Widget _subtitle(ThemeData theme, ColorScheme scheme) {
    final style = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      height: 1.35,
    );
    final list = state.records;
    final failure = state.failure;

    Widget skeleton() => LoadingSkeleton(
      child: Text('2 documents · all analyzed', style: style),
    );
    Widget problem(MedicalFailure f) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            f.kind == MedicalFailureKind.offline
                ? Icons.cloud_off_outlined
                : Icons.error_outline,
            size: 14,
            color: scheme.error,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(child: Text(f.message, style: style)),
      ],
    );

    if (list == null) return failure == null ? skeleton() : problem(failure);
    if (list.isEmpty) {
      if (failure != null)
        return problem(failure); // cannot tell "empty" from "could not ask"
      if (state.fromCache)
        return skeleton(); // saved copy was empty: wait for the server
      return Text(
        'Prescriptions, allergies, blood type: ready for first responders. Encrypted, shared only by link.',
        style: style,
      );
    }
    final summary = Text(medicalSummary(list), style: style);
    if (failure == null) return summary;
    final when = state.syncedAt == null
        ? 'saved copy'
        : 'saved ${medicalAgoLabel(state.syncedAt!)}';
    final why = failure.kind == MedicalFailureKind.offline
        ? 'Offline'
        : "Couldn't refresh";
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        summary,
        const SizedBox(height: 2),
        Text('$why · $when', style: style?.copyWith(color: AppColors.warning)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final list = state.records;
    final failure = state.failure;
    final offline = failure?.kind == MedicalFailureKind.offline;

    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: AppRadii.mdAll,
                    ),
                    child: Icon(
                      Iconsax.health,
                      color: scheme.onSecondaryContainer,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Medical records',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs),
                        _subtitle(theme, scheme),
                      ],
                    ),
                  ),
                  Icon(
                    Iconsax.arrow_right_3,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: _MedicalAction(
                      icon: Iconsax.add,
                      label: 'Add',
                      onTap: offline ? null : onAdd,
                    ),
                  ),
                  if (list != null && list.isNotEmpty) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _MedicalAction(
                        icon: Iconsax.share,
                        label: 'Share',
                        onTap: offline ? null : onShare,
                      ),
                    ),
                  ],
                  if (onOpenId != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _MedicalAction(
                        icon: Icons.badge_outlined,
                        label: 'Medical ID',
                        onTap: onOpenId,
                      ),
                    ),
                  ],
                  if (failure != null &&
                      failure.kind != MedicalFailureKind.unauthorized) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: _MedicalAction(
                        icon: Icons.refresh,
                        label: 'Retry',
                        onTap: state.loading ? null : onRetry,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of the card's actions: an icon over a short label, the same width as its neighbours.
class _MedicalAction extends StatelessWidget {
  const _MedicalAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = onTap == null
        ? scheme.onSurface.withValues(alpha: 0.38)
        : scheme.onSecondaryContainer;
    return Material(
      color: scheme.secondaryContainer.withValues(
        alpha: onTap == null ? 0.4 : 0.75,
      ),
      borderRadius: AppRadii.mdAll,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm + 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
