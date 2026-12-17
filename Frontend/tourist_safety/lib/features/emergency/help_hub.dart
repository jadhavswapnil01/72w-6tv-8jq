// Help: one place for when something goes wrong on a trip. The number to call first, the helplines as tiles,
// the nearest hospital, police station and pharmacy from the city guide kept on the phone (works offline),
// and what to do when a passport, a phone or a wallet is lost, after a scam, an injury, harassment or an accident:
// a few illustrated steps each, with the buttons that do them.
//
// The steps were checked against the official sources (December 2026): e-FRRO (indianfrro.gov.in) for a
// foreigner's exit permit, Passport Seva for an Indian reissue (Annexure F), Sanchar Saathi / CEIR for blocking a
// lost phone (police complaint number and IMEI), 1930 for cyber and UPI fraud (money can be frozen when reported
// fast), 1915 the National Consumer Helpline, 181 the Women Helpline, 1363 the Ministry of Tourism helpline,
// 1033 the NHAI highway helpline.
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saarthi_core/saarthi_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/routes.dart';
import '../../app/theme/tokens.dart';
import '../../core/ui/glance.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_page.dart';
import '../ai/assistant/assistant_tool_data.dart' show HelpPlace, helpNear;
import '../ai/assistant/city_context.dart';
import '../guide/city_pack.dart';
import '../medical/medical_id_screen.dart';
import 'emergency_numbers.dart';

/// A helpline as a tile: what it is for, the number, an icon.
@immutable
class HelpLine {
  const HelpLine(this.label, this.number, this.icon, {this.color});

  final String label;
  final String number;
  final IconData icon;
  final Color? color;
}

/// India's lines a traveller may need, most urgent first.
const indiaLines = [
  HelpLine('Police', '100', Iconsax.shield_security),
  HelpLine('Ambulance', '108', Iconsax.hospital),
  HelpLine('Women helpline', '181', Iconsax.woman),
  HelpLine('Tourist helpline', '1363', Iconsax.global),
  HelpLine('Cyber and UPI fraud', '1930', Iconsax.money_remove),
  HelpLine('Fire', '101', Iconsax.danger),
  HelpLine('Child helpline', '1098', Iconsax.happyemoji),
  HelpLine('Highway help', '1033', Iconsax.routing),
  HelpLine('Consumer helpline', '1915', Iconsax.receipt_item),
];

/// One step of a guide: an icon, a few words, and one line more.
typedef HelpStep = ({IconData icon, String title, String detail});

/// A button under a guide.
@immutable
class HelpAction {
  const HelpAction.call(this.label, this.number) : url = null, route = null, icon = Iconsax.call;
  const HelpAction.web(this.label, this.url) : number = null, route = null, icon = Iconsax.global;
  const HelpAction.open(this.label, this.route, {this.icon = Iconsax.export_3}) : number = null, url = null;

  final String label;
  final IconData icon;
  final String? number;
  final String? url;
  final String? route;
}

/// What to do when something went wrong.
@immutable
class HelpGuide {
  const HelpGuide({
    required this.id,
    required this.title,
    required this.line,
    required this.icon,
    required this.color,
    required this.steps,
    this.actions = const [],
    this.note,
    this.nearest,
  });

  final String id;
  final String title;
  final String line;
  final IconData icon;
  final Color color;
  final List<HelpStep> steps;
  final List<HelpAction> actions;

  /// A last line in a box (for Indian passports, the IMEI tip).
  final String? note;

  /// The kind of place the nearest list should show for this ("police", "hospital").
  final String? nearest;
}

const helpGuides = [
  HelpGuide(
    id: 'passport',
    title: 'Passport lost or stolen',
    line: 'Police report, embassy, exit permit',
    icon: Iconsax.book,
    color: AppColors.info,
    nearest: 'police',
    steps: [
      (
        icon: Iconsax.shield_security,
        title: 'Report it to the police',
        detail: 'Ask for a copy of the report with your passport number in it.',
      ),
      (
        icon: Iconsax.building,
        title: 'Call your embassy or consulate',
        detail: 'They issue an emergency travel document or a new passport.',
      ),
      (
        icon: Iconsax.document_text,
        title: 'Apply for an exit permit on e-FRRO',
        detail: 'Your Indian visa was in the old passport. Apply online yourself; agents cannot make it faster.',
      ),
      (
        icon: Iconsax.airplane,
        title: 'Fly with all of it',
        detail: 'Airlines check the new passport, the exit permit, the ticket and the police report.',
      ),
    ],
    note:
        'Indian passport: with the police report, apply for a reissue (reason: lost) on Passport Seva, with the '
        'affidavit in Annexure F.',
    actions: [
      HelpAction.web('e-FRRO', 'https://indianfrro.gov.in/eservices/'),
      HelpAction.web('Passport Seva', 'https://www.passportindia.gov.in/'),
    ],
  ),
  HelpGuide(
    id: 'phone',
    title: 'Phone lost or stolen',
    line: 'Block the SIM, then the phone',
    icon: Iconsax.mobile,
    color: AppColors.lightPrimaryDark,
    nearest: 'police',
    steps: [
      (
        icon: Iconsax.call,
        title: 'Call your mobile operator',
        detail: 'Block the SIM so nobody gets your calls and OTPs; ask for a new SIM with the same number.',
      ),
      (icon: Iconsax.lock, title: 'Lock it from another device', detail: 'Find My Device can ring, lock or erase it.'),
      (icon: Iconsax.shield_security, title: 'Report it to the police', detail: 'Keep the complaint number.'),
      (
        icon: Iconsax.mobile_programming,
        title: 'Block it on Sanchar Saathi',
        detail:
            'With the complaint number and the IMEI it stops working on every network in India. Police can '
            'still trace it.',
      ),
    ],
    note: 'Dial *#06# now and note the IMEI somewhere other than this phone.',
    actions: [
      HelpAction.web('Sanchar Saathi', 'https://www.sancharsaathi.gov.in/'),
      HelpAction.web('Find My Device', 'https://www.google.com/android/find'),
    ],
  ),
  HelpGuide(
    id: 'wallet',
    title: 'Wallet or cards lost',
    line: 'Block cards, stop payments',
    icon: Iconsax.wallet,
    color: AppColors.warning,
    steps: [
      (
        icon: Iconsax.card_remove,
        title: 'Block your cards',
        detail: 'In your bank app, or on the number on the bank\'s website.',
      ),
      (
        icon: Iconsax.money_remove,
        title: 'Money taken? Call 1930 at once',
        detail: 'The cyber fraud line can freeze money when it is reported quickly.',
      ),
      (
        icon: Iconsax.shield_security,
        title: 'Report it to the police',
        detail: 'A report helps with lost ID cards and insurance claims.',
      ),
    ],
    actions: [HelpAction.call('Call 1930', '1930'), HelpAction.web('Report online', 'https://cybercrime.gov.in/')],
  ),
  HelpGuide(
    id: 'scam',
    title: 'Scammed or overcharged',
    line: 'Fraud, fake fares, bad deals',
    icon: Iconsax.warning_2,
    color: AppColors.warning,
    steps: [
      (icon: Iconsax.people, title: 'Move to where people are', detail: 'Do not argue alone, least of all at night.'),
      (
        icon: Iconsax.camera,
        title: 'Keep the details',
        detail: 'Vehicle number, shop name, a photo of the bill or the fare.',
      ),
      (
        icon: Iconsax.money_remove,
        title: 'Online or UPI fraud: call 1930',
        detail: 'In the first hours money can often still be frozen.',
      ),
      (
        icon: Iconsax.receipt_item,
        title: 'Overcharged: call 1915',
        detail: 'The National Consumer Helpline takes the complaint.',
      ),
      (
        icon: Iconsax.global,
        title: 'Tourist trouble: call 1363',
        detail: 'The tourist helpline answers day and night, in several languages.',
      ),
    ],
    actions: [HelpAction.call('1930', '1930'), HelpAction.call('1915', '1915'), HelpAction.call('1363', '1363')],
  ),
  HelpGuide(
    id: 'hurt',
    title: 'Hurt or unwell',
    line: 'Ambulance, hospital, medical ID',
    icon: Iconsax.health,
    color: AppColors.error,
    nearest: 'hospital',
    steps: [
      (
        icon: Iconsax.call,
        title: 'Call 108 for an ambulance',
        detail: 'Free in most states, day and night. 112 works too.',
      ),
      (
        icon: Iconsax.hospital,
        title: 'Go to the nearest hospital',
        detail: 'Places with an emergency ward come first in the list below.',
      ),
      (
        icon: Iconsax.personalcard,
        title: 'Show your medical ID',
        detail: 'Blood group, allergies and medicines, for the doctor.',
      ),
    ],
    actions: [
      HelpAction.call('Call 108', '108'),
      HelpAction.open('Medical ID', '_medical_id', icon: Iconsax.personalcard),
    ],
  ),
  HelpGuide(
    id: 'harassed',
    title: 'Harassed or followed',
    line: 'Get to people, call, send SOS',
    icon: Iconsax.danger,
    color: AppColors.error,
    nearest: 'police',
    steps: [
      (icon: Iconsax.shop, title: 'Go where people are', detail: 'A shop, a hotel lobby, a police booth.'),
      (icon: Iconsax.call, title: 'Call 112, or 181', detail: '112 sends help now; 181 is the women helpline.'),
      (icon: Iconsax.radar_2, title: 'Send SOS', detail: 'Your groups and phones nearby get where you are.'),
    ],
    actions: [
      HelpAction.call('Call 112', '112'),
      HelpAction.call('Call 181', '181'),
      HelpAction.open('SOS', Routes.sos, icon: Iconsax.danger),
    ],
  ),
  HelpGuide(
    id: 'accident',
    title: 'Road accident',
    line: 'Make it safe, call, help',
    icon: Iconsax.car,
    color: AppColors.error,
    nearest: 'hospital',
    steps: [
      (
        icon: Iconsax.warning_2,
        title: 'Make the place safe',
        detail: 'Hazard lights on, warn traffic. Move the injured only if there is fire or other danger.',
      ),
      (
        icon: Iconsax.call,
        title: 'Call 112 or 108',
        detail: 'On a national highway, 1033 sends an ambulance or a tow.',
      ),
      (
        icon: Iconsax.like_1,
        title: 'Helping is safe',
        detail: 'The law protects anyone who helps an injured person; hospitals cannot make them pay.',
      ),
    ],
    actions: [HelpAction.call('Call 112', '112'), HelpAction.call('Call 108', '108'), HelpAction.call('1033', '1033')],
  ),
];

/// Kinds the nearest list can show, with their chips.
const _nearKinds = [
  ('hospital', 'Hospital', Iconsax.hospital),
  ('police', 'Police', Iconsax.shield_security),
  ('pharmacy', 'Pharmacy', Iconsax.health),
  ('atm', 'ATM', Iconsax.money),
];

Future<void> _open(BuildContext context, HelpAction a) async {
  final number = a.number, url = a.url, route = a.route;
  if (number != null) {
    await dialEmergency(number);
  } else if (url != null) {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } else if (route == '_medical_id') {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MedicalIdScreen()));
  } else if (route != null) {
    await GoRouter.of(context).push(route);
  }
}

Future<void> _directions(double lat, double lng) => launchUrl(
  Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng'),
  mode: LaunchMode.externalApplication,
);

/// The Help screen (route [Routes.help]).
class HelpHubScreen extends StatefulWidget {
  const HelpHubScreen({super.key, this.focus});

  /// A guide to open at once ("passport", "phone", ...), from a link or Saarthi.
  final String? focus;

  @override
  State<HelpHubScreen> createState() => _HelpHubScreenState();
}

class _HelpHubScreenState extends State<HelpHubScreen> {
  EmergencyNumbers? _numbers;
  List<CityPack> _packs = const [];
  ({double lat, double lng})? _at;
  String? _city;
  bool _loaded = false;
  String _kind = 'hospital';
  final _nearKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    final focus = widget.focus;
    if (focus != null) {
      final g = helpGuides.where((g) => g.id == focus).firstOrNull;
      if (g != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_showGuide(g));
        });
      }
    }
  }

  Future<void> _load() async {
    String? iso;
    try {
      iso = await SaarthiCore.getNetworkCountryIso();
    } catch (_) {}
    final numbers = await EmergencyNumbers.resolve(networkIso: iso);
    List<CityPack> packs = const [];
    ({double lat, double lng})? at;
    String? city;
    try {
      packs = await CityPacks.instance.onPhone();
      final ctx = await CityContext.instance.current();
      if (ctx.at case final a?) at = (lat: a.lat, lng: a.lon);
      city = ctx.city;
    } catch (e) {
      debugPrint('[help] nearby not read: $e');
    }
    if (!mounted) return;
    setState(() {
      _numbers = numbers;
      _packs = packs;
      _at = at;
      _city = city;
      _loaded = true;
    });
  }

  Future<void> _showGuide(HelpGuide g) async {
    final near = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _GuideSheet(guide: g),
    );
    if (near != null && mounted) {
      setState(() => _kind = near);
      final ctx = _nearKey.currentContext;
      if (ctx != null && ctx.mounted) {
        await Scrollable.ensureVisible(ctx, duration: AppMotion.medium, curve: AppMotion.enter);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final numbers = _numbers;
    final india = numbers == null || numbers.code == 'IN';
    final general = numbers?.general ?? '112';
    final lines = india ? indiaLines : [for (final l in numbers.lines) HelpLine(l.label, l.number, Iconsax.call)];
    return AppPage(
      title: 'Help',
      bodyBuilder: (context, inset) => ListView(
        padding: EdgeInsets.fromLTRB(AppSpacing.lg, inset.top, AppSpacing.lg, AppSpacing.xxl),
        children: [
          _CallFirst(number: general, india: india),
          if (lines.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xl),
            const _Section(icon: Iconsax.call_calling, text: 'Helplines'),
            const SizedBox(height: AppSpacing.sm),
            _LineGrid(lines: lines),
          ],
          const SizedBox(height: AppSpacing.xl),
          _Section(key: _nearKey, icon: Iconsax.location, text: 'Nearest help'),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final (k, label, icon) in _nearKinds)
                ChoiceChip(
                  showCheckmark: false,
                  avatar: Icon(icon, size: 16),
                  label: Text(label),
                  selected: _kind == k,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (!_loaded)
            const Padding(
              padding: EdgeInsets.all(AppSpacing.lg),
              child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
            )
          else
            _Nearest(
              places: helpNear(_packs, _kind, at: _at, city: _city, n: 3),
              kind: _kind,
              at: _at,
              hasGuide: _packs.isNotEmpty,
            ),
          const SizedBox(height: AppSpacing.xl),
          const _Section(icon: Iconsax.info_circle, text: 'If something went wrong'),
          const SizedBox(height: AppSpacing.sm),
          Material(
            color: scheme.surfaceContainer,
            borderRadius: AppRadii.lgAll,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, g) in helpGuides.indexed) ...[
                  if (i > 0) Divider(height: 1, indent: 64, color: scheme.outlineVariant.withValues(alpha: 0.4)),
                  ListTile(
                    leading: IconDisc(g.icon, color: g.color, size: 38),
                    title: Text(g.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(g.line),
                    trailing: Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
                    onTap: () => unawaited(_showGuide(g)),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.xl),
          const _Section(icon: Iconsax.shield_tick, text: 'On the way'),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Expanded(
                child: _SmallTile(
                  icon: Iconsax.routing_2,
                  title: 'Walk me home',
                  line: 'Told only if you miss it',
                  onTap: () => unawaited(GoRouter.of(context).push(Routes.checkIn)),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _SmallTile(
                  icon: Iconsax.car,
                  title: 'Ride check',
                  line: 'Share the number plate',
                  onTap: () => unawaited(GoRouter.of(context).push(Routes.ride)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 16, color: scheme.onSurfaceVariant),
        const SizedBox(width: AppSpacing.xs + 2),
        Text(
          text,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
        ),
      ],
    );
  }
}

/// The one number to call, big and red.
class _CallFirst extends StatelessWidget {
  const _CallFirst({required this.number, required this.india});

  final String number;
  final bool india;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.error,
      borderRadius: AppRadii.lgAll,
      child: InkWell(
        borderRadius: AppRadii.lgAll,
        onTap: () => unawaited(dialEmergency(number)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.md),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.18), shape: BoxShape.circle),
                child: const Icon(Iconsax.call, color: Colors.white, size: 24),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Call $number',
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      india ? 'Police, fire and ambulance, anywhere in India' : 'The emergency number here',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.9), fontSize: 13),
                    ),
                  ],
                ),
              ),
              const Icon(Iconsax.arrow_right_3, color: Colors.white, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

class _LineGrid extends StatelessWidget {
  const _LineGrid({required this.lines});

  final List<HelpLine> lines;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final cols = box.maxWidth >= 520 ? 4 : 3;
        final w = (box.maxWidth - AppSpacing.sm * (cols - 1)) / cols;
        return Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final l in lines)
              SizedBox(
                width: w,
                child: Material(
                  color: scheme.surfaceContainer,
                  borderRadius: AppRadii.mdAll,
                  child: InkWell(
                    borderRadius: AppRadii.mdAll,
                    onTap: () => unawaited(dialEmergency(l.number)),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpacing.sm, AppSpacing.md, AppSpacing.sm, AppSpacing.sm),
                      child: Column(
                        children: [
                          Icon(l.icon, size: 22, color: l.color ?? AppColors.primary),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            l.number,
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: scheme.onSurface),
                          ),
                          Text(
                            l.label,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            style: TextStyle(fontSize: 11.5, height: 1.2, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Nearest extends StatelessWidget {
  const _Nearest({required this.places, required this.kind, required this.at, required this.hasGuide});

  final List<HelpPlace> places;
  final String kind;
  final ({double lat, double lng})? at;
  final bool hasGuide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (places.isEmpty) {
      final what = _nearKinds.firstWhere((k) => k.$1 == kind).$2.toLowerCase();
      final a = at;
      return Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: AppRadii.lgAll),
        child: Row(
          children: [
            IconDisc(Iconsax.map, color: scheme.onSurfaceVariant, size: 36),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(
                hasGuide
                    ? 'No $what in the city guide near you.'
                    : 'The city guide is not on this phone yet. The map can search with internet.',
                style: TextStyle(fontSize: 13, height: 1.35, color: scheme.onSurface),
              ),
            ),
            TextButton(
              onPressed: () => unawaited(
                launchUrl(
                  Uri.parse(
                    'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(a == null ? what : '$what near ${a.lat},${a.lng}')}',
                  ),
                  mode: LaunchMode.externalApplication,
                ),
              ),
              child: const Text('Search map'),
            ),
          ],
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: AppRadii.lgAll),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final (i, h) in places.indexed) ...[
            if (i > 0) Divider(height: 1, indent: AppSpacing.lg, color: scheme.outlineVariant.withValues(alpha: 0.4)),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.sm, AppSpacing.md),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          h.s.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: scheme.onSurface),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Wrap(
                          spacing: AppSpacing.xs,
                          runSpacing: AppSpacing.xs,
                          children: [
                            if (h.km != null) _Tag(Iconsax.routing, formatKm(h.km!)),
                            if (h.s.emergency == 'yes') const _Tag(Iconsax.hospital, 'Emergency ward', red: true),
                            if (h.s.open24h) const _Tag(Iconsax.clock, 'Open 24 hours'),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (h.s.dial case final d?)
                    IconButton.outlined(
                      tooltip: 'Call',
                      onPressed: () => unawaited(dialEmergency(d)),
                      icon: const Icon(Iconsax.call, size: 18),
                    ),
                  IconButton.filledTonal(
                    tooltip: 'Directions',
                    onPressed: () => unawaited(_directions(h.s.lat, h.s.lng)),
                    icon: const Icon(Iconsax.direct_right, size: 18),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.icon, this.text, {this.red = false});

  final IconData icon;
  final String text;
  final bool red;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = red ? AppColors.error : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: AppRadii.smAll),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 3),
          Text(
            text,
            style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _SmallTile extends StatelessWidget {
  const _SmallTile({required this.icon, required this.title, required this.line, required this.onTap});

  final IconData icon;
  final String title;
  final String line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: AppRadii.lgAll,
      child: InkWell(
        borderRadius: AppRadii.lgAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconDisc(icon, color: AppColors.primary, size: 34),
              const SizedBox(height: AppSpacing.sm),
              Text(
                title,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurface),
              ),
              Text(line, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A guide's steps as numbered cards, its buttons, and "show the nearest" when it has a kind of place.
class _GuideSheet extends StatelessWidget {
  const _GuideSheet({required this.guide});

  final HelpGuide guide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final g = guide;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconDisc(g.icon, color: g.color, size: 40),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(g.title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          for (final (i, s) in g.steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: AppRadii.mdAll),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        IconDisc(s.icon, color: g.color, size: 38),
                        Positioned(
                          right: -4,
                          top: -4,
                          child: Container(
                            width: 18,
                            height: 18,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: g.color, shape: BoxShape.circle),
                            child: Text(
                              '${i + 1}',
                              style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.title,
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: scheme.onSurface),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.detail,
                            style: TextStyle(fontSize: 12.5, height: 1.35, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (g.note case final n?)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs, bottom: AppSpacing.sm),
              child: PointLine(icon: Iconsax.info_circle, text: n, color: scheme.onSurfaceVariant, maxLines: 4),
            ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final a in g.actions)
                a.number != null
                    ? FilledButton.icon(
                        onPressed: () => unawaited(_open(context, a)),
                        icon: Icon(a.icon, size: 18),
                        label: Text(a.label),
                      )
                    : OutlinedButton.icon(
                        onPressed: () => unawaited(_open(context, a)),
                        icon: Icon(a.icon, size: 18),
                        label: Text(a.label),
                      ),
              if (g.nearest case final k?)
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).pop(k),
                  icon: const Icon(Iconsax.location, size: 18),
                  label: Text(k == 'police' ? 'Nearest police' : 'Nearest hospital'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
