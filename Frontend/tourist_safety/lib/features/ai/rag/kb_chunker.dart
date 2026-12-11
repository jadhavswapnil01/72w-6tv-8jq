import 'package:flutter/foundation.dart';

/// The longest chunk, in characters (about 375 tokens): under EmbeddingGemma 2's
/// recommended 512-token chunks, with room for the task prefix.
const kbChunkMaxChars = 1500;

/// One searchable passage of a city guide.
@immutable
class KbChunk {
  const KbChunk({
    required this.id,
    required this.city,
    required this.section,
    required this.text,
  });

  final String id;
  final String city;
  final String section;
  final String text;

  Map<String, Object?> toJson() => {
    'id': id,
    'city': city,
    'section': section,
    'text': text,
  };

  factory KbChunk.fromJson(Map<String, Object?> json) => KbChunk(
    id: json['id']! as String,
    city: json['city']! as String,
    section: json['section']! as String,
    text: json['text']! as String,
  );
}

/// File-safe form of a city name: "New Delhi" -> "new_delhi".
String citySlug(String city) =>
    city.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '_');

/// Flattens a city guide (the backend's knowledge-base JSON) into passages that
/// each name the city and the section, so a passage makes sense on its own.
/// An entity (a hospital, an area) becomes one passage; `metadata` is skipped.
List<KbChunk> chunkGuide(Map<String, Object?> guide, String city) {
  final texts = <(String, String)>[];

  void add(String section, String prefix, String body) {
    final text = '$prefix$body'.trim();
    if (text.length <= 30) return;
    if (text.length <= kbChunkMaxChars) {
      texts.add((section, text));
      return;
    }
    for (final piece in _pack(body.trim(), kbChunkMaxChars - prefix.length)) {
      texts.add((section, '$prefix$piece'));
    }
  }

  String fields(Map<String, Object?> entity) {
    final out = StringBuffer();
    entity.forEach((key, value) {
      if (value is List) {
        out.write('${_title(key)}: ${value.join(', ')}. ');
      } else if (value != null && value.toString().length > 2) {
        out.write('${_title(key)}: $value. ');
      }
    });
    return out.toString();
  }

  void walk(String name, Object? data, {String parent = ''}) {
    final context = parent.isEmpty ? name : '$parent - $name';
    final section = _title(context);
    switch (data) {
      case Map<String, Object?>() when data.values.every(_isLeaf):
        add(section, 'In $city, regarding $section: ', fields(data));
      case Map<String, Object?>():
        data.forEach((key, value) {
          if (value != null) walk(key, value, parent: context);
        });
      case List():
        for (var i = 0; i < data.length; i++) {
          if (data[i] case final Map<String, Object?> item) {
            add(section, 'In $city, $section entry ${i + 1}: ', fields(item));
          }
        }
      case String() when data.length > 20:
        add(section, 'In $city, $section: ', data);
      default:
        break;
    }
  }

  guide.forEach((key, value) {
    if (key != 'metadata' && value != null) walk(key, value);
  });

  final slug = citySlug(city);
  return [
    for (var i = 0; i < texts.length; i++)
      KbChunk(
        id: '$slug-$i',
        city: city,
        section: texts[i].$1,
        text: texts[i].$2,
      ),
  ];
}

bool _isLeaf(Object? v) =>
    v is String ||
    v is num ||
    v is bool ||
    v == null ||
    (v is List && v.every((i) => i is! Map));

String _title(String key) => key
    .replaceAll('_', ' ')
    .split(' ')
    .map((w) => w.isEmpty ? '' : w[0].toUpperCase() + w.substring(1))
    .join(' ');

/// Packs [text] into pieces of at most [max] characters, breaking between
/// sentences, or between words for a sentence longer than [max].
List<String> _pack(String text, int max) {
  final pieces = <String>[];
  var current = '';
  void flush() {
    if (current.isNotEmpty) pieces.add(current.trim());
    current = '';
  }

  for (final sentence in text.split(RegExp(r'(?<=[.!?])\s+'))) {
    if (sentence.length > max) {
      flush();
      for (final word in sentence.split(' ')) {
        if (current.length + word.length + 1 > max) flush();
        current = current.isEmpty ? word : '$current $word';
      }
      continue;
    }
    if (current.length + sentence.length + 1 > max) flush();
    current = current.isEmpty ? sentence : '$current $sentence';
  }
  flush();
  return pieces;
}
