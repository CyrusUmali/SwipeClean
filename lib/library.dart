import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

class Folder {
  const Folder(this.id, this.name, this.count);
  final String id;
  final String name;
  final int count;
}

enum SortOrder {
  random('Random'),
  newest('Newest'),
  oldest('Oldest'),
  largest('Largest');

  const SortOrder(this.label);
  final String label;
}

enum MediaKind {
  photos('Photos', RequestType.image),
  videos('Videos', RequestType.video),
  all('Both', RequestType.common);

  const MediaKind(this.label, this.requestType);
  final String label;
  final RequestType requestType;
}

class PhotoFilter {
  const PhotoFilter({
    this.folder,
    this.range,
    this.order = SortOrder.random,
    this.kind = MediaKind.photos,
    this.laterOnly = false,
  });

  final Folder? folder; // null = everything
  final DateTimeRange? range; // null = any time
  final SortOrder order;
  final MediaKind kind;
  final bool laterOnly; // show only items parked with "Sort later"

  PhotoFilter copyWith({
    Object? folder = _keep,
    Object? range = _keep,
    SortOrder? order,
    MediaKind? kind,
    bool? laterOnly,
  }) =>
      PhotoFilter(
        folder: identical(folder, _keep) ? this.folder : folder as Folder?,
        range: identical(range, _keep) ? this.range : range as DateTimeRange?,
        order: order ?? this.order,
        kind: kind ?? this.kind,
        laterOnly: laterOnly ?? this.laterOnly,
      );

  static const _keep = Object();

  String get label {
    if (laterOnly) return 'Sort later';
    if (folder != null) return folder!.name;
    return switch (kind) {
      MediaKind.photos => 'All photos',
      MediaKind.videos => 'All videos',
      MediaKind.all => 'Photos & videos',
    };
  }
}

/// Lists every album that contains at least one item of [kind].
Future<List<Folder>> loadFolders({MediaKind kind = MediaKind.photos}) async {
  final paths = await PhotoManager.getAssetPathList(
    type: kind.requestType,
    onlyAll: false,
  );
  final folders = <Folder>[];
  for (final p in paths) {
    final count = await p.assetCountAsync;
    if (count > 0) folders.add(Folder(p.id, p.name, count));
  }
  folders.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return folders;
}

Folder? findScreenshots(List<Folder> folders) =>
    folders.where((f) => f.name.toLowerCase().contains('screenshot')).firstOrNull;

/// Loads all items matching the filter. Only lightweight entities are
/// created here; pixels are loaded lazily when a card is shown.
Future<List<AssetEntity>> loadPhotos(PhotoFilter f) async {
  final options = FilterOptionGroup();
  final range = f.range;
  if (range != null) {
    options.createTimeCond = DateTimeCond(
      min: DateTime(range.start.year, range.start.month, range.start.day),
      max: DateTime(range.end.year, range.end.month, range.end.day, 23, 59, 59),
    );
  }
  options.addOrderOption(
    OrderOption(
        type: OrderOptionType.createDate, asc: f.order == SortOrder.oldest),
  );

  final folder = f.folder;
  final paths = await PhotoManager.getAssetPathList(
    type: f.kind.requestType,
    onlyAll: folder == null,
    filterOption: options,
  );
  if (paths.isEmpty) return [];

  final AssetPathEntity? path = folder == null
      ? paths.first
      : paths.where((p) => p.id == folder.id).firstOrNull;
  if (path == null) return [];

  final count = await path.assetCountAsync;
  if (count == 0) return [];
  final list = await path.getAssetListRange(start: 0, end: count);

  // "Largest" is a cheap stand-in for file size: pixels, times length for videos.
  if (f.order == SortOrder.largest) {
    int score(AssetEntity a) => a.width * a.height *
        (a.type == AssetType.video ? (a.duration < 1 ? 1 : a.duration) : 1);
    list.sort((a, b) => score(b).compareTo(score(a)));
  }
  if (f.order == SortOrder.random) list.shuffle();
  return list;
}
