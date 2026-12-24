// lib/features/trips/settle_sheet.dart
//
// One payment between two people. Payment apps no longer let somebody ask a friend for money, and they refuse many links to private
// accounts; so who gets money shows a code with the amount, and who owes it opens their payment app with the UPI ID copied. Only a tap
// here says that it was paid.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme/tokens.dart';
import '../../core/pay_apps.dart';
import '../../core/ui/motion.dart';
import '../../services/database_service.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_qr_code.dart';
import 'money.dart';
import 'trip_money.dart';

/// Pops true when it was paid.
class SettleSheet extends StatefulWidget {
  const SettleSheet({super.key, required this.trip, required this.title, required this.settle, this.apps, this.mine});

  final String trip, title;
  final Settle settle;

  /// Instead of what is on this phone (drawings).
  final List<PayApp>? apps;
  final String? mine;

  @override
  State<SettleSheet> createState() => _SettleSheetState();
}

class _SettleSheetState extends State<SettleSheet> {
  /// The traveller's own UPI ID: on this phone only, gone with the sign-out.
  static const _mineKey = 'user.upi';

  final _upi = TextEditingController();
  late List<PayApp> _apps = widget.apps ?? const [];
  late String? _mine = widget.mine;
  bool _edit = false, _wrong = false;
  String? _said;

  /// The traveller's own name, for the code.
  String _name = 'Saarthi traveller';

  Settle get _s => widget.settle;
  bool get _iPay => _s.from == me;
  bool get _iGet => _s.to == me;
  Purse get _purse => TripMoney.instance.of(widget.trip);
  String? get _theirs => _purse.people.where((p) => p.id == _s.to).firstOrNull?.upi;
  String? get _known => _iGet ? _mine : _theirs;
  String get _amount => rupees(_s.paise);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _upi.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_iGet && widget.mine == null) {
      final mine = (await SharedPreferences.getInstance()).getString(_mineKey),
          name = (await DatabaseService().getUserProfile())?.fullName?.trim() ?? '';
      if (!mounted) return;
      setState(() {
        _mine = mine;
        if (name.isNotEmpty) _name = name;
      });
    }
    if (_iPay && widget.apps == null) {
      final apps = await PayApps.all();
      if (mounted) setState(() => _apps = apps);
    }
  }

  Future<void> _keepUpi() async {
    final id = _upi.text.trim();
    if (!PayApps.isUpi(id)) return setState(() => _wrong = true);
    if (_iGet) {
      await (await SharedPreferences.getInstance()).setString(_mineKey, id);
      _mine = id;
    } else {
      await TripMoney.instance.people(widget.trip, [for (final p in _purse.people) p.id == _s.to ? p.payAt(id) : p]);
    }
    if (mounted) setState(() => _edit = _wrong = false);
  }

  Future<void> _copy(String text, String what) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) setState(() => _said = '$what copied');
  }

  Future<void> _open(PayApp app) async {
    final upi = _theirs;
    await Clipboard.setData(ClipboardData(text: upi ?? (_s.paise / 100).toStringAsFixed(2)));
    if (!mounted) return;
    setState(() => _said = '${upi == null ? 'The amount is' : 'The UPI ID is'} copied. Pay $_amount in ${app.label}, then tap "I have paid"');
    if (!await PayApps.open(app) && mounted) setState(() => _said = '${app.label} did not open');
  }

  Future<void> _ask() async {
    final upi = _mine;
    await SharePlus.instance.share(ShareParams(text: '${widget.title}: your share is $_amount.${upi == null ? '' : ' UPI: $upi'}'));
  }

  Widget _field(String whose) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.md),
    child: TextField(
      controller: _upi,
      autocorrect: false,
      keyboardType: TextInputType.emailAddress,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => unawaited(_keepUpi()),
      onChanged: (_) => _wrong ? setState(() => _wrong = false) : null,
      decoration: InputDecoration(
        labelText: '$whose UPI ID',
        hintText: 'name@bank',
        errorText: _wrong ? 'It looks like name@bank' : null,
        suffixIcon: IconButton(tooltip: 'Keep', onPressed: () => unawaited(_keepUpi()), icon: const Icon(Icons.check_rounded)),
      ),
    ),
  );

  /// The UPI ID in a line: tap to copy, or to correct it.
  Widget _idLine(String upi) => Row(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Flexible(
        child: TextButton.icon(
          onPressed: () => unawaited(_copy(upi, 'UPI ID')),
          icon: const Icon(Iconsax.copy, size: 16),
          label: Text(upi, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
      IconButton(
        tooltip: 'Correct it',
        visualDensity: VisualDensity.compact,
        onPressed: () => setState(() {
          _upi.text = upi;
          _edit = true;
        }),
        icon: Icon(Iconsax.edit_2, size: 16, color: AppColors.textSecondary),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final p = _purse, from = p.nameOf(_s.from), to = p.nameOf(_s.to), known = _known, still = MediaQuery.disableAnimationsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _iPay ? 'You pay $to' : '$from pays ${_iGet ? 'you' : to}',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
        ),
        Text(
          _amount,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 38, height: 1.25, fontWeight: FontWeight.w800, letterSpacing: -0.5, color: AppColors.textPrimary),
        ),
        if (_iGet) ...[
          if (known != null && !_edit) ...[
            const SizedBox(height: AppSpacing.md),
            Center(
              child: ClipRRect(
                borderRadius: AppRadii.mdAll,
                child: ColoredBox(
                  color: Colors.white,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: AppQrCode(
                      PayApps.code(upi: known, name: _name, paise: _s.paise, note: widget.title),
                      size: 190,
                      semanticsLabel: 'Code to pay $_amount to you',
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '$from scans this with any payment app',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
            _idLine(known),
          ] else
            _field('Your'),
        ],
        if (_iPay) ...[
          if (known != null && !_edit) _idLine(known) else _field(to.endsWith('s') ? "$to'" : "$to's"),
          if (_apps.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.lg),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppSpacing.md,
              runSpacing: AppSpacing.md,
              children: [
                for (final (i, a) in _apps.take(8).indexed)
                  Entrance(
                    order: i,
                    child: PressScale(
                      child: InkWell(
                        borderRadius: AppRadii.mdAll,
                        onTap: () => unawaited(_open(a)),
                        child: SizedBox(
                          width: 72,
                          child: Column(
                            children: [
                              ClipRRect(
                                borderRadius: AppRadii.mdAll,
                                child: SizedBox.square(
                                  dimension: 46,
                                  child: a.icon == null
                                      ? ColoredBox(
                                          color: AppColors.surfaceVariant,
                                          child: Icon(Iconsax.wallet_1, color: AppColors.textSecondary),
                                        )
                                      : Image.memory(a.icon!, gaplessPlayback: true),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                a.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 11.5, color: AppColors.textPrimary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
        AnimatedSize(
          duration: still ? Duration.zero : AppMotion.medium,
          curve: AppMotion.enter,
          child: _said == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.md),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _said!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, height: 1.35, fontWeight: FontWeight.w600, color: AppColors.primary),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(Icons.check_rounded, size: 18),
          label: Text(_iPay ? 'I have paid' : '$from has paid'),
        ),
        if (_iGet)
          TextButton.icon(onPressed: () => unawaited(_ask()), icon: const Icon(Icons.share_rounded, size: 17), label: Text('Send $from a message')),
      ],
    );
  }
}
