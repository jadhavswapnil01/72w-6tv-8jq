// lib/features/flex/stock.dart
//
// For a place nobody photographed: a free photo from Wikimedia Commons, chosen by the traveller themselves and called a stock photo as
// long as they work on it. Only pictures given away without any condition are offered (server, intel/flex/stock.py).
import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:iconsax/iconsax.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/theme/tokens.dart';
import '../../core/ui/motion.dart';
import '../../core/ui/presentation.dart';
import '../../utils/app_colors.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/loading_skeleton.dart';
import '../ai/assistant/chat_v2_api.dart';
import 'photo_facts.dart';
import 'telling.dart';
import 'template.dart';

@immutable
class StockPhoto {
  const StockPhoto({required this.small, required this.large, required this.by, required this.width, required this.height});

  factory StockPhoto.fromJson(Map j) => StockPhoto(
    small: '${j['small']}',
    large: '${j['large']}',
    by: '${j['by']}',
    width: (j['width'] as num).toInt(),
    height: (j['height'] as num).toInt(),
  );

  final String small, large, by;
  final int width, height;

  /// Wikimedia asks every program to say what it is.
  static const headers = {'User-Agent': 'SaarthiTravelSafety/4.0 (travel safety app; Android)'};

  static Future<List<StockPhoto>> find({Halt? at, String? town, required Role role, String? said}) async {
    final got = await ChatV2Api.instance.send(
      'GET',
      '/v2/flex/stock',
      patience: const Duration(seconds: 40),
      query: {'role': role.name, 'place': ?at?.name, 'town': ?(at?.town ?? town), 'q': ?said},
    );
    return [for (final j in (got as Map?)?['photos'] as List? ?? const []) StockPhoto.fromJson(j as Map)];
  }

  /// Onto the phone, for the picture they are making.
  Future<PhotoFacts> take() async {
    final got = await http.get(Uri.parse(large), headers: headers).timeout(const Duration(seconds: 40));
    if (got.statusCode != 200) throw HttpException('${got.statusCode}');
    final dir = Directory(p.join((await getTemporaryDirectory()).path, 'flex'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, 'stock_${large.hashCode.abs()}.jpg'));
    await file.writeAsBytes(got.bodyBytes, flush: true);
    return PhotoFacts(
      id: -(large.hashCode.abs() + 1),
      uri: Uri.file(file.path).toString(),
      taken: DateTime.now(),
      width: width,
      height: height,
      origin: Origin.other,
      stock: by,
    );
  }
}

/// Null when they closed it without one.
Future<PhotoFacts?> showStockSheet(BuildContext context, {Halt? at, String? town, required Role role}) => showQuickCard<PhotoFacts>(
  context,
  padded: false,
  builder: (_) => _StockSheet(at: at, town: town, role: role),
);

class _StockSheet extends StatefulWidget {
  const _StockSheet({this.at, this.town, required this.role});

  final Halt? at;
  final String? town;
  final Role role;

  @override
  State<_StockSheet> createState() => _StockSheetState();
}

class _StockSheetState extends State<_StockSheet> {
  final _words = TextEditingController();
  late Future<List<StockPhoto>> _found = _find();
  StockPhoto? _taking;

  Future<List<StockPhoto>> _find([String? said]) => StockPhoto.find(at: widget.at, town: widget.town, role: widget.role, said: said);

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _again() => setState(() => _found = _find(_words.text.trim().isEmpty ? null : _words.text.trim()));

  Future<void> _take(StockPhoto s) async {
    if (_taking != null) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _taking = s);
    try {
      final got = await s.take();
      if (mounted) Navigator.pop(context, got);
    } catch (e) {
      debugPrint('[stock] $e');
      if (!mounted) return;
      setState(() => _taking = null);
      AppFeedback.error(context, 'That photo did not load. Try another one.');
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * 0.72,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.xs, AppSpacing.lg, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Free photos',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textPrimary),
          ),
          const SizedBox(height: 2),
          Text(
            'From Wikimedia Commons, not taken by you',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _words,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _again(),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Iconsax.search_normal_1, size: 18),
              hintText: widget.at?.name ?? widget.town ?? 'Tea garden, beach, train',
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Expanded(
            child: FutureBuilder(
              future: _found,
              builder: (context, got) => switch (got) {
                _ when got.connectionState != ConnectionState.done => LoadingSkeleton(child: _grid(const [])),
                AsyncSnapshot(hasError: true) => _nothing('No answer just now', again: true),
                AsyncSnapshot(data: final all?) when all.isNotEmpty => _grid(all),
                _ => _nothing('Nothing free found. Try another word'),
              },
            ),
          ),
        ],
      ),
    ),
  );

  Widget _nothing(String say, {bool again = false}) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Iconsax.gallery_slash, size: 34, color: AppColors.textHint),
        const SizedBox(height: AppSpacing.sm),
        Text(say, style: TextStyle(fontSize: 14, color: AppColors.textSecondary)),
        if (again) TextButton(onPressed: _again, child: const Text('Try again')),
      ],
    ),
  );

  /// Without photos the grey shapes of them.
  Widget _grid(List<StockPhoto> all) => GridView.builder(
    padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + AppSpacing.lg),
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 180,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childAspectRatio: 1.15,
    ),
    itemCount: all.isEmpty ? 8 : all.length,
    itemBuilder: (_, i) => all.isEmpty
        ? const ClipRRect(
            borderRadius: AppRadii.mdAll,
            child: ColoredBox(color: Colors.black12),
          )
        : _tile(all[i], i),
  );

  Widget _tile(StockPhoto s, int i) => Entrance(
    order: i,
    child: Semantics(
      button: true,
      label: 'Free photo ${i + 1}, by ${s.by}',
      excludeSemantics: true,
      child: PressScale(
        child: GestureDetector(
          onTap: () => unawaited(_take(s)),
          child: ClipRRect(
            borderRadius: AppRadii.mdAll,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: AppColors.surfaceVariant),
                CachedNetworkImage(imageUrl: s.small, httpHeaders: StockPhoto.headers, fit: BoxFit.cover, errorWidget: (_, _, _) => const SizedBox()),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00000000), Color(0x99000000)],
                      ),
                    ),
                    child: Text(
                      s.by,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white),
                    ),
                  ),
                ),
                if (identical(_taking, s))
                  const ColoredBox(
                    color: Color(0x66000000),
                    child: Center(
                      child: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
