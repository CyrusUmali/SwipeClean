import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import 'sizes.dart';
import 'swipe_card.dart';
import 'ui.dart';
import 'viewer.dart';

/// Grid of everything marked for deletion. Tap an item to keep it instead.
class ReviewPage extends StatelessWidget {
  const ReviewPage({
    super.key,
    required this.marked,
    required this.recoveryOn,
    required this.onRestore,
    required this.onDelete,
  });

  final ValueListenable<List<AssetEntity>> marked;
  final bool recoveryOn;
  final void Function(AssetEntity) onRestore;
  final Future<void> Function() onDelete;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<AssetEntity>>(
      valueListenable: marked,
      builder: (context, items, _) => Scaffold(
        appBar: AppBar(title: Text('Trash (${items.length})')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Hint(
                items.isEmpty
                    ? 'Nothing marked yet. Swipe left on photos to add them.'
                    : recoveryOn
                        ? 'Nothing is deleted until you press the red button. Afterwards you can restore items for 7 days from Settings > Recently deleted.\nTap an item to keep it instead, long-press to zoom.'
                        : 'Nothing is deleted until you press the red button.\nTap an item to keep it instead, long-press to zoom.',
                align: TextAlign.center,
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                ),
                itemCount: items.length,
                itemBuilder: (context, i) => _Thumb(
                  key: ValueKey(items[i].id),
                  asset: items[i],
                  onTap: () => onRestore(items[i]),
                ),
              ),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 19, 16),
            child: TotalSize(
              assets: items,
              builder: (context, size) => BrutalButton(
                color: kDeleteColor,
                icon: AppIcons.trash,
                label: 'Delete ${items.length} item${items.length == 1 ? '' : 's'}'
                    '${size == null ? ' · calculating size…' : size.isEmpty ? '' : recoveryOn ? ' · frees $size in 7 days' : ' · frees $size'}',
                onPressed: items.isEmpty ? null : onDelete,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Thumb extends StatefulWidget {
  const _Thumb({super.key, required this.asset, required this.onTap});
  final AssetEntity asset;
  final VoidCallback onTap;

  @override
  State<_Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<_Thumb> {
  late final Future<Uint8List?> _data =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize.square(250));

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: widget.onTap,
        onLongPress: () => openViewer(context, widget.asset),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AppPalette.of(context).ink, width: 2),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Stack(
              fit: StackFit.expand,
              children: [
                FutureBuilder<Uint8List?>(
                  future: _data,
                  builder: (context, snap) => snap.data == null
                      ? ColoredBox(
                          color: Theme.of(context).colorScheme.surfaceContainerHigh)
                      : Image.memory(snap.data!, fit: BoxFit.cover),
                ),
                if (widget.asset.type == AssetType.video)
                  const Positioned(
                      left: 4,
                      bottom: 4,
                      child: Icon(AppIcons.video, size: 18, color: Colors.white)),
              ],
            ),
          ),
        ),
      );
}
