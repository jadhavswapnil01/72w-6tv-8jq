import 'dart:async';

/// One server-sent event (WHATWG HTML "event stream" format).
class SseEvent {
  const SseEvent({required this.event, required this.data, this.id, this.retryMs});

  /// The `event:` field, or `message` when the server sent none.
  final String event;

  /// All `data:` lines of the event joined with `\n`.
  final String data;

  /// The last event id seen on this stream (sent back as `Last-Event-ID` on reconnect).
  final String? id;

  /// The server's `retry:` hint in milliseconds, if it sent one with this event.
  final int? retryMs;

  @override
  String toString() => 'SseEvent($event, ${data.length} chars)';
}

/// Turns decoded text chunks (split anywhere, LF / CRLF / CR line endings) into events.
/// Comment lines (`:` keep-alive pings) are ignored; a trailing unfinished event is dropped.
class SseParser extends StreamTransformerBase<String, SseEvent> {
  const SseParser();

  @override
  Stream<SseEvent> bind(Stream<String> stream) =>
      Stream<SseEvent>.eventTransformed(stream, (sink) => _SseSink(sink));
}

class _SseSink implements EventSink<String> {
  _SseSink(this._out);

  final EventSink<SseEvent> _out;
  final StringBuffer _line = StringBuffer();
  final List<String> _data = [];
  String? _event;
  String? _lastId;
  int? _retry;
  bool _skipLf = false; // a chunk ended with CR; a leading LF in the next chunk belongs to it

  @override
  void add(String chunk) {
    for (var i = 0; i < chunk.length; i++) {
      final c = chunk.codeUnitAt(i);
      if (_skipLf) {
        _skipLf = false;
        if (c == 0x0A) continue;
      }
      if (c == 0x0D || c == 0x0A) {
        _skipLf = c == 0x0D;
        _processLine(_line.toString());
        _line.clear();
      } else {
        _line.writeCharCode(c);
      }
    }
  }

  void _processLine(String line) {
    if (line.isEmpty) {
      _dispatch();
      return;
    }
    if (line.startsWith(':')) return;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    switch (field) {
      case 'event':
        _event = value;
      case 'data':
        _data.add(value);
      case 'id':
        if (!value.contains('\u0000')) _lastId = value;
      case 'retry':
        final ms = int.tryParse(value);
        if (ms != null && ms >= 0) _retry = ms;
    }
  }

  void _dispatch() {
    if (_data.isNotEmpty) {
      _out.add(SseEvent(
        event: (_event == null || _event!.isEmpty) ? 'message' : _event!,
        data: _data.join('\n'),
        id: _lastId,
        retryMs: _retry,
      ));
    }
    _data.clear();
    _event = null;
    _retry = null;
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) => _out.addError(error, stackTrace);

  @override
  void close() => _out.close();
}
