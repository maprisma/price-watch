import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/settings.dart';

import 'app_look.dart';
import 'labels.dart';
import 'services.dart';
import 'theme.dart';

/// A level's colour and icon (Safe Browsing's security warning overrides both).
(Color, IconData) trustLook(BuildContext context, TrustAssessment? a) {
  final scheme = Theme.of(context).colorScheme;
  final marks = markColors(context);
  if (a?.security != null) return (scheme.error, Icons.gpp_bad_outlined);
  return switch (a?.level) {
    TrustLevel.sourceWarning => (scheme.error, Icons.report_outlined),
    TrustLevel.reviewAdvised => (marks.fresh, Icons.warning_amber_rounded),
    // green as in a traffic light, but only "few observed concerns": never a seal
    TrustLevel.fewConcerns => (marks.running, Icons.fact_check_outlined),
    _ => (scheme.onSurfaceVariant, Icons.help_outline),
  };
}

/// The level's words, or "Security warning" when Safe Browsing listed the site.
String trustLabel(TrustAssessment? a) => a == null ? TrustLevel.insufficient.label : (a.security != null ? tr('Security warning') : a.level.label);

/// The trust badge of a shop (on vendor cards, the vendor lists and the Shops page): colour
/// and icon by level; a tap opens the evidence.
class TrustBadge extends StatelessWidget {
  const TrustBadge({super.key, required this.assessment, this.onTap});
  final TrustAssessment? assessment;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = trustLook(context, assessment);
    final radius = cornerSizes(context).small;
    final label = trustLabel(assessment);
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: color.withValues(alpha: .14), borderRadius: BorderRadius.circular(radius)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 3),
          Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
        ],
      ),
    );
    if (onTap == null) return Semantics(label: label, child: badge);
    return Tooltip(
      message: tr('Shop evidence'),
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(borderRadius: BorderRadius.circular(radius), onTap: onTap, child: badge),
    );
  }
}

/// The evidence of one shop in a dialog (from a vendor card's badge).
Future<void> showEvidenceDialog(BuildContext context, PriceModel model, int shopId) => showDialog<void>(
  context: context,
  builder: (context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      key: const ValueKey('evidence-dialog'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.md),
                child: EvidencePanel(model: model, shopId: shopId, title: true),
              ),
            ),
            Divider(height: 1, color: scheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [FilledButton(key: const ValueKey('evidence-close'), onPressed: () => Navigator.pop(context), child: Text(tr('Close')))],
              ),
            ),
          ],
        ),
      ),
    );
  },
);

/// Everything Price Watch knows about a shop: the level with its first reason, a security
/// warning, each signal with its source and date, what could not be checked, the lookup links,
/// attached warnings ("Attach a warning…") and the private notes. Evidence, never a verdict.
class EvidencePanel extends StatelessWidget {
  const EvidencePanel({super.key, required this.model, required this.shopId, this.title = false});
  final PriceModel model;
  final int shopId;

  /// Shows the shop's name over it (the dialog; the Shops page has its own title).
  final bool title;

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: model, builder: (context, _) => _build(context));

  Widget _build(BuildContext context) {
    final shop = model.shopById[shopId];
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    if (shop == null) return Text(tr('This shop is gone.'));
    final a = model.assessments[shopId];
    // the level's card shows the level; a security warning has a card of its own
    final (color, icon) = trustLook(context, a == null ? null : _withoutSecurity(a));
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final refreshing = model.refreshingShops.contains(shopId);
    final watches = model.watchesOfShop(shopId);
    final concerns = [for (final r in a?.reasons ?? const <TrustReason>[]) if (r.kind != 'safe_browsing' || r.state != 'threat') r];

    return Column(
      key: ValueKey('evidence-$shopId'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title) ...[
          Text(shop.label, style: text.titleLarge),
          Text(
            [
              shop.isSeller ? trf('Seller on {0}', [shop.domain]) : shop.domain,
              if (watches.isNotEmpty) trf('in {0}', [watches.map((w) => w.$2).join(', ')]),
            ].join(' · '),
            style: muted,
          ),
          const SizedBox(height: AppSpace.lg),
        ],
        // the level: coloured mark, name, its first reason
        Container(
          key: const ValueKey('evidence-level'),
          padding: const EdgeInsets.all(AppSpace.md),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(cornerSizes(context).control),
            border: Border(left: BorderSide(color: color, width: 3)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a?.level.label ?? TrustLevel.insufficient.label, style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(a?.summary ?? tr('Too little could be checked to say more.'), style: text.bodyMedium),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (a?.security != null) ...[
          const SizedBox(height: AppSpace.sm),
          Container(
            key: const ValueKey('evidence-security'),
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: scheme.error.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(cornerSizes(context).control),
              border: Border(left: BorderSide(color: scheme.error, width: 3)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.gpp_bad_outlined, color: scheme.error),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Security warning'), style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: scheme.error)),
                      const SizedBox(height: 2),
                      Text(a!.security!.text, style: text.bodyMedium),
                      Text(trf('{0} · {1}', [a.security!.source, day(a.security!.date!)]), style: muted),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpace.lg),
        SettingsSection(
          title: tr('What was found'),
          note: tr('Evidence, never a verdict: each line names where it comes from and when. An old domain, a valid certificate or payment logos prove little and earn nothing.'),
          children: [
            if (concerns.isEmpty) SettingsItem(title: tr('Nothing checked yet'), description: tr('Check now or Check again looks.')),
            for (final r in concerns) _ReasonRow(model: model, reason: r),
          ],
        ),
        if (a != null && a.stale.isNotEmpty) ...[
          const SizedBox(height: AppSpace.lg),
          SettingsSection(
            key: const ValueKey('evidence-stale'),
            title: tr('Older, not current'),
            note: tr('Found once but expired: it counts for nothing until it is found again (Check again).'),
            children: [for (final r in a.stale) _ReasonRow(model: model, reason: r)],
          ),
        ],
        if (a != null && a.unchecked.isNotEmpty) ...[
          const SizedBox(height: AppSpace.lg),
          SettingsSection(
            title: tr('Could not be checked'),
            children: [
              for (final (i, u) in a.unchecked.indexed)
                SettingsItem(key: ValueKey('unchecked-$i'), leading: Icon(Icons.remove_circle_outline, size: 18, color: scheme.onSurfaceVariant), title: u),
            ],
          ),
        ],
        const SizedBox(height: AppSpace.lg),
        SettingsSection(
          title: tr('Look it up yourself'),
          note: tr('Price Watch doesn’t search warning lists itself. When you find a warning, attach it: the shop then shows it with its source.'),
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: [
                  for (final l in lookupLinks(shop.domain))
                    OutlinedButton.icon(
                      key: ValueKey('lookup-${l.id}'),
                      onPressed: () => _lookup(context, l),
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: Text(l.label),
                    ),
                  FilledButton.tonalIcon(
                    key: const ValueKey('attach-warning'),
                    onPressed: () => showAttachWarningDialog(context, model, shop),
                    icon: const Icon(Icons.add_alert_outlined, size: 16),
                    label: Text(tr('Attach a warning…')),
                  ),
                ],
              ),
            ),
            for (final w in model.shopWarnings[shopId] ?? const <ShopWarning>[])
              SettingsItem(
                key: ValueKey('warning-${w.id}'),
                leading: Icon(w.kind == 'problems' ? Icons.feedback_outlined : Icons.report_outlined, size: 18, color: scheme.error),
                title: warningText(w),
                description: [if (w.url.isNotEmpty) w.url, if (w.note.isNotEmpty) w.note].join(' · '),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (w.url.isNotEmpty)
                      IconButton(key: ValueKey('warning-open-${w.id}'), tooltip: tr('Open in the browser'), onPressed: () => model.services.open(w.url), icon: const Icon(Icons.open_in_new, size: 18)),
                    IconButton(
                      key: ValueKey('warning-remove-${w.id}'),
                      tooltip: tr('Remove'),
                      onPressed: () => model.removeWarning(w.id),
                      icon: Icon(Icons.close, size: 18, color: scheme.error),
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpace.lg),
        ShopNotes(key: ValueKey('notes-$shopId'), model: model, shop: shop),
        const SizedBox(height: AppSpace.lg),
        Row(
          children: [
            Expanded(child: Text(tr('Price Watch shows what it found and where; it never calls a shop fraudulent itself, and the AI never sets a level.'), style: muted)),
            const SizedBox(width: AppSpace.md),
            OutlinedButton.icon(
              key: const ValueKey('evidence-refresh'),
              onPressed: refreshing || model.services.trust == null ? null : () => unawaited(model.refreshShop(shopId)),
              icon: refreshing ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh, size: 18),
              label: Text(refreshing ? tr('Checking…') : tr('Check again')),
            ),
          ],
        ),
      ],
    );
  }

  static TrustAssessment _withoutSecurity(TrustAssessment a) =>
      TrustAssessment(level: a.level, points: a.points, coverage: a.coverage, reasons: a.reasons, unchecked: a.unchecked, warnings: a.warnings, stale: a.stale);

  void _lookup(BuildContext context, LookupLink l) {
    if (l.copy.isNotEmpty) {
      final copy = model.services.copyText;
      copy != null ? copy(l.copy) : unawaited(Clipboard.setData(ClipboardData(text: l.copy)));
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(trf('{0} is on the clipboard: paste it into the Fakeshop-Finder.', [l.copy]))));
    }
    model.services.open(l.url);
  }
}

class _ReasonRow extends StatelessWidget {
  const _ReasonRow({required this.model, required this.reason});
  final PriceModel model;
  final TrustReason reason;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final marks = markColors(context);
    final r = reason;
    final (Color color, IconData icon) = switch (r.state) {
      _ when r.kind == 'warning' => (scheme.error, Icons.report_outlined),
      'threat' => (scheme.error, Icons.gpp_bad_outlined),
      'concern' => (marks.fresh, Icons.warning_amber_rounded),
      'stale' => (scheme.onSurfaceVariant, Icons.history_toggle_off),
      _ => (scheme.onSurfaceVariant, Icons.check_circle_outline),
    };
    final when = r.date == null ? '' : day(r.date!);
    final until = r.expires == null || r.kind == 'warning' ? '' : trf('until {0}', [day(r.expires!)]);
    return SettingsItem(
      key: ValueKey('${r.state == 'stale' ? 'stale' : 'reason'}-${r.kind}'),
      leading: Icon(icon, size: 18, color: color),
      title: r.text,
      description: [if (r.source.isNotEmpty) r.source, if (when.isNotEmpty) when, if (until.isNotEmpty) until].join(' · '),
      trailing: r.url.startsWith('http')
          ? IconButton(tooltip: tr('Open in the browser'), onPressed: () => model.services.open(r.url), icon: const Icon(Icons.open_in_new, size: 18))
          : null,
    );
  }
}

/// The user's private notes about a shop: saved with Save, never counted.
class ShopNotes extends StatefulWidget {
  const ShopNotes({super.key, required this.model, required this.shop});
  final PriceModel model;
  final Shop shop;
  @override
  State<ShopNotes> createState() => _ShopNotesState();
}

class _ShopNotesState extends State<ShopNotes> {
  late final controller = TextEditingController(text: widget.shop.notes);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  bool get _changed => controller.text.trim() != widget.shop.notes;

  @override
  Widget build(BuildContext context) => SettingsSection(
    title: tr('Your notes'),
    note: tr('For you only: Price Watch never sends them, and they never count for the level.'),
    children: [
      Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            TextField(
              key: const ValueKey('shop-notes'),
              controller: controller,
              minLines: 2,
              maxLines: 6,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(hintText: tr('E.g. ordered once, delivery took two weeks.'), border: const OutlineInputBorder()),
            ),
            const SizedBox(height: AppSpace.sm),
            FilledButton(
              key: const ValueKey('shop-notes-save'),
              onPressed: _changed ? () => setState(() => widget.model.setShopNotes(widget.shop.id, controller.text)) : null,
              child: Text(tr('Save notes')),
            ),
          ],
        ),
      ),
    ],
  );
}

/// Attach a warning: the source's name, its address, the day and the kind (a fake-shop or
/// fraud warning, or problem reports).
Future<ShopWarning?> showAttachWarningDialog(BuildContext context, PriceModel model, Shop shop) =>
    showDialog<ShopWarning>(context: context, builder: (_) => _WarningDialog(model: model, shop: shop));

class _WarningDialog extends StatefulWidget {
  const _WarningDialog({required this.model, required this.shop});
  final PriceModel model;
  final Shop shop;
  @override
  State<_WarningDialog> createState() => _WarningDialogState();
}

class _WarningDialogState extends State<_WarningDialog> {
  final source = TextEditingController(), url = TextEditingController(), note = TextEditingController();
  late final date = TextEditingController(text: day(widget.model.now));
  String kind = 'fraud';
  String? error;

  @override
  void dispose() {
    for (final c in [source, url, note, date]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final d = DateTime.tryParse(date.text.trim());
    if (source.text.trim().isEmpty) return setState(() => error = tr('Name the source, e.g. Watchlist Internet.'));
    if (d == null) return setState(() => error = tr('The date is yyyy-mm-dd.'));
    try {
      final w = widget.model.addWarning(ShopWarning(shopId: widget.shop.id, source: source.text, url: url.text, date: d, kind: kind, note: note.text, addedAt: widget.model.now));
      Navigator.pop(context, w);
    } on StoreError catch (e) {
      setState(() => error = e.code == 'invalid' && e.message.startsWith('not a web address') ? tr('The address must start with https://.') : e.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('warning-dialog'),
    title: Text(trf('Attach a warning about {0}', [widget.shop.domain])),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('What a source says about this shop, as you found it. The shop then shows “Source warning” with the source named.'), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpace.md),
          TextField(key: const ValueKey('warning-source'), controller: source, autofocus: true, decoration: InputDecoration(labelText: tr('Source'), hintText: tr('E.g. Watchlist Internet'))),
          const SizedBox(height: AppSpace.sm),
          TextField(key: const ValueKey('warning-url'), controller: url, decoration: InputDecoration(labelText: tr('Address of the warning'), hintText: 'https://')),
          const SizedBox(height: AppSpace.sm),
          TextField(key: const ValueKey('warning-date'), controller: date, decoration: InputDecoration(labelText: tr('Date (yyyy-mm-dd)'))),
          const SizedBox(height: AppSpace.md),
          SegmentedButton<String>(
            key: const ValueKey('warning-kind'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: 'fraud', label: Text(tr('Fake-shop or fraud warning'))),
              ButtonSegment(value: 'problems', label: Text(tr('Problem reports'))),
            ],
            selected: {kind},
            onSelectionChanged: (s) => setState(() => kind = s.first),
          ),
          const SizedBox(height: AppSpace.sm),
          TextField(key: const ValueKey('warning-note'), controller: note, decoration: InputDecoration(labelText: tr('Note (optional)'))),
          if (error != null) ...[
            const SizedBox(height: AppSpace.sm),
            Text(error!, key: const ValueKey('warning-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
      FilledButton(key: const ValueKey('warning-save'), onPressed: _save, child: Text(tr('Attach'))),
    ],
  );
}

/// The Shops page: every shop with its level, notes, warnings and the watches it is in, worst
/// first; a shop opens to its evidence.
class ShopsPage extends StatelessWidget {
  const ShopsPage({super.key, required this.model, required this.shopId, required this.onOpen});
  final PriceModel model;
  final int? shopId;
  final ValueChanged<int?> onOpen;

  @override
  Widget build(BuildContext context) {
    final shop = shopId == null ? null : model.shopById[shopId];
    if (shop != null) {
      return SettingsPage(
        key: ValueKey('shop-page-${shop.id}'),
        title: shop.label,
        actions: [TextButton.icon(key: const ValueKey('shop-back'), onPressed: () => onOpen(null), icon: const Icon(Icons.arrow_back), label: Text(tr('All shops')))],
        children: [EvidencePanel(model: model, shopId: shop.id)],
      );
    }
    final scheme = Theme.of(context).colorScheme;
    int rank(Shop s) {
      final a = model.assessments[s.id];
      if (a?.security != null) return 0;
      return switch (a?.level) {
        TrustLevel.sourceWarning => 1,
        TrustLevel.reviewAdvised => 2,
        TrustLevel.fewConcerns => 4,
        _ => 3,
      };
    }

    final shops = [...model.shops]..sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    if (shops.isEmpty && model.unassignedShops.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.storefront_outlined, size: 40, color: scheme.onSurfaceVariant),
              const SizedBox(height: AppSpace.md),
              Text(tr('No shops yet'), style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: AppSpace.xs),
              Text(tr('The shops of your watches and vendor lists show here with what was found about them.'), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant), textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }
    return SettingsPage(
      key: const ValueKey('shops-page'),
      title: tr('Shops'),
      children: [
        SettingsSection(
          note: tr('Evidence, never a verdict: a level sums up what was found and where. Open a shop for the reasons, the lookup links and your notes.'),
          children: [
            for (final s in shops) _shopRow(context, s),
          ],
        ),
        if (model.unassignedShops.isNotEmpty)
          SettingsSection(
            key: const ValueKey('unassigned-section'),
            title: tr('From before the shop list was corrected'),
            note: tr('These notes and warnings were kept for a name that turned out to hold several shops (or a seller known only by name). Assign them to the shop they are about, or delete them.'),
            children: [for (final u in model.unassignedShops) _unassignedRow(context, u)],
          ),
      ],
    );
  }

  Widget _unassignedRow(BuildContext context, Shop u) {
    final scheme = Theme.of(context).colorScheme;
    final warnings = model.shopWarnings[u.id] ?? const <ShopWarning>[];
    return SettingsItem(
      key: ValueKey('unassigned-${u.id}'),
      leading: Icon(Icons.inventory_2_outlined, size: 20, color: scheme.onSurfaceVariant),
      title: u.isSeller ? trf('{0} on {1}', [u.seller, u.domain]) : u.domain,
      description: [
        if (u.notes.isNotEmpty) trf('Note: {0}', [u.notes.split('\n').first]),
        for (final w in warnings) warningText(w),
      ].join(' · '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(key: ValueKey('unassigned-assign-${u.id}'), onPressed: () => _assign(context, u), child: Text(tr('Assign…'))),
          IconButton(
            key: ValueKey('unassigned-delete-${u.id}'),
            tooltip: tr('Delete'),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(tr('Delete these notes and warnings?')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancel'))),
                    FilledButton(key: const ValueKey('unassigned-delete-ok'), onPressed: () => Navigator.pop(context, true), child: Text(tr('Delete'))),
                  ],
                ),
              );
              if (ok == true) model.deleteUnassigned(u.id);
            },
            icon: Icon(Icons.delete_outline, size: 18, color: scheme.error),
          ),
        ],
      ),
    );
  }

  Future<void> _assign(BuildContext context, Shop u) async {
    // the shops of the same domain first (the tenants it held), then the rest
    final candidates = [...model.shops]..sort((a, b) {
      int near(Shop s) => s.domain == u.domain || s.domain.endsWith('.${u.domain}') ? 0 : 1;
      final r = near(a).compareTo(near(b));
      return r != 0 ? r : a.label.toLowerCase().compareTo(b.label.toLowerCase());
    });
    final to = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        key: const ValueKey('assign-dialog'),
        title: Text(trf('Assign to which shop? ({0})', [u.domain])),
        children: [
          for (final s in candidates)
            SimpleDialogOption(
              key: ValueKey('assign-to-${s.id}'),
              onPressed: () => Navigator.pop(context, s.id),
              child: Text(s.label == s.domain ? s.domain : '${s.label} · ${s.domain}'),
            ),
        ],
      ),
    );
    if (to != null) model.assignEvidence(u.id, to);
  }

  Widget _shopRow(BuildContext context, Shop s) {
    final a = model.assessments[s.id];
    final (color, icon) = trustLook(context, a);
    final watches = model.watchesOfShop(s.id);
    final warnings = model.shopWarnings[s.id] ?? const <ShopWarning>[];
    final firstNote = s.notes.split('\n').first;
    return SettingsItem(
      key: ValueKey('shop-row-${s.id}'),
      leading: Icon(icon, size: 20, color: color),
      title: s.isSeller ? trf('{0} on {1}', [s.label, s.domain]) : (s.label == s.domain ? s.domain : '${s.label} · ${s.domain}'),
      description: [
        a?.summary ?? '',
        if (watches.isNotEmpty) trf('In: {0}', [watches.map((w) => w.$2).join(', ')]),
        if (warnings.length == 1) tr('1 warning attached'),
        if (warnings.length > 1) trf('{0} warnings attached', [warnings.length]),
        if (firstNote.isNotEmpty) trf('Note: {0}', [firstNote]),
      ].where((x) => x.isNotEmpty).join(' · '),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [TrustBadge(assessment: a), const Icon(Icons.chevron_right)]),
      onTap: () => onOpen(s.id),
    );
  }
}
