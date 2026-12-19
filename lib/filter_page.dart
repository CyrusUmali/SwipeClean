import 'package:flutter/material.dart';

import 'library.dart';
import 'ui.dart';

/// Full-screen filter editor. Pops with the new [PhotoFilter], or null on cancel.
class FilterPage extends StatefulWidget {
  const FilterPage({super.key, required this.initial, required this.laterCount});
  final PhotoFilter initial;
  final int laterCount; // how many items are parked in "Sort later"

  @override
  State<FilterPage> createState() => _FilterPageState();
}

class _FilterPageState extends State<FilterPage> {
  late PhotoFilter _draft = widget.initial;
  late Future<List<Folder>> _folders = loadFolders(kind: widget.initial.kind);

  static DateTimeRange _lastDays(int n) {
    final now = DateTime.now();
    return DateTimeRange(
      start: DateTime(now.year, now.month, now.day).subtract(Duration(days: n - 1)),
      end: now,
    );
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  // Presets use "now", which changes on every rebuild, so compare by day.
  static bool _sameRange(DateTimeRange? a, DateTimeRange? b) =>
      a != null &&
      b != null &&
      _sameDay(a.start, b.start) &&
      _sameDay(a.end, b.end);

  void _setKind(MediaKind k) {
    setState(() {
      _draft = _draft.copyWith(kind: k, folder: null);
      _folders = loadFolders(kind: k);
    });
  }

  Future<void> _pickRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1990),
      lastDate: DateTime.now(),
      initialDateRange: _draft.range,
    );
    if (picked != null) setState(() => _draft = _draft.copyWith(range: picked));
  }

  @override
  Widget build(BuildContext context) {
    final loc = MaterialLocalizations.of(context);
    final range = _draft.range;
    final now = DateTime.now();

    final presets = <String, DateTimeRange?>{
      'Any time': null,
      'Last 7 days': _lastDays(7),
      'Last 30 days': _lastDays(30),
      'This year': DateTimeRange(start: DateTime(now.year), end: now),
    };
    final oldRange = DateTimeRange(
        start: DateTime(1990), end: now.subtract(const Duration(days: 365)));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Filter'),
        leading: TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL')),
        leadingWidth: 96,
        actions: [
          TextButton(
            onPressed: () => setState(() {
              _draft = const PhotoFilter();
              _folders = loadFolders();
            }),
            child: const Text('RESET'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionLabel('QUICK PICKS'),
          FutureBuilder<List<Folder>>(
            future: _folders,
            builder: (context, snap) {
              final shots = findScreenshots(snap.data ?? const []);
              return Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  if (widget.laterCount > 0)
                    ChoiceChip(
                      avatar: const Icon(AppIcons.later, size: 18),
                      label: Text('Sort later (${widget.laterCount})'),
                      selected: _draft.laterOnly,
                      onSelected: (v) =>
                          setState(() => _draft = _draft.copyWith(laterOnly: v)),
                    ),
                  if (shots != null)
                    ChoiceChip(
                      avatar: const Icon(AppIcons.screenshot, size: 18),
                      label: const Text('Screenshots'),
                      selected: _draft.folder?.id == shots.id,
                      onSelected: (_) => setState(
                          () => _draft = _draft.copyWith(folder: shots)),
                    ),
                  ChoiceChip(
                    avatar: const Icon(AppIcons.video, size: 18),
                    label: const Text('Videos'),
                    selected: _draft.kind == MediaKind.videos,
                    onSelected: (_) {
                      _setKind(MediaKind.videos);
                      setState(() =>
                          _draft = _draft.copyWith(order: SortOrder.largest));
                    },
                  ),
                  ChoiceChip(
                    avatar: const Icon(AppIcons.largest, size: 18),
                    label: const Text('Largest first'),
                    selected: _draft.order == SortOrder.largest,
                    onSelected: (_) => setState(
                        () => _draft = _draft.copyWith(order: SortOrder.largest)),
                  ),
                  ChoiceChip(
                    avatar: const Icon(AppIcons.old, size: 18),
                    label: const Text('Over 1 year old'),
                    selected: _sameRange(range, oldRange),
                    onSelected: (_) =>
                        setState(() => _draft = _draft.copyWith(range: oldRange)),
                  ),
                ],
              );
            },
          ),
          const SectionLabel('TYPE'),
          SegmentedButton<MediaKind>(
            segments: [
              for (final k in MediaKind.values)
                ButtonSegment(value: k, label: Text(k.label)),
            ],
            selected: {_draft.kind},
            onSelectionChanged: (s) => _setKind(s.first),
          ),
          const SectionLabel('DATE'),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final e in presets.entries)
                ChoiceChip(
                  label: Text(e.key),
                  selected: e.value == null ? range == null : _sameRange(range, e.value),
                  onSelected: (_) =>
                      setState(() => _draft = _draft.copyWith(range: e.value)),
                ),
            ],
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Custom range'),
            subtitle: Text(range == null
                ? 'Any'
                : '${loc.formatShortDate(range.start)} – ${loc.formatShortDate(range.end)}'),
            trailing: const Icon(AppIcons.calendar),
            onTap: _pickRange,
          ),
          const SectionLabel('ORDER'),
          SegmentedButton<SortOrder>(
            segments: [
              for (final o in SortOrder.values)
                ButtonSegment(value: o, label: Text(o.label)),
            ],
            selected: {_draft.order},
            onSelectionChanged: (s) =>
                setState(() => _draft = _draft.copyWith(order: s.first)),
          ),
          if (_draft.order == SortOrder.largest)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Hint(
                  'Ranked by resolution (and length for videos), a quick stand-in for file size.'),
            ),
          const SectionLabel('FOLDER'),
          RadioListTile<String?>(
            contentPadding: EdgeInsets.zero,
            title: const Text('Everything'),
            value: null,
            groupValue: _draft.folder?.id,
            onChanged: (_) =>
                setState(() => _draft = _draft.copyWith(folder: null)),
          ),
          FutureBuilder<List<Folder>>(
            future: _folders,
            builder: (context, snap) {
              if (snap.hasError) {
                return const Text(
                    'Could not list folders. Allow access to all photos in Settings.');
              }
              final folders = snap.data;
              if (folders == null) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              return Column(
                children: [
                  for (final f in folders)
                    RadioListTile<String?>(
                      contentPadding: EdgeInsets.zero,
                      title: Text(f.name),
                      secondary: Text('${f.count}'),
                      value: f.id,
                      groupValue: _draft.folder?.id,
                      onChanged: (_) =>
                          setState(() => _draft = _draft.copyWith(folder: f)),
                    ),
                ],
              );
            },
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 19, 16),
          child: BrutalButton(
            label: 'Show',
            icon: AppIcons.check,
            onPressed: () => Navigator.pop(context, _draft),
          ),
        ),
      ),
    );
  }
}
