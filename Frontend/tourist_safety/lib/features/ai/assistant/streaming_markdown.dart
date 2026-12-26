import 'dart:async';
import 'dart:math' as math;

import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';

import '../../../utils/app_colors.dart';
import '../../../widgets/chat/markdown_message.dart';

/// Lets an answer flow onto the screen as if it were written in one go. The server sends whole sentences, now two at once,
/// then none for a second; a model on the phone a few letters at a time. Both come out word by word at a pace that only
/// changes softly: some words are always kept back to go on with, and the last ones are out soon after the end.
class ChunkPump {
  ChunkPump({
    required this.onFlush,
    this.every = const Duration(milliseconds: 40),
  });

  final void Function(String text) onFlush;
  final Duration every;

  /// While more is to come, what is waiting is spread over so many seconds.
  static const _ahead = 1.6;

  /// Letters a second: never fewer while there are any, and about so many once nothing more comes.
  static const _slowest = 40.0, _atTheEnd = 260.0;

  /// Words are cut apart after a space, and anywhere in writing that has none.
  static final _gap = RegExp(r'[\s\u0E00-\u0E7F\u3000-\u30FF\u3400-\u9FFF\uAC00-\uD7AF]');
  var _waiting = '';
  var _pace = 0.0;

  /// Letters that may be shown by now.
  var _due = 0.0;

  /// Seconds for what is waiting, once nothing more comes.
  double? _left;
  Timer? _timer;
  Completer<void>? _empty;

  /// Whether the answer has begun.
  bool get begun => _begun;
  var _begun = false;

  void add(String text) {
    if (text.isEmpty) return;
    _begun = true;
    _waiting += text;
    if (_left != null) _left = _forTheRest;
    _timer ??= Timer.periodic(every, (_) => _next());
  }

  double get _forTheRest => (_waiting.length / _atTheEnd).clamp(0.5, 1.8);

  void _next() {
    final tick = every.inMicroseconds / Duration.microsecondsPerSecond;
    final left = _left;
    final wanted = left == null ? math.max(_slowest, _waiting.length / _ahead) : _waiting.length / math.max(left, tick);
    _pace = _pace == 0 ? wanted : _pace + (wanted - _pace) * 0.2;
    _due = math.min(_due + _pace * tick, _waiting.length.toDouble());
    if (left != null) {
      _left = left - tick;
      if (_due >= _waiting.length || left <= tick) return flush();
    }
    if (_due < 1) return;
    final cut = _waiting.lastIndexOf(_gap, _due.floor() - 1) + 1;
    if (cut == 0) return; // a long word: when its turn is over
    if (cut == _waiting.length) return flush();
    final piece = _waiting.substring(0, cut);
    _waiting = _waiting.substring(cut);
    _due -= cut;
    onFlush(piece);
  }

  /// Delivers whatever is waiting now.
  void flush() {
    final text = _waiting;
    clear();
    if (text.isNotEmpty) onFlush(text);
  }

  /// Forgets what is waiting.
  void clear() {
    _timer?.cancel();
    _timer = null;
    _waiting = '';
    _pace = _due = 0;
    _left = null;
    _empty?.complete();
    _empty = null;
  }

  /// Nothing more comes. Done when all of it is shown; what still waits after [atMost] comes out at once: an answer always
  /// ends.
  Future<void> finish({Duration atMost = const Duration(milliseconds: 2500)}) {
    if (_waiting.isEmpty) return Future.value();
    _left ??= _forTheRest;
    return (_empty ??= Completer<void>()).future.timeout(atMost, onTimeout: flush);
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

/// A paragraph all in italics says where the words come from: small and quiet, so the answer itself stands out.
final _note = RegExp(r'^_[^_\n]+_$');
final _noteBegun = RegExp(r'^_[^_\n]*$');
final _ofModel = RegExp('model|मॉडल|मॉडेल', caseSensitive: false);
final _ofPhone = RegExp('phone|फ़ोन|फोन', caseSensitive: false);

class _Note extends StatelessWidget {
  const _Note(this.text, {required this.under});

  final String text;

  /// Something stands above it.
  final bool under;

  @override
  Widget build(BuildContext context) {
    final model = _ofModel.hasMatch(text), icon = model ? Iconsax.cpu : _ofPhone.hasMatch(text) ? Iconsax.book_1 : null;
    final line = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (icon != null) Padding(padding: const EdgeInsets.only(top: 2, right: 7), child: Icon(icon, size: 13, color: AppColors.textSecondary)),
        Flexible(
          child: Text(text.replaceAll('_', ''), style: TextStyle(fontSize: 12.5, height: 1.4, color: AppColors.textSecondary)),
        ),
      ],
    );
    // What the model wrote is set off from the guide's own words above it.
    return model && under ? SetApart(child: line) : line;
  }
}

/// A thin line above what somebody else says.
class SetApart extends StatelessWidget {
  const SetApart({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 4),
    padding: const EdgeInsets.only(top: 10),
    decoration: BoxDecoration(border: Border(top: BorderSide(color: AppColors.border))),
    child: child,
  );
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
            child: _note.hasMatch(blocks[i])
                ? _Note(blocks[i], under: i > 0)
                : MarkdownMessageWidget(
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
            child: _note.hasMatch(blocks.last)
                ? _Note(blocks.last, under: finalCount > 0)
                : _noteBegun.hasMatch(blocks.last)
                ? const SizedBox.shrink() // it comes whole
                : MarkdownMessageWidget(
                    text: withBoldClosed(blocks.last),
                    isUser: false,
                    selectable: false,
                  ),
          ),
      ],
    );
  }
}

/// Text that is still being written, with the bold words that are not finished yet in bold and no lone marks.
String withBoldClosed(String text) {
  if ('**'.allMatches(text).length.isEven) return text;
  final open = text.lastIndexOf('**');
  return text.substring(open + 2).trim().isEmpty ? text.substring(0, open) : '${text.trimRight()}**';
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
