import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import '../../guide/guide_list.dart';

/// The city guides in On-device AI: the same list as "City guides", here for what they do offline.
class CityGuidesTab extends StatefulWidget {
  const CityGuidesTab({super.key});

  @override
  State<CityGuidesTab> createState() => _CityGuidesTabState();
}

class _CityGuidesTabState extends State<CityGuidesTab> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return GuideList(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xxxl),
      header: Text(
        'Without internet, Saarthi answers from these guides. They are ready as soon as they are here.',
        style: TextStyle(fontSize: 13, height: 1.4, color: AppColors.textSecondary),
      ),
    );
  }
}
