import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/net/sse_parser.dart';

Future<List<SseEvent>> parse(List<String> chunks) => Stream.fromIterable(chunks).transform(const SseParser()).toList();

void main() {
  test('parses event and data fields', () async {
    final events = await parse(['event: group_sos\ndata: {"a":1}\n\n']);
    expect(events, hasLength(1));
    expect(events.single.event, 'group_sos');
    expect(events.single.data, '{"a":1}');
  });

  test('joins multi-line data with newlines', () async {
    final events = await parse(['data: line one\ndata: line two\ndata:line three\n\n']);
    expect(events.single.data, 'line one\nline two\nline three');
    expect(events.single.event, 'message');
  });

  test('ignores comment lines (keep-alive pings)', () async {
    final events = await parse([': ping - 2026-12-03\n\n', ':\n', 'event: ping\ndata: {}\n\n']);
    expect(events.map((e) => e.event), ['ping']);
  });

  test('handles fields split across chunks and CRLF line endings', () async {
    final events = await parse(['eve', 'nt: new_geo', 'fence\r\nda', 'ta: {"id":', '7}\r\n', '\r\n']);
    expect(events.single.event, 'new_geofence');
    expect(events.single.data, '{"id":7}');
  });

  test('keeps the last event id and the retry hint', () async {
    final events = await parse(['id: 42\nretry: 5000\nevent: x\ndata: y\n\n']);
    expect(events.single.id, '42');
    expect(events.single.retryMs, 5000);
  });

  test('an event without data is not dispatched; a trailing partial event is dropped', () async {
    final events = await parse(['event: only_name\n\n', 'event: cut\ndata: half']);
    expect(events, isEmpty);
  });
}
