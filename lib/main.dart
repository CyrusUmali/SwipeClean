import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'duplicates.dart';
import 'filter_page.dart';
import 'library.dart';
import 'quality.dart';
import 'recovery.dart';
import 'review_page.dart';
import 'settings_page.dart';
import 'sizes.dart';
import 'stats.dart';
import 'store.dart';
import 'swipe_card.dart';
import 'ui.dart';
import 'viewer.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: binding); // keep splash up

  // Do the loading and the minimum display time together,
  // so the splash lasts 2 seconds in total, not 2 seconds plus loading.
  final results = await Future.wait([
    AppStore.load(),
    Future<void>.delayed(const Duration(seconds: 2)),
  ]);
  final store = results[0] as AppStore;

  runApp(SwipeCleanApp(store: store));
  FlutterNativeSplash.remove(); // splash goes away once the app is drawn
}

class SwipeCleanApp extends StatelessWidget {
  const SwipeCleanApp({super.key, required this.store});
  final AppStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => MaterialApp(
      title: 'SwipeClean',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(store, Brightness.light),
      darkTheme: buildTheme(store, Brightness.dark),
      themeMode: store.mode.material,
      home: HomePage(store: store),
    ),
  );
}

class Decision {
  Decision(this.asset, this.action, this.wasLater);
  final AssetEntity asset;
  final SwipeAction action;
  final bool
  wasLater; // it was already parked in "Sort later" before this swipe
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});
  final AppStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  AppStore get store => widget.store;

  PermissionState? _permission;
  PhotoFilter _filter = const PhotoFilter();
  List<AssetEntity> _assets = [];
  final List<AssetEntity> _trash = [];
  final List<Decision> _undoStack = [];
  final _marked = ValueNotifier<List<AssetEntity>>([]);
  // One key per photo so every card starts with fresh drag state.
  final _cardKeys = <String, GlobalKey<SwipeCardState>>{};
  bool _loading = true;
  bool _toolsOpen = false; // "Smart tools" (duplicates / blurry) expander
  final _shareKey = GlobalKey();
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    _requestPermission();
  }

  Future<void> _requestPermission() async {
    final p = await PhotoManager.requestPermissionExtend();
    if (!mounted) return;
    setState(() => _permission = p);
    if (p.hasAccess) {
      await RecoveryService.purgeExpired(store);
      await _restoreTrash();
      _reload();
    }
  }

  /// Brings back items that were marked for deletion in an earlier session.
  Future<void> _restoreTrash() async {
    final restored = <AssetEntity>[];
    for (final id in store.trashIds) {
      final a = await AssetEntity.fromId(id);
      if (a != null) restored.add(a); // gone from the library: drop it
    }
    if (!mounted) return;
    _trash
      ..clear()
      ..addAll(restored);
    _syncTrash();
    await _persist();
    setState(() {});
  }

  Future<void> _reload() async {
    final token = ++_loadToken; // ignore results of older, slower loads
    setState(() => _loading = true);
    try {
      // "Sort later" looks across everything, whatever folder/date is selected.
      final f = _filter.laterOnly
          ? const PhotoFilter(kind: MediaKind.all, laterOnly: true)
          : _filter;
      final result = await loadPhotos(f);
      if (!mounted || token != _loadToken) return;
      setState(() => _assets = result);
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      setState(() => _assets = []);
      _toast('Could not load photos: $e');
    } finally {
      if (mounted && token == _loadToken) setState(() => _loading = false);
    }
  }

  /// Items still waiting for a decision.
  List<AssetEntity> get _deck {
    final trashed = {for (final a in _trash) a.id};
    return _assets.where((a) {
      if (trashed.contains(a.id) || store.kept.contains(a.id)) return false;
      final parked = store.later.contains(a.id);
      return _filter.laterOnly ? parked : !parked;
    }).toList();
  }

  List<AssetEntity> get _deckPhotos =>
      _deck.where((a) => a.type == AssetType.image).toList();

  void _syncTrash() => _marked.value = List.of(_trash);

  Future<void> _persist() {
    store.trashIds = [for (final a in _trash) a.id];
    return store.saveDecisions();
  }

  void _onSwiped(AssetEntity asset, SwipeAction action) {
    final wasLater = store.later.contains(asset.id);
    setState(() {
      switch (action) {
        case SwipeAction.keep:
          store.kept.add(asset.id);
          store.later.remove(asset.id);
        case SwipeAction.delete:
          _trash.add(asset);
          store.later.remove(asset.id);
        case SwipeAction.later:
          store.later.add(asset.id);
          if (wasLater) {
            // already parked: send it to the back of this queue
            _assets.removeWhere((a) => a.id == asset.id);
            _assets.add(asset);
          }
      }
      _undoStack.add(Decision(asset, action, wasLater));
    });
    if (action != SwipeAction.later) store.recordCleared(1);
    _syncTrash();
    _persist();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    final d = _undoStack.removeLast();
    setState(() {
      store.kept.remove(d.asset.id);
      _trash.removeWhere((a) => a.id == d.asset.id);
      store.later.remove(d.asset.id);
      if (d.wasLater) store.later.add(d.asset.id);
    });
    if (d.action != SwipeAction.later) store.recordCleared(-1);
    _syncTrash();
    _persist();
  }

  void _restore(AssetEntity asset) {
    setState(() {
      _trash.removeWhere((a) => a.id == asset.id);
      store.kept.add(asset.id);
    });
    _syncTrash();
    _persist();
  }

  Future<T> _withSpinner<T>(Future<T> Function() job) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(child: CircularProgressIndicator()),
      ),
    );
    try {
      return await job();
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
  }

  Future<void> _deleteMarked() async {
    final items = List<AssetEntity>.of(_trash);
    if (items.isEmpty) return;

    // 1. Measure sizes (for stats) and make recovery copies if switched on.
    final sizes = <String, int>{};
    var notBackedUp = 0;
    var backedUp = 0;
    await _withSpinner(() async {
      for (final a in items) {
        sizes[a.id] = await SizeService.sizeOf(a) ?? 0;
        if (store.recoveryOn) {
          await RecoveryService.backup(store, a) ? backedUp++ : notBackedUp++;
        }
      }
      await SizeService.cleanUp();
    });
    if (!mounted) return;

    // 2. Delete. Batched because Android limits how many files one request holds.
    final ids = items.map((a) => a.id).toList();
    final deleted = <String>{};
    try {
      for (var i = 0; i < ids.length; i += 200) {
        final end = i + 200 > ids.length ? ids.length : i + 200;
        deleted.addAll(
          await PhotoManager.editor.deleteWithIds(ids.sublist(i, end)),
        );
      }
    } catch (e) {
      _toast('Delete failed: $e');
    }
    if (!mounted) return;

    // 3. Tidy up: no recovery copies for items that are still there.
    final stillThere = ids.toSet()..removeAll(deleted);
    if (store.recoveryOn && stillThere.isNotEmpty) {
      await RecoveryService.dropForAssets(store, stillThere);
    }
    setState(() {
      _assets.removeWhere((a) => deleted.contains(a.id));
      _trash.removeWhere((a) => deleted.contains(a.id));
      _undoStack.removeWhere((d) => deleted.contains(d.asset.id));
    });
    _syncTrash();
    _persist();

    if (deleted.isEmpty) {
      _toast('Not deleted. Your selection is still saved.');
      return;
    }
    final bytes = deleted.fold<int>(0, (n, id) => n + (sizes[id] ?? 0));
    store.recordDeleted(deleted.length, bytes);

    final note = StringBuffer(
      'Deleted ${deleted.length} item${deleted.length == 1 ? '' : 's'}.',
    );
    if (store.recoveryOn && backedUp > 0)
      note.write(' Recoverable for 7 days.');
    if (notBackedUp > 0)
      note.write(' $notBackedUp too large or unreadable to back up.');
    _toast(
      note.toString(),
      actionLabel: store.recoveryOn && backedUp > 0 ? 'View' : null,
      onAction: _openRecovery,
    );
    if (_trash.isEmpty) Navigator.of(context).maybePop();
  }

  Future<void> _openFilter() async {
    final result = await Navigator.of(context).push<PhotoFilter>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            FilterPage(initial: _filter, laterCount: store.later.length),
      ),
    );
    if (result != null) {
      setState(() => _filter = result);
      _reload();
    }
  }

  /// Moves chosen items into Trash and counts them as cleared.
  void _moveToTrash(
    List<AssetEntity> items, {
    List<AssetEntity> keep = const [],
  }) {
    final trashed = {for (final a in _trash) a.id};
    var added = 0;
    setState(() {
      store.kept.addAll(keep.map((a) => a.id));
      for (final a in items) {
        store.later.remove(a.id);
        if (trashed.add(a.id)) {
          _trash.add(a);
          added++;
        }
      }
    });
    if (added > 0) store.recordCleared(added);
    _syncTrash();
    _persist();
  }

  Future<void> _openDuplicates() async {
    setState(() => _toolsOpen = false);
    final result = await Navigator.of(context).push<DupResult>(
      MaterialPageRoute(
        builder: (_) => DuplicatesPage(
          assets: _deckPhotos,
          store: store,
          scope: _filter.label,
        ),
      ),
    );
    if (result == null || !mounted) return;
    _moveToTrash(result.delete, keep: result.keep);
    _toast('${result.delete.length} duplicates moved to Trash.');
  }

  Future<void> _openQuality() async {
    setState(() => _toolsOpen = false);
    final result = await Navigator.of(context).push<List<AssetEntity>>(
      MaterialPageRoute(
        builder: (_) => QualityPage(
          assets: _deckPhotos,
          store: store,
          scope: _filter.label,
        ),
      ),
    );
    if (result == null || !mounted) return;
    _moveToTrash(result);
    _toast('${result.length} photos moved to Trash.');
  }

  /// Opens the system share sheet for the photo or video on top of the deck.
  Future<void> _shareTop() async {
    final deck = _deck;
    if (deck.isEmpty) return;
    final asset = deck.first;
    Rect? origin; // iPad needs an anchor for the share popover
    final box = _shareKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      origin = box.localToGlobal(Offset.zero) & box.size;
    }
    try {
      final file = await asset.originFile;
      if (file == null) {
        _toast('Could not open this item to share.');
        return;
      }
      await Share.shareXFiles([XFile(file.path)], sharePositionOrigin: origin);
    } catch (e) {
      _toast('Could not share: $e');
    }
  }

  bool get _isFiltered =>
      _filter.laterOnly ||
      _filter.folder != null ||
      _filter.range != null ||
      _filter.kind != MediaKind.photos ||
      // _filter.order != SortOrder.newest;
      _filter.order != SortOrder.random;

  void _openReview() => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => ReviewPage(
        marked: _marked,
        recoveryOn: store.recoveryOn,
        onRestore: _restore,
        onDelete: _deleteMarked,
      ),
    ),
  );

  void _openRecovery() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => RecoveryPage(store: store)));

  void _openStats() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => StatsPage(store: store)));

  void _openSettings() => Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) =>
          SettingsPage(store: store, onShowKeptAgain: () => setState(() {})),
    ),
  );

  void _toast(String msg, {String? actionLabel, VoidCallback? onAction}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          action: actionLabel == null
              ? null
              : SnackBarAction(
                  label: actionLabel,
                  onPressed: onAction ?? () {},
                ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final permission = _permission;
    if (permission == null) return const Scaffold();
    if (!permission.hasAccess) return _permissionScreen();

    final deck = _deck;
    final current = deck.isNotEmpty ? deck[0] : null;
    final next = deck.length > 1 ? deck[1] : null;
    final photoCount = deck.where((a) => a.type == AssetType.image).length;
    final canAct = !_loading && current != null;

    return Scaffold(
      body: GridBackground(
        child: Column(
          children: [
            _header(deck.length),
            Expanded(
              child: SafeArea(
                top: false,
                child: Column(
                  children: [
                    if (permission == PermissionState.limited)
                      TextButton(
                        onPressed: () async {
                          await PhotoManager.presentLimited();
                          _reload();
                        },
                        child: const Text(
                          'Limited access. Tap to choose more photos.',
                        ),
                      ),
                    _statusRow(),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      alignment: Alignment.topCenter,
                      child: _toolsOpen
                          ? _toolsPanel(photoCount)
                          : const SizedBox(width: double.infinity),
                    ),
                    _captionBar(
                      current,
                      canUndo: _undoStack.isNotEmpty,
                      canLater: canAct,
                    ),
                    Expanded(child: _deckArea(current, next)),
                    _actionBar(canAct),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---- header: brand, settings, then FILTER / TRASH tabs and the scope ----
  Widget _header(int left) {
    final p = AppPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final scope =
        '${_filter.label} · ${_loading ? '…' : left} left'
        '${_filter.range != null && !_filter.laterOnly ? ' · dated' : ''}';
    return Container(
      decoration: BoxDecoration(
        color: p.bg.withValues(alpha: 0.94),
        border: Border(bottom: BorderSide(color: p.ink, width: 2)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Image.asset(
                          'assets/logo.png',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'SwipeClean',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  SquareIconButton(
                    icon: AppIcons.settings,
                    tooltip: 'Settings',
                    onPressed: _openSettings,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  NavPill(
                    label: 'Filter',
                    icon: AppIcons.filter,
                    active: _isFiltered,
                    onTap: _openFilter,
                  ),
                  const SizedBox(width: 4),
                  NavPill(
                    label: 'Trash',
                    icon: AppIcons.trash,
                    badge: _trash.isEmpty ? null : '${_trash.length}',
                    onTap: _openReview,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      scope.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: mono(size: 10.5, color: p.muted, spacing: 0.8),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- daily progress (tap for stats) + the Smart tools expander ----
  Widget _statusRow() {
    final p = AppPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final goal = store.goal <= 0 ? 1 : store.goal;
    final progress = (store.todayCount / goal).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _openStats,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'TODAY ${store.todayCount}/${store.goal}',
                        style: mono(
                          size: 11,
                          weight: FontWeight.w700,
                          color: p.ink,
                        ),
                      ),
                      if (store.streak > 0) ...[
                        const SizedBox(width: 10),
                        Icon(AppIcons.streak, size: 15, color: scheme.primary),
                        const SizedBox(width: 2),
                        Text(
                          '${store.streak}',
                          style: mono(
                            size: 11,
                            weight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                        ),
                      ],
                      const Spacer(),
                      Icon(AppIcons.stats, size: 15, color: p.muted),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Container(
                    height: 9,
                    decoration: BoxDecoration(
                      color: p.panel,
                      borderRadius: BorderRadius.circular(3),
                      border: Border.all(color: p.ink, width: 1.5),
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: progress,
                        child: Container(color: p.green),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),
          MiniButton(
            label: 'Tools',
            icon: AppIcons.tools,
            active: _toolsOpen,
            trailing: AnimatedRotation(
              turns: _toolsOpen ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              child: Icon(
                AppIcons.chevron,
                size: 18,
                color: _toolsOpen ? const Color(0xFF1F1B16) : p.ink,
              ),
            ),
            onPressed: () => setState(() => _toolsOpen = !_toolsOpen),
          ),
        ],
      ),
    );
  }

  Widget _toolsPanel(int photoCount) {
    final p = AppPalette.of(context);
    Widget tile(
      IconData icon,
      String title,
      String sub,
      Color tint,
      Color line,
      VoidCallback? onTap,
    ) {
      return Expanded(
        child: Opacity(
          opacity: onTap == null ? 0.4 : 1,
          child: BrutalBox(
            dashedColor: line,
            fill: tint,
            onTap: onTap,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, size: 24, color: line),
                const SizedBox(height: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub.toUpperCase(),
                  style: mono(size: 9.5, color: p.muted, spacing: 0.6),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            tile(
              AppIcons.duplicates,
              'Find duplicates',
              'Group look-alikes',
              p.orangeTint,
              scheme.primary,
              _loading || photoCount < 2 ? null : _openDuplicates,
            ),
            const SizedBox(width: 10),
            tile(
              AppIcons.blurry,
              'Find blurry',
              'Out of focus / dark',
              p.greenTint,
              p.green,
              _loading || photoCount < 1 ? null : _openQuality,
            ),
          ],
        ),
      ),
    );
  }

  // ---- Undo (left end) · date (centre) · Later (right end) ----
  Widget _captionBar(
    AssetEntity? current, {
    required bool canUndo,
    required bool canLater,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: Row(
        children: [
          MiniButton(
            label: 'Undo',
            icon: AppIcons.undo,
            onPressed: canUndo ? _undo : null,
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: current == null
                    ? const SizedBox.shrink()
                    : MediaCaption(
                        key: ValueKey('cap-${current.id}'),
                        asset: current,
                      ),
              ),
            ),
          ),
          MiniButton(
            label: 'Later',
            icon: AppIcons.later,
            color: kLaterColor,
            onPressed: canLater ? () => _swipeTop(SwipeAction.later) : null,
          ),
        ],
      ),
    );
  }

  Widget _deckArea(AssetEntity? current, AssetEntity? next) {
    final p = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : current == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.only(left: 5, top: 5),
                child: BrutalBox(
                  tag: 'All clear',
                  padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const IconBadge(AppIcons.check),
                      const SizedBox(height: 16),
                      Text(
                        _filter.laterOnly
                            ? 'Nothing parked for later'
                            : 'Nothing left here',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _filter.laterOnly
                            ? 'Your Sort later pile is empty.'
                            : 'Try another folder or date range.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.muted, fontSize: 15),
                      ),
                      const SizedBox(height: 18),
                      BrutalButton(
                        label: 'Change filter',
                        icon: AppIcons.filter,
                        height: 46,
                        onPressed: _openFilter,
                      ),
                    ],
                  ),
                ),
              ),
            )
          : Stack(
              children: [
                // Next item sits underneath so it is already loaded.
                if (next != null)
                  // right/bottom 5 leaves room for the card's hard shadow
                  Positioned(
                    left: 0,
                    top: 0,
                    right: 5,
                    bottom: 5,
                    child: PhotoView(
                      key: ValueKey('next-${next.id}'),
                      asset: next,
                    ),
                  ),
                Positioned(
                  left: 0,
                  top: 0,
                  right: 5,
                  bottom: 5,
                  child: SwipeCard(
                    key: _cardKeys.putIfAbsent(
                      current.id,
                      GlobalKey<SwipeCardState>.new,
                    ),
                    asset: current,
                    haptics: store.haptics,
                    onTap: () => openViewer(context, current),
                    onSwiped: (action) => _onSwiped(current, action),
                  ),
                ),
              ],
            ),
    );
  }

  // ---- Delete · Share · Keep ----
  Widget _actionBar(bool canAct) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 19, 12),
    child: Row(
      children: [
        Expanded(
          child: BrutalButton(
            label: 'Delete',
            icon: AppIcons.delete,
            color: kDeleteColor,
            onPressed: canAct ? () => _swipeTop(SwipeAction.delete) : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: BrutalButton(
            key: _shareKey,
            label: 'Share',
            icon: AppIcons.share,
            color: AppPalette.of(context).panel,
            foreground: AppPalette.of(context).ink,
            onPressed: canAct ? _shareTop : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: BrutalButton(
            label: 'Keep',
            icon: AppIcons.keep,
            color: kKeepColor,
            onPressed: canAct ? () => _swipeTop(SwipeAction.keep) : null,
          ),
        ),
      ],
    ),
  );

  Widget _permissionScreen() => Scaffold(
    body: GridBackground(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: BrutalBox(
            tag: 'Access',
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const IconBadge(AppIcons.photos),
                const SizedBox(height: 18),
                const Text(
                  'Photo access needed',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                const Hint(
                  'SwipeClean reads your photos and videos on this device only. Nothing is uploaded.',
                  align: TextAlign.center,
                  size: 14,
                ),
                const SizedBox(height: 20),
                BrutalButton(
                  label: _permission == PermissionState.denied
                      ? 'Open Settings'
                      : 'Allow access',
                  icon: AppIcons.lock,
                  onPressed: _permission == PermissionState.denied
                      ? PhotoManager.openSetting
                      : _requestPermission,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  void _swipeTop(SwipeAction action) {
    final deck = _deck;
    if (deck.isEmpty) return;
    _cardKeys[deck.first.id]?.currentState?.swipe(action);
  }
}
