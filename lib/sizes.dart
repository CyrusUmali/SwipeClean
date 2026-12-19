import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

String formatBytes(int b) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var v = b.toDouble();
  var i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i < 2 ? 0 : 1)} ${units[i]}';
}

/// Reads real file sizes (cached). On iOS, photos that live only in iCloud are
/// skipped rather than downloaded, so the total can be a little low.
class SizeService {
  static final _cache = <String, int?>{};

  static Future<int?> sizeOf(AssetEntity a) async {
    if (_cache.containsKey(a.id)) return _cache[a.id];
    int? size;
    // On iOS, measuring a video means exporting a copy, which is too slow.
    if (Platform.isIOS && a.type == AssetType.video) return _cache[a.id] = null;
    try {
      final available =
          Platform.isIOS ? await a.isLocallyAvailable(isOrigin: true) : true;
      if (available) size = await (await a.originFile)?.length();
    } catch (_) {}
    return _cache[a.id] = size;
  }

  /// iOS copies files into a cache when reading them; clean that up.
  static Future<void> cleanUp() async {
    if (Platform.isIOS) await PhotoManager.clearFileCache();
  }
}

/// Shows the combined size of [assets]. [builder] gets null while calculating,
/// or text like "≈ 48 MB" once known ("" if nothing could be measured).
class TotalSize extends StatefulWidget {
  const TotalSize({super.key, required this.assets, required this.builder});
  final List<AssetEntity> assets;
  final Widget Function(BuildContext context, String? size) builder;

  @override
  State<TotalSize> createState() => _TotalSizeState();
}

class _TotalSizeState extends State<TotalSize> {
  String? _text;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _compute();
  }

  @override
  void didUpdateWidget(TotalSize old) {
    super.didUpdateWidget(old);
    final a = widget.assets.map((e) => e.id).join(',');
    final b = old.assets.map((e) => e.id).join(',');
    if (a != b) _compute();
  }

  Future<void> _compute() async {
    final run = ++_run;
    final list = List<AssetEntity>.of(widget.assets);
    setState(() => _text = null);
    var total = 0;
    var unknown = 0;
    for (final a in list) {
      if (run != _run || !mounted) return;
      final s = await SizeService.sizeOf(a);
      if (s == null) {
        unknown++;
      } else {
        total += s;
      }
    }
    if (run != _run || !mounted) return;
    unawaited(SizeService.cleanUp());
    setState(() => _text = total == 0
        ? ''
        : '${unknown > 0 ? 'at least ' : '≈ '}${formatBytes(total)}');
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _text);
}
