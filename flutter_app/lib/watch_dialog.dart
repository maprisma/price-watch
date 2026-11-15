import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'app_look.dart';
import 'find_shops_view.dart' show foundReasonText;
import 'theme.dart';
import 'home.dart' show confirmDelete;
import 'labels.dart';
import 'services.dart';
import 'settings_widgets.dart';

const periodDayChoices = [7, 14, 30, 60, 90, 180, 365];
const deliveryChoices = [1, 2, 3, 5, 7, 14];
const sellerChoices = [1, 3, 5, 10, 15, 20, 30, 50];

/// The watch's parameter dialog (new: paste product pages → Preview → Save). [watch] null:
/// a new watch, starting from the default parameter set, or from [initial] (Ask AI's Define
/// watch: product, pages, area and parameters filled in; Save makes it).
Future<Watch?> showWatchDialog(BuildContext context, PriceModel model, {Watch? watch, Watch? initial}) => showDialog<Watch>(
  context: context,
  builder: (_) => WatchDialog(model: model, watch: watch, initial: initial),
);

/// A frame for the big dialogs: title, a scrolling body, the footer with the main action last.
class FormDialog extends StatelessWidget {
  const FormDialog({super.key, required this.title, required this.children, required this.actions, this.leading, this.width = 720});
  final String title;
  final List<Widget> children, actions;
  final Widget? leading;
  final double width;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Dialog(
      insetPadding: const EdgeInsets.all(AppSpace.lg),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: size.height * .9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.md), child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: AppSpace.lg), children[i]],
                  ],
                ),
              ),
            ),
            WindowFooter(leading: leading, children: actions),
          ],
        ),
      ),
    );
  }
}

class WatchDialog extends StatefulWidget {
  const WatchDialog({super.key, required this.model, this.watch, this.initial});
  final PriceModel model;
  final Watch? watch;

  /// A new watch filled in beforehand (Define watch); [watch] must be null then.
  final Watch? initial;
  @override
  State<WatchDialog> createState() => _WatchDialogState();
}

class _WatchDialogState extends State<WatchDialog> {
  late Watch draft;
  Watch? get _given => widget.watch ?? widget.initial;
  late final title = TextEditingController(text: _given?.title ?? '');
  late final urls = TextEditingController(text: _given?.seedUrls.join('\n') ?? '');
  late final gtin = TextEditingController(text: _given?.gtin ?? '');
  late final modelName = TextEditingController(text: _given?.model ?? '');
  late final variant = TextEditingController(text: _given?.variant ?? '');
  int? startFrom;

  /// The drop value field holds something that is no number: Save waits.
  bool dropValid = true;

  /// Raised each time a parameter set is applied (the drop value field shows its value again).
  int generation = 0;
  List<Preview>? previews;
  bool previewing = false;
  String? error;

  /// Find shops in the dialog: what it found (null: not asked), whether it runs.
  ShopFindResult? found;
  bool finding = false;

  /// What the running or last Find shops searched for ([_findKey]); a change of the product,
  /// area or vendor list stops it and drops its results ([_findGen] tells a stale answer).
  String? _searchedKey;
  int _findGen = 0;

  String _findKey() => [title.text.trim(), gtin.text.trim(), modelName.text.trim(), variant.text.trim(), draft.condition, draft.areaId, draft.vendorListId].join('\u0000');

  void _identityChanged() {
    if (_searchedKey == null || _searchedKey == _findKey()) return;
    _searchedKey = null;
    _findGen++;
    if (finding) model.services.finder?.cancel();
    setState(() {
      found = null;
      finding = false;
    });
  }

  PriceModel get model => widget.model;
  bool get isNew => widget.watch == null;

  @override
  void initState() {
    super.initState();
    for (final c in [title, gtin, modelName, variant]) {
      c.addListener(_identityChanged);
    }
    if (widget.watch != null) {
      draft = widget.watch!;
    } else if (widget.initial != null) {
      draft = widget.initial!;
      startFrom = model.defaultSet.id;
    } else {
      final set = model.defaultSet;
      startFrom = set.id;
      draft = set.applyTo(Watch(title: '', areaId: set.areaId));
    }
  }

  /// Find shops for the product as typed (nothing is saved): confirmed pages go into the
  /// product pages field (up to the seller limit), the others are listed with Add.
  Future<void> _findShops() async {
    final f = model.services.finder;
    if (f == null || f.job != null) return;
    if (title.text.trim().isEmpty) {
      setState(() => error = tr('The watch needs a name.'));
      return;
    }
    final g = gtin.text.replaceAll(RegExp(r'[\s-]'), '');
    final w = draft.copyWith(id: widget.watch?.id ?? 0, title: title.text.trim(), seedUrls: _urls, gtin: RegExp(r'^\d{8,14}$').hasMatch(g) ? g : '', model: modelName.text.trim(), variant: variant.text.trim());
    final gen = ++_findGen;
    _searchedKey = _findKey();
    setState(() {
      finding = true;
      error = null;
      found = null;
    });
    try {
      final r = await f.find(w);
      // the product, area or vendor list changed meanwhile: these pages are not for it
      if (!mounted || gen != _findGen || _searchedKey != _findKey()) return;
      setState(() {
        found = r;
        // one page per shop, none for a shop already in the field
        final add = pagesToAdd(r.confirmed, existing: _urls);
        for (final p in r.confirmed) {
          if (add.contains(p.url) && _addUrl(p.url)) p.added = true;
        }
      });
    } on StateError {
      // another Find shops runs
    } finally {
      if (mounted && gen == _findGen) setState(() => finding = false);
    }
  }

  /// Puts [url] into the product pages field (once, up to the seller limit).
  bool _addUrl(String url) {
    final list = _urls;
    if (list.contains(url) || list.length >= draft.sellerLimit) return false;
    urls.text = [...list, url].join('\n');
    return true;
  }

  @override
  void dispose() {
    if (finding) model.services.finder?.cancel();
    for (final c in [title, urls, gtin, modelName, variant]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _urls => [for (final l in urls.text.split(RegExp(r'[\s,]+'))) if (l.trim().isNotEmpty) l.trim()];

  Future<void> _preview() async {
    final list = _urls;
    if (list.isEmpty) return;
    setState(() {
      previewing = true;
      previews = null;
    });
    final out = <Preview>[];
    for (final u in list.take(10)) {
      out.add(await model.services.core.preview(u));
      if (!mounted) return;
    }
    // the first product found names the watch and its identity when those are empty
    final product = out.map((p) => p.extraction?.product()).nonNulls.firstOrNull;
    setState(() {
      previewing = false;
      previews = out;
      if (product != null) {
        if (title.text.trim().isEmpty) title.text = product.name;
        if (gtin.text.trim().isEmpty) gtin.text = product.gtin;
        if (modelName.text.trim().isEmpty) modelName.text = product.mpn;
      }
    });
  }

  void _save() {
    final bad = _urls.where((u) => !(Uri.tryParse(u)?.scheme == 'https' && (Uri.tryParse(u)?.host.isNotEmpty ?? false))).toList();
    if (title.text.trim().isEmpty) {
      setState(() => error = tr('The watch needs a name.'));
      return;
    }
    if (bad.isNotEmpty) {
      setState(() => error = trf('Not an https:// address: {0}', [bad.first]));
      return;
    }
    final g = gtin.text.replaceAll(RegExp(r'[\s-]'), '');
    if (g.isNotEmpty && !RegExp(r'^\d{8,14}$').hasMatch(g)) {
      setState(() => error = tr('An EAN/GTIN has 8 to 14 digits.'));
      return;
    }
    final w = draft.copyWith(title: title.text.trim(), seedUrls: _urls, gtin: g, model: modelName.text.trim(), variant: variant.text.trim());
    try {
      Navigator.pop(context, model.saveWatch(w));
    } on StoreError catch (e) {
      setState(() => error = e.message);
    }
  }

  Future<void> _remove() async {
    final w = widget.watch!;
    if (!await confirmDelete(context, title: trf('Delete {0}?', [w.title]), text: tr('Its shops, prices and history are deleted too.'))) return;
    model.removeWatch(w.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FormDialog(
      title: widget.initial != null ? tr('Define watch') : (isNew ? tr('New watch') : tr('Watch parameters')),
      leading: error == null ? null : Text(error!, key: const ValueKey('dialog-error'), style: TextStyle(color: scheme.error)),
      actions: [
        TextButton(key: const ValueKey('dialog-cancel'), onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        if (!isNew)
          TextButton(key: const ValueKey('watch-delete'), style: TextButton.styleFrom(foregroundColor: scheme.error), onPressed: _remove, child: Text(tr('Delete…'))),
        FilledButton(key: const ValueKey('watch-save'), onPressed: dropValid || draft.dropRule.kind == 'any' ? _save : null, child: Text(tr('Save'))),
      ],
      children: [
        SettingsSection(
          title: tr('Start from'),
          children: [
            SettingsChoice<int>(
              key: const ValueKey('start-from'),
              title: tr('Parameter set'),
              description: tr('Fills in the parameters below; the product stays.'),
              value: startFrom ?? -1,
              choices: [
                if (startFrom == null) (-1, tr('As saved')),
                for (final s in model.paramSets) (s.id, s.isDefault ? trf('{0} (default)', [s.name]) : s.name),
              ],
              onChanged: (id) {
                final set = model.paramSets.where((s) => s.id == id).firstOrNull;
                if (set == null) return;
                setState(() {
                  startFrom = id;
                  // a field of another kind starts afresh (valid); the same kind's field is set
                  // again from the set and reports itself (generation)
                  if (set.dropRule.kind != draft.dropRule.kind) dropValid = true;
                  draft = set.applyTo(draft);
                  generation++;
                });
                _identityChanged();
              },
            ),
          ],
        ),
        SettingsSection(
          title: tr('Product pages'),
          note: tr('One address per line. Pages are read only as data; Amazon and other link-only shops are never read automatically.'),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.sm),
              child: TextField(
                key: const ValueKey('watch-urls'),
                controller: urls,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(hintText: 'https://…', fillColor: Theme.of(context).colorScheme.surfaceContainerHighest),
              ),
            ),
            SettingsItem(
              title: tr('Preview'),
              description: tr('Reads the pages now and shows what they say about the product.'),
              trailing: previewing
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : OutlinedButton.icon(key: const ValueKey('watch-preview'), onPressed: _preview, icon: const Icon(Icons.travel_explore, size: 18), label: Text(tr('Preview'))),
            ),
            for (final p in previews ?? const <Preview>[]) PreviewRow(preview: p),
            if (model.services.finder != null)
              SettingsItem(
                title: tr('Find shops'),
                description: found == null
                    ? tr('Looks for the product below in the shops’ own search pages and adds the pages that are surely it.')
                    : (found!.confirmed.isEmpty ? tr('Nothing confirmed.') : trf('{0} pages added above.', [found!.confirmed.where((p) => p.added).length])),
                trailing: finding
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                          const SizedBox(width: AppSpace.sm),
                          TextButton(key: const ValueKey('dialog-find-cancel'), onPressed: model.cancelFind, child: Text(tr('Cancel'))),
                        ],
                      )
                    : OutlinedButton.icon(
                        key: const ValueKey('dialog-find-shops'),
                        onPressed: model.findJob != null ? null : _findShops,
                        icon: const Icon(Icons.travel_explore, size: 18),
                        label: Text(tr('Find shops')),
                      ),
              ),
            for (final p in found?.offered ?? const <FoundPage>[])
              SettingsItem(
                key: ValueKey('dialog-offered-${p.url}'),
                leading: Icon(Icons.help_outline, size: 20, color: markColors(context).fresh),
                title: [p.shop, if (p.comparedMinor != null && p.comparedCurrency != null) money(p.comparedMinor!, p.comparedCurrency!)].join(' · '),
                description: '${p.title}\n${foundReasonText(p.reason)}',
                trailing: p.added || _urls.contains(p.url)
                    ? Text(tr('Added'))
                    : OutlinedButton(
                        key: ValueKey('dialog-offered-add-${p.url}'),
                        onPressed: () => setState(() => p.added = _addUrl(p.url)),
                        child: Text(tr('Add')),
                      ),
              ),
          ],
        ),
        SettingsSection(
          title: tr('Product'),
          children: [
            _field(tr('Name'), title, const ValueKey('watch-title')),
            _field(tr('EAN / GTIN'), gtin, const ValueKey('watch-gtin')),
            _field(tr('Model'), modelName, const ValueKey('watch-model')),
            _field(tr('Variant (colour, size …)'), variant, const ValueKey('watch-variant')),
            SettingsChoice<String>(
              key: const ValueKey('watch-condition'),
              title: tr('Condition'),
              value: draft.condition,
              choices: [for (final c in conditionIds) (c, conditionName(c))],
              onChanged: (v) {
                setState(() => draft = draft.copyWith(condition: v));
                _identityChanged();
              },
            ),
          ],
        ),
        ParamsForm(
          model: model,
          value: draft,
          dates: true,
          generation: generation,
          onValid: (ok) => setState(() => dropValid = ok),
          onChanged: (w) {
            setState(() {
              if (w.dropRule != draft.dropRule) dropValid = true;
              if (w.areaId != draft.areaId && w.dropRule.kind == 'below' &&
                  model.area(w.areaId)?.currency != model.area(draft.areaId)?.currency) dropValid = false;
              draft = w;
            });
            _identityChanged();
          },
        ),
      ],
    );
  }

  Widget _field(String label, TextEditingController c, Key key) => SettingsItem(
    title: label,
    trailing: SizedBox(width: 320, child: TextField(key: key, controller: c, decoration: InputDecoration(fillColor: Theme.of(context).colorScheme.surfaceContainerHighest))),
  );
}

/// One previewed page: what was found, or why nothing was.
class PreviewRow extends StatelessWidget {
  const PreviewRow({super.key, required this.preview});
  final Preview preview;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = preview;
    final host = Uri.tryParse(p.url)?.host ?? p.url;
    final product = p.extraction?.product();
    final offer = product?.offers.where((o) => o.priceMinor != null).firstOrNull;
    String description;
    IconData icon;
    Color? color;
    if (p.linkOnly) {
      description = tr('Link only: not read automatically; check the price in the browser.');
      icon = Icons.open_in_new;
    } else if (p.error != null) {
      description = problemText(p.error!);
      icon = Icons.error_outline;
      color = scheme.error;
    } else if (offer == null) {
      description = trf('{0} found, but no price', [product?.name ?? '']);
      icon = Icons.help_outline;
    } else {
      final ship = offer.shipping.where((s) => s.rateMinor != null).firstOrNull;
      description = [
        product!.name,
        money(offer.priceMinor!, offer.currency!),
        if (offer.aggregate) tr('lowest of several offers'),
        ship == null ? tr('shipping unknown') : (ship.rateMinor == 0 ? tr('free shipping') : trf('+ {0} shipping', [money(ship.rateMinor!, ship.currency!)])),
        availabilityName(offer.availability),
        if (product.gtin.isNotEmpty) 'GTIN ${product.gtin}',
      ].join(' · ');
      icon = Icons.check_circle_outline;
    }
    return SettingsItem(
      key: ValueKey('preview-${p.url}'),
      leading: Icon(icon, size: 20, color: color),
      title: host,
      description: description,
    );
  }
}

/// The parameters a watch and a parameter set share. [dates]: the period may also be
/// from–to dates (a watch); a set only has a number of days.
class ParamsForm extends StatelessWidget {
  const ParamsForm({super.key, required this.model, required this.value, required this.onChanged, this.dates = false, this.onValid, this.generation = 0});

  /// See [DropValueRow.generation].
  final int generation;

  /// The drop value field's validity (see [DropValueRow.onValid]).
  final ValueChanged<bool>? onValid;
  final PriceModel model;
  final Watch value;
  final ValueChanged<Watch> onChanged;
  final bool dates;

  @override
  Widget build(BuildContext context) {
    final w = value;
    final area = model.area(w.areaId);
    final currency = area?.currency ?? 'EUR';
    final byDates = dates && w.periodTo != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: tr('Where and when'),
          children: [
            SettingsChoice<int>(
              key: const ValueKey('param-area'),
              title: tr('Area'),
              description: area == null ? null : '${area.countries.length > 4 ? trf('{0} countries', [area.countries.length]) : area.countries.join(', ')} · ${area.currency}',
              value: w.areaId,
              choices: [for (final a in model.areas) (a.id, a.name)],
              onChanged: (v) => onChanged(w.copyWith(areaId: v)),
            ),
            if (dates)
              SettingsItem(
                title: tr('Period'),
                trailing: SegmentedButton<bool>(
                  key: const ValueKey('param-period-mode'),
                  showSelectedIcon: false,
                  segments: [ButtonSegment(value: false, label: Text(tr('Days'))), ButtonSegment(value: true, label: Text(tr('From – to')))],
                  selected: {byDates},
                  onSelectionChanged: (s) {
                    if (s.first) {
                      final from = DateTime(model.now.year, model.now.month, model.now.day);
                      onChanged(w.copyWith(periodFrom: () => from, periodTo: () => from.add(Duration(days: w.periodDays - 1))));
                    } else {
                      onChanged(w.copyWith(periodFrom: () => null, periodTo: () => null));
                    }
                  },
                ),
              ),
            if (byDates)
              SettingsItem(
                title: tr('Dates'),
                description: '${day(w.periodStart)} – ${day(w.periodTo!)}',
                trailing: OutlinedButton(
                  key: const ValueKey('param-dates'),
                  onPressed: () async {
                    final now = model.now;
                    final r = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(now.year - 1),
                      lastDate: DateTime(now.year + 2),
                      initialDateRange: DateTimeRange(start: w.periodStart, end: w.periodTo!),
                    );
                    if (r != null) onChanged(w.copyWith(periodFrom: () => r.start, periodTo: () => r.end));
                  },
                  child: Text(tr('Change…')),
                ),
              )
            else
              SettingsChoice<int>(
                key: const ValueKey('param-days'),
                title: tr('Watch for'),
                value: w.periodDays,
                choices: [for (final d in {...periodDayChoices, w.periodDays}.toList()..sort()) (d, trf('{0} days', [d]))],
                onChanged: (v) => onChanged(w.copyWith(periodDays: v)),
              ),
            SettingsChoice<int>(
              key: const ValueKey('param-interval'),
              title: tr('Check'),
              value: w.intervalMinutes,
              choices: [for (final m in {...intervalChoices, w.intervalMinutes}.toList()..sort()) (m, intervalName(m))],
              onChanged: (v) => onChanged(w.copyWith(intervalMinutes: v)),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.lg),
        SettingsSection(
          title: tr('Offers'),
          children: [
            SettingsChoice<int>(
              key: const ValueKey('param-delivery'),
              title: tr('Delivery within'),
              value: w.maxDeliveryDays ?? 0,
              choices: [(0, tr('Any time')), for (final d in {...deliveryChoices, ?w.maxDeliveryDays}.toList()..sort()) (d, d == 1 ? tr('1 day') : trf('{0} days', [d]))],
              onChanged: (v) => onChanged(w.copyWith(maxDeliveryDays: () => v == 0 ? null : v)),
            ),
            SettingsItem(
              title: tr('Payment methods'),
              description: w.paymentMethods.isEmpty ? tr('Any; the shops’ claims are compared, never checked at the checkout.') : tr('At least one of these; the shops’ claims, never checked at the checkout.'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.md),
              child: Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: [
                  for (final p in paymentMethodIds)
                    FilterChip(
                      key: ValueKey('pay-$p'),
                      label: Text(paymentName(p)),
                      selected: w.paymentMethods.contains(p),
                      onSelected: (on) => onChanged(w.copyWith(paymentMethods: on ? [...w.paymentMethods, p] : [for (final x in w.paymentMethods) if (x != p) x])),
                    ),
                ],
              ),
            ),
            SettingsChoice<String>(
              key: const ValueKey('param-unknown'),
              title: tr('Offers with unknown shipping, delivery or payment'),
              value: w.unknownHandling,
              choices: [for (final u in unknownHandlingIds) (u, unknownName(u))],
              onChanged: (v) => onChanged(w.copyWith(unknownHandling: v)),
            ),
            SettingsChoice<int>(
              key: const ValueKey('param-sellers'),
              title: tr('Shops to check'),
              description: tr('At most this many product pages per check.'),
              value: w.sellerLimit,
              choices: [for (final n in {...sellerChoices, w.sellerLimit}.toList()..sort()) (n, '$n')],
              onChanged: (v) => onChanged(w.copyWith(sellerLimit: v)),
            ),
            SettingsChoice<int>(
              key: const ValueKey('param-vendor-list'),
              title: tr('Vendor list'),
              description: switch (model.vendorList(w.vendorListId)?.mode) {
                'only' => tr('Only its shops are checked.'),
                'prefer' => tr('Its shops are checked and shown first.'),
                _ => null,
              },
              value: w.vendorListId ?? 0,
              choices: [(0, tr('None')), for (final l in model.vendorLists) (l.id, l.name)],
              onChanged: (v) => onChanged(w.copyWith(vendorListId: () => v == 0 ? null : v)),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.lg),
        SettingsSection(
          title: tr('Alerts'),
          children: [
            SettingsChoice<String>(
              key: const ValueKey('param-drop'),
              title: tr('A drop is'),
              description: tr('Compared with the previous check; the first check sets the baseline.'),
              value: w.dropRule.kind,
              choices: [('any', tr('Any lower price')), ('below', tr('Below a target price')), ('percent', tr('At least some percent lower'))],
              onChanged: (v) => onChanged(w.copyWith(
                dropRule: switch (v) {
                  'below' => DropRule.below(w.dropRule.kind == 'below' ? w.dropRule.value! : 100 * 100),
                  'percent' => DropRule.percent(w.dropRule.kind == 'percent' ? w.dropRule.value! : 5),
                  _ => const DropRule.any(),
                },
              )),
            ),
            if (w.dropRule.kind != 'any')
              DropValueRow(
                key: ValueKey('drop-value-${w.dropRule.kind}'),
                rule: w.dropRule,
                currency: currency,
                onChanged: (r) => onChanged(w.copyWith(dropRule: r)),
                onValid: onValid,
                generation: generation,
              ),
            SettingsToggle(
              key: const ValueKey('param-notify'),
              title: tr('Notify me'),
              description: tr('A desktop notification after a check with a drop; snoozed watches keep their drops quietly.'),
              value: w.notify,
              onChanged: (v) => onChanged(w.copyWith(notify: v)),
            ),
            if (dates)
              SettingsToggle(
                key: const ValueKey('param-paused'),
                title: tr('Paused'),
                description: tr('No checks until you switch it on again.'),
                value: w.paused,
                onChanged: (v) => onChanged(w.copyWith(paused: v)),
              ),
          ],
        ),
      ],
    );
  }
}

/// The target price or the percent of a drop rule.
class DropValueRow extends StatefulWidget {
  const DropValueRow({super.key, required this.rule, required this.currency, required this.onChanged, this.onValid, this.generation = 0});
  final DropRule rule;

  /// Raised when the rule was set from outside (a parameter set applied): the field shows the
  /// rule again even when it equals the last one it sent.
  final int generation;
  final String currency;
  final ValueChanged<DropRule> onChanged;

  /// Whether the field holds a usable value (the dialog disables Save while it doesn't).
  final ValueChanged<bool>? onValid;
  @override
  State<DropValueRow> createState() => _DropValueRowState();
}

class _DropValueRowState extends State<DropValueRow> {
  static String _text(DropRule r, String currency) =>
      r.kind == 'below' ? formatMoney(r.value!, currency, language: 'en').replaceAll(RegExp(r'[^0-9.]'), '') : '${r.value}';

  late final c = TextEditingController(text: _text(widget.rule, widget.currency));
  bool bad = false;

  /// The rule this field last sent: a different one coming in was set from outside (a
  /// parameter set): the field shows it.
  late DropRule _sent = widget.rule;

  @override
  void didUpdateWidget(DropValueRow old) {
    super.didUpdateWidget(old);
    if (widget.currency != old.currency && widget.rule.kind == 'below') {
      // The stored minor units belong to the old area's currency. Ask for a fresh
      // amount instead of silently carrying the same number into the new area.
      c.clear();
      bad = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onValid?.call(false));
      return;
    }
    if (widget.rule != _sent || widget.generation != old.generation) {
      _sent = widget.rule;
      c.text = _text(widget.rule, widget.currency);
      if (bad) {
        bad = false;
        WidgetsBinding.instance.addPostFrameCallback((_) => widget.onValid?.call(true));
      }
    }
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  void _changed(String v) {
    DropRule? rule;
    if (widget.rule.kind == 'below') {
      final minor = parseAmount(v, currencyExponent(widget.currency), strict: false);
      if (minor != null && minor > 0) rule = DropRule.below(minor);
    } else {
      final n = int.tryParse(v.trim());
      if (n != null && n >= 1 && n <= 90) rule = DropRule.percent(n);
    }
    setState(() => bad = rule == null);
    widget.onValid?.call(rule != null);
    if (rule != null) {
      _sent = rule;
      widget.onChanged(rule);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsItem(
    title: widget.rule.kind == 'below' ? trf('Target price ({0})', [widget.currency]) : tr('Percent'),
    trailing: SizedBox(
      width: 140,
      child: TextField(
        key: const ValueKey('drop-value'),
        controller: c,
        textAlign: TextAlign.end,
        decoration: InputDecoration(
          errorText: bad ? tr('Check the number') : null,
          suffixText: widget.rule.kind == 'percent' ? '%' : null,
          fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
        onChanged: _changed,
      ),
    ),
  );
}

/// The Default parameters page's dialog: a named set's parameters.
Future<void> showParamSetDialog(BuildContext context, PriceModel model, {ParamSet? set}) => showDialog<void>(
  context: context,
  builder: (_) => ParamSetDialog(model: model, set: set),
);

class ParamSetDialog extends StatefulWidget {
  const ParamSetDialog({super.key, required this.model, this.set});
  final PriceModel model;
  final ParamSet? set;
  @override
  State<ParamSetDialog> createState() => _ParamSetDialogState();
}

class _ParamSetDialogState extends State<ParamSetDialog> {
  late final base = widget.set ?? widget.model.defaultSet;
  late Watch draft = base.applyTo(Watch(title: base.name, areaId: base.areaId));
  late final name = TextEditingController(text: widget.set?.name ?? '');
  late bool isDefault = widget.set?.isDefault ?? false;
  bool dropValid = true;
  String? error;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _save() {
    if (name.text.trim().isEmpty) {
      setState(() => error = tr('The set needs a name.'));
      return;
    }
    try {
      widget.model.saveParamSet(ParamSet.fromWatch(draft, id: widget.set?.id ?? 0, name: name.text.trim(), isDefault: isDefault));
      Navigator.pop(context);
    } on StoreError catch (e) {
      setState(() => error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => FormDialog(
    title: widget.set == null ? tr('New parameter set') : tr('Parameter set'),
    leading: error == null ? null : Text(error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
      FilledButton(key: const ValueKey('set-save'), onPressed: dropValid || draft.dropRule.kind == 'any' ? _save : null, child: Text(tr('Save'))),
    ],
    children: [
      SettingsSection(
        children: [
          SettingsItem(
            title: tr('Name'),
            trailing: SizedBox(
              width: 320,
              child: TextField(key: const ValueKey('set-name'), controller: name, autofocus: widget.set == null, decoration: InputDecoration(fillColor: Theme.of(context).colorScheme.surfaceContainerHighest)),
            ),
          ),
          SettingsToggle(
            key: const ValueKey('set-default'),
            title: tr('Default'),
            description: tr('New watches start from this set.'),
            value: isDefault,
            onChanged: widget.set?.isDefault == true ? null : (v) => setState(() => isDefault = v),
          ),
        ],
      ),
      ParamsForm(
        model: widget.model,
        value: draft,
        onValid: (ok) => setState(() => dropValid = ok),
        onChanged: (w) => setState(() {
          if (w.dropRule != draft.dropRule) dropValid = true;
          draft = w;
        }),
      ),
    ],
  );
}

/// A set's parameters in one line (the Default parameters page).
String paramSummary(PriceModel model, ParamSet s) {
  final area = model.area(s.areaId);
  return [
    area?.name ?? '?',
    trf('{0} days', [s.periodDays]),
    intervalName(s.intervalMinutes),
    if (s.maxDeliveryDays != null) trf('delivery within {0} days', [s.maxDeliveryDays]),
    if (s.paymentMethods.isNotEmpty) s.paymentMethods.map(paymentName).join(', '),
    trf('{0} shops', [s.sellerLimit]),
    if (model.vendorList(s.vendorListId) != null) model.vendorList(s.vendorListId)!.name,
    dropName(s.dropRule, area?.currency ?? 'EUR'),
    if (!s.notify) tr('no alerts'),
  ].join(' · ');
}
