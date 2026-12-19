import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import 'sizes.dart';
import 'store.dart';
import 'swipe_card.dart';
import 'ui.dart';
import 'viewer.dart';

/// Returns [sharpness, brightness] for a photo, or null if it can't be read.
///
/// Sharpness is the variance of a Laplacian (edge) filter on a small greyscale
/// copy: sharp photos have strong edges, blurry ones have weak edges.
/// Brightness is the average grey level, 0 (black) to 255 (white).
Future<List<double>?> computeQuality(AssetEntity asset) async {
  try {
    final bytes = await asset.thumbnailDataWithSize(
        const ThumbnailSize(200, 200),
        quality: 70);
    if (bytes == null) return null;

    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 160);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final w = image.width, h = image.height;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    codec.dispose();
    if (data == null || w < 3 || h < 3) return null;

    final grey = Float32List(w * h);
    var sum = 0.0;
    for (var i = 0; i < w * h; i++) {
      final g = 0.299 * data.getUint8(i * 4) +
          0.587 * data.getUint8(i * 4 + 1) +
          0.114 * data.getUint8(i * 4 + 2);
      grey[i] = g;
      sum += g;
    }

    var lSum = 0.0, lSq = 0.0;
    var n = 0;
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final c = y * w + x;
        final v = 4 * grey[c] - grey[c - 1] - grey[c + 1] - grey[c - w] - grey[c + w];
        lSum += v;
        lSq += v * v;
        n++;
      }
    }
    final mean = lSum / n;
    return [lSq / n - mean * mean, sum / (w * h)];
  } catch (_) {
    return null;
  }
}

enum _Mode { blurry, dark }

enum _Strength {
  veryBlurry('Very blurry', 25),
  blurry('Blurry', 60),
  soft('Soft', 120);

  const _Strength(this.label, this.limit);
  final String label;
  final double limit;
}

const _darkLimit = 40.0; // average grey level below this = "too dark"

enum _Phase { intro, scanning, results }

class QualityPage extends StatefulWidget {
  const QualityPage(
      {super.key, required this.assets, required this.store, required this.scope});
  final List<AssetEntity> assets; // photos only
  final AppStore store;
  final String scope;

  @override
  State<QualityPage> createState() => _QualityPageState();
}

class _QualityPageState extends State<QualityPage> {
  _Phase _phase = _Phase.intro;
  _Mode _mode = _Mode.blurry;
  _Strength _strength = _Strength.blurry;
  int _done = 0;
  int _toScan = 0;
  bool _cancelled = false;
  List<AssetEntity> _found = [];
  Set<String> _selected = {};

  Map<String, List<double>> get _q => widget.store.quality;

  int get _alreadyScanned => widget.assets.where((a) => _q.containsKey(a.id)).length;

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _scan() async {
    final todo = widget.assets.where((a) => !_q.containsKey(a.id)).toList();
    setState(() {
      _phase = _Phase.scanning;
      _done = 0;
      _toScan = todo.length;
    });
    var next = 0;

    Future<void> worker() async {
      while (!_cancelled && next < todo.length) {
        final a = todo[next++];
        final r = await computeQuality(a);
        if (r != null) _q[a.id] = r;
        if (mounted && ++_done % 10 == 0) setState(() {});
      }
    }

    await Future.wait(List.generate(6, (_) => worker()));
    if (_cancelled || !mounted) return;
    await widget.store.saveQuality();
    _refilter();
    setState(() => _phase = _Phase.results);
  }

  /// Recomputes the list for the current mode and strength. Everything found
  /// starts selected; untick the ones you want to keep.
  void _refilter() {
    final scored = widget.assets.where((a) => _q.containsKey(a.id)).toList();
    List<AssetEntity> found;
    if (_mode == _Mode.blurry) {
      found = scored
          .where((a) => _q[a.id]![0] < _strength.limit && _q[a.id]![1] >= _darkLimit)
          .toList()
        ..sort((a, b) => _q[a.id]![0].compareTo(_q[b.id]![0]));
    } else {
      found = scored.where((a) => _q[a.id]![1] < _darkLimit).toList()
        ..sort((a, b) => _q[a.id]![1].compareTo(_q[b.id]![1]));
    }
    setState(() {
      _found = found;
      _selected = {for (final a in found) a.id};
    });
  }

  List<AssetEntity> get _chosen =>
      [for (final a in _found) if (_selected.contains(a.id)) a];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Find blurry & dark photos')),
        body: switch (_phase) {
          _Phase.intro => _intro(context),
          _Phase.scanning => _scanning(),
          _Phase.results => _results(context),
        },
        bottomNavigationBar: _phase == _Phase.results && _found.isNotEmpty
            ? SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 19, 16),
                  child: TotalSize(
                    assets: _chosen,
                    builder: (context, size) => BrutalButton(
                      icon: AppIcons.trash,
                      onPressed:
                          _chosen.isEmpty ? null : () => Navigator.pop(context, _chosen),
                      label: 'Move ${_chosen.length} to Trash'
                          '${size == null || size.isEmpty ? '' : ' · frees $size'}',
                    ),
                  ),
                ),
              )
            : null,
      );

  Widget _intro(BuildContext context) {
    final n = widget.assets.length;
    final cached = _alreadyScanned;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconBadge(AppIcons.blurry),
            const SizedBox(height: 16),
            const Text('Find blurry & dark photos',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            Text(
              'We\'ll check $n photo${n == 1 ? '' : 's'} in "${widget.scope}" for out-of-focus and very dark shots, '
              'worst first. You choose which to move to Trash. Nothing is deleted until you confirm there.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              cached >= n
                  ? 'These photos were checked before, so results will be instant.'
                  : 'This runs on your phone and nothing is uploaded. Large libraries can take a minute or two.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 24),
            BrutalButton(
              onPressed: n == 0 ? null : _scan,
              icon: AppIcons.search,
              label: 'Start scan',
            ),
          ],
        ),
      ),
    );
  }

  Widget _scanning() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 240,
              child: LinearProgressIndicator(
                  value: _toScan <= 0 ? null : (_done >= _toScan ? 1.0 : _done / _toScan)),
            ),
            const SizedBox(height: 14),
            Text('Checking photos… ${_done > _toScan ? _toScan : _done} of $_toScan'),
            const SizedBox(height: 4),
            const Hint('Keep this screen open'),
          ],
        ),
      );

  Widget _results(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: SegmentedButton<_Mode>(
            segments: const [
              ButtonSegment(value: _Mode.blurry, label: Text('Blurry')),
              ButtonSegment(value: _Mode.dark, label: Text('Too dark')),
            ],
            selected: {_mode},
            onSelectionChanged: (s) {
              _mode = s.first;
              _refilter();
            },
          ),
        ),
        if (_mode == _Mode.blurry)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: SegmentedButton<_Strength>(
              segments: [
                for (final s in _Strength.values)
                  ButtonSegment(value: s, label: Text(s.label)),
              ],
              selected: {_strength},
              onSelectionChanged: (s) {
                _strength = s.first;
                _refilter();
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(10),
          child: Text(
            _found.isEmpty
                ? 'Nothing found at this setting.'
                : '${_found.length} found, worst first. Tap to untick, long-press to zoom.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        if (_found.isNotEmpty && _mode == _Mode.blurry)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Plain walls, flat screenshots and night shots can look blurry to the scan, so check before moving them.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(8),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
            ),
            itemCount: _found.length,
            itemBuilder: (context, i) {
              final a = _found[i];
              final on = _selected.contains(a.id);
              return _QTile(
                key: ValueKey(a.id),
                asset: a,
                selected: on,
                onTap: () => setState(() => on ? _selected.remove(a.id) : _selected.add(a.id)),
                onZoom: () => openViewer(context, a),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _QTile extends StatefulWidget {
  const _QTile(
      {super.key,
      required this.asset,
      required this.selected,
      required this.onTap,
      required this.onZoom});
  final AssetEntity asset;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onZoom;

  @override
  State<_QTile> createState() => _QTileState();
}

class _QTileState extends State<_QTile> {
  late final Future<Uint8List?> _data =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize.square(300));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: widget.onZoom,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<Uint8List?>(
              future: _data,
              builder: (_, snap) => snap.data == null
                  ? ColoredBox(color: scheme.surfaceContainerHigh)
                  : Image.memory(snap.data!, fit: BoxFit.cover),
            ),
            if (!widget.selected) Container(color: Colors.black54),
            Positioned(
              top: 6,
              right: 6,
              child: CircleAvatar(
                radius: 11,
                backgroundColor: widget.selected ? kDeleteColor : Colors.black54,
                child: Icon(widget.selected ? Icons.check : Icons.close,
                    size: 14, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
