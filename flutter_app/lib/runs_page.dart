import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/settings.dart';

import 'labels.dart';
import 'services.dart';
import 'theme.dart';

/// The words for a batch's trigger.
String triggerName(String trigger) => switch (trigger) {
  'timer' => tr('Background check'),
  'tray' => tr('Check all now (bar icon)'),
  'cli' => tr('Command line'),
  'quick' => tr('Quick watch'),
  _ => tr('In the window'),
};

/// What a batch did, in one line: watches checked, drops, pages not read.
String batchLine(RunBatch b) => [
  b.watches == 1 ? tr('1 watch') : trf('{0} watches', [b.watches]),
  if (b.drops > 0) b.drops == 1 ? tr('1 drop') : trf('{0} drops', [b.drops]),
  if (b.errors > 0) pagesFailed(b.errors),
  if (b.blocked > 0) pagesBlocked(b.blocked),
].join(' · ');

String pagesFailed(int n) => n == 1 ? tr('1 page failed') : trf('{0} pages failed', [n]);
String pagesBlocked(int n) => n == 1 ? tr('1 page blocked') : trf('{0} pages blocked', [n]);

/// Runs: the newest batches (a timer tick, Check all now, Check now), what each checked and
/// found; a batch opens to its watches.
class RunsPage extends StatefulWidget {
  const RunsPage({super.key, required this.model, required this.onShowWatch});
  final PriceModel model;
  final ValueChanged<int> onShowWatch;
  @override
  State<RunsPage> createState() => _RunsPageState();
}

class _RunsPageState extends State<RunsPage> {
  final _open = <int>{};

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final scheme = Theme.of(context).colorScheme;
    final marks = markColors(context);
    final batches = model.batches;
    return SettingsPage(
      title: tr('Runs'),
      children: [
        SettingsSection(
          note: tr('Each check of one or more watches: by the timer in the background, Check all now, or Check now. Pages a shop’s robots.txt keeps closed count as blocked.'),
          children: [
            if (batches.isEmpty) SettingsItem(key: const ValueKey('runs-empty'), title: tr('No runs yet'), description: tr('Check now, Check all now or the background checks start one.')),
            for (final b in batches) ...[
              SettingsItem(
                key: ValueKey('batch-${b.id}'),
                leading: Icon(
                  switch (b.status) {
                    'ok' => Icons.check_circle_outline,
                    'partial' => Icons.warning_amber_outlined,
                    'running' => Icons.sync,
                    _ => Icons.error_outline,
                  },
                  size: 20,
                  color: switch (b.status) {
                    'ok' => marks.running,
                    'partial' => marks.fresh,
                    'running' => scheme.primary,
                    _ => scheme.error,
                  },
                ),
                title: '${stamp(b.startedAt)} · ${triggerName(b.trigger)}',
                description: b.status == 'running' ? tr('Running…') : batchLine(b),
                trailing: Icon(_open.contains(b.id) ? Icons.expand_less : Icons.expand_more, size: 20, color: scheme.onSurfaceVariant),
                onTap: () => setState(() => _open.contains(b.id) ? _open.remove(b.id) : _open.add(b.id)),
              ),
              if (_open.contains(b.id))
                for (final r in model.store.runs(batchId: b.id).reversed) _run(context, r),
            ],
          ],
        ),
      ],
    );
  }

  Widget _run(BuildContext context, Map<String, Object?> r) {
    final scheme = Theme.of(context).colorScheme;
    final id = r['watch_id'] as int?;
    final w = widget.model.watches.where((w) => w.id == id).firstOrNull;
    final drop = widget.model.store.alerts(watchId: id).where((e) => e.runId == r['id']).firstOrNull;
    final words = [
      switch (r['status']) {
        'ok' => tr('All pages read'),
        'partial' => tr('Some pages not read'),
        'deleted' => tr('Deleted during the check'),
        'running' => tr('Running…'),
        _ => tr('No page read'),
      },
      if (drop != null && drop.oldMinor != null) trf('dropped {0} → {1}', [money(drop.oldMinor!, drop.currency), money(drop.newMinor!, drop.currency)]),
      if ((r['blocked'] as int? ?? 0) > 0) pagesBlocked(r['blocked'] as int),
      if ((r['errors'] as int? ?? 0) > 0) pagesFailed(r['errors'] as int),
    ];
    return Padding(
      padding: const EdgeInsets.only(left: 36),
      child: SettingsItem(
        key: ValueKey('run-${r['id']}'),
        leading: Icon(Icons.subdirectory_arrow_right, size: 16, color: scheme.onSurfaceVariant),
        title: w?.title ?? tr('Deleted watch'),
        description: words.join(' · '),
        onTap: w == null ? null : () => widget.onShowWatch(w.id),
      ),
    );
  }
}
