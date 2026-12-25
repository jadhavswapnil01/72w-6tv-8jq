import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;

import '../../../../app/theme/tokens.dart';
import '../../transport/chat_transport_selector.dart';
import '../../voice/voice_recorder.dart';
import 'voice_bubble.dart' show voiceClock;

/// The message field, send and voice recording.
class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.focus,
    required this.hint,
    required this.route,
    required this.onSend,
    required this.onVoice,
    this.recorder,
    this.onAskSaarthi,
    this.onLiveLocation,
    this.sharingLive = false,
    this.canAttachPhoto,
    this.onAttachPhoto,
    this.photos = const [],
    this.onRemovePhoto,
    this.onEditPhoto,
  });

  /// Whether a photo may go with the message now (asked as the text changes): Saarthi answers on this phone
  /// with a model that can see. The photo stays on the phone; only the question and the answer are sent.
  final bool Function()? canAttachPhoto;
  final VoidCallback? onAttachPhoto;
  final List<Uint8List> photos;
  final ValueChanged<int>? onRemovePhoto;

  /// Tap a photo: open it in the editor again.
  final ValueChanged<int>? onEditPhoto;

  /// The location button at the end of an empty field (group chats): share live location with the group.
  final VoidCallback? onLiveLocation;

  /// Already sharing with this group: the button shows it, and opens the map instead.
  final bool sharingLive;

  /// The Saarthi button at the start of the field: starts a question to Saarthi.
  final VoidCallback? onAskSaarthi;

  final TextEditingController controller;
  final FocusNode focus;
  final String hint;

  /// How a note recorded now will travel (decides its format and length limit).
  final ChatRoute Function() route;
  final VoidCallback onSend;
  final ValueChanged<VoiceClip> onVoice;

  /// Made on first use (tests leave it out and never record).
  final VoiceRecorder Function()? recorder;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  VoiceRecorder? _recorder;
  bool _recording = false;
  Timer? _tick;
  double _level = 0;
  StreamSubscription<double>? _levels;

  bool get _hasText => widget.controller.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    widget.focus.addListener(_changed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    widget.focus.removeListener(_changed);
    _tick?.cancel();
    unawaited(_levels?.cancel());
    unawaited(_recorder?.dispose());
    super.dispose();
  }

  void _changed() => setState(() {});

  Future<void> _record() async {
    final recorder = _recorder ??= (widget.recorder ?? VoiceRecorder.new)();
    final mic = await recorder.access();
    if (mic != MicAccess.granted) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        mic == MicAccess.blocked
            ? SnackBar(
                persist: MediaQuery.accessibleNavigationOf(context),
                content: const Text(
                  'Allow the microphone in Settings to send voice messages.',
                ),
                action: SnackBarAction(
                  label: 'Open settings',
                  onPressed: () => unawaited(openAppSettings()),
                ),
              )
            : const SnackBar(
                content: Text('Voice messages need the microphone.'),
              ),
      );
      return;
    }
    HapticFeedback.mediumImpact();
    widget.focus.unfocus();
    try {
      await recorder.start(widget.route());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not start recording.')),
      );
      return;
    }
    if (!mounted) return;
    setState(() => _recording = true);
    _levels = recorder.levels.listen((v) => setState(() => _level = v));
    _tick = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => setState(() {}),
    );
    unawaited(
      recorder.autoStopped.then((clip) {
        if (clip != null && mounted && _recording) _finish(clip);
      }),
    );
  }

  Future<void> _stop({required bool send}) async {
    final recorder = _recorder;
    if (recorder == null || !_recording) return;
    if (send) {
      final clip = await recorder.stop();
      if (clip != null) {
        _finish(clip);
      } else {
        _end();
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content: Text('Too short. Hold on a little longer.'),
            ),
          );
        }
      }
    } else {
      await recorder.cancel();
      _end();
    }
  }

  void _finish(VoiceClip clip) {
    _end();
    HapticFeedback.selectionClick();
    widget.onVoice(clip);
  }

  void _end() {
    _tick?.cancel();
    unawaited(_levels?.cancel());
    _levels = null;
    if (mounted) setState(() => _recording = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedSwitcher(
      duration: AppMotion.short,
      child: _recording ? _recordingBar(context) : _inputBar(context, scheme),
    );
  }

  Widget _inputBar(BuildContext context, ColorScheme scheme) {
    final focused = widget.focus.hasFocus;
    final photosAllowed = widget.canAttachPhoto?.call() ?? false;
    final photos = photosAllowed ? widget.photos : const <Uint8List>[];
    final row = _inputRow(context, scheme, focused, photosAllowed);
    if (photos.isEmpty) return row;
    return Column(
      key: const ValueKey('input'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _PhotoStrip(photos: photos, onRemove: widget.onRemovePhoto, onEdit: widget.onEditPhoto),
        const SizedBox(height: AppSpacing.xs),
        row,
      ],
    );
  }

  Widget _inputRow(BuildContext context, ColorScheme scheme, bool focused, bool photosAllowed) {
    return Row(
      key: const ValueKey('input'),
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: AnimatedContainer(
            duration: AppMotion.short,
            decoration: BoxDecoration(
              // White on the light chat background (the raised grey there is the background's own).
              color: scheme.brightness == Brightness.light
                  ? scheme.surface
                  : scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(26),
              border: Border.all(
                color: focused
                    ? scheme.primary.withValues(alpha: 0.55)
                    : scheme.outlineVariant.withValues(alpha: 0.5),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (widget.onAskSaarthi != null)
                  Padding(
                    padding: const EdgeInsets.only(
                      left: AppSpacing.xxs,
                      bottom: 2,
                    ),
                    child: IconButton(
                      tooltip: 'Ask Saarthi',
                      onPressed: widget.onAskSaarthi,
                      icon: Icon(
                        Iconsax.magic_star,
                        size: 22,
                        color: scheme.tertiary,
                      ),
                    ),
                  )
                else
                  const SizedBox(width: AppSpacing.lg),
                Expanded(
                  child: TextField(
                    controller: widget.controller,
                    focusNode: widget.focus,
                    minLines: 1,
                    maxLines: 6,
                    textCapitalization: TextCapitalization.sentences,
                    keyboardType: TextInputType.multiline,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontSize: 15.5,
                      height: 1.35,
                    ),
                    decoration: InputDecoration(
                      hintText: widget.hint,
                      // The pill around the field is its outline (the theme's would draw a second one).
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.fromLTRB(
                        0,
                        14,
                        (widget.onLiveLocation != null && !_hasText) || photosAllowed ? 0 : AppSpacing.lg,
                        14,
                      ),
                    ),
                  ),
                ),
                if (photosAllowed && widget.onAttachPhoto != null && widget.photos.length < 3)
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.xxs, bottom: 2),
                    child: IconButton(
                      tooltip: 'Add a photo for Saarthi',
                      onPressed: widget.onAttachPhoto,
                      icon: Icon(Iconsax.gallery_add, size: 22, color: scheme.tertiary),
                    ),
                  ),
                if (widget.onLiveLocation != null && !_hasText)
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.xxs, bottom: 2),
                    child: IconButton(
                      tooltip: widget.sharingLive ? 'Sharing live location: open the map' : 'Share live location',
                      onPressed: widget.onLiveLocation,
                      icon: Icon(
                        widget.sharingLive ? Iconsax.location_tick : Iconsax.location,
                        size: 22,
                        color: widget.sharingLive ? scheme.primary : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        // One round action: the microphone, turning into send once there is text.
        SizedBox(
          width: 52,
          height: 52,
          child: AnimatedSwitcher(
            duration: AppMotion.short,
            transitionBuilder: (child, a) => ScaleTransition(
              scale: a,
              child: RotationTransition(
                turns: Tween(begin: -0.1, end: 0.0).animate(a),
                child: child,
              ),
            ),
            child: _hasText
                ? IconButton.filled(
                    key: const ValueKey('send'),
                    tooltip: 'Send',
                    onPressed: widget.onSend,
                    iconSize: 22,
                    style: IconButton.styleFrom(fixedSize: const Size(52, 52)),
                    icon: const Icon(Iconsax.send_1),
                  )
                : IconButton.filled(
                    key: const ValueKey('mic'),
                    tooltip: 'Record a voice message',
                    onPressed: _record,
                    iconSize: 22,
                    style: IconButton.styleFrom(fixedSize: const Size(52, 52)),
                    icon: const Icon(Iconsax.microphone_2),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _recordingBar(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final recorder = _recorder!;
    final elapsed = recorder.elapsed;
    final max = recorder.maxLength;
    return Row(
      key: const ValueKey('recording'),
      children: [
        IconButton(
          tooltip: 'Discard',
          onPressed: () => _stop(send: false),
          icon: Icon(Icons.delete_outline_rounded, color: scheme.error),
        ),
        Expanded(
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            decoration: BoxDecoration(
              color: scheme.brightness == Brightness.light
                  ? scheme.surface
                  : scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppRadii.xl),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 100),
                  width: 10 + 8 * _level,
                  height: 10 + 8 * _level,
                  decoration: BoxDecoration(
                    color: scheme.error,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Semantics(
                  liveRegion: true,
                  label: 'Recording',
                  child: Text(
                    '${voiceClock(elapsed)} / ${voiceClock(max)}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: ClipRRect(
                    borderRadius: AppRadii.pillAll,
                    child: LinearProgressIndicator(
                      value: max.inMilliseconds == 0
                          ? 0
                          : (elapsed.inMilliseconds / max.inMilliseconds).clamp(
                              0,
                              1,
                            ),
                      minHeight: 4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        IconButton.filled(
          tooltip: 'Send voice message',
          onPressed: () => _stop(send: true),
          icon: const Icon(Icons.send_rounded),
        ),
      ],
    );
  }
}

/// The photos going to Saarthi with this message: small, each with a remove button, and a line saying where they go.
class _PhotoStrip extends StatelessWidget {
  const _PhotoStrip({required this.photos, this.onRemove, this.onEdit});

  final List<Uint8List> photos;
  final ValueChanged<int>? onRemove;
  final ValueChanged<int>? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: AppSpacing.sm),
      child: Row(
        children: [
          for (var i = 0; i < photos.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  GestureDetector(
                    onTap: onEdit == null ? null : () => onEdit!(i),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      child: Image.memory(photos[i], width: 56, height: 56, fit: BoxFit.cover, cacheWidth: 168),
                    ),
                  ),
                  Positioned(
                    top: -6,
                    right: -6,
                    child: Material(
                      color: scheme.inverseSurface,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onRemove == null ? null : () => onRemove!(i),
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Icon(Icons.close_rounded, size: 14, color: scheme.onInverseSurface),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: Text(
              'Only Saarthi on this phone sees ${photos.length == 1 ? 'this photo' : 'these photos'}',
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
