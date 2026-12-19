import 'package:flutter/material.dart';

import 'sizes.dart';
import 'store.dart';
import 'ui.dart';

class StatsPage extends StatelessWidget {
  const StatsPage({super.key, required this.store});
  final AppStore store;

  static const _weekdays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final today = store.todayCount;
        final goal = store.goal;
        final progress = goal <= 0 ? 1.0 : (today >= goal ? 1.0 : today / goal);

        final now = DateTime.now();
        final days = [
          for (var i = 6; i >= 0; i--) DateTime(now.year, now.month, now.day - i)
        ];
        final counts = [for (final d in days) store.daily[dayKey(d)] ?? 0];
        var maxCount = goal;
        for (final c in counts) {
          if (c > maxCount) maxCount = c;
        }
        if (maxCount < 1) maxCount = 1;

        return Scaffold(
          appBar: AppBar(title: const Text('Your progress')),
          body: GridBackground(
            child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 24, 20, 24),
            children: [
              BrutalBox(
                tag: 'Today',
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(today >= goal ? 'Daily goal reached 🎉' : 'Keep going',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                          value: progress,
                          minHeight: 12,
                          borderRadius: BorderRadius.circular(3),
                          color: AppPalette.of(context).green),
                      const SizedBox(height: 10),
                      Text('$today of $goal photos reviewed'),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(AppIcons.streak, size: 18, color: scheme.primary),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              store.streak == 0
                                  ? 'Reach your goal today to start a streak.'
                                  : '${store.streak}-day streak',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ],
                ),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  _Stat('${store.reviewed}', 'reviewed', AppPalette.of(context).orangeTint),
                  _Stat('${store.deletedCount}', 'deleted', AppPalette.of(context).greenTint),
                  _Stat(store.freedBytes == 0 ? '0 MB' : formatBytes(store.freedBytes), 'freed',
                      AppPalette.of(context).orangeTint),
                ],
              ),
              const SizedBox(height: 28),
              BrutalBox(
                tag: 'Last 7 days',
                tagColor: scheme.primary,
                padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 110,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            for (var i = 0; i < 7; i++)
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Text('${counts[i]}',
                                        style: mono(size: 10.5, spacing: 0)),
                                    const SizedBox(height: 2),
                                    Container(
                                      height: 4 + 70.0 * counts[i] / maxCount,
                                      margin: const EdgeInsets.symmetric(horizontal: 6),
                                      decoration: BoxDecoration(
                                        color: counts[i] >= goal
                                            ? scheme.primary
                                            : scheme.primary.withValues(alpha: 0.35),
                                        border: Border.all(
                                            color: AppPalette.of(context).ink, width: 1.5),
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(_weekdays[days[i].weekday - 1],
                                        style: mono(size: 11, spacing: 0, color: AppPalette.of(context).muted)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.all(14),
                child: Hint(
                  '"Freed" counts the sizes of items you deleted. Items kept as a recovery copy use space for 7 days first.',
                  align: TextAlign.center,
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

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label, this.tint);
  final String value;
  final String label;
  final Color tint;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 8),
          child: BrutalBox(
            fill: tint,
            offset: 3,
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(
              children: [
                FittedBox(
                  child: Text(value,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                ),
                const SizedBox(height: 2),
                Text(label.toUpperCase(),
                    style: mono(size: 10, color: AppPalette.of(context).muted)),
              ],
            ),
          ),
        ),
      );
}
