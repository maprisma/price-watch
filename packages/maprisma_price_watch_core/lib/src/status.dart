/// What the bar icon shows, in one small JSON (`maprisma-price-watch-core status`): a run going on
/// (someone holds the runner lock), unread drops, watches whose pages could not be read
/// (attention), checks paused, background checks on, the last batch and the next due check.
library;

import 'dart:io';

import 'models.dart';
import 'runner_lock.dart';
import 'schedule.dart';
import 'store.dart';

/// The watches that count: not paused, inside their period, with product pages.
List<Watch> activeWatches(Iterable<Watch> watches, DateTime now) => [
  for (final w in watches)
    if (!w.paused && w.started(now) && !w.ended(now) && w.seedUrls.isNotEmpty)
      w,
];

/// Active watches with at least one page that failed or was blocked at their last check.
int attentionCount(PriceStore store, DateTime now) {
  final rows = store.db.select(
    "SELECT DISTINCT watch_id FROM offers WHERE status IN ('error', 'blocked')",
  );
  final ids = {for (final r in rows) r['watch_id'] as int};
  return activeWatches(
    store.watches(),
    now,
  ).where((w) => ids.contains(w.id)).length;
}

Map<String, Object?> statusOf(
  PriceStore store, {
  required String lockPath,
  required Map<String, dynamic> settings,
  required DateTime now,
  String? procLocks,
}) {
  final watches = store.watches();
  final unread = store.unreadCounts().values.fold(0, (a, b) => a + b);
  final last = store.lastBatch();
  final next = settings['checks_paused'] == true ? null : nextDue(watches, now);
  return {
    'running': RunnerLock.holder(lockPath, procLocks: procLocks) != null,
    'refreshing':
        RunnerLock.holder(
          '${File(lockPath).parent.path}/refresh.lock',
          procLocks: procLocks,
        ) !=
        null,
    'unread': unread,
    'attention': attentionCount(store, now),
    'paused': settings['checks_paused'] == true,
    'background': settings['background_checks'] == true,
    'watches': activeWatches(watches, now).length,
    'last_batch': last?.toJson(),
    'next_due': next?.toUtc().toIso8601String(),
    // drops waiting for their notification (the bar process runs `deliver` then)
    'pending_notifications': store.pendingAlerts().length,
  };
}
