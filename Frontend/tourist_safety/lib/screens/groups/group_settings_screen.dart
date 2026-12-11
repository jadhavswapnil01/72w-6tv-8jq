// lib/screens/groups/group_settings_screen.dart
//
// FULL REPLACEMENT (C-GRP 4). Same class name and constructor shape as before, so every caller
// keeps working: Navigator.push<bool>(... GroupSettingsScreen(group: g)) -> true when saved.
//
// What changed:
//  * Drawn like the rest of the app (SaarthiTopBar, theme tokens, light/dark from the theme).
//  * Description is editable. The old screen rebuilt `settings` from three keys and so
//    dropped the description the Create screen had stored; settings are now merged into the
//    existing map, so unknown keys survive.
//  * A visible "Save changes" button (enabled only when something changed), a discard prompt,
//    and saves go through GroupRepository: applied on the phone at once, retried if offline.

import 'package:material_ui/material_ui.dart';
import 'package:iconsax/iconsax.dart';
import 'package:tourist_safety/app/shell/saarthi_top_bar.dart';
import 'package:tourist_safety/app/theme/tokens.dart';
import 'package:tourist_safety/features/groups/group_repository.dart';
import 'package:tourist_safety/models/group_model.dart';

class GroupSettingsScreen extends StatefulWidget {
  const GroupSettingsScreen({super.key, required this.group});

  final GroupModel group;

  @override
  State<GroupSettingsScreen> createState() => _GroupSettingsScreenState();
}

class _GroupSettingsScreenState extends State<GroupSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _about;
  late double _meters;
  late bool _autoShare;
  late bool _location;
  int? _expiresAt;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final g = widget.group;
    _name = TextEditingController(text: g.name)..addListener(_touch);
    _about = TextEditingController(text: g.description)..addListener(_touch);
    final v = (g.proximityAlertMeters / 50).round() * 50;
    _meters = (v < 50 ? 50 : (v > 500 ? 500 : v)).toDouble();
    _autoShare = g.autoShareSOS;
    _location = g.locationSharingEnabled;
    _expiresAt = g.expiresAt;
  }

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  void _touch() {
    if (mounted) setState(() {});
  }

  bool get _dirty {
    final g = widget.group;
    return _name.text.trim() != g.name ||
        _about.text.trim() != g.description ||
        _meters.round() != g.proximityAlertMeters ||
        _autoShare != g.autoShareSOS ||
        _location != g.locationSharingEnabled ||
        _expiresAt != g.expiresAt;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    setState(() => _saving = true);
    final g = widget.group;
    final expiryChanged = _expiresAt != g.expiresAt;
    final settings = <String, dynamic>{
      ...g.settings, // keep keys this screen does not know about
      'proximity_alert_meters': _meters.round(),
      'auto_share_sos': _autoShare,
      'location_sharing_enabled': _location,
      'description': _about.text.trim(),
    };
    try {
      final r = await GroupRepository.instance.updateGroup(
        g,
        name: _name.text.trim(),
        settings: settings,
        expiresAt: expiryChanged ? _expiresAt : null,
        clearExpiry: expiryChanged && _expiresAt == null,
      );
      if (!mounted) return;
      if (r.error != null) {
        setState(() => _saving = false);
        _say('Could not save: ${r.error}', error: true);
        return;
      }
      _say(r.synced ? 'Group settings saved' : 'Saved on this phone. It will sync when you are back online.');
      Navigator.of(context).pop(true);
    } catch (e) {
      debugPrint('[group settings] save failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      _say('Could not save the settings. Try again.', error: true);
    }
  }

  String _expiryLabel(int? ms) {
    if (ms == null) return 'No expiry';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return 'Ends ${d.year}-$mm-$dd';
  }

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final choice = await showModalBottomSheet<int?>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('No expiry'),
              onTap: () => Navigator.pop(context, -1),
            ),
            ListTile(
              title: const Text('In 24 hours'),
              onTap: () => Navigator.pop(context, now.add(const Duration(days: 1)).millisecondsSinceEpoch),
            ),
            ListTile(
              title: const Text('In 3 days'),
              onTap: () => Navigator.pop(context, now.add(const Duration(days: 3)).millisecondsSinceEpoch),
            ),
            ListTile(
              title: const Text('In 7 days'),
              onTap: () => Navigator.pop(context, now.add(const Duration(days: 7)).millisecondsSinceEpoch),
            ),
            ListTile(
              title: const Text('Pick a date…'),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _expiresAt != null
                      ? DateTime.fromMillisecondsSinceEpoch(_expiresAt!)
                      : now.add(const Duration(days: 7)),
                  firstDate: now,
                  lastDate: now.add(const Duration(days: 365)),
                );
                if (!context.mounted) return;
                if (picked == null) {
                  Navigator.pop(context);
                  return;
                }
                final endOfDay = DateTime(picked.year, picked.month, picked.day, 23, 59, 59);
                Navigator.pop(context, endOfDay.millisecondsSinceEpoch);
              },
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    setState(() => _expiresAt = choice == -1 ? null : choice);
  }

  Future<bool> _confirmDiscard() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('You have changes that are not saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Discard')),
        ],
      ),
    );
    return leave ?? false;
  }

  void _say(String message, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, style: error ? TextStyle(color: scheme.onErrorContainer) : null),
          backgroundColor: error ? scheme.errorContainer : null,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: error ? 4 : 2),
        ),
      );
  }

  Widget _panel(List<Widget> children) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final light = theme.brightness == Brightness.light;
    return Material(
      color: light ? scheme.surface : scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.lgAll,
        side: BorderSide(color: light ? scheme.outline : scheme.outlineVariant.withValues(alpha: 0.45)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }

  Widget _heading(String text) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.xs, AppSpacing.xl, AppSpacing.xs, AppSpacing.sm),
      child: Text(text, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final padding = MediaQuery.paddingOf(context);
    final top = padding.top + AppBars.gap + AppBars.topHeight + AppSpacing.xl;

    return PopScope(
      canPop: !_dirty || _saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmDiscard() && mounted) Navigator.of(context).pop(false);
      },
      child: Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: Stack(
          children: [
            Positioned.fill(
              child: Form(
                key: _formKey,
                child: ListView(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(AppSpacing.lg, top, AppSpacing.lg, padding.bottom + 110),
                  children: [
                    _heading('Details'),
                    TextFormField(
                      controller: _name,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: 'Group name',
                        prefixIcon: const Icon(Iconsax.edit),
                        border: OutlineInputBorder(borderRadius: AppRadii.mdAll),
                      ),
                      validator: (v) {
                        final t = v?.trim() ?? '';
                        if (t.isEmpty) return 'Group name is required';
                        if (t.length < 2) return 'Group name must be at least 2 characters';
                        if (t.length > 50) return 'Group name must be less than 50 characters';
                        return null;
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    TextFormField(
                      controller: _about,
                      maxLines: 3,
                      maxLength: 200,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: 'Description (optional)',
                        alignLabelWithHint: true,
                        prefixIcon: const Icon(Iconsax.document_text),
                        border: OutlineInputBorder(borderRadius: AppRadii.mdAll),
                      ),
                    ),
                    _heading('Safety'),
                    _panel([
                      SwitchListTile(
                        value: _autoShare,
                        onChanged: _saving ? null : (v) => setState(() => _autoShare = v),
                        title: const Text('Every SOS reaches the group'),
                        subtitle: const Text('Members are alerted whenever anyone sends an SOS'),
                      ),
                      const Divider(height: 1),
                      SwitchListTile(
                        value: _location,
                        onChanged: _saving ? null : (v) => setState(() => _location = v),
                        title: const Text('Location sharing'),
                        subtitle: const Text('Let members share their live location here'),
                      ),
                      const Divider(height: 1),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Alert when apart by ${_meters.round()} m', style: theme.textTheme.bodyLarge),
                            Slider(
                              value: _meters,
                              min: 50,
                              max: 500,
                              divisions: 9,
                              label: '${_meters.round()} m',
                              onChanged: _saving ? null : (v) => setState(() => _meters = v),
                            ),
                            Text(
                              'Members are told when someone is further away than this.',
                              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        title: const Text('Group expiry'),
                        subtitle: Text(_expiryLabel(_expiresAt)),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _saving ? null : _pickExpiry,
                      ),
                    ]),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SaarthiTopBar(
                title: 'Group settings',
                leading: IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, padding.bottom + AppSpacing.md),
                decoration: BoxDecoration(
                  color: theme.scaffoldBackgroundColor,
                  border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5))),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _dirty && !_saving ? _save : null,
                    child: _saving
                        ? SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary),
                          )
                        : const Text('Save changes'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}