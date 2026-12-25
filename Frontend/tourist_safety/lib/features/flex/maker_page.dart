// lib/features/flex/maker_page.dart
//
// A trip as a story, a post or a film: templates to leaf through with their own photos in them, a few things to change, and out.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:share_plus/share_plus.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_page.dart';
import 'export.dart';
import 'look.dart';
import 'maker.dart';
import 'maker_scope.dart';
import 'maker_sheets.dart';
import 'maker_work.dart';
import 'making.dart';
import 'media.dart';
import 'scene.dart';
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

  /// How far a file is, from 0 to 1; null when none is made.
  double? _making;
  bool _stop = false, _changedOne = false;
  Duration? _takes;

  /// What was made last and of which scene, so that "Save" after "Share" is there at once.
  (Scene, String)? _made;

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
    if (s == AnimationStatus.completed && mounted) setState(() {});
  }

  @override
  void dispose() {
    _stop = true;
    _letGo(_m);
    _pages.dispose();
    _clock.dispose();
    super.dispose();
  }

  // The film in the preview ------------------------------------------------------------------------------------------------------------

  void _play() {
    final s = _m.sceneOf(_t);
    if (s.seconds <= 0) return;
    setState(() {
      _clock
        ..duration = Duration(milliseconds: (s.seconds * 1000).round())
        ..forward(from: 0);
    });
  }

  void _halt() {
    if (_clock.isAnimating || _clock.value > 0) setState(_clock.reset);
  }

  void _toPage(int i) {
    unawaited(HapticFeedback.selectionClick());
    _clock.reset();
    setState(() => _at = i);
    _showOnce();
  }

  // What they change -------------------------------------------------------------------------------------------------------------------

  void _goScope(int i) {
    if (i == _scope) return;
    final old = _m, shape = old.shape, moving = old.moving, id = _t.id;
    _clock.reset();
    setState(() {
      _scope = i;
      _m = _new(shape: shape, moving: moving);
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
    if (_m.stage == MakerStage.asking) {
      final got = await _m.pick(most: 1);
      if (got.isNotEmpty) _m.put(t, slot, got.first);
      return;
    }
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

  Future<void> _allow() async {
    if (await _m.allow() || !mounted) return;
    AppFeedback.show(
      context,
      'Saarthi cannot see your photos',
      action: SnackBarAction(label: 'Settings', onPressed: () => unawaited(openAppSettings())),
    );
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
    try {
      if (await Media.keep(path, p.basename(path), _mime(path))) {
        unawaited(_m.went(t));
        if (mounted) AppFeedback.show(context, 'Saved in your gallery, folder Saarthi', kind: FeedbackKind.success);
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
    final went = await showOutSheet(context, path, _mime(path), onSave: _save);
    if (went) unawaited(_m.went(t));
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
                  if (_m.stage == MakerStage.asking) _ask() else const SizedBox(height: AppSpacing.sm),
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
                  onTap: _play,
                  child: const SizedBox(width: 64, height: 64, child: Icon(Icons.play_arrow_rounded, size: 38, color: Colors.white)),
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
    return SwapFade(
      alignment: Alignment.center,
      child: say == null
          ? const SizedBox(key: ValueKey(''))
          : IgnorePointer(
              key: ValueKey(say.$2),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: 7),
                decoration: const BoxDecoration(color: Color(0xCC14181D), borderRadius: AppRadii.pillAll),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(say.$1, size: 15, color: Colors.white),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        say.$2,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _ask() => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
    child: Row(
      children: [
        const IconDisc(Iconsax.gallery, size: 40),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Your photos',
                style: TextStyle(fontSize: 14.5, height: 1.3, fontWeight: FontWeight.w700, color: AppColors.textPrimary),
              ),
              Text(
                'They stay on it',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        TextButton(onPressed: () => unawaited(_m.pick()), child: const Text('Pick')),
        FilledButton(onPressed: () => unawaited(_allow()), child: const Text('Allow')),
      ],
    ),
  );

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
      for (var i = 0; i < t.looks.length; i++) _LookDot(look: t.looks[i], on: i == _m.lookOf(t), onTap: () => _m.setLook(t, i)),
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

  Widget _tools(Template t, bool making) => Row(
    children: [
      for (final (icon, label, tap) in [
        if (_m.photos.length > 1) (Iconsax.shuffle, 'Other mix', () => _m.remix(t)),
        if (_m.photos.isEmpty && _m.stage == MakerStage.ready) (Iconsax.gallery_add, 'Photos', () => unawaited(_m.pick())),
        if (t.film) (Iconsax.timer_1, '${_m.sceneOf(t).seconds.round()} s', () => unawaited(_length())),
        (Iconsax.text_block, 'Title', () => unawaited(_title())),
        (Iconsax.edit_2, 'Words', () => unawaited(_words())),
        if (widget.args.scopes.length > 1) (Iconsax.calendar_1, 'Days', () => unawaited(_scopes())),
      ])
        Expanded(
          child: PressScale(
            child: InkWell(
              borderRadius: AppRadii.mdAll,
              onTap: making
                  ? null
                  : () {
                      _halt();
                      tap();
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Column(
                  children: [
                    Icon(icon, size: 21, color: AppColors.textPrimary),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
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

/// Its colours, as a dot.
class _LookDot extends StatelessWidget {
  const _LookDot({required this.look, required this.on, required this.onTap});

  final Look look;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: on,
    label: 'Colours: ${look.name}',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: on
          ? null
          : () {
              unawaited(HapticFeedback.selectionClick());
              onTap();
            },
      child: SizedBox(
        width: 34,
        height: 44,
        child: Center(
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : AppMotion.short,
            width: on ? 28 : 22,
            height: on ? 28 : 22,
            padding: EdgeInsets.all(on ? 3 : 0),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: on ? AppColors.primary : AppColors.border, width: on ? 2 : 1),
            ),
            child: ClipOval(
              child: CustomPaint(painter: _TwoColours(look.ground, look.accent), size: Size.infinite),
            ),
          ),
        ),
      ),
    ),
  );
}

class _TwoColours extends CustomPainter {
  const _TwoColours(this.a, this.b);

  final Color a, b;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = a)
      ..drawPath(
        Path()
          ..moveTo(size.width, 0)
          ..lineTo(size.width, size.height)
          ..lineTo(0, size.height)
          ..close(),
        Paint()..color = b,
      );
  }

  @override
  bool shouldRepaint(_TwoColours old) => old.a != a || old.b != b;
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
