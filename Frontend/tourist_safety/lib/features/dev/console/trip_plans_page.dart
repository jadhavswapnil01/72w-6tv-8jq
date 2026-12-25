// lib/features/dev/console/trip_plans_page.dart
//
// The ready trip plans of each town and what was read about tours there (server intel/plans/desk.py): hide or name a plan, look at a page
// before others see it, correct a price or a number, take it away.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/assistant/chat_cards.dart' show cardIcon;
import '../../best_plans/best_plans.dart' show TourOffer, money;
import '../../guide/guide_sheets.dart' show openPage;
import 'dev_widgets.dart';

class TripPlansPage extends StatelessWidget {
  const TripPlansPage({super.key, this.load});

  /// For drawings.
  @visibleForTesting
  final Future<Json> Function()? load;

  @override
  Widget build(BuildContext context) => DevPage(
    title: 'Trip plans',
    load: load ?? () => DevApi.instance.get('/plans'),
    builder: (context, d, again) {
      final towns = d.rows('towns'), drafts = towns.fold<int>(0, (n, t) => n + (t.number('drafts') ?? 0).toInt()), who = d.text('offers');
      return [
        if (drafts > 0 || who != null && who != 'everyone')
          SettingsGroup(
            title: 'To know',
            children: [
              if (drafts > 0)
                DevRow(
                  icon: Iconsax.message_question,
                  color: AppColors.warning,
                  title: drafts == 1 ? 'One page waits for you' : '$drafts pages wait for you',
                  subtitle: 'Saarthi was not sure of what it read. Others see it only after your yes.',
                  lines: 3,
                ),
              if (who != null && who != 'everyone')
                DevRow(
                  icon: Iconsax.eye_slash,
                  title: who == 'nobody' ? 'Tours are off' : 'Only you see tours yet',
                  subtitle: 'When some of them look right, set "Tours and cars from the web" to everyone under Switches.',
                  lines: 3,
                ),
            ],
          ),
        if (towns.isEmpty) const DevNote(Iconsax.routing_2, 'No town yet', 'Plans are made for towns on a trip or where somebody is.'),
        if (towns.isNotEmpty)
          LongGroup(
            title: 'Towns',
            first: 12,
            children: [
              for (final t in towns)
                DevRow(
                  icon: Iconsax.building_3,
                  color: (t.number('drafts') ?? 0) > 0 ? AppColors.warning : null,
                  title: t.text('name') ?? '',
                  subtitle: [
                    '${t.number('plans') ?? 0} plans',
                    if ((t.number('pages') ?? 0) == 0)
                      'no page read'
                    else ...[
                      '${t.number('live') ?? 0} of ${t.number('pages')} pages shown',
                      if ((t.number('drafts') ?? 0) > 0) '${t.number('drafts')} to look at',
                      if ((t.number('waiting') ?? 0) > 0) '${t.number('waiting')} to read',
                    ],
                  ].join('  ·  '),
                  onTap: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => TownPlansPage(id: t.number('id')!.toInt(), name: t.text('name') ?? ''),
                      ),
                    );
                    await again();
                  },
                ),
            ],
          ),
      ];
    },
  );
}

class TownPlansPage extends StatefulWidget {
  const TownPlansPage({super.key, required this.id, required this.name, this.load});

  final int id;
  final String name;

  /// For drawings.
  @visibleForTesting
  final Future<Json> Function()? load;

  @override
  State<TownPlansPage> createState() => _TownPlansPageState();
}

class _TownPlansPageState extends State<TownPlansPage> {
  bool _busy = false;

  Future<void> _send(String path, Json body, Future<void> Function() again) async {
    unawaited(HapticFeedback.lightImpact());
    setState(() => _busy = true);
    try {
      await DevApi.instance.post(path, body);
      await again();
    } catch (e) {
      if (mounted) AppFeedback.show(context, '$e', kind: FeedbackKind.error);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _plan(Json p, Future<void> Function() again) async {
    final hidden = p.text('state') == 'hidden';
    final what = await _menu(context, p.text('title') ?? '', [
      ('name', Iconsax.edit_2, 'Another name'),
      ('hide', hidden ? Iconsax.eye : Iconsax.eye_slash, hidden ? 'Show it to travellers' : 'Hide it'),
      if (p['by_hand'] == true) ('anew', Iconsax.refresh, 'Give it back to the server'),
    ]);
    if (what == null || !mounted) return;
    final path = '/plans/plan/${p['id']}';
    switch (what) {
      case 'name':
        final name = await showTextCard(context, title: 'What is this plan called?', initial: p.text('title') ?? '', maxLength: 120, action: 'Save');
        if (name != null && name.trim().length > 2 && mounted) await _send(path, {'title': name.trim()}, again);
      case 'hide':
        await _send(path, {'hidden': !hidden}, again);
      case 'anew':
        await _send(path, {'anew': true}, again);
    }
  }

  Future<void> _offer(Json source, int i, TourOffer o, {required bool hidden, required Future<void> Function() again}) async {
    final what = await _menu(context, o.title, [
      if (o.prices.isNotEmpty) ('price', Iconsax.money_3, 'Another price'),
      ('hide', hidden ? Iconsax.eye : Iconsax.eye_slash, hidden ? 'Show this one' : 'Hide only this one'),
    ]);
    if (what == null || !mounted) return;
    final path = '/plans/source/${source['id']}';
    if (what == 'hide') return _send(path, {'offer': i, 'hidden': !hidden}, again);
    final said = await showTextCard(
      context,
      title: 'Price ${o.prices.first.unit}, in rupees',
      initial: '${o.prices.first.amount}',
      maxLength: 7,
      action: 'Save',
    );
    final amount = int.tryParse((said ?? '').replaceAll(RegExp(r'\D'), ''));
    if (amount != null && mounted) await _send(path, {'offer': i, 'amount': amount}, again);
  }

  Future<void> _number(Json source, Json contact, Future<void> Function() again) async {
    final said = await showTextCard(
      context,
      title: 'Phone number, empty takes it away',
      initial: contact.text('phone') ?? '',
      maxLength: 20,
      action: 'Save',
    );
    if (said != null && mounted) await _send('/plans/source/${source['id']}', {'phone': said.trim()}, again);
  }

  @override
  Widget build(BuildContext context) => DevPage(
    title: widget.name,
    load: widget.load ?? () => DevApi.instance.get('/plans/${widget.id}'),
    builder: (context, d, again) {
      final plans = d.rows('plans'), sources = d.rows('sources');
      final told = [
        for (final s in sources)
          if (const {'live', 'draft', 'hidden'}.contains(s.text('state'))) s,
      ];
      final rest = [
        for (final s in sources)
          if (!told.contains(s)) s,
      ];
      return [
        SettingsGroup(
          title: 'Now',
          children: [
            DoRow(
              icon: Iconsax.search_status,
              title: 'Look now',
              subtitle: 'Makes the plans anew, searches and reads up to six pages. Takes a few minutes.',
              run: () async => DevApi.instance.post('/plans/${widget.id}/look', const {}),
            ),
          ],
        ),
        if (plans.isNotEmpty)
          LongGroup(
            title: 'Plans',
            first: 8,
            children: [
              for (final p in plans)
                DevRow(
                  icon: cardIcon(p.text('icon')),
                  color: p.text('state') == 'hidden' ? AppColors.offlineAccent : null,
                  title: p.text('title') ?? '',
                  subtitle: [
                    if (p.text('state') == 'hidden') 'Hidden',
                    if (p['by_hand'] == true) 'Changed by you',
                    '${p.words('stops').length} places: ${p.words('stops').join(', ')}',
                  ].join('  ·  '),
                  lines: 3,
                  onTap: _busy ? null : () => _plan(p, again),
                ),
            ],
          ),
        if (told.isEmpty)
          const DevNote(
            Iconsax.document_text,
            'No tour read here yet',
            'A town in use is searched once a month, and its pages are read one after the other.',
          ),
        for (final s in told)
          _Source(
            source: s,
            busy: _busy,
            onState: (state) => _send('/plans/source/${s['id']}', {'state': state}, again),
            onOffer: (i, o, {required hidden}) => _offer(s, i, o, hidden: hidden, again: again),
            onNumber: (c) => _number(s, c, again),
          ),
        if (rest.isNotEmpty)
          LongGroup(
            title: 'Other pages',
            first: 5,
            children: [
              for (final s in rest)
                DevRow(
                  icon: switch (s.text('state')) {
                    'found' => Iconsax.clock,
                    'refused' => Iconsax.lock,
                    'failed' => Iconsax.close_circle,
                    _ => Iconsax.document,
                  },
                  title: s.text('site') ?? '',
                  subtitle: [
                    switch (s.text('state')) {
                      'found' => 'Waits to be read',
                      'refused' => 'Does not want programs on it',
                      'failed' => 'Could not be read',
                      _ => 'No tour on it',
                    },
                    ?s.text('why'),
                  ].join('  ·  '),
                  onTap: s.text('url') == null ? null : () => openPage(context, s.text('url')!),
                ),
            ],
          ),
      ];
    },
  );
}

Future<String?> _menu(BuildContext context, String title, List<(String, IconData, String)> items) => showQuickCard<String>(
  context,
  padded: false,
  builder: (context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.sm),
        child: Text(
          title,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
      ),
      for (final (id, icon, label) in items)
        ListTile(
          leading: Icon(icon, color: AppColors.primary),
          title: Text(label),
          onTap: () => Navigator.pop(context, id),
        ),
      const SizedBox(height: AppSpacing.sm),
    ],
  ),
);

/// One page or poster with what it offers.
class _Source extends StatelessWidget {
  const _Source({required this.source, required this.busy, required this.onState, required this.onOffer, required this.onNumber});

  final Json source;
  final bool busy;
  final ValueChanged<String> onState;
  final void Function(int i, TourOffer offer, {required bool hidden}) onOffer;
  final ValueChanged<Json> onNumber;

  @override
  Widget build(BuildContext context) {
    final state = source.text('state'), contact = source.part('contact'), offers = source.rows('offers');
    final (icon, color, word) = switch (state) {
      'live' => (Iconsax.tick_circle, AppColors.success, 'Shown'),
      'hidden' => (Iconsax.eye_slash, AppColors.offlineAccent, 'Hidden'),
      _ => (Iconsax.message_question, AppColors.warning, 'Waits for you'),
    };
    final seen = DateTime.tryParse(source.text('seen_on') ?? ''), url = source.text('url'), reports = source.number('reports') ?? 0;
    return DevCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            contact.text('name') ?? source.text('title') ?? source.text('site') ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(icon, size: 15, color: color),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  [
                    word,
                    ?source.text('site'),
                    if (seen != null) 'from ${day(seen)}',
                    if (reports > 0 && state == 'live') '$reports said it is wrong',
                  ].join('  ·  '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ),
            ],
          ),
          if (source.text('why') case final why? when state != 'live') ...[
            const SizedBox(height: AppSpacing.xs),
            Text(why, style: TextStyle(fontSize: 13, height: 1.35, color: AppColors.textPrimary)),
          ],
          const SizedBox(height: AppSpacing.sm),
          for (final (i, raw) in offers.indexed)
            _OfferLine(
              offer: TourOffer.fromJson(raw),
              hidden: raw['hidden'] == true,
              onTap: busy ? null : (o) => onOffer(i, o, hidden: raw['hidden'] == true),
            ),
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              if (contact.isNotEmpty)
                TextButton.icon(
                  onPressed: busy ? null : () => onNumber(contact),
                  icon: const Icon(Iconsax.call, size: 16),
                  label: Text(contact.text('phone') ?? 'No number'),
                ),
              if (url != null)
                TextButton.icon(
                  onPressed: () => unawaited(openPage(context, url)),
                  icon: const Icon(Iconsax.export_3, size: 16),
                  label: const Text('The page'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              if (state != 'hidden')
                Expanded(
                  child: OutlinedButton(onPressed: busy ? null : () => onState('hidden'), child: Text(state == 'live' ? 'Hide' : 'No')),
                ),
              if (state == 'draft') const SizedBox(width: AppSpacing.md),
              if (state != 'live')
                Expanded(
                  child: FilledButton(onPressed: busy ? null : () => onState('live'), child: const Text('Show it')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OfferLine extends StatelessWidget {
  const _OfferLine({required this.offer, required this.hidden, required this.onTap});

  final TourOffer offer;
  final bool hidden;
  final ValueChanged<TourOffer>? onTap;

  @override
  Widget build(BuildContext context) {
    final p = offer.prices.firstOrNull, known = offer.known.length;
    return InkWell(
      borderRadius: AppRadii.mdAll,
      onTap: onTap == null ? null : () => onTap!(offer),
      child: Opacity(
        opacity: hidden ? 0.5 : 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hidden ? '${offer.title} (hidden)' : offer.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                    ),
                    Text(
                      offer.stops.isEmpty ? 'By the day, without places' : '$known of ${offer.stops.length} places are on our map',
                      style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              if (p != null) ...[
                const SizedBox(width: AppSpacing.md),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      money(p.amount),
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
                    ),
                    Text(p.unit, style: TextStyle(fontSize: 11, color: AppColors.textSecondary)),
                  ],
                ),
              ],
              const SizedBox(width: AppSpacing.sm),
              Icon(Iconsax.edit_2, size: 15, color: AppColors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
