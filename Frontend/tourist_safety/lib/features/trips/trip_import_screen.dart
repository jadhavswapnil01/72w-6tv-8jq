import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../app/router.dart' show rootNavigatorKey;
import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/jobs/background_jobs.dart';
import '../../core/ui/glance.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../ai/assistant/chat_v2_api.dart' show ChatV2Exception;
import 'rail.dart';
import 'rail_card.dart';
import 'trip_api.dart';
import 'share_inbox.dart';
import 'trip_preview_screen.dart';
import 'trip_questions.dart' show TripAnswers;
import 'day_line.dart' show TripCard;
import 'package:tourist_safety/core/photos/photo_editor.dart';

const _maxInputs = 10;
const _maxFile = 8 * 1024 * 1024;
const _maxTotal = 18 * 1024 * 1024;
const _maxVoice = Duration(minutes: 3);
const _jobKind = 'trip_import';

/// A proposal they left without keeping it. Reading takes a minute, a slip of the thumb no second: it can be looked at again.
({TripPreview preview, int unread, String? flow, String? job, DateTime at})? _aside;

/// Everything about the trip in one go: ticket PDFs, screenshots, photos of a printed itinerary,
/// messages pasted from a travel agent, a voice note. Saarthi reads them together, places them on the
/// map, checks the plan, and shows what would change before anything is kept.
///
/// Reading runs on the server and goes on when the traveller leaves: the job is saved on the phone,
/// a notification says when it is done, and opening the screen again (or the notification, which
/// names the [job]) picks it up at the step it reached.
class TripImportScreen extends StatefulWidget {
  const TripImportScreen({super.key, this.job});

  /// Nobody else's trip is offered to whoever signs in next.
  static void forget() => _aside = null;

  /// An import to show (from its notification); otherwise the one saved on the phone, if any.
  final String? job;

  @override
  State<TripImportScreen> createState() => _TripImportScreenState();
}

enum _Stage { pick, working, failed, nothing }

class _TripImportScreenState extends State<TripImportScreen> {
  final _inputs = <TripInput>[];
  final _voiceLength = <String, Duration>{};
  final _text = TextEditingController();
  final _textFocus = FocusNode();
  bool _typing = false;

  AudioRecorder? _rec;

  /// Made on the first "Say it": the microphone stays untouched until then.
  AudioRecorder get _recorder => _rec ??= AudioRecorder();
  Stopwatch? _recClock;
  Timer? _recTick;

  _Stage _stage = _Stage.pick;
  String _step = 'reading';

  /// What the server is doing within the step ("Listening to your voice note").
  String? _detail;
  int _found = 0;
  String? _error;
  bool _cancelled = false;

  /// The server job this screen shows, while it runs or until its result is dealt with.
  String? _job;

  @override
  void initState() {
    super.initState();
    // Shared from another app ("Add to trip" in its Share menu).
    final shared = ShareInbox.instance.takePending();
    if (shared != null) {
      _inputs.addAll(shared.files.take(_maxInputs));
      if (shared.lost > 0) {
        final n = shared.lost;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(n == 1 ? 'One file could not be opened. Add it here, or paste its text.' : '$n files could not be opened. Add them here.')),
          );
        });
      }
      if (shared.text != null) {
        _text.text = shared.text!;
        _typing = true;
        if (shared.files.isEmpty && looksLikeReply(shared.text!)) unawaited(_perhapsReply(shared.text!));
      }
    } else {
      unawaited(_resume());
    }
  }

  @override
  void didUpdateWidget(TripImportScreen old) {
    super.didUpdateWidget(old);
    // The notification for another import was tapped while this screen was open.
    final job = widget.job;
    if (job != null && job != old.job && job != _job && _stage != _Stage.working) unawaited(_resume());
  }

  /// The reply of 139 about a ticket that is on the trip already: that is all there is to it. Anything else is imported as usual.
  Future<void> _perhapsReply(String text) async {
    try {
      final got = await TripApi.instance.railCheck(text: text);
      if (!mounted || _stage != _Stage.pick) return;
      context.go(Routes.trip);
      final root = rootNavigatorKey.currentContext;
      if (root != null && root.mounted) await showRailTicket(root, got.item);
    } catch (e) {
      debugPrint('[trip] not a ticket of this trip: $e');
    }
  }

  /// Picks up an import that was running (or finished) while the traveller was away.
  Future<void> _resume() async {
    final saved = await BackgroundJobs.instance.load(_jobKind);
    final job = widget.job ?? saved?.job;
    if (job == null || !mounted) return;
    // What was being read, for "Try again" and the list (files the phone has since cleared are dropped).
    if (saved != null && saved.job == job) {
      for (final f in (saved.extra['inputs'] as List? ?? const []).whereType<Map>()) {
        final path = '${f['path']}';
        if (!File(path).existsSync()) continue;
        _inputs.add(TripInput(path: path, mime: '${f['mime']}', name: '${f['name']}', kind: '${f['kind']}'));
        final ms = (f['ms'] as num?)?.toInt();
        if (ms != null) _voiceLength[path] = Duration(milliseconds: ms);
      }
      final text = saved.extra['text'] as String?;
      if (text != null && text.isNotEmpty) {
        _text.text = text;
        _typing = true;
      }
    }
    setState(() {
      _job = job;
      _stage = _Stage.working;
      _step = (saved?.extra['step'] as String?) ?? 'reading';
    });
    await _poll(job);
  }

  @override
  void dispose() {
    _cancelled = true;
    _recTick?.cancel();
    final r = _rec;
    if (r != null) unawaited(r.dispose());
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  bool get _recording => _recClock != null;

  bool get _ready => _inputs.isNotEmpty || _text.text.trim().length >= 8;

  void _snack(String t) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t)));

  // --------------------------------------------------------------------------------------- adding

  /// Adds files after checking the size limits; says which ones were left out and why.
  Future<void> _add(Iterable<TripInput> files) async {
    var total = 0;
    for (final f in _inputs) {
      total += await File(f.path).length();
    }
    final left = <String>[];
    for (final f in files) {
      if (_inputs.length >= _maxInputs) {
        left.add('${f.name} (10 at a time)');
        continue;
      }
      final size = await File(f.path).length();
      if (size > _maxFile) {
        left.add('${f.name} (over 8 MB)');
      } else if (total + size > _maxTotal) {
        left.add('${f.name} (18 MB together)');
      } else {
        total += size;
        _inputs.add(f);
      }
    }
    if (!mounted) return;
    setState(() {});
    if (left.isNotEmpty) _snack('Left out: ${left.join(', ')}');
  }

  Future<void> _photos() async {
    final from = await showQuickCard<ImageSource>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: const IconDisc(Iconsax.camera, size: 38),
            title: const Text('Take a photo'),
            subtitle: const Text('A printed ticket or itinerary'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const IconDisc(Iconsax.gallery, size: 38),
            title: const Text('From the gallery'),
            subtitle: const Text('Screenshots of tickets, bookings, chats'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ],
      ),
    );
    if (from == null || !mounted) return;
    try {
      // Each photo opens in the editor (crop to the ticket, turn it upright); backing out keeps it as taken.
      final picked = from == ImageSource.camera
          ? [?await PhotoEditor.pick(context, ImageSource.camera, imageQuality: 85, touchUp: false)]
          : await PhotoEditor.pickMany(context, limit: _maxInputs, touchUp: false);
      await _add([for (final x in picked) TripInput(path: x, mime: mimeFor(x), name: p.basename(x), kind: 'photo')]);
    } catch (_) {
      _snack('Could not open the photos.');
    }
  }

  /// Tap a photo: open it in the editor again; the edited copy takes its place.
  Future<void> _editInput(TripInput f) async {
    final out = await PhotoEditor.edit(context, f.path);
    if (out == null || !mounted) return;
    final i = _inputs.indexOf(f);
    if (i < 0) return;
    setState(() => _inputs[i] = TripInput(path: out, mime: 'image/jpeg', name: f.name, kind: f.kind));
  }

  Future<void> _files() async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'txt', 'ics', 'eml', 'mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus'],
      );
      await _add([
        for (final f in picked)
          if (f.path != null) TripInput(path: f.path!, mime: mimeFor(f.path!), name: f.name, kind: mimeFor(f.path!).startsWith('audio/') ? 'voice' : 'file'),
      ]);
    } catch (_) {
      _snack('Could not open your files.');
    }
  }

  Future<void> _type() async {
    setState(() => _typing = true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    _textFocus.requestFocus();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text?.trim() ?? '';
    if (t.isEmpty) {
      _snack('Nothing to paste. Copy the message or email first.');
      return;
    }
    setState(() {
      _typing = true;
      _text.text = _text.text.trim().isEmpty ? t : '${_text.text.trim()}\n\n$t';
    });
  }

  Future<void> _record() async {
    if (_recording) return _stopRecording();
    if (_inputs.length >= _maxInputs) return _snack('10 things at a time. Remove one first.');
    if (!await _recorder.hasPermission()) {
      _snack('Saarthi needs the microphone to hear your plan. Allow it in Settings.');
      return;
    }
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'trip_voice'));
    await dir.create(recursive: true);
    final path = p.join(dir.path, 'plan_${DateTime.now().millisecondsSinceEpoch}.wav');
    // 16 kHz mono WAV: what the reader hears best, and three minutes stay under 6 MB.
    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1, autoGain: true, noiseSuppress: true),
      path: path,
    );
    unawaited(HapticFeedback.mediumImpact());
    setState(() => _recClock = Stopwatch()..start());
    _recTick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      if ((_recClock?.elapsed ?? Duration.zero) >= _maxVoice) {
        unawaited(_stopRecording());
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _stopRecording({bool keep = true}) async {
    final took = _recClock?.elapsed ?? Duration.zero;
    _recTick?.cancel();
    _recTick = null;
    String? path;
    try {
      path = await _recorder.stop();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _recClock = null);
    if (!keep || path == null) return;
    if (took < const Duration(seconds: 2)) {
      _snack('Too short. Hold on a little longer and say the plan.');
      return;
    }
    _voiceLength[path] = took;
    await _add([TripInput(path: path, mime: 'audio/wav', name: 'Voice note ${_mmss(took)}', kind: 'voice')]);
  }

  // -------------------------------------------------------------------------------------- reading

  Future<void> _read() async {
    if (_recording) await _stopRecording();
    FocusManager.instance.primaryFocus?.unfocus();
    final text = _text.text.trim();
    setState(() {
      _stage = _Stage.working;
      _step = 'reading';
      _found = 0;
      _detail = null;
      _error = null;
    });
    final String job;
    try {
      job = await TripApi.instance.startImport(files: _inputs, text: text.isEmpty ? null : text);
    } on ChatV2Exception catch (e) {
      return _fail(e.message.isEmpty ? 'These could not be sent. Check the internet and try again.' : _plain(e.message));
    } catch (_) {
      return _fail('These could not be sent. Check the internet and try again.');
    }
    await _track(job);
  }

  /// The traveller's answers to the questions of the read plan (the finished import [job]): the server reads
  /// them against that draft, together with any photo, file or voice note sent as an answer.
  Future<void> _answer(String job, TripAnswers a) async {
    setState(() {
      _stage = _Stage.working;
      _step = 'reading';
      _found = 0;
      _detail = 'Putting your answers into the plan';
      _error = null;
    });
    final String next;
    try {
      next = await TripApi.instance.answerImport(job, answers: a.answers, files: a.files);
    } on ChatV2Exception catch (e) {
      return _fail(e.message.isEmpty ? 'Your answers could not be sent. Check the internet and try again.' : _plain(e.message));
    } catch (_) {
      return _fail('Your answers could not be sent. Check the internet and try again.');
    }
    await _track(next);
  }

  Future<void> _track(String job) async {
    _job = job;
    await BackgroundJobs.instance.save(_jobKind, job, extra: {
      'text': _text.text.trim(),
      'inputs': [
        for (final f in _inputs)
          {
            'path': f.path,
            'mime': f.mime,
            'name': f.name,
            'kind': f.kind,
            'ms': ?_voiceLength[f.path]?.inMilliseconds,
          },
      ],
    });
    await _poll(job);
  }

  /// Follows [job] on the server while this screen is open; the server goes on without it.
  Future<void> _poll(String job) async {
    BackgroundJobs.onScreen.add(job);
    var misses = 0;
    try {
      final until = DateTime.now().add(const Duration(minutes: 6));
      var first = true;
      while (!_cancelled && DateTime.now().isBefore(until)) {
        if (!first) await Future<void>.delayed(const Duration(milliseconds: 1500));
        first = false;
        if (_cancelled) return;
        final ImportStatus s;
        try {
          s = await TripApi.instance.importStatus(job);
          misses = 0;
        } on ChatV2Exception catch (e) {
          if (e.message.contains('not found')) {
            // A day has passed: nothing to pick up.
            await BackgroundJobs.instance.clear(_jobKind);
            if (!mounted) return;
            setState(() {
              _job = null;
              _stage = _Stage.pick;
            });
            _snack('That reading is no longer on the server. Read them again.');
            return;
          }
          // The server is being started anew: it reads on as soon as it is back.
          if ((e.status ?? 0) < 500 || ++misses >= 60) rethrow;
          if (mounted) setState(() => _detail = 'Saarthi is starting again and goes on in a moment');
          continue;
        } catch (_) {
          // A dropped connection: keep trying for a while, the server keeps working.
          if (++misses >= 8) {
            return _fail('Saarthi lost touch with the server. It keeps reading and will notify you when it is done.');
          }
          continue;
        }
        if (!mounted) return;
        setState(() {
          _step = s.step ?? _step;
          _found = s.found;
          _detail = s.detail;
        });
        if (s.status == 'failed') {
          // Seen now: the inputs stay on screen for "Try again", the server's copy is let go.
          await _forget();
          return _fail(s.error ?? 'These could not be read. Try again.');
        }
        if (s.status != 'done') continue;
        if (s.nothing || s.preview == null) {
          await _forget();
          if (mounted) setState(() => _stage = _Stage.nothing);
          return;
        }
        await _show(s.preview!, unread: s.unread, flow: s.flow);
        return;
      }
      if (!_cancelled) _fail('This is taking longer than usual. Saarthi will notify you when it is done.');
    } on ChatV2Exception catch (e) {
      _fail(e.message.isEmpty ? 'These could not be read. Try again.' : _plain(e.message));
    } catch (_) {
      _fail('These could not be read. Try again.');
    } finally {
      BackgroundJobs.onScreen.remove(job);
    }
  }

  /// Done with the saved import: its result was kept, answered or put aside.
  Future<void> _forget() async {
    _job = null;
    await BackgroundJobs.instance.clear(_jobKind);
  }

  /// Back to the list of things to read; the finished import is no longer picked up on return.
  void _change() {
    unawaited(_forget());
    setState(() => _stage = _Stage.pick);
  }

  /// Leave while it reads: the server goes on and a notification brings the traveller back.
  void _later() {
    _snack('Saarthi keeps reading. You will get a notification when it is done.');
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.trip);
    }
  }

  String _plain(String m) => m.isEmpty ? m : '${m[0].toUpperCase()}${m.substring(1)}${m.endsWith('.') ? '' : '.'}';

  void _fail(String why) {
    if (!mounted) return;
    setState(() {
      _stage = _Stage.failed;
      _error = why;
    });
  }

  Future<void> _show(TripPreview preview, {int unread = 0, String? flow}) async {
    final job = _job;
    final n = _inputs.length + (_text.text.trim().isEmpty ? 0 : 1);
    final from = [
      n <= 1 ? 'Read from what you shared' : 'Read from the $n things you shared',
      if (unread > 0) unread == 1 ? '1 had nothing about a trip' : '$unread had nothing about a trip',
    ].join(' · ');
    final out = await Navigator.of(context).push<PreviewOutcome>(
      MaterialPageRoute(
        builder: (_) => TripPreviewScreen(preview: preview, title: 'Your trip, read', from: from, canAsk: true, flow: flow),
      ),
    );
    _aside = out == null ? (preview: preview, unread: unread, flow: flow, job: job, at: DateTime.now()) : null;
    if (!mounted) return;
    await _forget();
    if (!mounted) return;
    switch (out) {
      case PreviewKept():
        if (context.canPop()) {
          context.pop(true);
        } else {
          context.go(Routes.trip);
        }
      case PreviewAnswered(:final answers):
        if (job == null) {
          await _read();
        } else {
          await _answer(job, answers);
        }
      case null:
        setState(() => _stage = _Stage.pick);
    }
  }

  // ---------------------------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(title: const Text('Add from tickets and notes')),
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          child: switch (_stage) {
            _Stage.pick => _picker(),
            _Stage.working => _Working(step: _step, found: _found, detail: _detail, onLater: _later),
            _Stage.failed => _Outcome(
              icon: Iconsax.warning_2,
              color: AppColors.warningText,
              title: 'Could not read these',
              line: _error ?? '',
              action: _ready ? 'Try again' : 'Change what to read',
              onAction: _ready ? _read : _change,
              onBack: _ready ? _change : null,
            ),
            _Stage.nothing => _Outcome(
              icon: Iconsax.document_cloud,
              color: AppColors.textSecondary,
              title: 'Nothing about a trip in these',
              line: 'Share tickets, bookings, an itinerary, or say the plan.',
              action: 'Change what to read',
              onAction: _change,
            ),
          },
        ),
        bottomNavigationBar: _stage != _Stage.pick
            ? null
            : SafeArea(
                child: Padding(
                  // Over the keyboard: whoever has typed a plan looks for this button.
                  padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md + MediaQuery.viewInsetsOf(context).bottom),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                    onPressed: _ready && !_recording ? _read : null,
                    icon: const Icon(Iconsax.magic_star, size: 18),
                    label: Text(_inputs.isEmpty && !_ready ? 'Add something to read' : 'Read and plan'),
                  ),
                ),
              ),
    );
  }

  Widget _picker() {
    return ListView(
      key: const ValueKey('pick'),
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
      children: [
        const _Intro(),
        const SizedBox(height: AppSpacing.lg),
        if (_aside case final a? when DateTime.now().difference(a.at) < const Duration(hours: 12)) ...[
          _ReadBefore(
            changes: a.preview.changes.length,
            onOpen: () {
              // Its questions are answered to the same reading.
              _job = a.job;
              unawaited(_show(a.preview, unread: a.unread, flow: a.flow));
            },
            onDrop: () => setState(() => _aside = null),
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        if (_recording)
          _RecordingBar(
            elapsed: _recClock!.elapsed,
            onStop: _stopRecording,
            onCancel: () => _stopRecording(keep: false),
          )
        else
          _SourceGrid(onPhotos: _photos, onFiles: _files, onType: _type, onVoice: _record),
        if (_typing || _text.text.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          _TextCard(controller: _text, focus: _textFocus, onPaste: _paste, onChanged: () => setState(() {})),
        ],
        if (_inputs.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.lg),
          Text(
            _inputs.length == 1 ? '1 to read' : '${_inputs.length} to read',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: AppSpacing.sm),
          for (final f in _inputs)
            _InputRow(
              input: f,
              length: _voiceLength[f.path],
              onRemove: () => setState(() => _inputs.remove(f)),
              onEdit: f.mime.startsWith('image/') ? () => _editInput(f) : null,
            ),
        ],
      ],
    );
  }
}

String _mmss(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

class _Intro extends StatelessWidget {
  const _Intro();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Share it all at once', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
      const SizedBox(height: AppSpacing.sm),
      Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: [
          for (final (i, t) in const [
            (Icons.train_outlined, 'Train and bus tickets'),
            (Icons.flight_outlined, 'Flights'),
            (Icons.hotel_outlined, 'Hotel bookings'),
            (Iconsax.note_2, 'Itinerary'),
            (Iconsax.microphone_2, 'Your plan, said aloud'),
          ])
            Chip(
              avatar: Icon(i, size: 16),
              label: Text(t, style: const TextStyle(fontSize: 12.5)),
              visualDensity: VisualDensity.compact,
            ),
        ],
      ),
    ],
  );
}

/// What was read and not kept yet.
class _ReadBefore extends StatelessWidget {
  const _ReadBefore({required this.changes, required this.onOpen, required this.onDrop});

  final int changes;
  final VoidCallback onOpen, onDrop;

  @override
  Widget build(BuildContext context) => TripCard(
    child: InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpacing.md, AppSpacing.sm, AppSpacing.xs, AppSpacing.sm),
        child: Row(
          children: [
            const IconDisc(Iconsax.document_text, size: 40),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Read, not kept yet', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    changes == 1 ? '1 change to look at' : '$changes changes to look at',
                    style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            IconButton(onPressed: onDrop, tooltip: 'Let it go', icon: const Icon(Icons.close_rounded, size: 20)),
          ],
        ),
      ),
    ),
  );
}

class _SourceGrid extends StatelessWidget {
  const _SourceGrid({required this.onPhotos, required this.onFiles, required this.onType, required this.onVoice});

  final VoidCallback onPhotos, onFiles, onType, onVoice;

  @override
  Widget build(BuildContext context) {
    final tiles = [
      (Iconsax.gallery, 'Photos', 'Screenshots, printouts', onPhotos, const Color(0xFF0E9F6E)),
      (Iconsax.document_text, 'Files', 'PDF tickets, bookings', onFiles, AppColors.primary),
      (Iconsax.text_block, 'Type or paste', 'Messages, emails', onType, const Color(0xFF7C3AED)),
      (Iconsax.microphone_2, 'Say it', 'Up to 3 minutes', onVoice, const Color(0xFFDB2777)),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final w = (box.maxWidth - AppSpacing.sm) / 2;
        return Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final (icon, title, line, tap, color) in tiles)
              SizedBox(
                width: w,
                child: _SourceTile(icon: icon, title: title, line: line, onTap: tap, color: color),
              ),
          ],
        );
      },
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({required this.icon, required this.title, required this.line, required this.onTap, required this.color});

  final IconData icon;
  final String title;
  final String line;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: AppRadii.lgAll, side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconDisc(icon, size: 40, color: color),
              const SizedBox(height: AppSpacing.md),
              Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecordingBar extends StatelessWidget {
  const _RecordingBar({required this.elapsed, required this.onStop, required this.onCancel});

  final Duration elapsed;
  final VoidCallback onStop;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    const red = Color(0xFFDC2626);
    final left = _maxVoice - elapsed;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: red.withValues(alpha: 0.07),
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: red.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _Pulse(color: red),
              const SizedBox(width: AppSpacing.sm),
              Text(_mmss(elapsed), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
              const Spacer(),
              Text('${_mmss(left.isNegative ? Duration.zero : left)} left', style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (elapsed.inMilliseconds / _maxVoice.inMilliseconds).clamp(0, 1),
              minHeight: 4,
              color: red,
              backgroundColor: red.withValues(alpha: 0.12),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          const PointLine(icon: Iconsax.info_circle, text: 'Say the days, the places, and how you travel between them.'),
          Row(
            children: [
              TextButton(onPressed: onCancel, child: const Text('Discard')),
              const Spacer(),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: red),
                onPressed: onStop,
                icon: const Icon(Icons.stop_rounded, size: 18),
                label: const Text('Done'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Pulse extends StatefulWidget {
  const _Pulse({required this.color});

  final Color color;

  @override
  State<_Pulse> createState() => _PulseState();
}

class _PulseState extends State<_Pulse> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween<double>(begin: 0.35, end: 1).animate(_c),
    child: Container(width: 12, height: 12, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
  );
}

class _TextCard extends StatelessWidget {
  const _TextCard({required this.controller, required this.focus, required this.onPaste, required this.onChanged});

  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onPaste;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(child: Text('Your plan in words', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
            TextButton.icon(onPressed: onPaste, icon: const Icon(Iconsax.clipboard_text, size: 16), label: const Text('Paste')),
          ],
        ),
        TextField(
          controller: controller,
          focusNode: focus,
          minLines: 4,
          maxLines: 10,
          maxLength: 8000,
          onChanged: (_) => onChanged(),
          decoration: const InputDecoration(
            hintText: 'Day 1: Nilgiri toy train to Ooty, stay at Lakeview. Day 2: Doddabetta and the Botanical Garden, our own car to Coonoor in the evening...',
            hintMaxLines: 4,
          ),
        ),
      ],
    );
  }
}

class _InputRow extends StatelessWidget {
  const _InputRow({required this.input, required this.onRemove, this.length, this.onEdit});

  final TripInput input;
  final Duration? length;
  final VoidCallback onRemove;

  /// Photos: tap to crop or mark up again.
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final image = input.mime.startsWith('image/');
    final (icon, what) = switch (input.mime) {
      'application/pdf' => (Iconsax.document_text, 'PDF'),
      'text/plain' => (Iconsax.text_block, 'Text'),
      final m when m.startsWith('audio/') => (Iconsax.microphone_2, length == null ? 'Voice note' : 'Voice note, ${_mmss(length!)}'),
      _ => (Iconsax.gallery, 'Photo'),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onEdit,
          child: Row(
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: image
                  ? Image.file(File(input.path), fit: BoxFit.cover, cacheWidth: 168, errorBuilder: (_, _, _) => Icon(icon))
                  : Center(child: IconDisc(icon, size: 36)),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    input.kind == 'voice' ? 'Your plan, said aloud' : input.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    onEdit != null ? '$what · tap to crop or edit' : what,
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
            IconButton(tooltip: 'Remove', onPressed: onRemove, icon: const Icon(Iconsax.close_circle, size: 20)),
          ],
          ),
        ),
      ),
    );
  }
}

/// Reading, placing, checking: three illustrated steps, the current one moving.
class _Working extends StatelessWidget {
  const _Working({required this.step, required this.found, required this.onLater, this.detail});

  final String step;
  final int found;
  final String? detail;
  final VoidCallback onLater;

  static const _steps = [
    ('reading', Iconsax.scan, 'Reading what you shared', 'Tickets, times, PNRs, seats'),
    ('placing', Iconsax.map_1, 'Putting it on the map', 'Stations, hotels, places'),
    ('checking', Iconsax.shield_tick, 'Checking the plan', 'Tight connections, nights without a stay'),
  ];

  @override
  Widget build(BuildContext context) {
    final at = _steps.indexWhere((s) => s.$1 == step).clamp(0, _steps.length - 1);
    return ListView(
      key: const ValueKey('working'),
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        const SizedBox(height: AppSpacing.lg),
        for (final (i, s) in _steps.indexed)
          _StepRow(
            icon: s.$2,
            title: s.$3,
            line: i == at && detail != null ? detail! : s.$4,
            state: i < at ? 1 : (i == at ? 0 : -1),
            last: i == _steps.length - 1,
          ),
        if (found > 0) ...[
          const SizedBox(height: AppSpacing.lg),
          GlanceGrid([Glance(Iconsax.tick_square, 'Found', found == 1 ? '1 thing' : '$found things', wide: true)]),
        ],
        const SizedBox(height: AppSpacing.lg),
        _LeaveNote(onLater: onLater),
        const SizedBox(height: AppSpacing.md),
        Text(
          'Nothing changes in your trip until you keep it.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

/// "You can leave": the reading goes on without this screen, and a notification brings the traveller back.
class _LeaveNote extends StatelessWidget {
  const _LeaveNote({required this.onLater});

  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              IconDisc(Iconsax.notification_bing, size: 38),
              SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  'You can continue later',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          const PointLine(icon: Iconsax.timer_1, text: 'Takes up to a minute, longer for many files'),
          const PointLine(icon: Iconsax.notification, text: 'A notification tells you when it is ready'),
          const PointLine(icon: Iconsax.refresh, text: 'Come back here to pick up where it is'),
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              onPressed: onLater,
              icon: const Icon(Iconsax.arrow_left_2, size: 16),
              label: const Text('Continue later'),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.icon, required this.title, required this.line, required this.state, required this.last});

  final IconData icon;
  final String title;
  final String line;

  /// 1 done, 0 now, -1 next.
  final int state;
  final bool last;

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF0E9F6E);
    final color = state == 1 ? green : (state == 0 ? AppColors.primary : AppColors.textHint);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (state == 0) SizedBox.square(dimension: 44, child: CircularProgressIndicator(strokeWidth: 2, color: color)),
                    IconDisc(state == 1 ? Iconsax.tick_circle : icon, size: 36, color: color),
                  ],
                ),
              ),
              if (!last)
                Expanded(
                  child: Container(width: 2, margin: const EdgeInsets.symmetric(vertical: 4), color: color.withValues(alpha: 0.3)),
                ),
            ],
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: state < 0 ? AppColors.textSecondary : null),
                  ),
                  Text(line, style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Outcome extends StatelessWidget {
  const _Outcome({
    required this.icon,
    required this.color,
    required this.title,
    required this.line,
    required this.action,
    required this.onAction,
    this.onBack,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String line;
  final String action;
  final VoidCallback onAction;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => Center(
    key: ValueKey(title),
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconDisc(icon, size: 64, color: color),
          const SizedBox(height: AppSpacing.lg),
          Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: AppSpacing.sm),
          Text(line, textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
          const SizedBox(height: AppSpacing.lg),
          FilledButton(onPressed: onAction, child: Text(action)),
          if (onBack != null) TextButton(onPressed: onBack, child: const Text('Change what to read')),
        ],
      ),
    ),
  );
}
