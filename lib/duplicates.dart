import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import 'sizes.dart';
import 'store.dart';
import 'swipe_card.dart';
import 'ui.dart';
import 'viewer.dart';

/// 64-bit "difference hash": shrink the photo to 9x8 grey pixels and record
/// whether each pixel is brighter than its right-hand neighbour. Copies and
/// near-copies (resized, recompressed, slightly edited, burst shots) end up
/// with hashes that differ by only a few bits.
Future<int?> computeHash(AssetEntity asset) async {
  try {
    final bytes = await asset.thumbnailDataWithSize(
        const ThumbnailSize(64, 64),
        quality: 60);
    if (bytes == null) return null;

    final codec =
        await ui.instantiateImageCodec(bytes, targetWidth: 9, targetHeight: 8);
    final frame = await codec.getNextFrame();
    final data = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    frame.image.dispose();
    codec.dispose();
    if (data == null) return null;

    double grey(int x, int y) {
      final i = (y * 9 + x) * 4;
      return 0.299 * data.getUint8(i) +
          0.587 * data.getUint8(i + 1) +
          0.114 * data.getUint8(i + 2);
    }

    var hash = 0;
    var bit = 0;
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        if (grey(x, y) > grey(x + 1, y)) hash |= (1 << bit);
        bit++;
      }
    }
    return hash;
  } catch (_) {
    return null; // unreadable or cloud-only photo: skip it
  }
}

int _hamming(int a, int b) {
  var x = a ^ b;
  var n = 0;
  while (x != 0) {
    x &= x - 1;
    n++;
  }
  return n;
}

/// Runs in a background isolate. args = [List<int> hashes, int maxDistance].
/// Each group is built around its first photo, so groups can't chain together
/// into one big blob of loosely related photos. Returns lists of indexes.
List<List<int>> _cluster(List<Object> args) {
  final hashes = List<int>.from(args[0] as List);
  final maxDist = args[1] as int;
  final taken = List<bool>.filled(hashes.length, false);
  final groups = <List<int>>[];
  for (var i = 0; i < hashes.length; i++) {
    if (taken[i]) continue;
    final group = [i];
    for (var j = i + 1; j < hashes.length; j++) {
      if (!taken[j] && _hamming(hashes[i], hashes[j]) <= maxDist) {
        group.add(j);
        taken[j] = true;
      }
    }
    if (group.length > 1) {
      taken[i] = true;
      groups.add(group);
    }
  }
  return groups;
}

enum Sensitivity {
  exact('Exact copies', 2, 'Identical photos and re-saved copies'),
  similar('Similar', 6, 'Burst shots and near-identical photos'),
  loose('Loose', 10, 'Photos that look broadly alike (check carefully)');

  const Sensitivity(this.label, this.maxDistance, this.hint);
  final String label;
  final int maxDistance;
  final String hint;
}

class DupGroup {
  DupGroup(this.assets) : deleteIds = {for (final a in assets.skip(1)) a.id};
  final List<AssetEntity> assets; // best photo first
  final Set<String> deleteIds;
}

typedef DupResult = ({List<AssetEntity> keep, List<AssetEntity> delete});

enum _Phase { intro, scanning, results }

class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage(
      {super.key, required this.assets, required this.store, required this.scope});
  final List<AssetEntity> assets;
  final AppStore store;
  final String scope; // e.g. "Screenshots", shown on the intro screen

  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  _Phase _phase = _Phase.intro;
  int _done = 0;
  int _toScan = 0;
  bool _cancelled = false;
  Sensitivity _level = Sensitivity.similar;
  List<DupGroup> _groups = [];

  Map<String, int> get _hashes => widget.store.hashes;

  int get _alreadyScanned =>
      widget.assets.where((a) => _hashes.containsKey(a.id)).length;

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _scan() async {
    setState(() {
      _phase = _Phase.scanning;
      _done = 0;
    });
    final todo = widget.assets.where((a) => !_hashes.containsKey(a.id)).toList();
    _toScan = todo.length;
    var next = 0;

    Future<void> worker() async {
      while (!_cancelled && next < todo.length) {
        final asset = todo[next++];
        final h = await computeHash(asset);
        if (h != null) _hashes[asset.id] = h;
        if (mounted && ++_done % 10 == 0) setState(() {});
      }
    }

    // A few photos at a time keeps the UI smooth and memory low.
    await Future.wait(List.generate(6, (_) => worker()));
    if (_cancelled || !mounted) return;
    await widget.store.saveHashes();
    await _regroup();
    if (mounted) setState(() => _phase = _Phase.results);
  }

  Future<void> _regroup() async {
    final hashed = widget.assets.where((a) => _hashes.containsKey(a.id)).toList();
    final indexes = await compute(_cluster,
        <Object>[[for (final a in hashed) _hashes[a.id]!], _level.maxDistance]);
    if (!mounted) return;

    final groups = [
      for (final g in indexes)
        DupGroup(g.map((i) => hashed[i]).toList()
          // keep the highest resolution; on a tie, the oldest
          ..sort((a, b) {
            final byPixels = (b.width * b.height).compareTo(a.width * a.height);
            if (byPixels != 0) return byPixels;
            // Same resolution (e.g. a burst): prefer the sharper shot if the
            // blur scan has been run on these photos.
            final qa = widget.store.quality[a.id]?[0];
            final qb = widget.store.quality[b.id]?[0];
            if (qa != null && qb != null && qa != qb) return qb.compareTo(qa);
            return a.createDateTime.compareTo(b.createDateTime);
          }))
    ]..sort((a, b) => b.assets.length.compareTo(a.assets.length));

    setState(() => _groups = groups);
  }

  List<AssetEntity> get _deleting => [
        for (final g in _groups)
          for (final a in g.assets)
            if (g.deleteIds.contains(a.id)) a
      ];

  void _toggle(DupGroup g, AssetEntity a) {
    setState(() {
      if (g.deleteIds.contains(a.id)) {
        g.deleteIds.remove(a.id);
      } else if (g.deleteIds.length < g.assets.length - 1) {
        g.deleteIds.add(a.id); // always leave at least one photo to keep
      }
    });
  }

  void _apply() {
    final keep = <AssetEntity>[];
    final delete = <AssetEntity>[];
    for (final g in _groups) {
      for (final a in g.assets) {
        (g.deleteIds.contains(a.id) ? delete : keep).add(a);
      }
    }
    Navigator.pop<DupResult>(context, (keep: keep, delete: delete));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Find duplicates')),
        body: switch (_phase) {
          _Phase.intro => _intro(context),
          _Phase.scanning => _scanning(),
          _Phase.results => _results(context),
        },
        bottomNavigationBar: _phase == _Phase.results && _groups.isNotEmpty
            ? SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 19, 16),
                  child: TotalSize(
                    assets: _deleting,
                    builder: (context, size) => BrutalButton(
                      icon: AppIcons.trash,
                      onPressed: _deleting.isEmpty ? null : _apply,
                      label: 'Move ${_deleting.length} to Trash'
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
            IconBadge(AppIcons.duplicates),
            const SizedBox(height: 16),
            const Text('Find duplicate & similar photos',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            Text(
              'We\'ll compare $n photo${n == 1 ? '' : 's'} in "${widget.scope}" and group the ones that look alike. '
              'In each group the best quality photo is kept and the rest are suggested for deletion. '
              'Nothing is deleted until you confirm in Trash.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              cached >= n
                  ? 'These photos were scanned before, so results will be instant.'
                  : 'This runs on your phone and nothing is uploaded. '
                      '${cached > 0 ? '$cached already scanned. ' : ''}Large libraries can take a minute or two.',
              textAlign: TextAlign.center,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 24),
            BrutalButton(
              onPressed: n < 2 ? null : _scan,
              icon: AppIcons.search,
              label: 'Start scan',
            ),
          ],
        ),
      ),
    );
  }

  Widget _scanning() {
    final todo = _toScan;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 240,
            child: LinearProgressIndicator(
                value: todo <= 0 ? null : (_done >= todo ? 1.0 : _done / todo)),
          ),
          const SizedBox(height: 14),
          Text('Comparing photos… ${_done > todo ? todo : _done} of $todo'),
          const SizedBox(height: 4),
          const Hint('Keep this screen open'),
        ],
      ),
    );
  }

  Widget _results(BuildContext context) {
        final extras = _groups.fold<int>(0, (n, g) => n + g.assets.length - 1);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: SegmentedButton<Sensitivity>(
            segments: [
              for (final s in Sensitivity.values)
                ButtonSegment(value: s, label: Text(s.label)),
            ],
            selected: {_level},
            onSelectionChanged: (s) {
              setState(() => _level = s.first);
              _regroup();
            },
          ),
        ),
        Hint(_level.hint),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            _groups.isEmpty
                ? 'No duplicates found at this setting.'
                : '${_groups.length} group${_groups.length == 1 ? '' : 's'} · $extras extra photo${extras == 1 ? '' : 's'}.\n'
                    'Green = keep, red = delete. Tap a photo to switch, long-press to zoom.',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _groups.length,
            itemBuilder: (context, i) =>
                _GroupCard(group: _groups[i], onTap: _toggle),
          ),
        ),
      ],
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group, required this.onTap});
  final DupGroup group;
  final void Function(DupGroup, AssetEntity) onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 20, 10),
        child: BrutalBox(
          padding: const EdgeInsets.all(10),
          child: SizedBox(
            height: 150,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final a in group.assets)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _Tile(
                      asset: a,
                      willDelete: group.deleteIds.contains(a.id),
                      onTap: () => onTap(group, a),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
}

class _Tile extends StatefulWidget {
  const _Tile(
      {required this.asset, required this.willDelete, required this.onTap});
  final AssetEntity asset;
  final bool willDelete;
  final VoidCallback onTap;

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> {
  late final Future<Uint8List?> _data =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize.square(300));

  @override
  Widget build(BuildContext context) {
    final color = widget.willDelete ? kDeleteColor : kKeepColor;
    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: () => openViewer(context, widget.asset),
      child: AspectRatio(
        aspectRatio: 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Stack(
            fit: StackFit.expand,
            children: [
              FutureBuilder<Uint8List?>(
                future: _data,
                builder: (_, snap) => snap.data == null
                    ? ColoredBox(
                        color: Theme.of(context).colorScheme.surfaceContainerHigh)
                    : Image.memory(snap.data!, fit: BoxFit.cover),
              ),
              if (widget.willDelete) Container(color: Colors.black45),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  color: color,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    '${widget.willDelete ? 'DELETE' : 'KEEP'} · '
                    '${widget.asset.width}×${widget.asset.height}',
                    textAlign: TextAlign.center,
                    style: mono(
                        size: 10,
                        weight: FontWeight.w700,
                        color: Colors.white,
                        spacing: 0.2),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
