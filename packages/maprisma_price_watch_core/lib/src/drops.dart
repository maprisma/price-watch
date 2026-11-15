/// Drops: after each check the best price that may raise an alert is compared with the previous
/// successful check's (the first check sets the baseline; no hidden minimum, no all-time anchor,
/// so a fall after a rebound counts). Rules: any drop, below a target price, at least N %.
library;

import 'models.dart';
import 'service.dart' show eligibility;

/// Whether [o] may raise an alert for [w]: it is counted for the best price, and nothing about
/// it is unknown — shipping, delivery time (when the watch has a maximum), payment (when it names
/// methods), the exact variant (an AggregateOffer's lowPrice) — unless the watch counts unknowns
/// as fine (Uwe, 2026-11-15: unknown shipping blocks alerts too; a price without known shipping
/// is not a proven drop).
bool alertable(Offer o, Watch w) {
  final e = eligibility(o, w);
  if (!e.counted) return false;
  return w.unknownHandling == 'accept' || e.unknowns.isEmpty;
}

enum DropOutcome {
  /// No earlier price to compare with: this one is the baseline.
  baseline,

  /// Not lower, or not by the rule.
  none,
  drop,
}

/// [newMinor] against [oldMinor] (the previous successful check's best, null: none) by [rule].
DropOutcome decideDrop(DropRule rule, {required int? oldMinor, required int newMinor}) {
  final old = oldMinor;
  if (old == null) return DropOutcome.baseline;
  if (newMinor >= old) return DropOutcome.none;
  final hit = switch (rule.kind) {
    'below' => newMinor <= rule.value!,
    'percent' => (old - newMinor) * 100 >= rule.value! * old,
    _ => true,
  };
  return hit ? DropOutcome.drop : DropOutcome.none;
}
