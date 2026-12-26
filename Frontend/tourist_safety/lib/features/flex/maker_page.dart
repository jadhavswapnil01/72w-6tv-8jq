// lib/features/flex/maker_page.dart
//
// A trip as a story, a post or a film: templates to leaf through with their own photos in them, a few things to change, and out.
import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_page.dart';
import '../feedback/helpful_bar.dart';
import '../feedback/thumbs.dart';
import 'export.dart';
import 'maker.dart';
import 'maker_parts.dart';
import 'maker_scope.dart';
import 'maker_sheets.dart';
import 'maker_work.dart';
import 'making.dart';
import 'media.dart';
import 'scene.dart';
import 'sound_sheet.dart';
import 'template.dart';

class MakerPage extends StatefulWidget {
  const MakerPage({super.key, required this.args, this.maker});

  final MakerArgs args;

  /// What is being made of a wish; it goes on without this page.
  final Maker? maker;

  @override
  State<MakerPage> createState() => _MakerPageState();
}

class _MakerPageState extends State<MakerPage> with TickerProviderStateMixin {
  late int _scope = widget.args.at;
  late Maker _m = _first();
  late PageController _pages = PageController(viewportFraction: 0.76, initialPage: _at);
  bool _worked = false;
  late int _at = math.max(0, _m.offered.indexWhere((t) => t.id == widget.args.template));
  late final _clock = AnimationController(vsync: this)..addStatusListener(_onClock);

  /// Their song under the preview. Only there once a song was chosen.
  AudioPlayer? _loud;
  bool _tuning = false;
  late final _life = AppLifecycleListener(onHide: _halt);

  /// How far a file is, from 0 to 1; null when none is made.
  double? _making;
  bool _stop = false, _changedOne = false;

  /// Takes the hint away again: it lies on their picture.
  Timer? _hint;
  Duration? _takes;

  /// What was made last and of which scene, so that "Save" after "Share" is there at once.
  (Scene, String)? _made;

  /// What is in the gallery already: a second tap makes no second copy.
  final _kept = <String>{};

  Template get _t => _m.offered[_at.clamp(0, _m.offered.length - 1)];

  Maker _first() {
    final m = widget.maker;
    if (m == null) return _new();
    m.addListener(_onMaker);
    _worked = m.working;
    Making.instance.opened(m);
    return m;
  }

  /// One that belongs to a wish goes on without the page.
  void _letGo(Maker m) {
    m.removeListener(_onMaker);
    identical(m, Making.instance.maker) ? Making.instance.left(m) : m.dispose();
  }

  Maker _new({SceneShape shape = SceneShape.story, bool moving = false}) => Maker(widget.args.scopes[_scope].telling, shape: shape, moving: moving)
    ..addListener(_onMaker)
    ..start();

  void _onMaker() {
    if (!mounted) return;
    if (_worked && !_m.working) {
      // There it is: the best one stands in front, and a film plays once.
      _worked = false;
      if (_m.stage == MakerStage.ready) unawaited(HapticFeedback.mediumImpact());
      final old = _pages;
      _at = 0;
      _pages = PageController(viewportFraction: 0.76, keepPage: false);
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      _showOnce();
    } else {
      _worked = _m.working;
    }
    setState(() {});
  }

  /// A film shows what it is once, by itself; after that by a tap.
  void _showOnce() {
    final i = _at;
    if (!_m.moves(_t) || _m.stage == MakerStage.asking || MediaQuery.disableAnimationsOf(context)) return;
    unawaited(Future<void>.delayed(AppMotion.long, () => mounted && _at == i && _making == null && !_m.working ? _play() : null));
  }

  void _onClock(AnimationStatus s) {
    if (s != AnimationStatus.completed || !mounted) return;
    _hush();
    // Back to the picture that shows what it is about, not its closing words behind a play button.
    setState(_clock.reset);
  }

  @override
  void initState() {
    super.initState();
    _life;
  }

  @override
  void dispose() {
    _stop = true;
    _hint?.cancel();
    _letGo(_m);
    _pages.dispose();
    _clock.dispose();
    _life.dispose();
    unawaited(_loud?.dispose());
    super.dispose();
  }

  // The film in the preview ------------------------------------------------------------------------------------------------------------

  void _hush() {
    _tuning = false;
    unawaited(_loud?.stop().catchError((Object e) => debugPrint('[flex] sound: $e')));
  }

  Future<void> _play() async {
    final t = _t, s = _m.sceneOf(t);
    if (s.seconds <= 0 || _tuning) return;
    if (_m.song != null) {
      // Picture and sound start together. Without its sound a film still plays.
      setState(() => _tuning = true);
      try {
        final path = await _m.soundOf(t).timeout(const Duration(seconds: 12));
        if (!mounted || !_tuning) return;
        if (path != null) await (_loud ??= AudioPlayer()).play(DeviceFileSource(path)).timeout(const Duration(seconds: 4));
      } catch (e) {
        debugPrint('[flex] sound: $e');
      }
      if (!mounted) return;
      if (!_tuning) return _hush();
      _tuning = false;
    }
    setState(() {
      _clock
        ..duration = Duration(milliseconds: (s.seconds * 1000).round())
        ..forward(from: 0);
    });
  }

  void _halt() {
    if (!_tuning && !_clock.isAnimating && _clock.value == 0) return;
    _hush();
    setState(_clock.reset);
  }

  void _toPage(int i) {
    unawaited(HapticFeedback.selectionClick());
    _hush();
    _clock.reset();
    setState(() {
      _at = i;
      if (_hint != null) _changedOne = true;
    });
    _showOnce();
  }

  // What they change -------------------------------------------------------------------------------------------------------------------

  void _goScope(int i) {
    if (i == _scope) return;
    final old = _m, shape = old.shape, moving = old.moving, id = _t.id, song = old.song;
    _hush();
    _clock.reset();
    setState(() {
      _scope = i;
      _m = _new(shape: shape, moving: moving);
      if (song != null) _m.sing(song);
      _at = math.max(0, _m.offered.indexWhere((t) => t.id == id));
    });
    _letGo(old);
    _pages.jumpToPage(_at);
  }

  Future<void> _onTap(TapUpDetails d, Size size) async {
    if (_clock.isAnimating) return _halt();
    final s = _m.sceneOf(_t), at = d.localPosition * (s.shape.width / size.width);
    final moment = _clock.value > 0 ? _clock.value * s.seconds : s.rest;
    final name = s.photoAt(at, moment);
    // Where nothing is chosen yet a tap anywhere asks for the first photo.
    final picks = _m.picksOf(_t), slot = name == null ? picks.indexWhere((p) => p == null) : picks.indexWhere((p) => '${p?.photo.id}' == name);
    if (slot < 0 || picks.isEmpty) return;
    await _change(slot);
  }

  Future<void> _change(int slot) async {
    unawaited(HapticFeedback.selectionClick());
    final t = _t;
    final to = await showPhotoSheet(context, _m, t, slot);
    if (to == null || !mounted) return;
    setState(() => _changedOne = true);
    _m.put(t, slot, to.photo);
  }

  Future<void> _words() async {
    final said = await showTextCard(
      context,
      title: 'Your words',
      hint: 'One line for the picture',
      initial: _m.tellingOf(_t).words,
      maxLength: 60,
      action: 'Use',
    );
    if (said != null) _m.say(words: said.trim());
  }

  Future<void> _title() async {
    final said = await showTextCard(context, title: 'Title', hint: 'Name of the trip', initial: _m.tellingOf(_t).title, maxLength: 48, action: 'Use');
    if (said != null && said.trim().isNotEmpty) _m.say(title: said.trim());
  }

  Future<void> _length() async {
    final to = await showLengthSheet(context, _m.length);
    if (to != null && mounted) _m.length = to.seconds;
  }

  Future<void> _sound() async {
    final t = _t, to = await showSoundSheet(context, _m, t);
    if (to == null || !mounted) return;
    _m.sing(to.song, from: to.from);
    if (to.song != null && !MediaQuery.disableAnimationsOf(context)) unawaited(_play());
  }

  Future<void> _scopes() async {
    final i = await showScopeSheet(context, widget.args.scopes, _scope);
    if (i != null && mounted) _goScope(i);
  }

  Future<void> _all() async {
    _halt();
    final i = await showTemplatesSheet(context, _m, _at);
    if (i == null || !mounted) return;
    _pages.jumpToPage(i);
  }

  // Out ---------------------------------------------------------------------------------------------------------------------------------

  /// The file of what is in front; null when it was stopped or did not work (that is said here).
  Future<String?> _make() async {
    final t = _t, film = _m.sceneOf(t).seconds > 0;
    var s = _m.sceneOf(t);
    if (_made case (final of, final path) when identical(of, s)) return path;
    _halt();
    _stop = false;
    _takes = film ? await FlexExport.takes(s) : null;
    if (!mounted) return null;
    setState(() => _making = 0);
    try {
      // The streets of a town nobody asked for yet take a moment; without them the map is only rough.
      if (t.view != null) await _m.map.timeout(const Duration(seconds: 20), onTimeout: () {});
      s = _m.sceneOf(t);
      final path = film ? await _m.film(t, stop: () => _stop, onPart: (d) => mounted ? setState(() => _making = d) : null) : await _m.picture(t);
      if (!mounted) return null;
      _made = (s, path);
      unawaited(HapticFeedback.mediumImpact());
      return path;
    } on Stopped {
      return null;
    } on NoRoom {
      if (mounted) AppFeedback.error(context, 'Not enough free storage. A film needs about 120 MB for a moment.');
      return null;
    } catch (e) {
      debugPrint('[flex] make: $e');
      if (mounted) {
        AppFeedback.error(context, film ? 'The film could not be made. A photo works on every phone.' : 'The picture could not be made. Try again.');
      }
      return null;
    } finally {
      if (mounted) setState(() => _making = null);
    }
  }

  String _mime(String path) => path.endsWith('.mp4') ? FlexExport.filmMime : FlexExport.jpegMime;

  Future<void> _save() async {
    final t = _t, path = await _make();
    if (path == null || !mounted) return;
    void there(String say) => AppFeedback.show(context, say, kind: FeedbackKind.success, duration: const Duration(seconds: 4));
    if (_kept.contains(path)) return there('It is in your gallery already, folder Saarthi');
    try {
      if (await Media.keep(path, p.basename(path), _mime(path))) {
        _kept.add(path);
        unawaited(_m.went([t]));
        if (mounted) there('Saved in your gallery, folder Saarthi');
        return;
      }
      await SharePlus.instance.share(ShareParams(files: [XFile(path, mimeType: _mime(path))]));
    } catch (e) {
      debugPrint('[flex] keep: $e');
      if (mounted) AppFeedback.error(context, 'It could not be saved. Try again.');
    }
  }

  Future<void> _share() async {
    final t = _t, path = await _make();
    if (path == null || !mounted) return;
    final went = await showOutSheet(
      context,
      path,
      _mime(path),
      onSave: _save,
      thumbs: HelpfulBar(
        place: SmartPlace.flex,
        subject: '${t.id}.${_m.telling.halts.firstOrNull?.at}',
        label: 'Did Saarthi make it well?',
        // Never a photo, nor where one was taken.
        shown: () => {'template': t.id, 'film': _mime(path) == FlexExport.filmMime, 'asked': _m.wish?.label, 'photos': _m.photos.length},
      ),
    );
    if (went) unawaited(_m.went([t]));
  }

  // ------------------------------------------------------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final making = _making != null;
    return PopScope(
      canPop: !making,
      onPopInvokedWithResult: (gone, _) {
        if (!gone) _stop = true;
      },
      child: AppPage(
        title: switch (_m.wish?.kind) {
          'film' => 'Your film',
          'post' => 'Your post',
          'story' => 'Your story',
          _ => 'Story or post',
        },
        fallbackRoute: Routes.trip,
        actions: [
          if (!_m.working && widget.args.book != null)
            IconButton(
              tooltip: 'Trip book',
              icon: const Icon(Iconsax.book_1),
              onPressed: making ? null : () => unawaited(context.push(Routes.flexBook, extra: widget.args)),
            ),
          if (!_m.working)
            IconButton(tooltip: 'All templates', icon: const Icon(Iconsax.element_3), onPressed: making ? null : () => unawaited(_all())),
        ],
        bodyBuilder: (context, inset) => AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.long,
          child: _m.working
              ? ListenableBuilder(
                  key: const ValueKey('work'),
                  listenable: Making.instance,
                  builder: (_, _) => MakerWork(m: _m, inset: inset, battery: Making.instance.battery),
                )
              : KeyedSubtree(key: const ValueKey('made'), child: _body(inset, making)),
        ),
      ),
    );
  }

  Widget _body(EdgeInsets inset, bool making) {
    final all = _m.offered, t = _t;
    _m.show(t, [
      for (final i in [_at - 1, _at + 1])
        if (i >= 0 && i < all.length) all[i],
    ]);
    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0);
        // Everything on one screen; only a very low one scrolls.
        final idea = _m.cutOf(t)?.idea ?? '';
        final height = math.max(
          300.0,
          box.maxHeight - inset.vertical - 252 * scale - (_m.stage == MakerStage.asking ? 76 * scale : 0) - (_m.cuts.isEmpty ? 0 : 20 * scale),
        );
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
                    onPageChanged: _toPage,
                    itemCount: all.length,
                    itemBuilder: (_, i) => _page(all[i], i),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: AppSpacing.sm,
                    child: Center(child: _state()),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_m.stage == MakerStage.asking) AskPhotos(m: _m) else const SizedBox(height: AppSpacing.sm),
                  _name(t, all.length),
                  if (_m.cuts.isNotEmpty)
                    SizedBox(
                      height: 20 * scale,
                      child: Text(
                        idea,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
                      ),
                    ),
                  const SizedBox(height: AppSpacing.sm),
                  _kinds(t, making),
                  const SizedBox(height: AppSpacing.sm),
                  _tools(t, making),
                  const SizedBox(height: AppSpacing.md),
                  _out(making),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _page(Template t, int i) {
    final here = i == _at, s = _m.sceneOf(t), film = s.seconds > 0;
    return Center(
      child: AnimatedScale(
        scale: here ? 1 : 0.92,
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium,
        curve: AppMotion.standard,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
          child: AspectRatio(
            aspectRatio: s.shape.size.aspectRatio,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 6))],
              ),
              child: LayoutBuilder(
                builder: (context, box) => GestureDetector(
                  onTapUp: here
                      ? (d) => unawaited(_onTap(d, box.biggest))
                      : (_) => unawaited(_pages.animateToPage(i, duration: AppMotion.medium, curve: AppMotion.standard)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      SceneView(s, _m.assets, clock: here && (_clock.isAnimating || _clock.value > 0) ? _clock : null, radius: 18),
                      if (here && !_clock.isAnimating && _making == null) ..._stockMarks(t, s, box.biggest),
                      if (here && film && _making == null) _player(),
                      if (here && _making != null) _progress(film),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Says of a free photo that it is not theirs. Only here: the picture they share is their own to explain.
  Iterable<Widget> _stockMarks(Template t, Scene s, Size size) sync* {
    final free = {
          for (final p in _m.picksOf(t))
            if (p?.photo.stock != null) '${p!.photo.id}',
        },
        part = size.width / s.shape.width;
    if (free.isEmpty) return;
    for (final l in s.layers) {
      if (s.rest < l.from || s.rest >= l.until) continue;
      for (final (p, shift) in l.photos) {
        if (!free.remove(p.image)) continue;
        final at = p.box.shift(shift);
        yield Positioned(
          left: at.left.clamp(0, s.shape.width) * part + 8,
          top: at.top.clamp(0, s.shape.height) * part + 8,
          child: const IgnorePointer(child: StockMark()),
        );
      }
    }
  }

  Widget _player() => AnimatedBuilder(
    animation: _clock,
    builder: (_, _) => Stack(
      children: [
        if (!_clock.isAnimating)
          Center(
            child: Semantics(
              button: true,
              label: 'Play the film',
              child: Material(
                color: const Color(0x99000000),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => unawaited(_play()),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: _tuning
                        ? const Padding(
                            padding: EdgeInsets.all(20),
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                          )
                        : const Icon(Icons.play_arrow_rounded, size: 38, color: Colors.white),
                  ),
                ),
              ),
            ),
          )
        else
          Positioned(
            left: 14,
            right: 14,
            bottom: 10,
            child: ClipRRect(
              borderRadius: AppRadii.pillAll,
              child: LinearProgressIndicator(value: _clock.value, minHeight: 3, color: Colors.white, backgroundColor: const Color(0x55FFFFFF)),
            ),
          ),
      ],
    ),
  );

  Widget _progress(bool film) {
    final left = _takes == null ? null : (_takes!.inSeconds * (1 - _making!)).ceil();
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: ColoredBox(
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
                    CircularProgressIndicator(
                      value: film ? _making : null,
                      strokeWidth: 5,
                      color: Colors.white,
                      backgroundColor: const Color(0x33FFFFFF),
                    ),
                    if (film)
                      Center(
                        child: Text(
                          '${(_making! * 100).floor()}%',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                film ? 'Making your film' : 'Making your picture',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
              ),
              if (left != null && left > 3) Text('About $left s', style: const TextStyle(fontSize: 13, height: 1.5, color: Color(0xCCFFFFFF))),
              if (film)
                TextButton(
                  onPressed: () => _stop = true,
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  child: const Text('Cancel'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// What happens with their photos right now, on the foot of the preview.
  Widget _state() {
    final (IconData icon, String text)? say = switch (_m.stage) {
      MakerStage.reading => (Iconsax.gallery, _m.of == 0 ? 'Looking for your photos' : 'Reading ${_m.of} photos'),
      MakerStage.looking => (Iconsax.magicpen, 'Choosing the best ones'),
      _ when _m.mapComing && _t.view != null => (Iconsax.map_1, 'Drawing the streets'),
      MakerStage.ready when _m.photos.isEmpty => (Iconsax.gallery_slash, 'No photos of these days on this phone'),
      MakerStage.ready when _m.noneFits => (Iconsax.eye_slash, _m.blind ? 'Faces cannot be told apart yet' : 'Every photo has a face on it'),
      MakerStage.ready when !_changedOne && _m.picksOf(_t).nonNulls.isNotEmpty && _making == null && !_clock.isAnimating => (
        Iconsax.finger_cricle,
        'Tap a photo to change it',
      ),
      _ => null,
    };
    if (say?.$1 == Iconsax.finger_cricle) _hint ??= Timer(const Duration(seconds: 4), () => mounted ? setState(() => _changedOne = true) : null);
    return StatePill(say);
  }

  Widget _name(Template t, int of) => Row(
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
      for (var i = 0; i < t.looks.length; i++) LookDot(look: t.looks[i], on: i == _m.lookOf(t), onTap: () => _m.setLook(t, i)),
    ],
  );

  Widget _kinds(Template t, bool making) => Row(
    children: [
      Expanded(
        child: _Two(
          a: (Iconsax.mobile, 'Story'),
          b: (Iconsax.grid_1, 'Post'),
          second: _m.shape == SceneShape.post,
          onPick: making
              ? null
              : (second) {
                  _halt();
                  _m.shape = second ? SceneShape.post : SceneShape.story;
                },
        ),
      ),
      const SizedBox(width: AppSpacing.sm),
      Expanded(
        child: _Two(
          a: (Iconsax.image, 'Photo'),
          b: (Iconsax.video, 'Film'),
          second: _m.moves(t),
          // Some exist only as a film.
          onPick: making || t.film
              ? null
              : (second) {
                  _halt();
                  _m.moving = second;
                  if (second && !MediaQuery.disableAnimationsOf(context)) _play();
                },
        ),
      ),
    ],
  );

  Widget _tools(Template t, bool making) => ToolRow(
    on: !making,
    before: _halt,
    tools: [
      if (_m.photos.length > 1) (Iconsax.shuffle, 'Shuffle', () => _m.remix(t)),
      if (_m.photos.isEmpty && _m.stage == MakerStage.ready) (Iconsax.gallery_add, 'Photos', () => unawaited(_m.pick())),
      if (t.film) (Iconsax.timer_1, '${_m.sceneOf(t).seconds.round()} s', () => unawaited(_length())),
      if (_m.moves(t)) (_m.song == null ? Iconsax.volume_slash : Iconsax.musicnote, _m.song == null ? 'Sound' : 'Song', () => unawaited(_sound())),
      (Iconsax.text_block, 'Title', () => unawaited(_title())),
      (Iconsax.edit_2, 'Words', () => unawaited(_words())),
      if (widget.args.scopes.length > 1) (Iconsax.calendar_1, 'Days', () => unawaited(_scopes())),
    ],
  );

  Widget _out(bool making) => Row(
    children: [
      Expanded(
        child: FilledButton.icon(
          onPressed: making ? null : () => unawaited(_share()),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
          icon: const Icon(Iconsax.export_1, size: 20),
          label: const Text('Share'),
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
  );
}

/// Two ways, one of them on.
class _Two extends StatelessWidget {
  const _Two({required this.a, required this.b, required this.second, required this.onPick});

  final (IconData, String) a, b;
  final bool second;
  final ValueChanged<bool>? onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme, dark = scheme.brightness == Brightness.dark;
    final d = MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.medium;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: Container(
        height: 42,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(color: dark ? scheme.surface : AppColors.textSecondary.withValues(alpha: 0.10), borderRadius: AppRadii.mdAll),
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedAlign(
              duration: d,
              curve: AppMotion.standard,
              alignment: Alignment(second ? 1 : -1, 0),
              child: FractionallySizedBox(
                widthFactor: 0.5,
                heightFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: dark ? scheme.surfaceContainerHighest : scheme.surface,
                    borderRadius: BorderRadius.circular(AppRadii.md - 3),
                    boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.10), blurRadius: 4, offset: const Offset(0, 1))],
                  ),
                ),
              ),
            ),
            Row(children: [_half(a, false), _half(b, true)]),
          ],
        ),
      ),
    );
  }

  Widget _half((IconData, String) x, bool which) {
    final on = which == second, c = on ? AppColors.textPrimary : (onPick == null ? AppColors.textHint : AppColors.textSecondary);
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        enabled: onPick != null,
        label: x.$2,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: on || onPick == null
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  onPick!(which);
                },
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(x.$1, size: 16, color: c),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  x.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, fontWeight: on ? FontWeight.w700 : FontWeight.w600, color: c),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
