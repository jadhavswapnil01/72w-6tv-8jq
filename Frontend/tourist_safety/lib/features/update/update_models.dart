/// One card of "What is new". Written in the release notes as `title :: detail :: icon` (detail and icon optional).
class UpdateNote {
  const UpdateNote({required this.title, required this.detail, required this.icon});
  final String title;
  final String detail;

  /// One of [kUpdateIcons]; chosen from the words when the notes do not name a known one.
  final String icon;
}

const kUpdateIcons = {
  'chat', 'sos', 'map', 'bluetooth', 'shield', 'speed', 'battery', 'location', 'notification', 'assistant',
  'group', 'health', 'offline', 'update', 'star',
};

const _iconWords = <String, List<String>>{
  'sos': ['sos', 'emergency', 'panic'],
  'chat': ['chat', 'message', 'reply', 'receipt', 'emoji'],
  'bluetooth': ['bluetooth', 'mesh', 'relay', 'nearby'],
  'map': ['map', 'route', 'zone', 'geofence'],
  'location': ['location', 'gps', 'tracking', 'cell tower'],
  'notification': ['notification', 'alert', 'push'],
  'assistant': ['saarthi', 'assistant', 'ai ', 'model'],
  'group': ['group', 'family', 'friends'],
  'health': ['health', 'medical'],
  'battery': ['battery', 'power'],
  'offline': ['offline', 'no network', 'no internet'],
  'speed': ['faster', 'speed', 'quick', 'smooth', 'performance'],
  'shield': ['safe', 'secure', 'privacy', 'protect'],
  'update': ['update', 'install'],
};

String _pickIcon(String explicit, String text) {
  final named = explicit.trim().toLowerCase();
  if (kUpdateIcons.contains(named)) return named;
  final t = '${text.toLowerCase()} ';
  for (final e in _iconWords.entries) {
    if (e.value.any(t.contains)) return e.key;
  }
  return 'star';
}

/// One release's notes (the server lists every release newer than the installed build).
class ReleaseNotes {
  const ReleaseNotes({required this.build, required this.name, required this.notes});

  final int build;
  final String name;
  final List<String> notes;

  List<UpdateNote> get highlights => [
        for (final raw in notes)
          if (raw.split('::').first.trim().isNotEmpty) UpdateOffer._note(raw),
      ];

  Map<String, dynamic> toJson() => {'build': build, 'name': name, 'notes': notes};

  static ReleaseNotes? tryParse(Object? j) {
    if (j is! Map) return null;
    final b = j['build'];
    if (b is! int) return null;
    return ReleaseNotes(
      build: b,
      name: (j['name'] as String?) ?? '',
      notes: [for (final n in (j['notes'] as List? ?? const [])) n.toString()],
    );
  }
}

/// A newer build the server offers (`GET /app/version`).
class UpdateOffer {
  const UpdateOffer({
    required this.build,
    required this.name,
    required this.notes,
    required this.required,
    required this.size,
    required this.sha256,
    required this.url,
    this.releases = const [],
  });

  final int build;
  final String name;
  final List<String> notes;

  /// This build is below the minimum the server still supports: no "Later".
  final bool required;
  final int size;
  final String sha256;

  /// A path on the server, `/app/download/<token>`.
  final String url;

  /// Every release newer than this phone's build, newest first (this one included). One entry when the
  /// phone is one build behind; more when it skipped some. Only the newest is downloaded.
  final List<ReleaseNotes> releases;

  /// [releases], or this offer's own notes when the server sent no list (an older server).
  List<ReleaseNotes> get timeline =>
      releases.isNotEmpty ? releases : [ReleaseNotes(build: build, name: name, notes: notes)];

  /// The notes as cards. Blank notes are dropped.
  List<UpdateNote> get highlights => [
        for (final raw in notes)
          if (raw.split('::').first.trim().isNotEmpty) _note(raw),
      ];

  static UpdateNote _note(String raw) {
    final parts = raw.split('::').map((p) => p.trim()).toList();
    final title = parts[0];
    final detail = parts.length > 1 ? parts[1] : '';
    return UpdateNote(title: title, detail: detail, icon: _pickIcon(parts.length > 2 ? parts[2] : '', '$title $detail'));
  }

  /// The offer in the server's reply, or null when it holds none (no update, or a reply that is not understood).
  static UpdateOffer? tryParse(Map<String, dynamic> j) {
    if (j['update_available'] != true) return null;
    final build = j['latest_build'];
    final size = j['size'];
    final sha = j['sha256'];
    final url = j['url'];
    if (build is! int || size is! int || sha is! String || url is! String || size <= 0) return null;
    return UpdateOffer(
      build: build,
      name: (j['latest_name'] as String?) ?? '',
      notes: [for (final n in (j['notes'] as List? ?? const [])) n.toString()],
      required: j['required'] == true,
      size: size,
      sha256: sha.toLowerCase(),
      url: url,
      releases: [
        for (final r in (j['releases'] as List? ?? const []))
          if (ReleaseNotes.tryParse(r) case final notes?) notes,
      ],
    );
  }
}
