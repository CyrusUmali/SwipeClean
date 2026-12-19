import 'package:flutter/material.dart';

import 'recovery.dart';
import 'store.dart';
import 'ui.dart';

const _swatches = <String, Color>{
  'Orange': kDefaultAccent,
  'Green': Color(0xFF2E6B4F),
  'Blue': Color(0xFF2F6FB0),
  'Purple': Color(0xFF6B4BB8),
  'Pink': Color(0xFFD6457A),
  'Red': Color(0xFFD64545),
  'Teal': Color(0xFF138A8A),
  'Grey': Color(0xFF5C6B7A),
};

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.store, required this.onShowKeptAgain});
  final AppStore store;
  final VoidCallback onShowKeptAgain;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final p = AppPalette.of(context);
        return Scaffold(
          appBar: AppBar(title: const Text('Settings')),
          body: GridBackground(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 24, 20, 32),
              children: [
                BrutalBox(
                  tag: 'Appearance',
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SegmentedButton<AppThemeMode>(
                        showSelectedIcon: false,
                        segments: [
                          for (final m in AppThemeMode.values)
                            ButtonSegment(value: m, label: Text(m.label)),
                        ],
                        selected: {store.mode},
                        onSelectionChanged: (s) => store.setMode(s.first),
                      ),


                      const SizedBox(height: 8),
                      const Hint(
                          'Black uses a pure black background (saves battery on OLED screens).'),
                      const SectionLabel('Accent colour',
                          padding: EdgeInsets.only(top: 18, bottom: 10)),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          for (final e in _swatches.entries)
                            Tooltip(
                              message: e.key,
                              child: GestureDetector(
                                onTap: () => store.setSeed(e.value),
                                child: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: e.value,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: p.ink, width: 2),
                                    boxShadow: store.seed.toARGB32() == e.value.toARGB32()
                                        ? [BoxShadow(color: p.hardShadow, offset: const Offset(3, 3))]
                                        : null,
                                  ),
                                  child: store.seed.toARGB32() == e.value.toARGB32()
                                      ? const Icon(AppIcons.check, color: Colors.white)
                                      : null,
                                ),
                              ),
                            ),
                        ],
                      ),



                      
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                BrutalBox(
                  tag: 'Swiping',
                  tagColor: Theme.of(context).colorScheme.primary,
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                  child: Column(
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Haptic feedback'),
                        subtitle: const Text('A small vibration when a swipe registers'),
                        value: store.haptics,
                        onChanged: store.setHaptics,
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Daily goal'),
                        subtitle: Text('${store.goal} photos a day'),
                      ),
                      Slider(
                        min: 5,
                        max: 100,
                        divisions: 19,
                        value: store.goal < 5
                            ? 5.0
                            : (store.goal > 100 ? 100.0 : store.goal.toDouble()),
                        label: '${store.goal}',
                        onChanged: (v) => store.setGoal(v.round()),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                BrutalBox(
                  tag: 'Safety',
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                  child: Column(
                    children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Keep a 7-day recovery copy'),
                        subtitle: const Text(
                            'Deleted photos and videos (up to 100 MB each) wait in "Recently deleted" before they\'re gone for good. '
                            'They use storage until then. Recommended on Android, where deletes are permanent.'),
                        value: store.recoveryOn,
                        onChanged: store.setRecoveryOn,
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(AppIcons.restore),
                        title: const Text('Recently deleted'),
                        subtitle: Text(
                            '${store.recovery.length} item${store.recovery.length == 1 ? '' : 's'}'),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => RecoveryPage(store: store))),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 28),
                BrutalBox(
                  tag: 'Data',
                  tagColor: Theme.of(context).colorScheme.primary,
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                  child: Column(
                    children: [
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(AppIcons.eye),
                        title: const Text('Show kept photos again'),
                        subtitle: Text(
                            '${store.kept.length} items you kept are hidden from the swipe deck'),
                        onTap: store.kept.isEmpty
                            ? null
                            : () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (c) => AlertDialog(
                                    title: const Text('Show kept photos again?'),
                                    content: const Text(
                                        'They will appear in the swipe deck again. Nothing is deleted.'),
                                    actions: [
                                      TextButton(
                                          onPressed: () => Navigator.pop(c, false),
                                          child: const Text('CANCEL')),
                                      FilledButton(
                                          onPressed: () => Navigator.pop(c, true),
                                          child: const Text('Show again')),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await store.clearKept();
                                  onShowKeptAgain();
                                }
                              },
                      ),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(AppIcons.clean),
                        title: const Text('Clear scan memory'),
                        subtitle: Text(
                            '${store.hashes.length + store.quality.length} remembered results (duplicates, blur). The next scan will be slower.'),
                        onTap: (store.hashes.isEmpty && store.quality.isEmpty)
                            ? null
                            : store.clearScanMemory,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
