/// When a watch is checked by the timer (`run --due`, ticking every minute): its interval counts
/// from the last finished check, inside its period, never while paused. After sleep or a
/// switched-off PC an overdue watch is checked once; the intervals missed meanwhile are never
/// replayed (the next one counts from that check).
library;

import 'models.dart';

/// A tick this much before the moment still counts: the timer fires on the minute, so without it
/// every check would slip by up to a minute per interval.
const dueGrace = Duration(seconds: 45);

/// Whether the timer checks [w] at [now]: not paused, has product pages, inside its period, and
/// its next check (the last finished one + the interval) has come (within [dueGrace]).
bool isDue(Watch w, DateTime now) {
  if (w.paused || w.seedUrls.isEmpty) return false;
  if (!w.started(now) || w.ended(now)) return false;
  final next = w.nextCheck(now);
  return next != null && !next.isAfter(now.add(dueGrace));
}

/// The watches due at [now], the most overdue first (never checked ones before all others).
List<Watch> dueWatches(Iterable<Watch> watches, DateTime now) {
  final due = [for (final w in watches) if (isDue(w, now)) w];
  int key(Watch w) => w.lastCheckAt?.millisecondsSinceEpoch ?? -1;
  due.sort((a, b) {
    final r = key(a).compareTo(key(b));
    return r != 0 ? r : a.id.compareTo(b.id);
  });
  return due;
}

/// The next moment any watch is due (null: none will be: all paused, over or without pages).
DateTime? nextDue(Iterable<Watch> watches, DateTime now) {
  DateTime? best;
  for (final w in watches) {
    if (w.paused || w.seedUrls.isEmpty || w.ended(now)) continue;
    final next = w.nextCheck(now);
    if (next == null || !next.isBefore(w.periodEnd)) continue;
    if (best == null || next.isBefore(best)) best = next;
  }
  return best;
}
