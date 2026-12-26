// lib/features/flex/book/book_page.dart
//
// The trip as a book: pages to leaf through, already filled with their photos, a few things to change, and out as a PDF to share, to
// print or to keep. What they changed is still there the next time.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/ui/presentation.dart';
import '../../../utils/app_colors.dart';
import '../../../widgets/app_feedback.dart';
import '../../../widgets/app_page.dart';
import '../export.dart';
import '../maker.dart';
import '../maker_parts.dart';
import '../maker_sheets.dart';
import '../media.dart';
import '../photo_book.dart';
import '../photo_facts.dart';
import '../scene.dart';
import '../telling.dart';
import '../template.dart';
import '../wish.dart';
import 'pages.dart';

/// What was changed in the books of the last trips. Goes with the account.
abstract final class BookNotes {
  static const key = 'flex.books';

  static Future<Map<String, Object?>> _all() async {
    try {
      return (jsonDecode((await SharedPreferences.getInstance()).getString(key) ?? '{}') as Map).cast<String, Object?>();
    } catch (e) {
      debugPrint('[book] notes: $e');
      return {};
    }
  }

  static Future<Map<String, Object?>?> of(String trip) async => ((await _all())[trip] as Map?)?.cast<String, Object?>();

  static Future<void> _last = Future.value();

  /// One after the other, so that the newest is what stays.
  static Future<void> keep(String trip, Map<String, Object?> notes) =>
      _last = _last.then((_) => _keep(trip, notes)).catchError((Object e) => debugPrint('[book] keep: $e'));

  static Future<void> _keep(String trip, Map<String, Object?> notes) async {
    final all = await _all()
      ..remove(trip);
    notes = {
      ...notes,
      'added': [for (final a in notes['added'] as List? ?? const []) await _own(a as Map)],
    };
    // The last six books; the newest is last.
    final kept = {for (final k in all.keys.skip(math.max(0, all.length - 5))) k: all[k], trip: notes};
    await (await SharedPreferences.getInstance()).setString(key, jsonEncode(kept));
    await _tidy(kept);
  }

  static Future<Directory> _folder() async => Directory(p.join((await getApplicationSupportDirectory()).path, 'book_photos'));

  /// What came from outside the trip lies in a place that Android empties when it needs room: the book takes a copy.
  static Future<Map> _own(Map photo) async {
    final from = File.fromUri(Uri.parse('${photo['uri']}')), dir = await _folder();
    if (p.isWithin(dir.path, from.path) || !await from.exists()) return photo;
    await dir.create(recursive: true);
    final to = p.join(dir.path, '${(photo['id'] as num).abs()}${p.extension(from.path)}');
    if (!await File(to).exists()) await from.copy(to);
    return {...photo, 'uri': Uri.file(to).toString()};
  }

  static Future<void> _tidy(Map<String, Object?> books) async {
    final dir = await _folder();
    if (!await dir.exists()) return;
    final used = {
      for (final b in books.values)
        for (final a in (b as Map)['added'] as List? ?? const []) p.basename(Uri.parse('${(a as Map)['uri']}').path),
    };
    await for (final f in dir.list()) {
      if (!used.contains(p.basename(f.path))) await f.delete();
    }
  }

  /// The photos of [notes] that are not of the trip, as far as they are still there.
  static Future<List<PhotoFacts>> added(Map<String, Object?> notes) async => [
    for (final a in notes['added'] as List? ?? const [])
      if (PhotoFacts.fromJson((a as Map).cast()) case final f when await File.fromUri(Uri.parse(f.uri)).exists())
        f.copyWith(seen: await PhotoBook.lookAt(f, eyes: false).catchError((Object e) => null)),
  ];
}

class BookPage extends StatefulWidget {
  const BookPage({super.key, required this.telling, this.wish});

  /// The whole trip, as far as it is behind them, or what they asked for of it.
  final Telling telling;

  /// What they said about it in the chat: a title, no faces, a mood.
  final Wish? wish;

  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  late final Maker _m = Maker.book(widget.telling, bookPages, only: widget.wish)..addListener(_onMaker);
  final _pages = PageController(viewportFraction: 0.8);
  int _at = 0;

  /// Pages they left out, by id.
  final _out = <String>{};

  /// How many pages of the file are done; null when none is made.
  int? _made;
  bool _stop = false, _touched = false, _hinted = false;
  Timer? _hint;

  /// Once without photos, and again when they have come.
  MakerStage? _restored;
  (String, int)? _file;

  Template get _t => _m.offered[_at.clamp(0, _m.offered.length - 1)];
  List<Template> get _in => [
    for (final t in _m.offered)
      if (!_out.contains(t.id)) t,
  ];

  /// A book of some days has its own notes.
  String get _trip => [widget.telling.trip ?? 'now', ?widget.telling.from?.toIso8601String().substring(0, 10)].join(' ');

  @override
  void initState() {
    super.initState();
    if (widget.wish case final w?) {
      _m.setLooks(w.lookOf(_m.offered.first));
      if (w.title case final said?) _m.say(title: said);
      if (w.words case final said?) _m.sayOn(_m.offered.last, said);
    }
    unawaited(_m.start());
  }

  @override
  void dispose() {
    _hint?.cancel();
    _stop = true;
    if (_touched) unawaited(_keep());
    _m
      ..removeListener(_onMaker)
      ..dispose();
    _pages.dispose();
    super.dispose();
  }

  void _onMaker() {
    if (!mounted) return;
    if (_restored != _m.stage && _restored != MakerStage.ready && (_m.stage == MakerStage.ready || _m.stage == MakerStage.asking)) {
      _restored = _m.stage;
      unawaited(_restore());
    }
    // It stands on another page's place when a page came in before it.
    setState(() => _file = null);
  }

  Future<void> _restore() async {
    final was = await BookNotes.of(_trip);
    // What they just asked for counts more than what they changed another day.
    if (was == null || !mounted || _touched || widget.wish != null) return;
    final added = await BookNotes.added(was);
    if (!mounted || _touched) return;
    _out.addAll([for (final id in was['out'] as List? ?? const []) '$id']);
    _m.restore(was, added: added);
  }

  Future<void> _keep() => BookNotes.keep(_trip, {
    ..._m.changes,
    'out': [..._out],
  });

  void _changed(VoidCallback change) {
    unawaited(HapticFeedback.selectionClick());
    _touched = true;
    setState(change);
    unawaited(_keep());
  }

  // What they change -------------------------------------------------------------------------------------------------------------------

  Future<void> _onTap(TapUpDetails d, Size size) async {
    if (_made != null) return;
    final t = _t, s = _m.sceneOf(t), picks = _m.picksOf(t);
    if (picks.isEmpty) return;
    final name = s.photoAt(d.localPosition * (s.shape.width / size.width), s.rest);
    final slot = name == null ? picks.indexWhere((p) => p == null) : picks.indexWhere((p) => '${p?.photo.id}' == name);
    if (slot < 0) return;
    final to = await showPhotoSheet(context, _m, t, slot);
    if (to != null && mounted) _changed(() => _m.put(t, slot, to.photo));
  }

  Future<void> _words(Template t) async {
    final said = await showTextCard(
      context,
      title: t.id == 'end' ? 'Last words' : 'About this day',
      hint: 'What you want to remember',
      initial: _m.tellingOf(t).words,
      maxLength: 120,
      action: 'Use',
    );
    if (said != null && mounted) _changed(() => _m.sayOn(t, said.trim()));
  }

  Future<void> _title() async {
    final said = await showTextCard(context, title: 'Title', hint: 'Name of the book', initial: _m.telling.title, maxLength: 48, action: 'Use');
    if (said != null && said.trim().isNotEmpty && mounted) _changed(() => _m.say(title: said.trim()));
  }

  Future<void> _all() async {
    final i = await showTemplatesSheet(context, _m, _at, title: '${_m.offered.length} pages', out: _out);
    if (i != null && mounted) _pages.jumpToPage(i);
  }

  // Out ---------------------------------------------------------------------------------------------------------------------------------

  /// The PDF of the pages that are in; null when it was stopped or did not work (that is said here).
  Future<(String, int)?> _make() async {
    if (_file case final f?) return f;
    final pages = _in;
    _stop = false;
    setState(() => _made = 0);
    try {
      await _m.map.timeout(const Duration(seconds: 20), onTimeout: () {});
      final path = await _m.pdf(pages, stop: () => _stop, onPage: (n) => mounted ? setState(() => _made = n) : null);
      if (!mounted) return null;
      unawaited(HapticFeedback.mediumImpact());
      unawaited(_m.went(pages));
      return _file = (path, pages.length);
    } on Stopped {
      return null;
    } on NoRoom {
      if (mounted) AppFeedback.error(context, 'Not enough free storage for the book');
      return null;
    } catch (e) {
      debugPrint('[book] make: $e');
      if (mounted) AppFeedback.error(context, 'The book could not be made. Try again.');
      return null;
    } finally {
      if (mounted) setState(() => _made = null);
    }
  }

  Future<void> _share() async {
    final f = await _make();
    if (f == null) return;
    await SharePlus.instance.share(ShareParams(files: [XFile(f.$1, mimeType: FlexExport.pdfMime)]));
  }

  Future<void> _save() async {
    final f = await _make();
    if (f == null || !mounted) return;
    try {
      if (await Media.keep(f.$1, p.basename(f.$1), FlexExport.pdfMime)) {
        if (mounted) AppFeedback.show(context, 'Saved in Downloads, folder Saarthi', kind: FeedbackKind.success, duration: const Duration(seconds: 4));
        return;
      }
      await SharePlus.instance.share(ShareParams(files: [XFile(f.$1, mimeType: FlexExport.pdfMime)]));
    } catch (e) {
      debugPrint('[book] keep: $e');
      if (mounted) AppFeedback.error(context, 'It could not be saved. Try again.');
    }
  }

  Future<void> _print() async {
    final f = await _make();
    if (f == null || !mounted) return;
    var ok = false;
    try {
      ok = await Media.print(f.$1, 'Trip book', f.$2);
    } catch (e) {
      debugPrint('[book] print: $e');
    }
    if (!ok && mounted) AppFeedback.error(context, 'This phone cannot print. Share the PDF instead.');
  }

  // ------------------------------------------------------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final making = _made != null;
    return PopScope(
      canPop: !making,
      onPopInvokedWithResult: (gone, _) {
        if (!gone) _stop = true;
      },
      child: AppPage(
        title: 'Trip book',
        fallbackRoute: Routes.trip,
        actions: [IconButton(tooltip: 'All pages', icon: const Icon(Iconsax.element_3), onPressed: making ? null : () => unawaited(_all()))],
        bodyBuilder: (context, inset) => _body(inset, making),
      ),
    );
  }

  Widget _body(EdgeInsets inset, bool making) {
    final all = _m.offered, t = _t, out = _out.contains(t.id);
    _m.show(t, [
      for (final i in [_at - 1, _at + 1, _at + 2])
        if (i >= 0 && i < all.length) all[i],
    ]);
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
        final height = math.max(300.0, box.maxHeight - inset.vertical - 196 * scale - (_m.stage == MakerStage.asking ? 76 * scale : 0));
        return ListView(
          padding: EdgeInsets.only(top: inset.top - AppSpacing.xs, bottom: inset.bottom - AppSpacing.lg),
          children: [
            SizedBox(
              height: height,
              child: Stack(
                children: [
                  PageView.builder(
                    controller: _pages,
                    physics: making ? const NeverScrollableScrollPhysics() : null,
                    onPageChanged: (i) {
                      unawaited(HapticFeedback.selectionClick());
                      setState(() => _at = i);
                    },
                    itemCount: all.length,
                    itemBuilder: (_, i) => _page(all[i], i),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: AppSpacing.sm,
                    child: Center(child: StatePill(_said(t))),
                  ),
                  if (making) Positioned.fill(child: _progress()),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_m.stage == MakerStage.asking) AskPhotos(m: _m) else const SizedBox(height: AppSpacing.sm),
                  _name(t, all.length, making),
                  const SizedBox(height: AppSpacing.xs),
                  ToolRow(
                    on: !making,
                    tools: [
                      if (_m.photos.length > 1 && t.id != 'way' && t.id != 'end') (Iconsax.shuffle, 'Shuffle', () => _m.remix(t)),
                      if (_m.photos.isEmpty && _m.stage == MakerStage.ready) (Iconsax.gallery_add, 'Photos', () => unawaited(_m.pick())),
                      if (t.id == 'cover') (Iconsax.text_block, 'Title', () => unawaited(_title())),
                      if (t.id != 'cover' && t.id != 'way' && !t.id.endsWith('+')) (Iconsax.edit_2, 'Words', () => unawaited(_words(t))),
                      if (t.id != 'cover')
                        (
                          out ? Iconsax.add_square : Iconsax.minus_square,
                          out ? 'Put back' : 'Leave out',
                          () => _changed(() => out ? _out.remove(t.id) : _out.add(t.id)),
                        ),
                      (Iconsax.printer, 'Print', () => unawaited(_print())),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: making ? null : () => unawaited(_share()),
                          style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
                          icon: const Icon(Iconsax.export_1, size: 20),
                          label: const Text('Share as PDF', maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      OutlinedButton.icon(
                        onPressed: making ? null : () => unawaited(_save()),
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
                        icon: const Icon(Iconsax.import_1, size: 20),
                        label: const Text('Save'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _page(Template t, int i) {
    final here = i == _at, out = _out.contains(t.id), still = MediaQuery.disableAnimationsOf(context), s = _m.sceneOf(t);
    return Center(
      child: AnimatedScale(
        scale: here ? 1 : 0.93,
        duration: still ? Duration.zero : AppMotion.medium,
        curve: AppMotion.standard,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xs),
          child: AspectRatio(
            aspectRatio: s.shape.size.aspectRatio,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.all(Radius.circular(6)),
                // A page that is left out lies flat.
                boxShadow: out ? null : const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 6))],
              ),
              child: LayoutBuilder(
                builder: (context, box) => GestureDetector(
                  onTapUp: here
                      ? (d) => unawaited(_onTap(d, box.biggest))
                      : (_) => unawaited(_pages.animateToPage(i, duration: AppMotion.medium, curve: AppMotion.standard)),
                  child: AnimatedOpacity(
                    opacity: out ? 0.35 : 1,
                    duration: still ? Duration.zero : AppMotion.short,
                    child: SceneView(s, _m.assets, radius: 6),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The hint has done its work after a moment; it covers the foot of the page.
  (IconData, String)? _said(Template t) {
    final say = _state(t);
    if (say?.$1 == Iconsax.finger_cricle) _hint ??= Timer(const Duration(seconds: 4), () => mounted ? setState(() => _hinted = true) : null);
    return say;
  }

  (IconData, String)? _state(Template t) => switch (_m.stage) {
    _ when _made != null => null,
    _ when _out.contains(t.id) => (Iconsax.minus_square, 'Not in the book'),
    MakerStage.reading => (Iconsax.gallery, _m.of == 0 ? 'Looking for your photos' : 'Reading ${_m.of} photos'),
    MakerStage.looking => (Iconsax.magicpen, 'Choosing the best ones'),
    _ when _m.mapComing && t.view?.call(_m.tellingOf(t), _m.shape) != null => (Iconsax.map_1, 'Drawing the streets'),
    MakerStage.ready when _m.photos.isEmpty => (Iconsax.gallery_slash, 'No photos of these days on this phone'),
    MakerStage.ready when _m.refining => (Iconsax.magicpen, 'Looking at the rest of your photos'),
    MakerStage.ready when !_touched && !_hinted && _m.picksOf(t).nonNulls.isNotEmpty => (Iconsax.finger_cricle, 'Tap a photo to change it'),
    _ => null,
  };

  Widget _name(Template t, int of, bool making) => Row(
    children: [
      Icon(t.icon, size: 18, color: AppColors.textSecondary),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        child: Text.rich(
          TextSpan(
            text: t.name,
            children: [
              TextSpan(
                text: '   ${_at + 1} of $of',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: AppColors.textSecondary),
              ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
        ),
      ),
      for (var i = 0; i < t.looks.length; i++)
        LookDot(look: t.looks[i], on: i == _m.lookOf(t), onTap: () => making ? null : _changed(() => _m.setLooks(i))),
    ],
  );

  Widget _progress() {
    final of = _in.length, n = math.min(_made! + 1, of);
    return ColoredBox(
      color: const Color(0xB3000000),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 84,
              height: 84,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  TweenAnimationBuilder<double>(
                    tween: Tween(end: _made! / of),
                    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
                    builder: (_, v, _) =>
                        CircularProgressIndicator(value: v, strokeWidth: 5, color: Colors.white, backgroundColor: const Color(0x33FFFFFF)),
                  ),
                  Center(
                    child: Text(
                      '$n',
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Page $n of $of',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
            ),
            TextButton(
              onPressed: () => _stop = true,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    );
  }
}
