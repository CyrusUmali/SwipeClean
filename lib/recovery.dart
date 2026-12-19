import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import 'sizes.dart';
import 'ui.dart';
import 'store.dart';

/// A safety net for Android, where deleting a photo is permanent.
///
/// Before something is deleted, a copy goes into this app's private storage
/// for [keepDays] days. Restoring saves the copy back into the gallery. The
/// copy uses space until it expires, so freed storage only shows up after that.
class RecoveryService {
  static const keepDays = 7;
  static const maxBytes = 100 * 1024 * 1024; // bigger files aren't copied

  static Future<Directory> _dir() async {
    final base = await getApplicationDocumentsDirectory();
    final d = Directory('${base.path}/recovery');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Copies [a] aside. Returns false if it couldn't (too big, unreadable).
  static Future<bool> backup(AppStore store, AssetEntity a) async {
    try {
      final f = await a.originFile;
      if (f == null) return false;
      final size = await f.length();
      if (size > maxBytes) return false;

      final isVideo = a.type == AssetType.video;
      var title = 'item_${a.id}';
      try {
        title = await a.titleAsync;
      } catch (_) {}
      title = title.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      if (!title.contains('.')) title += isVideo ? '.mp4' : '.jpg';

      final dir = await _dir();
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final path = '${dir.path}/${stamp}_$title';
      await f.copy(path);

      store.recovery.add({
        'assetId': a.id,
        'path': path,
        'title': title,
        'video': isVideo,
        'deletedMs': DateTime.now().millisecondsSinceEpoch,
        'size': size,
      });
      await store.saveRecovery();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Drops copies whose originals were NOT deleted (e.g. the user tapped
  /// "Don't allow" in the system dialog), so nothing is stored for no reason.
  static Future<void> dropForAssets(AppStore store, Set<String> assetIds) async {
    final drop = store.recovery.where((r) => assetIds.contains(r['assetId'])).toList();
    for (final r in drop) {
      await _deleteFile(r['path'] as String);
      store.recovery.remove(r);
    }
    if (drop.isNotEmpty) await store.saveRecovery();
  }

  static Future<void> purgeExpired(AppStore store) async {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: keepDays))
        .millisecondsSinceEpoch;
    final old = store.recovery.where((r) => (r['deletedMs'] as int) < cutoff).toList();
    for (final r in old) {
      await _deleteFile(r['path'] as String);
      store.recovery.remove(r);
    }
    if (old.isNotEmpty) await store.saveRecovery();
  }

  /// Saves the copy back into the gallery. The restored item gets a new
  /// "date added"; the original capture date can't be restored.
  static Future<bool> restore(AppStore store, Map<String, dynamic> r) async {
    try {
      final path = r['path'] as String;
      final title = r['title'] as String;
      if (!await File(path).exists()) return false;
      if (r['video'] == true) {
        await PhotoManager.editor.saveVideo(File(path), title: title);
      } else {
        await PhotoManager.editor.saveImageWithPath(path, title: title);
      }
      await discard(store, r);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> discard(AppStore store, Map<String, dynamic> r) async {
    await _deleteFile(r['path'] as String);
    store.recovery.remove(r);
    await store.saveRecovery();
  }

  static Future<void> _deleteFile(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

class RecoveryPage extends StatefulWidget {
  const RecoveryPage({super.key, required this.store});
  final AppStore store;

  @override
  State<RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends State<RecoveryPage> {
  AppStore get store => widget.store;

  List<Map<String, dynamic>> get _items =>
      List.of(store.recovery)..sort((a, b) => (b['deletedMs'] as int).compareTo(a['deletedMs'] as int));

  int _daysLeft(Map<String, dynamic> r) {
    final deleted = DateTime.fromMillisecondsSinceEpoch(r['deletedMs'] as int);
    final left = RecoveryService.keepDays - DateTime.now().difference(deleted).inDays;
    return left < 0 ? 0 : left;
  }

  Future<void> _restore(Map<String, dynamic> r) async {
    final ok = await RecoveryService.restore(store, r);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? 'Restored to your gallery.' : 'Could not restore this item.')));
  }

  Future<void> _emptyAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Delete these for good?'),
        content: const Text('The recovery copies will be removed and cannot be restored.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete for good')),
        ],
      ),
    );
    if (ok != true) return;
    for (final r in List.of(store.recovery)) {
      await RecoveryService.discard(store, r);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final total = items.fold<int>(0, (n, r) => n + (r['size'] as int));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Recently deleted'),
        actions: [
          if (items.isNotEmpty)
            TextButton(onPressed: _emptyAll, child: const Text('EMPTY')),
        ],
      ),
      body: items.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Nothing here. When recovery copies are on, deleted items wait here for 7 days.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '${items.length} item${items.length == 1 ? '' : 's'} · ${formatBytes(total)} of storage used until they expire.\n'
                    'Restored items get a new "date added".',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppPalette.of(context).muted, fontSize: 13),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: items.length,
                    itemBuilder: (context, i) {
                      final r = items[i];
                      final left = _daysLeft(r);
                      return ListTile(
                        leading: SizedBox(
                          width: 56,
                          height: 56,
                          child: r['video'] == true
                              ? const Icon(AppIcons.video, size: 32)
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.file(File(r['path'] as String),
                                      fit: BoxFit.cover,
                                      cacheWidth: 150,
                                      errorBuilder: (_, __, ___) =>
                                          const Icon(Icons.image_not_supported)),
                                ),
                        ),
                        title: Text(r['title'] as String, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                            '${formatBytes(r['size'] as int)} · $left day${left == 1 ? '' : 's'} left'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                                onPressed: () => _restore(r),
                                child: const Text('RESTORE')),
                            IconButton(
                              tooltip: 'Delete for good',
                              icon: const Icon(Icons.delete_forever_outlined),
                              onPressed: () async {
                                await RecoveryService.discard(store, r);
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
