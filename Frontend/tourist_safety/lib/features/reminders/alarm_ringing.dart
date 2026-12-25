// lib/features/reminders/alarm_ringing.dart
//
// The alarm of a place reminder while Saarthi is open: what it is about and one big "Done".
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import 'place_reminders.dart';

/// Stays until the ringing stops: here, or by "Done" in the notification.
Future<void> showAlarm(BuildContext context, Ringing alarm) {
  HapticFeedback.mediumImpact();
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _AlarmDialog(alarm: alarm),
  );
}

class _AlarmDialog extends StatefulWidget {
  const _AlarmDialog({required this.alarm});

  final Ringing alarm;

  @override
  State<_AlarmDialog> createState() => _AlarmDialogState();
}

class _AlarmDialogState extends State<_AlarmDialog> {
  final _state = PlaceReminders.instance.state;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _state.addListener(_look);
  }

  @override
  void dispose() {
    _state.removeListener(_look);
    super.dispose();
  }

  void _look() {
    if (_state.value.ringing.any((r) => r.id == widget.alarm.id)) return;
    _close();
  }

  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  Future<void> _done() async {
    HapticFeedback.lightImpact();
    try {
      await PlaceReminders.instance.done(widget.alarm.id);
    } catch (e) {
      debugPrint('[reminders] done: $e');
    }
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme, a = widget.alarm;
    final note = a.text.isNotEmpty ? a.text : a.title;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_done());
      },
      child: AlertDialog(
        scrollable: true,
        icon: Icon(Icons.alarm_on_rounded, size: 44, color: scheme.primary),
        title: Text(note, textAlign: TextAlign.center),
        content: a.title == note
            ? null
            : Text(a.title, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant)),
        actions: [
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), textStyle: theme.textTheme.titleMedium),
              onPressed: () => unawaited(_done()),
              child: const Text('Done'),
            ),
          ),
        ],
        actionsPadding: const EdgeInsets.fromLTRB(AppSpacing.xl, 0, AppSpacing.xl, AppSpacing.xl),
      ),
    );
  }
}
