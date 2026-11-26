// The field "What are you looking for?" at the top of the Watches column (centred when there are
// no watches; its results: offers_view.dart), the "Watching …" line with Undo, and the parameter
// chips (on the results and in a Quick watch's header).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/voice.dart';

import 'app_look.dart';
import 'labels.dart';
import 'services.dart';
import 'theme.dart';
import 'watch_dialog.dart';

/// The one field: a product's name, a shop page or an EAN; Enter searches the web (offers_view.dart).
/// The mic button dictates; the clock button lists Ask AI's earlier searches.
class QuickField extends StatefulWidget {
  const QuickField({super.key, required this.model, required this.controller, required this.focusNode, required this.onOpenSession});
  final PriceModel model;
  final TextEditingController controller;
  final FocusNode focusNode;

  /// An earlier search (null: Ask AI's page with all of them).
  final void Function(int? sessionId) onOpenSession;

  @override
  State<QuickField> createState() => _QuickFieldState();
}

class _QuickFieldState extends State<QuickField> {
  String heard = '';
  PriceModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_typed);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_typed);
    super.dispose();
  }

  void _typed() {
    if (mounted) setState(() {});
  }

  /// Enter: the web search for these words (or the pasted page); the results show under the
  /// field, the user picks the pages to watch.
  void submit() {
    final text = widget.controller.text.trim();
    if (text.isEmpty) return;
    unawaited(model.searchOffers(text));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sessions = model.store.searchSessions(limit: 8);
    return TextField(
      key: const ValueKey('quick-field'),
      controller: widget.controller,
      focusNode: widget.focusNode,
      textInputAction: TextInputAction.go,
      onSubmitted: (_) => submit(),
      decoration: InputDecoration(
        hintText: tr('What are you looking for?'),
        helperText: heard.isEmpty ? null : heard,
        helperStyle: TextStyle(color: scheme.onSurfaceVariant.withValues(alpha: .7), fontStyle: FontStyle.italic),
        fillColor: scheme.surfaceContainerHighest,
        prefixIcon: Icon(Icons.auto_awesome_outlined, size: 20, color: scheme.primary),
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.controller.text.isNotEmpty)
              IconButton(
                key: const ValueKey('quick-go'),
                tooltip: tr('Search (Enter)'),
                onPressed: submit,
                icon: const Icon(Icons.arrow_forward, size: 20),
              ),
            PopupMenuButton<int>(
              key: const ValueKey('quick-history'),
              tooltip: tr('Earlier searches (Ask AI)'),
              icon: const Icon(Icons.history, size: 20),
              onSelected: (id) => widget.onOpenSession(id == 0 ? null : id),
              itemBuilder: (context) => [
                for (final s in sessions)
                  PopupMenuItem<int>(
                    key: ValueKey('quick-history-${s.id}'),
                    value: s.id,
                    child: Text(s.query, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                if (sessions.isNotEmpty) const PopupMenuDivider(),
                PopupMenuItem<int>(key: const ValueKey('quick-history-ask-page'), value: 0, child: Text(tr('Ask AI: all searches…'))),
              ],
            ),
            MicButton(appId: 'com.maprisma.PriceWatch', tr: tr, controller: widget.controller, focusNode: widget.focusNode, onPartial: (t) => setState(() => heard = t)),
            const SizedBox(width: AppSpace.xs),
          ],
        ),
      ),
    );
  }
}

/// The "Watching …" line of the watch just made: its shops, checked now, the next check, Undo
/// for a while, and when checks while the app is closed are off, a way to turn them on.
class QuickCreatedBanner extends StatefulWidget {
  const QuickCreatedBanner({super.key, required this.model});
  final PriceModel model;
  static const undoFor = Duration(seconds: 10);

  @override
  State<QuickCreatedBanner> createState() => _QuickCreatedBannerState();
}

class _QuickCreatedBannerState extends State<QuickCreatedBanner> {
  Timer? _tick;

  /// Seconds since the watch was made (the timer's ticks, so it follows the test clock too).
  int _seconds = 0;
  int? _for;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _start(int id) {
    if (_for == id) return;
    _for = id;
    _seconds = 0;
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _seconds++);
      if (_seconds >= QuickCreatedBanner.undoFor.inSeconds) t.cancel();
    });
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final created = model.lastCreated;
    final w = created == null ? null : model.watches.where((x) => x.id == created.watchId).firstOrNull;
    if (created == null || w == null) return const SizedBox.shrink();
    _start(w.id);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final left = QuickCreatedBanner.undoFor - Duration(seconds: _seconds);
    final next = w.seedUrls.isEmpty ? null : w.nextCheck(model.now);
    final line = [
      w.seedUrls.isEmpty ? tr('no shop yet') : (w.seedUrls.length == 1 ? tr('1 shop') : trf('{0} shops', [w.seedUrls.length])),
      if (w.lastCheckAt != null) tr('checked now'),
      if (next != null) trf('next check {0}', [fromNow(next, model.now)]),
    ].join(' · ');
    final timer = model.timer;
    final off = timer != null && timer.state != 'on';
    return Container(
      key: const ValueKey('quick-created'),
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(cornerSizes(context).control), border: Border(left: BorderSide(color: markColors(context).running, width: 4))),
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.xs, AppSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline, size: 18, color: markColors(context).running),
              const SizedBox(width: AppSpace.sm),
              Expanded(child: Text(trf('Watching {0}', [w.title]), style: text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis)),
              if (left > Duration.zero)
                TextButton(key: const ValueKey('quick-undo'), onPressed: () => model.undoQuick(w.id), child: Text(trf('Undo ({0})', [left.inSeconds]))),
              IconButton(
                key: const ValueKey('quick-created-close'),
                tooltip: tr('Close'),
                onPressed: () => setState(() => model.lastCreated = null),
                icon: const Icon(Icons.close, size: 16),
              ),
            ],
          ),
          Padding(padding: const EdgeInsets.only(left: 26), child: Text(line, key: const ValueKey('quick-created-line'), style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant))),
          if (off)
            Padding(
              padding: const EdgeInsets.only(left: 26, top: AppSpace.xs),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: AppSpace.sm,
                children: [
                  Text(tr('Checks while the app is closed are off'), key: const ValueKey('quick-background-off'), style: text.bodySmall?.copyWith(color: markColors(context).fresh)),
                  if (timer.installed && timer.error.isEmpty)
                    TextButton(key: const ValueKey('quick-background-on'), onPressed: model.timerBusy ? null : () => unawaited(model.setBackground(true)), child: Text(tr('Turn them on'))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// A watch's parameters as chips: the prompt's first (accent-tinted, × back to the set's value),
/// then the others (a popover to change them), ⚙ the whole dialog.
class ParamChips extends StatelessWidget {
  const ParamChips({super.key, required this.model, required this.watch, required this.chips, required this.onRemove, required this.onSet, this.onSettings, this.areaName, this.areaCurrency});
  final PriceModel model;
  final Watch watch;
  final List<QuickChip> chips;
  final ValueChanged<String> onRemove;
  final void Function(String field, Object? value) onSet;
  /// ⚙ the whole dialog (null: no ⚙, e.g. on the search's results before a watch exists).
  final VoidCallback? onSettings;

  /// The name of an area not stored yet (a prompt's new country).
  final String? areaName;

  /// The currency of the area the draft's prices are in (an area not stored yet has none in the
  /// model; null: the watch's area's).
  final String? areaCurrency;

  String label(String f) {
    final w = watch;
    final currency = areaCurrency ?? model.area(w.areaId)?.currency ?? 'EUR';
    return switch (f) {
      'area' => areaName ?? model.area(w.areaId)?.name ?? '?',
      'period' => w.periodTo != null ? trf('Until {0}', [day(w.periodTo!)]) : (w.periodDays == 1 ? tr('1 day') : trf('{0} days', [w.periodDays])),
      'interval' => intervalName(w.intervalMinutes),
      'delivery' => w.maxDeliveryDays == null ? tr('Any delivery time') : trf('Delivery ≤ {0} days', [w.maxDeliveryDays]),
      'payment' => w.paymentMethods.isEmpty ? tr('Any payment') : w.paymentMethods.map(paymentName).join(', '),
      'drop' => dropName(w.dropRule, currency),
      'condition' => conditionName(w.condition),
      _ => f,
    };
  }

  List<(Object?, String)> choices(String f) => switch (f) {
    'area' => [for (final a in model.areas) (a.id, a.name)],
    'period' => [for (final d in const [7, 14, 30, 60, 90]) ({'days': d, 'to': null, 'from': null}, trf('{0} days', [d]))],
    'interval' => [for (final m in const [60, 180, 360, 720, 1440, 10080]) (m, intervalName(m))],
    'delivery' => [(null, tr('Any delivery time')), for (final d in const [1, 2, 3, 5, 7, 14]) (d, trf('Delivery ≤ {0} days', [d]))],
    'payment' => [(<String>[], tr('Any payment')), for (final p in paymentMethodIds) (<String>[p], paymentName(p))],
    'drop' => [(const DropRule.any().toJson(), tr('Any drop')), for (final p in const [5, 10, 20]) (DropRule.percent(p).toJson(), trf('At least {0} % lower', [p]))],
    'condition' => [for (final c in conditionIds) (c, conditionName(c))],
    _ => const [],
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final r = cornerSizes(context).control;
    Widget chip(QuickChip c) {
      final words = label(c.field);
      if (c.fromPrompt) {
        return Container(
          key: ValueKey('chip-${c.field}'),
          padding: EdgeInsets.fromLTRB(AppSpace.sm, 3, c.removable ? 2 : AppSpace.sm, 3),
          decoration: BoxDecoration(color: scheme.primary.withValues(alpha: .14), borderRadius: BorderRadius.circular(r), border: Border.all(color: scheme.primary.withValues(alpha: .5))),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(words, style: text.labelMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600)),
              if (c.removable)
                Tooltip(
                  message: tr('Back to the default parameters'),
                  child: InkWell(
                    key: ValueKey('chip-x-${c.field}'),
                    borderRadius: BorderRadius.circular(r),
                    onTap: () => onRemove(c.field),
                    child: Padding(padding: const EdgeInsets.all(2), child: Icon(Icons.close, size: 14, color: scheme.primary)),
                  ),
                ),
            ],
          ),
        );
      }
      final options = choices(c.field);
      return PopupMenuButton<int>(
        key: ValueKey('chip-${c.field}'),
        tooltip: tr('Change'),
        onSelected: (i) => onSet(c.field, options[i].$1),
        itemBuilder: (context) => [for (final (i, o) in options.indexed) PopupMenuItem<int>(key: ValueKey('chip-${c.field}-$i'), value: i, child: Text(o.$2))],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: 3),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(r), border: Border.all(color: scheme.outlineVariant)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(words, style: text.labelMedium?.copyWith(color: scheme.onSurface)),
              Icon(Icons.arrow_drop_down, size: 16, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      );
    }

    return Wrap(
      spacing: AppSpace.xs,
      runSpacing: AppSpace.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final c in chips) chip(c),
        if (onSettings != null)
        SizedBox(
          height: 26,
          width: 26,
          child: IconButton(
            key: const ValueKey('chip-settings'),
            padding: EdgeInsets.zero,
            tooltip: tr('All parameters'),
            onPressed: onSettings,
            icon: Icon(Icons.settings_outlined, size: 16, color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// A small helper: the prompt's chips of a stored Quick watch, for its header.
Widget watchChips(BuildContext context, PriceModel model, Watch w, Map<String, Object?> quick) => ParamChips(
  key: ValueKey('watch-chips-${w.id}'),
  model: model,
  watch: w,
  chips: quickChips(w, quick),
  onRemove: (f) => model.revertChip(w.id, f),
  onSet: (f, v) => model.setChip(w.id, f, v),
  onSettings: () => showWatchDialog(context, model, watch: w),
);
