import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'app_look.dart';
import 'find_shops_view.dart';
import 'labels.dart';
import 'quick_watch_view.dart';
import 'services.dart';
import 'theme.dart';
import 'trust_widgets.dart';
import 'watch_dialog.dart';

/// The watch cards and, beside them, the selected watch's vendor cards; the divider between
/// the two columns drags (the watch column's width is remembered).
class WatchesPage extends StatefulWidget {
  const WatchesPage({
    super.key,
    required this.model,
    required this.columnWidth,
    required this.onColumnWidth,
    required this.onNewWatch,
    required this.onNewList,
    this.vendorsCollapsed = false,
    this.onVendorsCollapsed,
    required this.quickController,
    required this.quickFocus,
    required this.onOpenSession,
  });
  final PriceModel model;

  /// The field "What would you like to watch?" (kept by the home page: Ctrl+K, the sidebar's Ask
  /// AI and the bar's New watch… focus it).
  final TextEditingController quickController;
  final FocusNode quickFocus;
  final void Function(int? sessionId) onOpenSession;

  /// The vendor column is hidden: the watch column takes the room, a thin strip brings it back.
  final bool vendorsCollapsed;
  final ValueChanged<bool>? onVendorsCollapsed;
  final double columnWidth;
  final ValueChanged<int> onColumnWidth;
  final VoidCallback onNewWatch;
  final Future<void> Function() onNewList;
  @override
  State<WatchesPage> createState() => _WatchesPageState();
}

class _WatchesPageState extends State<WatchesPage> {
  double? _dragging;

  PriceModel get model => widget.model;

  @override
  Widget build(BuildContext context) {
    if (model.watches.isEmpty) {
      final scheme = Theme.of(context).colorScheme;
      return Center(
        key: const ValueKey('no-watches'),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpace.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(
                  Icons.local_offer_outlined,
                  size: 40,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(height: AppSpace.md),
                Text(
                  tr('No watches yet'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  tr(
                    'Type a product, paste a shop page or an EAN: Price Watch finds the shops, checks their prices and watches them for as long as you like.',
                  ),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: AppSpace.lg),
                _quick(context),
                const SizedBox(height: AppSpace.sm),
                Center(
                  child: TextButton.icon(
                    key: const ValueKey('empty-new-watch'),
                    onPressed: widget.onNewWatch,
                    icon: const Icon(Icons.add),
                    label: Text(tr('New watch with all parameters')),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    if (widget.vendorsCollapsed) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: KeyedSubtree(
              key: const ValueKey('watch-column'),
              child: _watchColumn(context),
            ),
          ),
          VendorStrip(onShow: () => widget.onVendorsCollapsed?.call(false)),
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final maxWidth = (box.maxWidth - 320).clamp(
          minWatchColumn.toDouble(),
          maxWatchColumn.toDouble(),
        );
        final width = (_dragging ?? widget.columnWidth).clamp(
          minWatchColumn.toDouble(),
          maxWidth,
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              key: const ValueKey('watch-column'),
              width: width,
              child: _watchColumn(context),
            ),
            ColumnDivider(
              onDrag: (dx) => setState(
                () => _dragging = ((_dragging ?? width) + dx).clamp(
                  minWatchColumn.toDouble(),
                  maxWidth,
                ),
              ),
              onEnd: () {
                final w = _dragging;
                setState(() => _dragging = null);
                if (w != null) widget.onColumnWidth(w.round());
              },
            ),
            Expanded(
              child: model.selectedWatch == null
                  ? EmptyState(
                      icon: Icons.storefront_outlined,
                      title: tr('Pick a watch'),
                      text: tr('Its shops and their prices show here.'),
                    )
                  : VendorColumn(
                      key: ValueKey('vendors-${model.selected}'),
                      model: model,
                      watch: model.selectedWatch!,
                      onNewList: widget.onNewList,
                      onHide: widget.onVendorsCollapsed == null
                          ? null
                          : () => widget.onVendorsCollapsed!(true),
                    ),
            ),
          ],
        );
      },
    );
  }

  /// The field, what its prompt led to and the watch it made.
  Widget _quick(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      QuickField(
        model: model,
        controller: widget.quickController,
        focusNode: widget.quickFocus,
        onOpenSession: widget.onOpenSession,
      ),
      if (model.quickRunning || model.quickResult != null) ...[
        const SizedBox(height: AppSpace.sm),
        QuickResults(
          model: model,
          onPrompt: (t) {
            widget.quickController.text = t;
            unawaited(model.runQuick(t));
          },
        ),
      ],
    ],
  );

  Widget _watchColumn(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.md,
            AppSpace.sm,
            AppSpace.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Watches'), style: text.titleLarge),
                    Text(
                      trf('{0} watched', [model.watches.length]),
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('column-new-watch'),
                tooltip: tr('New watch'),
                onPressed: widget.onNewWatch,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            0,
            AppSpace.xs,
            AppSpace.sm,
          ),
          child: QuickField(
            model: model,
            controller: widget.quickController,
            focusNode: widget.quickFocus,
            onOpenSession: widget.onOpenSession,
          ),
        ),
        Expanded(
          child: ListView.separated(
            key: const ValueKey('watch-list'),
            padding: const EdgeInsets.fromLTRB(
              AppSpace.lg,
              AppSpace.xs,
              AppSpace.xs,
              AppSpace.lg,
            ),
            itemCount: model.watches.length + 1,
            separatorBuilder: (_, i) =>
                i == 0 &&
                    !(model.lastCreated != null ||
                        model.quickRunning ||
                        model.quickResult != null)
                ? const SizedBox.shrink()
                : const SizedBox(height: AppSpace.md),
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    QuickCreatedBanner(model: model),
                    if (model.lastCreated != null &&
                        (model.quickRunning || model.quickResult != null))
                      const SizedBox(height: AppSpace.sm),
                    if (model.quickRunning || model.quickResult != null)
                      QuickResults(
                        model: model,
                        onPrompt: (t) {
                          widget.quickController.text = t;
                          unawaited(model.runQuick(t));
                        },
                      ),
                  ],
                );
              }
              final w = model.watches[i - 1];
              return WatchCard(
                key: ValueKey('watch-${w.id}'),
                model: model,
                watch: w,
                selected: w.id == model.selected,
                onTap: () => model.select(w.id),
                onParams: () => showWatchDialog(context, model, watch: w),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The hidden vendor column's edge: a thin strip whose button brings the column back.
class VendorStrip extends StatelessWidget {
  const VendorStrip({super.key, required this.onShow});
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('vendor-strip'),
      width: 40,
      margin: const EdgeInsets.fromLTRB(
        AppSpace.xs,
        AppSpace.sm,
        AppSpace.sm,
        AppSpace.sm,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(cornerSizes(context).control),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onShow,
          borderRadius: BorderRadius.circular(cornerSizes(context).control),
          child: Column(
            children: [
              const SizedBox(height: AppSpace.xs),
              IconButton(
                key: const ValueKey('vendors-show'),
                tooltip: tr('Show the shops (])'),
                onPressed: onShow,
                icon: const Icon(Icons.chevron_left),
              ),
              const SizedBox(height: AppSpace.sm),
              Icon(
                Icons.storefront_outlined,
                size: 18,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The draggable line between the columns (a resize cursor, a wider grab area).
class ColumnDivider extends StatelessWidget {
  const ColumnDivider({super.key, required this.onDrag, required this.onEnd});
  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      key: const ValueKey('column-divider'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
      onHorizontalDragEnd: (_) => onEnd(),
      child: SizedBox(
        width: AppSpace.md,
        child: Center(
          child: VerticalDivider(
            width: 1,
            thickness: 1,
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
    ),
  );
}

/// A centred message, a muted line and one action: never a blank area.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });
  final IconData icon;
  final String title, text;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: scheme.onSurfaceVariant),
            const SizedBox(height: AppSpace.md),
            Text(
              title,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              text,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
            if (action != null) ...[
              const SizedBox(height: AppSpace.lg),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// A small coloured label (Paused, Over, Checking…).
class Badge2 extends StatelessWidget {
  const Badge2(this.text, {super.key, this.color, this.icon});
  final String text;
  final Color? color;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(cornerSizes(context).small),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: c),
            const SizedBox(width: 3),
          ],
          Text(
            text,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: c, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// One watch: title and the parameters button, best price and its change, the period used,
/// interval and next check, state badges.
class WatchCard extends StatelessWidget {
  const WatchCard({
    super.key,
    required this.model,
    required this.watch,
    required this.selected,
    required this.onTap,
    required this.onParams,
  });
  final PriceModel model;
  final Watch watch;
  final bool selected;
  final VoidCallback onTap, onParams;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final marks = markColors(context);
    final now = model.now;
    final area = model.area(watch.areaId);
    final best = model.best[watch.id];
    final offers = model.offers[watch.id] ?? const <Offer>[];
    final failed = offers
        .where((o) => o.status == 'error' || o.status == 'blocked')
        .length;
    final checking = model.checking.contains(watch.id);
    // a watch without pages has nothing to check
    final next = watch.seedUrls.isEmpty ? null : watch.nextCheck(now);
    final totalDays = watch.periodEnd.difference(watch.periodStart).inDays;
    final dayNow = now.difference(watch.periodStart).inDays + 1;
    final period = watch.ended(now)
        ? trf('Ended {0}', [
            day(watch.periodEnd.subtract(const Duration(days: 1))),
          ])
        : !watch.started(now)
        ? trf('Starts {0}', [day(watch.periodStart)])
        : trf('Day {0} of {1}', [dayNow, totalDays]);
    final change = best?.change;
    final unread = model.unread[watch.id] ?? 0;
    final drop = model.latestDrop[watch.id];
    final badges = <Widget>[
      if (model.findJob?.watchId == watch.id && watch.id != 0)
        Badge2(
          tr('Looking for shops…'),
          key: ValueKey('finding-${watch.id}'),
          color: scheme.primary,
          icon: Icons.travel_explore,
        )
      else if (checking)
        Badge2(tr('Checking…'), color: scheme.primary, icon: Icons.sync),
      if (unread > 0)
        Badge2(
          key: ValueKey('unread-${watch.id}'),
          unread == 1 ? tr('New drop') : trf('{0} new drops', [unread]),
          color: marks.running,
          icon: Icons.trending_down,
        ),
      if (watch.paused) Badge2(tr('Paused'), icon: Icons.pause),
      if (watch.snoozed(now))
        Badge2(tr('Snoozed'), icon: Icons.notifications_paused_outlined),
      if (!watch.notify)
        Badge2(tr('No alerts'), icon: Icons.notifications_off_outlined),
      if (watch.ended(now)) Badge2(tr('Over')),
      if (failed > 0)
        Badge2(
          trf('Not read: {0}', [failed]),
          color: scheme.error,
          icon: Icons.error_outline,
        ),
      if (watch.seedUrls.isEmpty)
        Badge2(tr('No product pages'), color: marks.fresh),
    ];
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(corners(context)),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.md,
            AppSpace.sm,
            AppSpace.xs,
            AppSpace.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      watch.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall,
                    ),
                  ),
                  if (unread > 0)
                    IconButton(
                      key: ValueKey('mark-read-${watch.id}'),
                      tooltip: tr('Mark the drops as read'),
                      onPressed: () => model.markRead(watch.id),
                      icon: Icon(
                        Icons.done_all,
                        size: 20,
                        color: marks.running,
                      ),
                    ),
                  IconButton(
                    key: ValueKey('watch-params-${watch.id}'),
                    tooltip: tr('Parameters'),
                    onPressed: onParams,
                    icon: const Icon(Icons.tune, size: 20),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: AppSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AppSpace.sm,
                      children: [
                        Text(
                          best == null
                              ? tr('No price yet')
                              : money(best.minor, best.currency),
                          style:
                              (best == null
                                      ? text.bodyMedium?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        )
                                      : text.titleMedium?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ))
                                  ?.copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                        ),
                        if (change != null && best != null)
                          Row(
                            key: ValueKey('change-${watch.id}'),
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (change != 0)
                                Icon(
                                  change < 0
                                      ? Icons.arrow_downward
                                      : Icons.arrow_upward,
                                  size: 14,
                                  color: change < 0
                                      ? marks.running
                                      : scheme.error,
                                ),
                              Text(
                                change == 0
                                    ? tr('no change')
                                    : money(change.abs(), best.currency),
                                style: text.bodySmall?.copyWith(
                                  color: change < 0
                                      ? marks.running
                                      : (change > 0
                                            ? scheme.error
                                            : scheme.onSurfaceVariant),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.sm),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(
                        cornerSizes(context).small,
                      ),
                      child: LinearProgressIndicator(
                        key: ValueKey('period-${watch.id}'),
                        value: watch.periodUsed(now),
                        minHeight: 4,
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      [
                        period,
                        intervalName(watch.intervalMinutes),
                        if (next != null)
                          trf('next check {0}', [fromNow(next, now)]),
                        if (area != null) area.name,
                      ].join(' · '),
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (drop != null &&
                        drop.oldMinor != null &&
                        drop.newMinor != null) ...[
                      const SizedBox(height: AppSpace.xs),
                      Text(
                        trf('Dropped {0} → {1} at {2}', [
                          money(drop.oldMinor!, drop.currency),
                          money(drop.newMinor!, drop.currency),
                          drop.shop.isEmpty ? '?' : drop.shop,
                        ]),
                        key: ValueKey('drop-line-${watch.id}'),
                        style: text.bodySmall?.copyWith(
                          color: marks.running,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (badges.isNotEmpty) ...[
                      const SizedBox(height: AppSpace.sm),
                      Wrap(
                        spacing: AppSpace.xs,
                        runSpacing: AppSpace.xs,
                        children: badges,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The selected watch's shops: a header with Check now, then one card per shop.
class VendorColumn extends StatefulWidget {
  const VendorColumn({
    super.key,
    required this.model,
    required this.watch,
    required this.onNewList,
    this.onHide,
  });
  final PriceModel model;
  final Watch watch;
  final Future<void> Function() onNewList;

  /// Hides the whole column (null: no button).
  final VoidCallback? onHide;
  @override
  State<VendorColumn> createState() => _VendorColumnState();
}

class _VendorColumnState extends State<VendorColumn> {
  final _collapsed = <String>{};

  @override
  Widget build(BuildContext context) {
    final model = widget.model, w = widget.watch;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final offers = [...model.offers[w.id] ?? const <Offer>[]];
    // counted offers by compared price first, then the others
    int rank(Offer o) =>
        eligibility(o, w).counted ? 0 : (o.status == 'ok' ? 1 : 2);
    offers.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return (a.comparedMinor ?? 1 << 50).compareTo(b.comparedMinor ?? 1 << 50);
    });
    final pending = [
      for (final u in w.seedUrls)
        if (!offers.any((o) => o.url == u)) u,
    ];
    final checking = model.checking.contains(w.id);
    final job = model.findJob;
    final finding = job != null && job.watchId == w.id;
    final found = model.lastFind[w.id];
    final removed = model.services.store.removedPages(w.id);
    final autoRemoved = model.services.store.autoRemovedCount(w.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.sm,
            AppSpace.md,
            AppSpace.lg,
            AppSpace.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      w.title,
                      style: text.titleLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      [
                        w.seedUrls.length == 1 ? tr('1 shop') : trf('{0} shops', [w.seedUrls.length]),
                        w.lastCheckAt == null
                            ? tr('not checked yet')
                            : trf('checked {0}', [stamp(w.lastCheckAt!)]),
                      ].join(' · '),
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (model.quickRecords[w.id] case final quick?) ...[
                      const SizedBox(height: AppSpace.xs),
                      watchChips(context, model, w, quick),
                    ],
                    if (w.shopsFound > 0 && w.shopsFoundAt != null)
                      Text(
                        w.shopsFound == 1
                            ? trf('1 shop found automatically on {0}', [
                                day(w.shopsFoundAt!),
                              ])
                            : trf('{0} shops found automatically on {1}', [
                                w.shopsFound,
                                day(w.shopsFoundAt!),
                              ]),
                        key: ValueKey('shops-found-${w.id}'),
                        style: text.bodySmall?.copyWith(
                          color: markColors(context).running,
                        ),
                      ),
                    if (autoRemoved > 0)
                      Text(
                        trf('{0} pages removed automatically', [autoRemoved]),
                        key: ValueKey('pages-removed-${w.id}'),
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              if (w.seedUrls.isNotEmpty) ...[
                IconButton(
                  key: const ValueKey('header-find-shops'),
                  tooltip: tr('Find shops'),
                  onPressed: job != null || checking || model.checkingAll
                      ? null
                      : () => unawaited(model.findShops(w.id)),
                  icon: const Icon(Icons.travel_explore),
                ),
                const SizedBox(width: AppSpace.xs),
              ],
              FilledButton.icon(
                key: const ValueKey('check-now'),
                onPressed: checking || model.checkingAll
                    ? null
                    : () => unawaited(model.check(w.id)),
                icon: checking
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: Text(checking ? tr('Checking…') : tr('Check now')),
              ),
              if (widget.onHide != null) ...[
                const SizedBox(width: AppSpace.xs),
                IconButton(
                  key: const ValueKey('vendors-hide'),
                  tooltip: tr('Hide the shops (])'),
                  onPressed: widget.onHide,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: offers.isEmpty && pending.isEmpty
              ? FindShopsView(
                  key: ValueKey('find-${w.id}'),
                  model: model,
                  watch: w,
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.sm,
                    AppSpace.xs,
                    AppSpace.lg,
                    AppSpace.lg,
                  ),
                  children: [
                    if (finding) ...[
                      FindingCard(model: model, job: job),
                      const SizedBox(height: AppSpace.md),
                    ],
                    for (final o in offers) ...[
                      VendorCard(
                        key: ValueKey('vendor-${o.url}'),
                        model: model,
                        watch: w,
                        offer: o,
                        collapsed: _collapsed.contains(o.url),
                        onToggle: () => setState(
                          () => _collapsed.contains(o.url)
                              ? _collapsed.remove(o.url)
                              : _collapsed.add(o.url),
                        ),
                        onNewList: widget.onNewList,
                      ),
                      const SizedBox(height: AppSpace.md),
                    ],
                    for (final u in pending) ...[
                      VendorCard(
                        key: ValueKey('vendor-$u'),
                        model: model,
                        watch: w,
                        offer: Offer(
                          watchId: w.id,
                          url: u,
                          domain: Uri.tryParse(u)?.host ?? u,
                          shopName: (Uri.tryParse(u)?.host ?? u).replaceFirst(
                            RegExp(r'^www\.'),
                            '',
                          ),
                        ),
                        collapsed: _collapsed.contains(u),
                        onToggle: () => setState(
                          () => _collapsed.contains(u)
                              ? _collapsed.remove(u)
                              : _collapsed.add(u),
                        ),
                        onNewList: widget.onNewList,
                      ),
                      const SizedBox(height: AppSpace.md),
                    ],
                    if (removed.isNotEmpty) ...[
                      Text(tr('Removed pages'), style: text.titleSmall),
                      const SizedBox(height: AppSpace.xs),
                      for (final page in removed)
                        ListTile(
                          key: ValueKey('removed-${page['url']}'),
                          dense: true,
                          title: Text(page['shop'] as String),
                          subtitle: Text(
                            '${switch (page['why']) {
                              'gone' => tr('Page gone'),
                              'other_product' => tr('Other product'),
                              'user' => tr('Removed by you'),
                              _ => tr('Page failing'),
                            }} · ${day(page['at'] as DateTime)}',
                          ),
                          trailing: IconButton(
                            tooltip: tr('Open in the browser'),
                            icon: const Icon(Icons.open_in_new),
                            onPressed: () =>
                                model.services.open(page['url'] as String),
                          ),
                          onTap: () =>
                              model.services.open(page['url'] as String),
                        ),
                    ],
                    // pages Find shops offered but couldn't confirm
                    if (found != null && !finding)
                      FindResultSummary(
                        model: model,
                        watch: w,
                        result: found,
                        onlyOffered: true,
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// One shop for the watch: name, the compared price, the pin menu; opened: the picture, price
/// and shipping, delivery, the shop's payment claims, availability, flags, and the page's URL.
class VendorCard extends StatelessWidget {
  const VendorCard({
    super.key,
    required this.model,
    required this.watch,
    required this.offer,
    required this.collapsed,
    required this.onToggle,
    required this.onNewList,
  });
  final PriceModel model;
  final Watch watch;
  final Offer offer;
  final bool collapsed;
  final VoidCallback onToggle;
  final Future<void> Function() onNewList;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final marks = markColors(context);
    final o = offer;
    final e = eligibility(o, watch);
    final lists = model.listsWith(o.domain);
    final drop = model.latestDrop[watch.id];
    final dropped = drop != null && o.id != 0 && drop.offerId == o.id;
    final shop = model.shopOf(o);
    final trust = model.assessmentOf(shop);
    final outlier = o.id == 0
        ? null
        : priceOutlier(o, model.offers[watch.id] ?? const []);
    final headline = switch (o.status) {
      'ok' when o.comparedMinor != null => money(
        o.comparedMinor!,
        o.comparedCurrency!,
      ),
      'link_only' => tr('Link only'),
      'blocked' => tr('Not read'),
      'mismatch' => tr('Other product'),
      'pending' => tr('Not checked yet'),
      _ => tr('No price'),
    };
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(corners(context)),
        side: BorderSide(
          color: dropped ? marks.running : scheme.outlineVariant,
          width: dropped ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: ValueKey('vendor-toggle-${o.url}'),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.sm,
                AppSpace.xs,
                AppSpace.xs,
                AppSpace.xs,
              ),
              child: Row(
                children: [
                  Icon(
                    collapsed ? Icons.chevron_right : Icons.expand_more,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppSpace.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          o.shopName.isEmpty ? o.domain : o.shopName,
                          style: text.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (dropped)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Badge2(
                              key: ValueKey('dropped-${o.url}'),
                              drop.oldMinor == null
                                  ? tr('Dropped')
                                  : trf('Dropped from {0}', [
                                      money(drop.oldMinor!, drop.currency),
                                    ]),
                              color: marks.running,
                              icon: Icons.trending_down,
                            ),
                          ),
                        if (lists.isNotEmpty ||
                            shop != null ||
                            outlier?.outlier == true)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Wrap(
                              spacing: AppSpace.xs,
                              runSpacing: 2,
                              children: [
                                if (shop != null)
                                  TrustBadge(
                                    key: ValueKey('trust-${o.url}'),
                                    assessment: trust,
                                    onTap: () => showEvidenceDialog(
                                      context,
                                      model,
                                      shop.id,
                                    ),
                                  ),
                                if (outlier?.outlier == true)
                                  Badge2(
                                    key: ValueKey('outlier-${o.url}'),
                                    tr('Far below the others'),
                                    color: marks.fresh,
                                    icon: Icons.price_change_outlined,
                                  ),
                                for (final l in lists)
                                  Badge2(
                                    l.name,
                                    color: scheme.primary,
                                    icon: Icons.push_pin,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    headline,
                    key: ValueKey('vendor-price-${o.url}'),
                    style:
                        (o.status == 'ok'
                                ? text.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  )
                                : muted)
                            ?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                  ),
                  PinButton(
                    model: model,
                    offer: o,
                    onNewList: onNewList,
                    onRemove: watch.seedUrls.contains(o.url)
                        ? () => model.removePage(watch.id, o.url)
                        : null,
                  ),
                ],
              ),
            ),
          ),
          if (!collapsed) ...[
            Divider(height: 1, color: scheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProductPicture(model: model, url: o.image),
                  const SizedBox(width: AppSpace.md),
                  Expanded(child: _details(context, e, muted, marks)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _details(
    BuildContext context,
    Eligibility e,
    TextStyle? muted,
    MarkColors marks,
  ) {
    final o = offer;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    Widget line(IconData icon, String words, {Color? color, Key? key}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.xs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 16, color: color ?? scheme.onSurfaceVariant),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  words,
                  key: key,
                  style: text.bodyMedium?.copyWith(color: color),
                ),
              ),
            ],
          ),
        );
    final rows = <Widget>[];
    if (o.title.isNotEmpty)
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.sm),
          child: Text(
            o.title,
            style: muted,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    switch (o.status) {
      case 'ok':
        final shipping = o.ships == false
            ? tr('no delivery here')
            : o.shippingMinor == null
            ? tr('shipping unknown')
            : (o.shippingMinor == 0
                  ? tr('free shipping')
                  : trf('+ {0} shipping', [
                      money(o.shippingMinor!, o.currency!),
                    ]));
        rows.add(
          line(
            Icons.sell_outlined,
            '${money(o.priceMinor!, o.currency!)} · $shipping',
          ),
        );
        if (o.comparedCurrency != null && o.comparedCurrency != o.currency) {
          rows.add(
            line(
              Icons.currency_exchange,
              trf('{0} at the ECB rate of {1}', [
                money(o.comparedMinor!, o.comparedCurrency!),
                o.fxDate ?? '?',
              ]),
            ),
          );
        }
        rows.add(
          o.ships == false
              ? line(
                  Icons.local_shipping_outlined,
                  tr('Does not deliver to this area.'),
                  color: scheme.error,
                )
              : line(
                  Icons.local_shipping_outlined,
                  deliveryText(o.deliveryMinDays, o.deliveryMaxDays),
                  color: e.violations.contains('delivery')
                      ? scheme.error
                      : null,
                ),
        );
        rows.add(
          line(
            Icons.payments_outlined,
            o.paymentMethods == null || o.paymentMethods!.isEmpty
                ? tr('Payment methods unknown')
                : trf('{0} (the shop’s claim)', [
                    o.paymentMethods!.map(paymentName).join(', '),
                  ]),
            color: e.violations.contains('payment') ? scheme.error : null,
          ),
        );
        rows.add(
          line(
            Icons.inventory_2_outlined,
            availabilityName(o.availability),
            color: o.availability == 'in_stock'
                ? marks.running
                : (o.availability == 'out_of_stock' ? scheme.error : null),
          ),
        );
        if (o.aggregate)
          rows.add(
            line(
              Icons.info_outline,
              tr(
                'The lowest of several offers on the page: may be another variant.',
              ),
              color: marks.fresh,
            ),
          );
        final outlier = priceOutlier(o, model.offers[watch.id] ?? const []);
        if (outlier != null && outlier.outlier) {
          rows.add(
            line(
              Icons.price_change_outlined,
              trf(
                'Far below the other shops (median {0} of {1}): look at the shop’s evidence before you buy.',
                [money(outlier.median, o.comparedCurrency!), outlier.peers],
              ),
              color: marks.fresh,
              key: ValueKey('outlier-line-${o.url}'),
            ),
          );
        }
        final unknown = [
          for (final u in e.unknowns)
            if (u != 'variant') u,
        ];
        if (unknown.isNotEmpty && watch.unknownHandling != 'accept') {
          rows.add(
            line(
              Icons.help_outline,
              watch.unknownHandling == 'exclude'
                  ? tr('Left out: something the watch asks for is unknown.')
                  : tr('Flagged: something the watch asks for is unknown.'),
              color: marks.fresh,
            ),
          );
        }
      case 'link_only':
        rows.add(
          line(
            Icons.open_in_new,
            tr(
              'This shop is not read automatically: check the price in the browser.',
            ),
          ),
        );
      case 'blocked':
        rows.add(
          line(
            Icons.block,
            problemText(
              o.error == 'redirect_refused'
                  ? 'redirect_refused'
                  : 'robots_disallowed',
            ),
            color: marks.fresh,
          ),
        );
      case 'mismatch':
        rows.add(
          line(Icons.help_outline, problemText('mismatch'), color: marks.fresh),
        );
      case 'pending':
        rows.add(line(Icons.schedule, tr('Check now reads this page.')));
      default:
        rows.add(
          line(Icons.error_outline, problemText(o.error), color: scheme.error),
        );
    }
    if (o.lastCheckedAt != null)
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.xs),
          child: Text(
            trf('Checked {0}', [stamp(o.lastCheckedAt!)]),
            style: muted,
          ),
        ),
      );
    rows.add(_link(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }

  Widget _link(BuildContext context) {
    final o = offer;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return (Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        key: ValueKey('vendor-link-${o.url}'),
        onTap: () => model.services.open(o.url),
        child: Tooltip(
          message: tr('Open in the browser'),
          child: Text(
            o.url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall?.copyWith(
              color: scheme.primary,
              decoration: TextDecoration.underline,
              decorationColor: scheme.primary,
            ),
          ),
        ),
      ),
    ));
  }
}

/// The pin: puts the shop into a vendor list (or takes it out); the menu has every list and
/// "New list…".
class PinButton extends StatelessWidget {
  const PinButton({
    super.key,
    required this.model,
    required this.offer,
    required this.onNewList,
    this.onRemove,
  });
  final PriceModel model;
  final Offer offer;
  final Future<void> Function() onNewList;

  /// Takes the page out of the watch (the menu's last item; null: not offered).
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final inLists = model.listsWith(offer.domain).map((l) => l.id).toSet();
    return PopupMenuButton<int>(
      key: ValueKey('pin-${offer.url}'),
      tooltip: tr('Pin to a vendor list'),
      icon: Icon(
        inLists.isEmpty ? Icons.push_pin_outlined : Icons.push_pin,
        size: 18,
        color: inLists.isEmpty ? null : Theme.of(context).colorScheme.primary,
      ),
      onSelected: (id) async {
        if (id == -2) {
          onRemove?.call();
          return;
        }
        if (id == -1) {
          final before = model.vendorLists.map((l) => l.id).toSet();
          await onNewList();
          final made = model.vendorLists
              .where((l) => !before.contains(l.id))
              .firstOrNull;
          if (made != null) model.pin(offer, made.id);
          return;
        }
        inLists.contains(id) ? model.unpin(offer, id) : model.pin(offer, id);
      },
      itemBuilder: (context) => [
        for (final l in model.vendorLists)
          CheckedPopupMenuItem<int>(
            key: ValueKey('pin-list-${l.id}'),
            value: l.id,
            checked: inLists.contains(l.id),
            child: Text(l.name),
          ),
        if (model.vendorLists.isNotEmpty) const PopupMenuDivider(),
        PopupMenuItem<int>(
          key: const ValueKey('pin-new-list'),
          value: -1,
          child: Text(tr('New list…')),
        ),
        if (onRemove != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem<int>(
            key: ValueKey('vendor-remove-${offer.url}'),
            value: -2,
            child: Text(
              tr('Remove from this watch'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ],
    );
  }
}

/// The product's picture, fetched like a page (https, public hosts, size cap); a placeholder
/// while it loads or when there is none.
class ProductPicture extends StatelessWidget {
  const ProductPicture({super.key, required this.model, required this.url});
  final PriceModel model;
  final String url;
  static const side = 88.0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: side,
      height: side,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(cornerSizes(context).control),
      ),
      child: Icon(Icons.image_outlined, color: scheme.onSurfaceVariant),
    );
    if (!url.startsWith('https://')) return placeholder;
    return FutureBuilder<Uint8List?>(
      future: model.services.image(url),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null) return placeholder;
        return ClipRRect(
          borderRadius: BorderRadius.circular(cornerSizes(context).control),
          child: Image.memory(
            bytes,
            width: side,
            height: side,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          ),
        );
      },
    );
  }
}
