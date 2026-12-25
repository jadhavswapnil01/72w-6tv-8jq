import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import '../../guide/guide_list.dart';
import '../models/model_entry.dart';
import '../rag/city_guides_service.dart';
import 'model_tile.dart';

/// The city guides in On-device AI: the same list as "City guides", here for what they do offline.
class CityGuidesTab extends StatefulWidget {
  const CityGuidesTab({super.key});

  @override
  State<CityGuidesTab> createState() => _CityGuidesTabState();
}

class _CityGuidesTabState extends State<CityGuidesTab> with AutomaticKeepAliveClientMixin {
  /// What finds the right part of a guide; none on phones below Android 11.
  late final Future<ModelEntry?> _search = CityGuidesService.embedderEntry();

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return GuideList(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xxxl),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Without internet, Saarthi answers from these guides. Guide search finds the right part, however you ask.',
            style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
          ),
          FutureBuilder(
            future: _search,
            builder: (context, s) => switch (s.data) {
              final entry? => Padding(padding: const EdgeInsets.only(top: AppSpacing.md), child: ModelTile(entry: entry)),
              null => const SizedBox.shrink(),
            },
          ),
        ],
      ),
    );
  }
}
