import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../utils/app_colors.dart';
import 'city_guides.dart';

String _eta(Duration d) {
  if (d.inSeconds < 60) return 'under a minute left';
  return 'about ${d.inMinutes + 1} min left';
}

/// A guide's indexing line for the model hub: a progress bar with the count and the time left, a
/// Stop button while it runs, "Resume" when it is paused or was held back (with the reason, such as
/// battery saver or low storage), and nothing once it is ready. Drop it under the guide's name.
class GuideIndexStatus extends StatelessWidget {
  const GuideIndexStatus({
    super.key,
    required this.state,
    required this.guides,
  });

  final GuideState state;
  final CityGuides guides;

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(fontSize: 12, color: AppColors.textSecondary);
    switch (state.status) {
      case GuideStatus.indexing:
        final eta = state.eta;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(
              value: state.progress == 0 ? null : state.progress,
              minHeight: 4,
            ),
            const SizedBox(height: AppSpacing.xxs),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Preparing search: ${state.done} of ${state.passages}${eta == null ? '' : ', ${_eta(eta)}'}',
                    style: small,
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => guides.pauseIndexing(state.city),
                  child: const Text('Stop'),
                ),
              ],
            ),
          ],
        );
      case GuideStatus.keywordOnly:
        // Searchable by keyword now; smarter search needs the index.
        final partly = state.done > 0
            ? ' (${state.done} of ${state.passages} done)'
            : '';
        return Row(
          children: [
            Expanded(
              child: Text(
                '${state.note ?? 'Keyword search only.'}$partly',
                style: small,
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => guides.resumeIndexing(state.city),
              child: Text(state.done > 0 ? 'Resume' : 'Index now'),
            ),
          ],
        );
      case GuideStatus.ready:
      case GuideStatus.downloading:
      case GuideStatus.failed:
        return const SizedBox.shrink();
    }
  }
}
