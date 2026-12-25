// lib/features/dev/console/dev_widgets.dart
//
// What the pages of the developer section share: a page that loads, says what is wrong and asks again; states as icons;
// times and spans in words; the raw data behind a tap.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/routes.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/ui/glance.dart';
import '../../../core/ui/motion.dart';
import '../../../core/ui/presentation.dart';
import '../../../utils/app_colors.dart';
import '../../../widgets/app_feedback.dart';
import '../../../widgets/app_page.dart';
import '../../../widgets/loading_skeleton.dart';
import '../../ai/assistant/chat_v2_api.dart';
import '../../settings/settings_page.dart';
import 'dev_api.dart';

export '../../../app/theme/tokens.dart';
export '../../../core/ui/glance.dart';
export '../../../core/ui/presentation.dart';
export '../../../utils/app_colors.dart';
export '../../../widgets/app_feedback.dart';
export '../../settings/settings_page.dart';
export 'dev_api.dart';

// ---- times and spans ------------------------------------------------------------------------------------------------

/// "0.42 s", "5.8 s", "2 min 5 s", "3 h 12 min".
String seconds(num? s) {
  if (s == null) return '';
  if (s == 0) return '0 s';
  if (s < 1) return '${s.toStringAsFixed(2)} s';
  if (s < 100) return '${s.toStringAsFixed(1)} s';
  final whole = s.round(), min = whole ~/ 60;
  if (min < 60) return '$min min${whole % 60 == 0 ? '' : ' ${whole % 60} s'}';
  if (min < 48 * 60) return '${min ~/ 60} h${min % 60 == 0 ? '' : ' ${min % 60} min'}';
  return '${min ~/ 1440} days';
}

/// "just now", "12 min ago", "3 h ago", "22 Dec, 23:10".
String ago(DateTime? t) {
  if (t == null) return '';
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return DateFormat('d MMM, HH:mm').format(t);
}

/// "in 8 min", "in 3 h", "24 Dec, 02:17"; "any moment" when its time has come.
String coming(DateTime? t) {
  if (t == null) return '';
  final d = t.difference(DateTime.now());
  if (d.inSeconds <= 0) return 'any moment';
  if (d.inSeconds < 60) return 'in under a minute';
  if (d.inMinutes < 60) return 'in ${d.inMinutes} min';
  if (d.inHours < 24) return 'in ${d.inHours} h';
  return DateFormat('d MMM, HH:mm').format(t);
}

/// "today", "23 Dec", "4 Mar 2025".
String day(DateTime? t) {
  if (t == null) return '';
  final now = DateTime.now();
  return DateUtils.isSameDay(t, now) ? 'today' : DateFormat(t.year == now.year ? 'd MMM' : 'd MMM y').format(t);
}

String clock(DateTime? t) => t == null ? '' : DateFormat(DateUtils.isSameDay(t, DateTime.now()) ? 'HH:mm' : 'd MMM, HH:mm').format(t);

/// The name of a thing as people write it: "how_to_reach" is "How to reach".
String plain(String name) => name.isEmpty ? name : '${name[0].toUpperCase()}${name.substring(1).replaceAll('_', ' ')}';

/// "298 KB", "1.2 MB".
String size(num? bytes) => bytes == null ? '' : bytes < 1000000 ? '${(bytes / 1000).ceil()} KB' : '${(bytes / 1000000).toStringAsFixed(1)} MB';

String count(num? n) => n == null ? '' : NumberFormat.decimalPattern('en').format(n);

/// The short name of a model: "gemini-3-flash-preview" is "3 flash preview".
String modelName(String? m) => (m ?? '').replaceFirst(RegExp('^gemini-'), '').replaceAll('-', ' ');

// ---- colours that tell things apart (checked for colour blindness on our cards, light and dark) ------------------------

abstract final class Tones {
  static Color _of(BuildContext c, int light, int dark) => Color(Theme.of(c).brightness == Brightness.dark ? dark : light);
  static Color first(BuildContext c) => _of(c, 0xFF257DE0, 0xFF338CED);
  static Color second(BuildContext c) => _of(c, 0xFFF47230, 0xFFE76624);
  static Color third(BuildContext c) => _of(c, 0xFF00B894, 0xFF00A888);
  static Color fourth(BuildContext c) => _of(c, 0xFFF2A600, 0xFFD28E05);
}

/// The small square before a name that says which colour is which.
class Swatch extends StatelessWidget {
  const Swatch(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
  );
}

/// How a run, a part or an answer stands: always an icon, never a colour alone.
class StateMark extends StatelessWidget {
  const StateMark(this.state, {super.key, this.size = 40});

  final String? state;
  final double size;

  static (IconData, Color, String) look(String? state) => switch (state) {
    'done' => (Iconsax.tick_circle, AppColors.success, 'Went well'),
    'failed' => (Iconsax.close_circle, AppColors.error, 'Failed'),
    'lost' => (Iconsax.warning_2, AppColors.warning, 'Broke off'),
    'dropped' => (Iconsax.warning_2, AppColors.warning, 'Waited too long'),
    'running' => (Iconsax.refresh, AppColors.info, 'At it now'),
    'asked' || 'waiting' => (Iconsax.clock, AppColors.info, 'Waiting for its turn'),
    'off' => (Iconsax.pause_circle, AppColors.offlineAccent, 'Off'),
    _ => (Iconsax.minus_cirlce, AppColors.offlineAccent, 'Has not run yet'),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = look(state);
    return Semantics(label: label, child: IconDisc(icon, color: color, size: size, iconSize: size * 0.5));
  }
}

// ---- the page ---------------------------------------------------------------------------------------------------------

/// A page of the section: loads, can be pulled to load again, and says so when the server does not answer.
class DevPage extends StatefulWidget {
  const DevPage({super.key, required this.title, required this.load, required this.builder, this.always = const [], this.actions, this.busy});

  final String title;
  final Future<Json> Function() load;
  final List<Widget> Function(BuildContext context, Json data, Future<void> Function() again) builder;

  /// Stands below, also when the server says nothing.
  final List<Widget> always;
  final List<Widget> Function(Json data)? actions;

  /// While this says so the page asks again by itself, every three seconds.
  final bool Function(Json data)? busy;

  @override
  State<DevPage> createState() => _DevPageState();
}

class _DevPageState extends State<DevPage> {
  Json? _data;
  String? _error;
  Timer? _next;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _next?.cancel();
    super.dispose();
  }

  /// [quiet]: asked by the page itself, so a missing answer is not said each time.
  Future<void> _load({bool quiet = false}) async {
    _next?.cancel();
    Json? data;
    String? error;
    try {
      data = await widget.load();
    } on ChatV2Exception catch (e) {
      error = e.message;
    } catch (e) {
      debugPrint('[dev] ${widget.title}: $e');
      error = 'The server does not answer.';
    }
    if (!mounted) return;
    setState(() {
      _data = data ?? _data;
      _error = error;
    });
    if (error != null && _data != null && !quiet) AppFeedback.show(context, error, kind: FeedbackKind.warning);
    if (_data != null && (widget.busy?.call(_data!) ?? false)) _next = Timer(const Duration(seconds: 3), () => _load(quiet: true));
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return AppPage(
      title: widget.title,
      fallbackRoute: Routes.settings,
      onRefresh: _load,
      actions: data == null ? const [] : widget.actions?.call(data) ?? const [],
      bodyBuilder: (context, inset) => EntranceScope(
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: inset + const EdgeInsets.only(top: AppSpacing.sm),
          children: data != null
              ? staggered([...widget.builder(context, data, _load), ...widget.always])
              : _error != null
              ? [DevNote(Iconsax.cloud_cross, 'Nothing came back', _error!, action: 'Try again', onTap: _load), ...widget.always]
              : const [_Waiting()],
        ),
      ),
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => LoadingSkeleton(
    child: SettingsGroup(
      title: 'Loading',
      children: [
        for (var i = 0; i < 6; i++)
          const ListTile(leading: SettingsIcon(Iconsax.clock), title: Text('A row of the page'), subtitle: Text('What it says about itself')),
      ],
    ),
  );
}

/// One thing said in the middle of an empty page.
class DevNote extends StatelessWidget {
  const DevNote(this.icon, this.title, this.text, {super.key, this.action, this.onTap, this.color});

  final IconData icon;
  final String title, text;
  final String? action;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxxl, horizontal: AppSpacing.lg),
    child: Column(
      children: [
        IconDisc(icon, size: 64, color: color),
        const SizedBox(height: AppSpacing.lg),
        Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: AppSpacing.xs),
        Text(text, textAlign: TextAlign.center, style: TextStyle(color: AppColors.textSecondary, height: 1.4)),
        if (action != null) ...[
          const SizedBox(height: AppSpacing.lg),
          FilledButton.tonal(onPressed: onTap, child: Text(action!)),
        ],
      ],
    ),
  );
}

/// A card like those of [SettingsGroup] for what is not a list of rows.
class DevCard extends StatelessWidget {
  const DevCard({super.key, required this.child, this.padding = const EdgeInsets.all(AppSpacing.lg), this.gap = AppSpacing.xl});

  final Widget child;
  final EdgeInsets padding;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      margin: EdgeInsets.only(bottom: gap),
      padding: padding,
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: AppRadii.lgAll,
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: child,
    );
  }
}

/// One row that leads on.
class DevRow extends StatelessWidget {
  const DevRow({super.key, required this.icon, required this.title, this.subtitle, this.onTap, this.color, this.leading, this.trailing, this.lines = 2, this.flush = false});

  final IconData? icon;
  final Widget? leading, trailing;
  final String title;
  final String? subtitle;
  final Color? color;
  final VoidCallback? onTap;
  final int lines;

  /// Without its own space left and right, for a card that has some.
  final bool flush;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: flush ? EdgeInsets.zero : null,
    leading: leading ?? (icon == null ? null : SettingsIcon(icon!, color: color)),
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: subtitle == null ? null : Text(subtitle!, maxLines: lines, overflow: TextOverflow.ellipsis),
    trailing: trailing ?? (onTap == null ? null : const Icon(Iconsax.arrow_right_3, size: 18)),
    onTap: onTap,
  );
}

/// A row that does something, and says so from the tap until it is done. [busy]: the server is at it.
class DoRow extends StatefulWidget {
  const DoRow({super.key, required this.icon, required this.title, required this.subtitle, required this.run, this.busy = false, this.color});

  final IconData icon;
  final String title, subtitle;
  final Future<void> Function() run;
  final bool busy;
  final Color? color;

  @override
  State<DoRow> createState() => _DoRowState();
}

class _DoRowState extends State<DoRow> {
  bool _asking = false;

  @override
  Widget build(BuildContext context) {
    final busy = widget.busy || _asking;
    return DevRow(
      icon: widget.icon,
      color: widget.color,
      title: widget.title,
      subtitle: widget.subtitle,
      trailing: busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4)) : const SizedBox.shrink(),
      onTap: busy
          ? null
          : () async {
              setState(() => _asking = true);
              try {
                await widget.run();
              } finally {
                if (mounted) setState(() => _asking = false);
              }
            },
    );
  }
}

/// A switch that flips under the finger, and back when the server did not take it. [sure] may ask first.
class SwitchRow extends StatefulWidget {
  const SwitchRow({super.key, required this.icon, required this.title, required this.subtitle, required this.value, required this.change, this.sure});

  final IconData icon;
  final String title, subtitle;
  final bool value;
  final Future<void> Function(bool on) change;
  final Future<bool> Function(bool on)? sure;

  @override
  State<SwitchRow> createState() => _SwitchRowState();
}

class _SwitchRowState extends State<SwitchRow> {
  bool? _wanted;

  Future<void> _flip(bool on) async {
    if (widget.sure != null && !await widget.sure!(on)) return;
    if (!mounted) return;
    HapticFeedback.selectionClick();
    setState(() => _wanted = on);
    try {
      await widget.change(on);
    } finally {
      if (mounted) setState(() => _wanted = null);
    }
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    secondary: SettingsIcon(widget.icon),
    title: Text(widget.title),
    subtitle: Text(widget.subtitle),
    value: _wanted ?? widget.value,
    onChanged: _wanted == null ? _flip : null,
  );
}

/// A group whose first rows show, and the others on a tap.
class LongGroup extends StatefulWidget {
  const LongGroup({super.key, required this.title, required this.children, this.first = 6});

  final String title;
  final List<Widget> children;
  final int first;

  @override
  State<LongGroup> createState() => _LongGroupState();
}

class _LongGroupState extends State<LongGroup> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final all = widget.children, short = !_open && all.length > widget.first + 1;
    return SettingsGroup(
      title: widget.title,
      children: [
        ...short ? all.take(widget.first) : all,
        if (short)
          ListTile(
            title: Text('Show all ${all.length}', style: TextStyle(fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.primary)),
            trailing: const Icon(Iconsax.arrow_down_1, size: 18),
            onTap: () => setState(() => _open = true),
          ),
      ],
    );
  }
}

// ---- raw data -----------------------------------------------------------------------------------------------------------

Future<void> copyRaw(BuildContext context, Object? data, {String what = 'Copied'}) async {
  await Clipboard.setData(ClipboardData(text: data is String ? data : jsonEncode(data)));
  if (context.mounted) AppFeedback.show(context, what, kind: FeedbackKind.success);
}

/// Everything about one thing, as the server keeps it.
Future<void> showRaw(BuildContext context, String title, Object? data) => showQuickCard<void>(
  context,
  builder: (context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800))),
          IconButton(tooltip: 'Copy', icon: const Icon(Iconsax.copy, size: 20), onPressed: () => copyRaw(context, data)),
        ],
      ),
      const SizedBox(height: AppSpacing.sm),
      SelectableText(
        data is String ? data : const JsonEncoder.withIndent('  ').convert(data),
        style: TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.45, color: AppColors.textPrimary),
      ),
    ],
  ),
);

/// A name, how much is used, and the same as a bar.
class Used extends StatelessWidget {
  const Used({super.key, required this.title, required this.figure, required this.share, this.note, this.onTap});

  final String title, figure;
  final double share;
  final String? note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge)),
              const SizedBox(width: AppSpacing.sm),
              Text(figure, style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Meter(share),
          if (note != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(Iconsax.pause_circle, size: 14, color: AppColors.warning),
                const SizedBox(width: 6),
                Expanded(child: Text(note!, style: TextStyle(fontSize: 12, color: AppColors.textSecondary))),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}

/// How much of the whole, as a bar: the rest of the track is a paler step of the same colour. Its number stands beside it.
class Meter extends StatelessWidget {
  const Meter(this.share, {super.key});

  final double share;

  @override
  Widget build(BuildContext context) {
    final color = Tones.first(context);
    return ExcludeSemantics(
      child: LinearProgressIndicator(
        value: share.clamp(0, 1).toDouble(),
        minHeight: 6,
        color: color,
        backgroundColor: color.withValues(alpha: 0.18),
        borderRadius: AppRadii.pillAll,
      ),
    );
  }
}
