import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/tokens.dart';

import '../../core/ui/glance.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../widgets/app_feedback.dart';

/// About Saarthi: the version, and whose open data it is made with. Each of them asks to be named with a link.
Future<void> showAbout(BuildContext context, String? version) =>
    showQuickCard<void>(context, padded: false, builder: (context) => AboutCard(version: version));

class AboutCard extends StatelessWidget {
  const AboutCard({super.key, this.version});

  final String? version;

  static const _sources = <(IconData, String, String, String)>[
    (Iconsax.map, 'OpenStreetMap', 'Places, streets, opening hours\nODbL', 'https://www.openstreetmap.org/copyright'),
    (Iconsax.book_1, 'Wikivoyage and Wikipedia', 'City guides, shortened by Saarthi\nCC BY-SA 4.0', 'https://en.wikivoyage.org'),
    (Iconsax.gallery, 'Wikimedia Commons', 'Pictures of sights\nAuthor and licence stand on each', 'https://commons.wikimedia.org'),
    (Iconsax.radar, 'OpenCelliD', 'Cell towers, joined with our own\nCC BY-SA 4.0', 'https://opencellid.org'),
    (Iconsax.location, 'GeoNames', 'Names of towns and villages\nCC BY 4.0', 'https://www.geonames.org'),
    (Iconsax.document_text, 'The GDELT Project', 'Past news about a town', 'https://www.gdeltproject.org'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    return EntranceScope(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: staggered([
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, AppSpacing.lg),
            child: Row(
              children: [
                IconDisc(Iconsax.shield_tick, color: scheme.primary, size: 52, iconSize: 26),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Saarthi', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                      Text(
                        version == null ? 'Your travel companion' : 'Version $version',
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, AppSpacing.xs),
            child: Text('Made with open data', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          ),
          for (final (icon, name, what, url) in _sources)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: IconDisc(icon, size: 36),
              title: Text(name),
              subtitle: Text(what),
              trailing: Icon(Iconsax.export_3, size: 18, color: scheme.onSurfaceVariant),
              onTap: () => _visit(context, url),
            ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading: const IconDisc(Iconsax.code, size: 36),
            title: const Text('Software licences'),
            subtitle: const Text('What the app itself is built with'),
            trailing: Icon(Iconsax.arrow_right_3, size: 18, color: scheme.onSurfaceVariant),
            onTap: () => showLicensePage(context: context, applicationName: 'Saarthi', applicationVersion: version),
          ),
        ]),
      ),
    );
  }

  static Future<void> _visit(BuildContext context, String url) async {
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication) && context.mounted) {
      AppFeedback.show(context, 'This page cannot be opened', kind: FeedbackKind.warning);
    }
  }
}
