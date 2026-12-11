// lib/features/people/person_logic.dart
//
// Pure functions behind the person profile (no Flutter, easy to unit test).

/// A web link found in a conversation, with when it was sent (ms since epoch).
class SharedLink {
  const SharedLink(this.url, this.at);

  final String url;
  final int at;
}

final _linkPattern = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
final _trailing = RegExp(r'[).,;:!?\]]+$');

/// Links in [messages], newest first, each address once, without the punctuation a sentence
/// puts after it.
List<SharedLink> extractLinks(Iterable<({String body, int at})> messages) {
  final seen = <String>{};
  final found = <SharedLink>[];
  for (final m in messages) {
    for (final match in _linkPattern.allMatches(m.body)) {
      final url = match.group(0)!.replaceAll(_trailing, '');
      if (url.length < 10 || Uri.tryParse(url)?.host.isEmpty != false) continue;
      if (seen.add(url)) found.add(SharedLink(url, m.at));
    }
  }
  found.sort((a, b) => b.at.compareTo(a.at));
  return found;
}

/// The ids of the groups [personId] belongs to, from each group's member ids.
List<String> sharedGroupIds(Map<String, Iterable<String>> memberIdsByGroup, String personId) => [
  for (final e in memberIdsByGroup.entries)
    if (e.value.contains(personId)) e.key,
];
