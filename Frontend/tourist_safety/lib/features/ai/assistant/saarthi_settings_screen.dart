import 'package:material_ui/material_ui.dart';
import 'package:tourist_safety/widgets/app_page.dart';

import 'assistant_prefs.dart';
import 'assistant_privacy.dart';
import 'assistant_sheets.dart';

/// "Saarthi settings" as a page: the same controls as the assistant's own sheet.
class SaarthiSettingsScreen extends StatefulWidget {
  const SaarthiSettingsScreen({super.key});

  @override
  State<SaarthiSettingsScreen> createState() => _SaarthiSettingsScreenState();
}

class _SaarthiSettingsScreenState extends State<SaarthiSettingsScreen> {
  late final Future<void> _ready = Future.wait([
    AssistantPrivacy.instance.load(),
    AssistantPrefs.instance.load(),
  ]);

  @override
  Widget build(BuildContext context) => AppPage(
    title: 'Saarthi settings',
    bodyBuilder: (context, inset) => FutureBuilder<void>(
      future: _ready,
      builder: (context, snapshot) =>
          snapshot.connectionState != ConnectionState.done
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: inset.copyWith(left: 20, right: 20),
              child: const SaarthiSettingsBody(pageStyle: true),
            ),
    ),
  );
}
