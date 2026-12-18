// lib/features/onboarding/signup_style.dart
//
// Sign-up step 3, "Your style": the same few taps as "Make Saarthi yours" (what they enjoy, pace, food,
// budget, who with), inside sign-up so the first plan and the first ideas already fit. Nothing is
// required. The picks are kept once the account exists and sent to Saarthi's memory at the next start.
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../screens/auth/registration_chrome.dart';
import 'travel_style.dart';

class SignupStyleStep extends StatefulWidget {
  const SignupStyleStep({super.key, required this.initial, required this.onChanged, required this.onNext});

  final Map<String, Set<String>> initial;
  final ValueChanged<Map<String, Set<String>>> onChanged;
  final VoidCallback onNext;

  @override
  State<SignupStyleStep> createState() => _SignupStyleStepState();
}

class _SignupStyleStepState extends State<SignupStyleStep> {
  late final Map<String, Set<String>> _chosen = {
    for (final e in widget.initial.entries) e.key: {...e.value},
  };

  int get _count => _chosen.values.fold<int>(0, (n, s) => n + s.length);

  void _toggle(StyleQuestion q, StyleOption o) {
    HapticFeedback.selectionClick();
    setState(() {
      final set = _chosen.putIfAbsent(q.key, () => {});
      if (!set.remove(o.value)) {
        if (!q.many) set.clear();
        set.add(o.value);
      }
    });
    widget.onChanged({
      for (final e in _chosen.entries)
        if (e.value.isNotEmpty) e.key: {...e.value},
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                ListView(
                  padding: EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    RegistrationHeader.inset(context),
                    AppSpacing.lg,
                    AppSpacing.xl,
                  ),
                  children: [
                    Text(
                      'Make Saarthi yours',
                      style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    const _Why(),
                    for (final q in styleQuestions) ...[
                      const SizedBox(height: AppSpacing.xl),
                      Row(
                        children: [
                          Icon(q.icon, size: 18, color: scheme.primary),
                          const SizedBox(width: AppSpacing.sm),
                          Flexible(
                            child: Text(
                              q.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (q.many) ...[
                            const SizedBox(width: AppSpacing.sm),
                            Text(
                              'pick any',
                              style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.sm,
                        children: [
                          for (final o in q.options)
                            FilterChip(
                              avatar: Icon(o.icon, size: 16),
                              label: Text(o.label),
                              showCheckmark: false,
                              selected: _chosen[q.key]?.contains(o.value) ?? false,
                              onSelected: (_) => _toggle(q, o),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: AppSpacing.xl),
                    Row(
                      children: [
                        Icon(Iconsax.lock_1, size: 16, color: scheme.onSurfaceVariant),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            'See, change or delete it any time in Settings',
                            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const Positioned(top: 0, left: 0, right: 0, child: RegistrationHeader(step: RegistrationSteps.style)),
              ],
            ),
          ),
          RegistrationAction(
            label: _count == 0 ? 'Skip for now' : 'Next: health and safety',
            note: _count == 0 ? 'A few taps make plans and ideas fit you' : '$_count picked',
            onPressed: widget.onNext,
          ),
        ],
      ),
    );
  }
}

/// What the picks change, as three icons: not a paragraph.
class _Why extends StatelessWidget {
  const _Why();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const items = [
      (Iconsax.discover, 'Ideas near you', Color(0xFF10B981)),
      (Iconsax.calendar_1, 'Day plans', Color(0xFFF97316)),
      (Iconsax.message_text, 'Answers', Color(0xFF6366F1)),
    ];
    return Row(
      children: [
        for (final i in items) ...[
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md, horizontal: AppSpacing.sm),
              decoration: BoxDecoration(color: i.$3.withValues(alpha: 0.10), borderRadius: AppRadii.lgAll),
              child: Column(
                children: [
                  Icon(i.$1, color: i.$3, size: 22),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    i.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurface),
                  ),
                  Text('fit you', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
          if (i != items.last) const SizedBox(width: AppSpacing.sm),
        ],
      ],
    );
  }
}
