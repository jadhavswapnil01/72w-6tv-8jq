import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../widgets/chat/markdown_message.dart';

/// Coalesces a fast stream of tokens into a few UI updates per second. Tokens arrive 20-60 times a
/// second on a phone; repainting the answer for each is wasted work.
class ChunkPump {
  ChunkPump({
    required this.onFlush,
    this.every = const Duration(milliseconds: 70),
  });

  final void Function(String text) onFlush;
  final Duration every;
  final _buffer = StringBuffer();
  Timer? _timer;

  void add(String text) {
    _buffer.write(text);
    _timer ??= Timer(every, flush);
  }

  /// Delivers whatever is waiting now.
  void flush() {
    _timer?.cancel();
    _timer = null;
    if (_buffer.isEmpty) return;
    final text = _buffer.toString();
    _buffer.clear();
    onFlush(text);
  }

  /// Forgets what is waiting.
  void clear() {
    _timer?.cancel();
    _timer = null;
    _buffer.clear();
  }

  void dispose() => clear();
}

/// An answer rendered as Markdown without re-parsing all of it for every new token.
///
/// The text is cut into blocks at blank lines (never inside a code fence). Every block but the last
/// is finished, so its widget is built once and reused as the very same instance, which Flutter
/// skips rebuilding. Only the growing last block is parsed again. Text selection is switched on
/// when streaming ends: selectable text is far more expensive to lay out.
class StreamingMarkdown extends StatefulWidget {
  const StreamingMarkdown({
    super.key,
    required this.text,
    required this.streaming,
  });

  final String text;
  final bool streaming;

  @override
  State<StreamingMarkdown> createState() => _StreamingMarkdownState();
}

/// Space between two blocks (each block is its own Markdown body, so the body's own paragraph
/// spacing does not apply between them).
const _blockGap = 8.0;

class _StreamingMarkdownState extends State<StreamingMarkdown> {
  /// Finished blocks and the widget built for each (kept while the text still starts with them).
  final _texts = <String>[];
  final _widgets = <Widget>[];
  bool _selectable = false;

  @override
  void didUpdateWidget(StreamingMarkdown old) {
    super.didUpdateWidget(old);
    if (widget.streaming == old.streaming) return;
    // Streaming ended: rebuild everything once, selectable.
    _texts.clear();
    _widgets.clear();
  }

  @override
  Widget build(BuildContext context) {
    final selectable = !widget.streaming;
    if (selectable != _selectable) {
      _selectable = selectable;
      _texts.clear();
      _widgets.clear();
    }
    final blocks = splitBlocks(widget.text);
    // A block is final once another block follows it (or the answer is complete).
    final finalCount = widget.streaming
        ? (blocks.length - 1).clamp(0, blocks.length)
        : blocks.length;

    // Drop cached blocks that no longer match (the text was replaced, not just extended).
    var keep = 0;
    while (keep < _texts.length &&
        keep < finalCount &&
        _texts[keep] == blocks[keep]) {
      keep++;
    }
    if (keep < _texts.length) {
      _texts.removeRange(keep, _texts.length);
      _widgets.removeRange(keep, _widgets.length);
    }
    for (var i = _texts.length; i < finalCount; i++) {
      _texts.add(blocks[i]);
      _widgets.add(
        Padding(
          key: ValueKey('b$i'),
          padding: EdgeInsets.only(top: i == 0 ? 0 : _blockGap),
          child: RepaintBoundary(
            child: MarkdownMessageWidget(
              text: blocks[i],
              isUser: false,
              selectable: _selectable,
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ..._widgets,
        if (finalCount < blocks.length)
          Padding(
            key: const ValueKey('tail'),
            padding: EdgeInsets.only(top: finalCount == 0 ? 0 : _blockGap),
            child: MarkdownMessageWidget(
              text: blocks.last,
              isUser: false,
              selectable: false,
            ),
          ),
      ],
    );
  }
}

final _listItem = RegExp(r'^\s*(?:[-*+]|\d+[.)])\s+');

/// [text] cut at blank lines, keeping a ``` fence in one piece and a list (whose items may be
/// separated by blank lines) in one piece, so numbering and nesting survive the split.
List<String> splitBlocks(String text) {
  if (text.isEmpty) return const [''];
  final lines = text.split('\n');
  final blocks = <String>[];
  final current = StringBuffer();
  var inFence = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trimLeft().startsWith('```')) inFence = !inFence;
    if (!inFence && line.trim().isEmpty && current.isNotEmpty) {
      // A blank line inside a list: the next line is another item or indented continuation.
      final next = lines
          .skip(i + 1)
          .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
      final continuesList =
          next.isNotEmpty &&
          (_listItem.hasMatch(next) ||
              next.startsWith('  ') ||
              next.startsWith('\t'));
      final inList =
          _listItem.hasMatch(current.toString().split('\n').last) ||
          current.toString().split('\n').any(_listItem.hasMatch);
      if (!(continuesList && inList)) {
        blocks.add(current.toString());
        current.clear();
        continue;
      }
    }
    if (current.isNotEmpty) current.write('\n');
    current.write(line);
  }
  if (current.isNotEmpty) blocks.add(current.toString());
  return blocks.isEmpty ? const [''] : blocks;
}
