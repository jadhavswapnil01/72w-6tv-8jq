import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../models/group_model.dart';
import '../features/groups/group_repository.dart';
import 'routes.dart';
import 'package:tourist_safety/widgets/app_page.dart';

/// Resolves a group id from a route (deep link / push) into the [GroupModel] the group
/// screens need: local cache first (works offline), then the server.
class GroupRouteLoader extends StatefulWidget {
  const GroupRouteLoader({
    super.key,
    required this.groupId,
    required this.builder,
  });

  final String groupId;
  final Widget Function(GroupModel group) builder;

  @override
  State<GroupRouteLoader> createState() => _GroupRouteLoaderState();
}

class _GroupRouteLoaderState extends State<GroupRouteLoader> {
  late Future<GroupModel?> _group = _load();

  @override
  void didUpdateWidget(GroupRouteLoader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.groupId != widget.groupId) _group = _load();
  }

  Future<GroupModel?> _load() => GroupRepository.instance.byId(widget.groupId);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<GroupModel?>(
      future: _group,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final group = snap.data;
        if (group != null) return widget.builder(group);
        return AppPage(
          title: 'Group',
          fallbackRoute: Routes.groups,
          bodyBuilder: (context, inset) => Center(
            child: SingleChildScrollView(
              padding: inset.copyWith(left: 24, right: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'This group is not available',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'You may have left it, or it has not synced yet.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => context.go(Routes.groups),
                    child: const Text('Open groups'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
