// lib/features/flex/maker_sheets.dart
//
// The cards of the maker: another photo for a place, all templates at once, which days, and where it goes.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import 'maker.dart';
import 'maker_parts.dart';
import 'maker_scope.dart';
import 'media.dart';
import 'photo_facts.dart';
import 'scene.dart';
import 'stock.dart';
import 'template.dart';

/// Their choice for a place; without a photo Saarthi chooses again.
class PhotoChoice {
  const PhotoChoice(this.photo);

  final PhotoFacts? photo;
}

Widget _head(String title, {Widget? end}) => Row(
  children: [
    Expanded(
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
      ),
    ),
    ?end,
  ],
);

Future<PhotoChoice?> showPhotoSheet(BuildContext context, Maker m, Template t, int slot) => showQuickCard<PhotoChoice>(
  context,
  padded: false,
  builder: (_) => _PhotoSheet(m: m, t: t, slot: slot),
);

class _PhotoSheet extends StatefulWidget {
  const _PhotoSheet({required this.m, required this.t, required this.slot});

  final Maker m;
  final Template t;
  final int slot;

  @override
  State<_PhotoSheet> createState() => _PhotoSheetState();
}

class _PhotoSheetState extends State<_PhotoSheet> {
  Maker get m => widget.m;
  Template get t => widget.t;
  int get slot => widget.slot;

  bool _drawing = false;

  Future<void> _gallery() async {
    final got = await m.pick(most: 1);
    if (got.isNotEmpty && mounted) Navigator.pop(context, PhotoChoice(got.first));
  }

  Future<void> _stock() async {
    final got = await showStockSheet(context, at: m.haltOf(t, slot), town: m.tellingOf(t).towns.firstOrNull, role: m.slotsOf(t)[slot].role);
    if (got != null && mounted) Navigator.pop(context, PhotoChoice(got));
  }

  Future<void> _map() async {
    if (_drawing) return;
    setState(() => _drawing = true);
    final got = await m.mapFor(t, slot).catchError((Object e) {
      debugPrint('[flex] map for a place: $e');
      return null;
    });
    if (!mounted) return;
    setState(() => _drawing = false);
    got == null ? AppFeedback.error(context, 'The map could not be drawn. Try again.') : Navigator.pop(context, PhotoChoice(got));
  }

  @override
  Widget build(BuildContext context) {
    final now = m.picksOf(t)[slot], role = m.slotsOf(t)[slot].role, others = m.othersFor(t, slot);
    final height = MediaQuery.sizeOf(context).height * 0.72;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: others.length > 1 ? height : 0, maxHeight: height),
      child: CustomScrollView(
        shrinkWrap: others.length < 2,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.md),
            sliver: SliverList.list(
              children: [
                _head(now == null ? 'Choose a photo' : 'This photo'),
                const SizedBox(height: AppSpacing.md),
                if (now != null)
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: AppRadii.mdAll,
                        child: SizedBox(
                          width: 84,
                          height: 84,
                          child: _Thumb(m: m, photo: now.photo),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        // Why Saarthi took it.
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (now.photo.stock case final by?)
                              for (final w in ['Stock photo', 'By $by']) _Why(w)
                            else
                              for (final w in now.why.isEmpty ? const ['The best that fits'] : now.why.take(5)) _Why(w),
                          ],
                        ),
                      ),
                    ],
                  )
                else
                  PointLine(icon: role.icon, text: '${role.label} looks best here'),
                const SizedBox(height: AppSpacing.md),
                ToolRow(
                  tools: [
                    (Iconsax.gallery_add, 'From gallery', () => unawaited(_gallery())),
                    if (m.canMap(t, slot)) (Iconsax.map_1, _drawing ? 'Drawing' : 'Map', () => unawaited(_map())),
                    (Iconsax.gallery_import, 'Free photo', () => unawaited(_stock())),
                    if (now != null && now.why.contains('Your choice'))
                      (Iconsax.magicpen, 'Saarthi picks', () => Navigator.pop(context, const PhotoChoice(null))),
                  ],
                ),
                if (others.length > 1) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'Others of these days, best first',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppColors.textSecondary),
                  ),
                ],
              ],
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, MediaQuery.paddingOf(context).bottom + AppSpacing.lg),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 124, mainAxisSpacing: 6, crossAxisSpacing: 6),
              itemCount: others.length,
              itemBuilder: (_, i) {
                final p = others[i], on = p.id == now?.photo.id;
                return Semantics(
                  button: true,
                  selected: on,
                  label: 'Photo ${i + 1}',
                  child: PressScale(
                    child: GestureDetector(
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        Navigator.pop(context, on ? null : PhotoChoice(p));
                      },
                      child: ClipRRect(
                        borderRadius: AppRadii.smAll,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _Thumb(m: m, photo: p),
                            if (p.film)
                              const Positioned(right: 5, bottom: 5, child: Icon(Icons.play_circle_fill_rounded, size: 18, color: Colors.white)),
                            if (p.liked) const Positioned(left: 5, bottom: 5, child: Icon(Icons.favorite_rounded, size: 16, color: Colors.white)),
                            if (on)
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(color: AppColors.primary, width: 3),
                                  borderRadius: AppRadii.smAll,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Why extends StatelessWidget {
  const _Why(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: AppColors.primary.withValues(alpha: 0.10), borderRadius: AppRadii.pillAll),
    child: Text(
      text,
      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
    ),
  );
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.m, required this.photo});

  final Maker m;
  final PhotoFacts photo;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: m.thumb(photo),
    builder: (_, got) => ColoredBox(
      color: AppColors.surfaceVariant,
      child: got.data == null
          ? null
          : Image.memory(got.data!, fit: BoxFit.cover, alignment: photo.focus, cacheWidth: 300, gaplessPlayback: true, excludeFromSemantics: true),
    ),
  );
}

/// All of them, small, with their photos in. [out]: ids of those that are left out.
Future<int?> showTemplatesSheet(BuildContext context, Maker m, int at, {String? title, Set<String> out = const {}}) => showQuickCard<int>(
  context,
  padded: false,
  builder: (_) => _TemplatesSheet(m: m, at: at, title: title, out: out),
);

class _TemplatesSheet extends StatefulWidget {
  const _TemplatesSheet({required this.m, required this.at, this.title, this.out = const {}});

  final Maker m;
  final int at;
  final String? title;
  final Set<String> out;

  @override
  State<_TemplatesSheet> createState() => _TemplatesSheetState();
}

class _TemplatesSheetState extends State<_TemplatesSheet> {
  @override
  void initState() {
    super.initState();
    widget.m.show(widget.m.offered[widget.at], widget.m.offered);
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m, all = m.offered;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.8,
      child: ListenableBuilder(
        listenable: m,
        builder: (context, _) => CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, AppSpacing.md),
              sliver: SliverToBoxAdapter(child: _head(widget.title ?? '${all.length} templates')),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, MediaQuery.paddingOf(context).bottom + AppSpacing.lg),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 140,
                  mainAxisSpacing: AppSpacing.md,
                  crossAxisSpacing: AppSpacing.sm,
                  childAspectRatio: switch (m.shape) {
                    SceneShape.story => 0.5,
                    SceneShape.post => 0.68,
                    SceneShape.page => 0.62,
                  },
                ),
                itemCount: all.length,
                itemBuilder: (_, i) {
                  final t = all[i], on = i == widget.at;
                  return Semantics(
                    button: true,
                    selected: on,
                    label: t.name,
                    excludeSemantics: true,
                    child: PressScale(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          unawaited(HapticFeedback.selectionClick());
                          Navigator.pop(context, i);
                        },
                        child: Column(
                          children: [
                            Expanded(
                              child: Center(
                                child: DecoratedBox(
                                  position: DecorationPosition.foreground,
                                  decoration: BoxDecoration(
                                    borderRadius: AppRadii.smAll,
                                    border: Border.all(color: on ? AppColors.primary : AppColors.border, width: on ? 3 : 1),
                                  ),
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Opacity(
                                        opacity: widget.out.contains(t.id) ? 0.35 : 1,
                                        child: SceneView(m.sceneOf(t), m.assets, radius: AppRadii.sm),
                                      ),
                                      if (t.film) const Icon(Icons.play_circle_fill_rounded, size: 34, color: Color(0xE6FFFFFF)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              t.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12.5, fontWeight: on ? FontWeight.w800 : FontWeight.w600, color: AppColors.textPrimary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How long a film shall be; null seconds: as long as it needs.
class FilmLength {
  const FilmLength(this.seconds);

  final double? seconds;
}

Future<FilmLength?> showLengthSheet(BuildContext context, double? now) => showQuickCard<FilmLength>(
  context,
  builder: (context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      _head('How long?'),
      const SizedBox(height: AppSpacing.md),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          for (final s in <double?>[
            null,
            10,
            15,
            20,
            30,
            if (now != null && !const [10.0, 15.0, 20.0, 30.0].contains(now)) now,
          ])
            ChoiceChip(
              label: Text(s == null ? 'As it fits' : '${s.round()} s'),
              selected: s == now,
              onSelected: (_) {
                unawaited(HapticFeedback.selectionClick());
                Navigator.pop(context, FilmLength(s));
              },
            ),
        ],
      ),
    ],
  ),
);

/// The whole trip, a day or a place.
Future<int?> showScopeSheet(BuildContext context, List<Scope> scopes, int at) => showQuickCard<int>(
  context,
  padded: false,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
    child: ListView(
      shrinkWrap: true,
      padding: EdgeInsets.fromLTRB(0, AppSpacing.xs, 0, MediaQuery.paddingOf(context).bottom + AppSpacing.md),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: _head('What is it about?'),
        ),
        const SizedBox(height: AppSpacing.sm),
        for (final (i, s) in scopes.indexed)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            selected: i == at,
            leading: IconDisc(
              s.telling.halts.length == 1
                  ? Iconsax.location
                  : s.label == 'Whole trip'
                  ? Iconsax.routing_2
                  : Iconsax.calendar_1,
              size: 36,
            ),
            title: Text(
              s.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              s.telling.halts.length > 1 ? '${s.telling.halts.length} places' : (s.telling.halts.firstOrNull?.name ?? s.telling.title),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: i == at ? Icon(Icons.check_rounded, color: AppColors.primary) : null,
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              Navigator.pop(context, i);
            },
          ),
      ],
    ),
  ),
);

const _instagram = 'com.instagram.android', _whatsapp = 'com.whatsapp';

/// Where it goes. True when it was handed to an app. Nothing is ever posted by itself: the app opens with it and they decide there.
Future<bool> showOutSheet(BuildContext context, String path, String mime, {required Future<void> Function() onSave, Widget? thumbs}) async {
  final there = await Media.there(const [_instagram, _whatsapp]);
  Future<bool> more() async {
    final r = await SharePlus.instance.share(ShareParams(files: [XFile(path, mimeType: mime)]));
    return r.status != ShareResultStatus.dismissed;
  }

  if (there.isEmpty || !context.mounted) return more();
  final to = await showQuickCard<String>(
    context,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _head('Share it'),
        const SizedBox(height: AppSpacing.lg),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (there.contains(_instagram)) const _Out(Iconsax.instagram, 'Instagram', _instagram),
            if (there.contains(_whatsapp)) const _Out(Iconsax.message, 'WhatsApp', _whatsapp),
            const _Out(Iconsax.import_1, 'Save', 'save'),
            const _Out(Iconsax.more, 'More', 'more'),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        const PointLine(icon: Iconsax.shield_tick, text: 'No place, time or camera is inside the file'),
        ?thumbs,
      ],
    ),
  );
  switch (to) {
    case null:
      return false;
    case 'save':
      await onSave();
      return false;
    case 'more':
      return more();
    default:
      return await Media.send(to, [path], mime) || await more();
  }
}

class _Out extends StatelessWidget {
  const _Out(this.icon, this.label, this.to);

  final IconData icon;
  final String label, to;

  @override
  Widget build(BuildContext context) => Expanded(
    child: PressScale(
      child: InkWell(
        borderRadius: AppRadii.mdAll,
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          Navigator.pop(context, to);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          child: Column(
            children: [
              IconDisc(icon, size: 54, iconSize: 25),
              const SizedBox(height: AppSpacing.sm),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
