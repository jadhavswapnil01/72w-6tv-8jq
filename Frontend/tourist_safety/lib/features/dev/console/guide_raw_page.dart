// lib/features/dev/console/guide_raw_page.dart
//
// Everything a guide is made of, as it is kept: facts with where each is from, places, videos, sources, and what a phone
// shows first. Searched on the server, forty at a time.
import 'dart:async';

import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/routes.dart';
import '../../../core/places/free_picture.dart';
import '../../../core/places/place_photos.dart';
import '../../../core/ui/place_picture.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/loading_skeleton.dart';
import '../../guide/guide_sheets.dart' show CategoryBand, placeIcon;
import 'dev_widgets.dart';
import 'guides_page.dart' show sourceKind;

const _titles = {'facts': 'Facts', 'places': 'Places', 'videos': 'Videos', 'sources': 'Sources', 'essentials': 'Arrival and essentials'};

class GuideRawPage extends StatefulWidget {
  const GuideRawPage(this.id, this.what, {super.key});

  final String id, what;

  @override
  State<GuideRawPage> createState() => _GuideRawPageState();
}

class _GuideRawPageState extends State<GuideRawPage> {
  final _search = TextEditingController();
  final _rows = <Json>[];
  Json _kept = const {};
  int? _of;
  String? _error;
  Timer? _typed;

  /// Counts the questions: an answer to an older one is not taken.
  int _asked = 0;
  bool _loading = false;

  bool get _more => _of != null && _rows.length < _of!;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _typed?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// The first page, or the one after what is there.
  Future<void> _load({bool next = false}) async {
    if (next && _loading) return;
    final asked = ++_asked;
    _loading = true;
    try {
      final d = await DevApi.instance.get('/guides/${widget.id}/raw/${widget.what}', {
        if (_search.text.trim().isNotEmpty) 'q': _search.text.trim(),
        if (next) 'offset': '${_rows.length}',
      });
      if (!mounted || asked != _asked) return;
      setState(() {
        if (!next) _rows.clear();
        _rows.addAll(d.rows('rows'));
        _kept = d.part('data');
        // An empty page ends it, whatever was counted before.
        _of = d.rows('rows').isEmpty ? _rows.length : (d.number('of') ?? 0).toInt();
        _error = null;
      });
    } catch (e) {
      if (!mounted || asked != _asked) return;
      setState(() => _error = '$e');
    } finally {
      if (asked == _asked) _loading = false;
    }
  }

  /// Rows that belong together, in the order they came.
  List<(String, List<Json>)> _groups() {
    final out = <(String, List<Json>)>[];
    for (final r in _rows) {
      final name = switch (widget.what) {
        'facts' => r['status'] == 'active' ? plain('${r['topic']}') : 'No longer used',
        'places' => r['status'] == 'active' ? 'The best known first' : 'No longer used',
        'videos' => switch (r['status']) {
          'done' => 'Watched',
          'found' => 'Not watched yet',
          _ => 'Not used',
        },
        _ => sourceKind(r.text('kind')),
      };
      if (out.isEmpty || out.last.$1 != name) out.add((name, []));
      out.last.$2.add(r);
    }
    return out;
  }

  Widget _row(Json r) => switch (widget.what) {
    'facts' => FactRow(r),
    'places' => _PlaceRow(r),
    'videos' => _VideoRow(r),
    _ => _SourceRow(r),
  };

  @override
  Widget build(BuildContext context) {
    final groups = _groups();
    return AppPage(
      title: _titles[widget.what] ?? plain(widget.what),
      fallbackRoute: Routes.settings,
      onRefresh: _load,
      bodyBuilder: (context, inset) => ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: inset + const EdgeInsets.only(top: AppSpacing.sm),
        itemCount: groups.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) return widget.what == 'essentials' ? _Kept(_kept, loading: _of == null) : _field();
          if (i <= groups.length) {
            final (title, rows) = groups[i - 1];
            return SettingsGroup(title: title, children: [for (final r in rows) _row(r)]);
          }
          if (_error != null) return DevNote(Iconsax.cloud_cross, 'Nothing came back', _error!, action: 'Try again', onTap: () => _load(next: _rows.isNotEmpty));
          if (_of == null) return const _Rows();
          if (_more) return _Next(key: ValueKey(_rows.length), onSeen: () => _load(next: true));
          if (_rows.isEmpty && widget.what != 'essentials') {
            return _search.text.trim().isEmpty
                ? DevNote(Iconsax.box_1, 'Nothing here yet', 'It fills when the guide is built.')
                : DevNote(Iconsax.search_normal_1, 'Nothing found', 'Try another word.');
          }
          return const SizedBox.shrink();
        },
      ),
    );
  }

  Widget _field() => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.lg),
    child: TextField(
      controller: _search,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: 'Search',
        prefixIcon: const Icon(Iconsax.search_normal_1, size: 20),
        suffixText: _of == null ? null : count(_of),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear',
                icon: const Icon(Iconsax.close_circle, size: 20),
                onPressed: () {
                  _typed?.cancel();
                  setState(_search.clear);
                  unawaited(_load());
                },
              ),
      ),
      onChanged: (_) {
        setState(() {});
        _typed?.cancel();
        _typed = Timer(const Duration(milliseconds: 350), _load);
      },
    ),
  );
}

/// Asks for the next page once it comes into sight.
class _Next extends StatefulWidget {
  const _Next({super.key, required this.onSeen});

  final VoidCallback onSeen;

  @override
  State<_Next> createState() => _NextState();
}

class _NextState extends State<_Next> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onSeen();
    });
  }

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
    child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2.4))),
  );
}

class _Rows extends StatelessWidget {
  const _Rows();

  @override
  Widget build(BuildContext context) => LoadingSkeleton(
    child: SettingsGroup(
      title: 'Loading',
      children: [for (var i = 0; i < 7; i++) const ListTile(title: Text('What one of them says about the town'), subtitle: Text('And where it is from'))],
    ),
  );
}

/// What stands with the town itself: the arrival page, the everyday essentials, and what the builder remembers.
class _Kept extends StatelessWidget {
  const _Kept(this.data, {required this.loading});

  final Json data;
  final bool loading;

  @override
  Widget build(BuildContext context) => loading
      ? const SizedBox.shrink()
      : SettingsGroup(
          children: [
            for (final (key, icon, title, note) in const [
              ('arrival', Iconsax.airplane, 'When they arrive', 'The first page in a new town'),
              ('essentials', Iconsax.lifebuoy, 'Everyday essentials', 'Fares, numbers, words, what to pay with'),
              ('state', Iconsax.setting_2, 'What the builder remembers', 'When it read what, and what is still to do'),
            ])
              DevRow(
                icon: icon,
                color: data[key] == null ? AppColors.offlineAccent : null,
                title: title,
                subtitle: data[key] == null ? 'Not written yet' : note,
                onTap: data[key] == null ? null : () => showRaw(context, title, data[key]),
              ),
          ],
        );
}

// ---- one of each ---------------------------------------------------------------------------------------------------------

String _sure(Json r) => r.number('confidence') == null ? '' : '${(r.number('confidence')! * 100).round()} % sure';

/// "Wikivoyage: Udaipur and 2 more".
String _from(List<Json> sources) => sources.isEmpty
    ? 'Nobody named'
    : '${sources.first['title']}${sources.length > 1 ? ' and ${sources.length - 1} more' : ''}';

/// One fact, and behind it everything about it.
class FactRow extends StatelessWidget {
  const FactRow(this.fact, {super.key});

  final Json fact;

  @override
  Widget build(BuildContext context) => DevRow(
    icon: null,
    title: '${fact['text']}',
    subtitle: [?fact.text('place'), _sure(fact), _from(fact.rows('sources'))].where((x) => x.isNotEmpty).join(', '),
    lines: 1,
    trailing: const SizedBox.shrink(),
    onTap: () => showQuickCard<void>(context, builder: (context) => _FactCard(fact)),
  );
}

/// The name of a thing on a card, with a way to see it as it is kept.
class _Head extends StatelessWidget {
  const _Head(this.title, this.data);

  final String title;
  final Json data;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
      IconButton(tooltip: 'As the server keeps it', icon: const Icon(Iconsax.document_code, size: 20), onPressed: () => showRaw(context, title, data)),
    ],
  );
}

/// On a row that opens a page outside the app.
const _leaves = Icon(Iconsax.export_3, size: 18);

Future<void> _visit(BuildContext context, String? url) async {
  final uri = Uri.tryParse(url ?? '');
  if (uri == null || !uri.hasScheme || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
    if (context.mounted) AppFeedback.show(context, 'This page cannot be opened', kind: FeedbackKind.warning);
  }
}

class _FactCard extends StatelessWidget {
  const _FactCard(this.fact);

  final Json fact;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _Head(plain('${fact['topic']}'), fact),
      const SizedBox(height: AppSpacing.xs),
      Text('${fact['text']}', style: TextStyle(fontSize: 16, height: 1.45, color: AppColors.textPrimary)),
      const SizedBox(height: AppSpacing.lg),
      GlanceGrid([
        if (fact.text('place') case final place?) Glance(Iconsax.location, 'About', place),
        if (fact.text('value') case final value?) Glance(Iconsax.tag, 'Value', value),
        Glance(Iconsax.medal_star, 'How sure', _sure(fact).isEmpty ? 'unknown' : _sure(fact)),
        Glance(Iconsax.calendar_1, 'As of', fact.time('seen') == null ? 'unknown' : day(fact.time('seen'))),
      ]),
      const SizedBox(height: AppSpacing.sm),
      for (final s in fact.rows('sources'))
        DevRow(
          flush: true,
          icon: Iconsax.global,
          title: '${s['title']}',
          subtitle: s.number('at') == null ? s.text('url') : 'From ${s.number('at')! ~/ 60}:${'${(s.number('at')! % 60).round()}'.padLeft(2, '0')} in the video',
          lines: 1,
          trailing: _leaves,
          onTap: () => _visit(context, s.text('url')),
        ),
    ],
  );
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow(this.place);

  final Json place;

  @override
  Widget build(BuildContext context) {
    final category = place.text('category') ?? '', free = FreePicture.from(place['picture']), lat = place.number('lat'), lng = place.number('lng');
    final PhotoPlace spot = (googleId: place.text('google'), name: '${place['name']}', lat: lat?.toDouble(), lng: lng?.toDouble());
    return DevRow(
      icon: null,
      leading: free == null
          ? SettingsIcon(placeIcon(category))
          : ClipRRect(
              borderRadius: AppRadii.mdAll,
              child: SizedBox.square(dimension: 40, child: PlacePicture(spot, free: free, google: false, credit: false, meanwhile: CategoryBand(category, size: 18))),
            ),
      title: '${place['name']}',
      subtitle: [
        if (category.isNotEmpty) plain(category),
        if (place.number('popularity') case final p?) '${(p * 100).round()} % known',
        if (place['card'] != null) 'has a card',
        if (place.yes('tour')) 'has a tour',
      ].join(', '),
      trailing: const SizedBox.shrink(),
      onTap: () => showQuickCard<void>(
        context,
        builder: (context) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Head('${place['name']}', place),
            const SizedBox(height: AppSpacing.sm),
            if (free != null) ...[
              ClipRRect(
                borderRadius: AppRadii.lgAll,
                child: AspectRatio(aspectRatio: 16 / 9, child: PlacePicture(spot, free: free, google: false, meanwhile: CategoryBand(category))),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],
            if (place.text('summary') case final summary?) ...[InlineExpand(text: summary, collapsedLines: 4), const SizedBox(height: AppSpacing.lg)],
            GlanceGrid([
              Glance(placeIcon(category), 'Kind', category.isEmpty ? 'unknown' : plain(category)),
              Glance(Iconsax.medal_star, 'How well known', place.number('popularity') == null ? 'unknown' : '${(place.number('popularity')! * 100).round()} %'),
              if (lat != null && lng != null) Glance(Iconsax.location, 'Where', '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}', wide: true),
            ]),
            const SizedBox(height: AppSpacing.sm),
            if (place.text('wikidata') case final q?)
              DevRow(flush: true, icon: Iconsax.global, title: 'Wikidata', subtitle: q, trailing: _leaves, onTap: () => _visit(context, 'https://www.wikidata.org/wiki/$q')),
          ],
        ),
      ),
    );
  }
}

class _VideoRow extends StatelessWidget {
  const _VideoRow(this.video);

  final Json video;

  @override
  Widget build(BuildContext context) {
    final state = video.text('status'), took = video.number('duration_s');
    return DevRow(
      icon: null,
      leading: StateMark(switch (state) {
        'done' => 'done',
        'found' => 'waiting',
        'failed' => 'failed',
        _ => 'off',
      }),
      title: '${video['title']}',
      subtitle: [
        [?video.text('channel'), if (took != null) '${(took / 60).round()} min', if (video.number('views') case final n?) '${NumberFormat.compact(locale: 'en').format(n)} views'].join(', '),
        video.text('error') ?? (state == 'done' ? 'Brought ${count(video.number('facts_added'))} facts' : 'Worth ${((video.number('score') ?? 0) * 100).round()} of 100'),
      ].join('\n'),
      lines: 3,
      trailing: _leaves,
      onTap: () => _visit(context, video.text('url')),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow(this.source);

  final Json source;

  @override
  Widget build(BuildContext context) => DevRow(
    icon: source['kind'] == 'youtube' ? Iconsax.video_play : Iconsax.global,
    title: '${source['title']}',
    subtitle: [?source.text('author'), ?source.text('licence'), if (source.time('read_at') case final t?) 'read ${day(t)}'].join(', '),
    trailing: _leaves,
    onTap: () => _visit(context, source.text('url')),
  );
}
