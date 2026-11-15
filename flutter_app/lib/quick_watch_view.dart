// Quick watch in the window: the field "What would you like to watch?" at the top of the
// Watches column (centred when there are no watches), what a prompt led to (one Ready product,
// products to choose from, a wish's ranked products), the "Watching …" line with Undo, and the
// parameter chips (on the Ready card and in a Quick watch's header).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'app_look.dart';
import 'ask_page.dart' show NoteCard, NoteLevel;
import 'labels.dart';
import 'mic_button.dart';
import 'services.dart';
import 'theme.dart';
import 'trust_widgets.dart';
import 'watch_dialog.dart';
import 'watches_page.dart' show ProductPicture;

/// The one field: a product's name, a shop page, an EAN or a wish; Enter looks (and on a Ready
/// product with the same words, watches it). The mic button dictates; the clock button lists
/// Ask AI's earlier searches.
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

  /// Enter: a Ready product of these same words is watched; anything else is looked into.
  void submit() {
    final text = widget.controller.text.trim();
    if (text.isEmpty || model.quickRunning) return;
    final r = model.quickResult;
    final c = r?.ready;
    final same = r != null && r.status == 'done' && r.input.prompt == text.replaceAll(RegExp(r'\s+'), ' ');
    // the same words again: the watch made from them is opened, never made twice
    final made = same ? (r.createdWatchId ?? c?.watchId) : null;
    if (made != null && model.watches.any((w) => w.id == made)) {
      model.select(made);
      return;
    }
    if (same && r.view == 'ready' && c != null && c.best != null && c.watchId == null) {
      unawaited(model.quickWatch(c));
      return;
    }
    unawaited(model.runQuick(text));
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
        hintText: tr('What would you like to watch?'),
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
                tooltip: tr('Look (Enter)'),
                onPressed: model.quickRunning ? null : submit,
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

/// What the last prompt led to, under the field.
class QuickResults extends StatefulWidget {
  const QuickResults({super.key, required this.model, required this.onPrompt});
  final PriceModel model;

  /// Puts words into the field and looks (a pasted page).
  final void Function(String text) onPrompt;

  @override
  State<QuickResults> createState() => _QuickResultsState();
}

class _QuickResultsState extends State<QuickResults> {
  /// Possible matches the user took (Include).
  final include = <String>{};
  bool target = false;
  final paste = TextEditingController();
  QuickResult? _shown;

  PriceModel get model => widget.model;

  @override
  void dispose() {
    paste.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = model.quickResult;
    if (!identical(r, _shown)) {
      _shown = r;
      include.clear();
      target = false;
    }
    if (model.quickRunning) return _running(context);
    if (r == null || r.view == 'created' && r.status == 'done') return const SizedBox.shrink();
    final children = <Widget>[];
    if (r.status == 'ask') {
      // several destinations named: which one (nothing searched yet)
      children.add(SectionCard(
        key: const ValueKey('quick-ask-country'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Where do the goods go? The words name more than one country.'), style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpace.sm),
            Wrap(
              spacing: AppSpace.xs,
              runSpacing: AppSpace.xs,
              children: [
                for (final code in r.countryChoices)
                  ActionChip(
                    key: ValueKey('quick-country-$code'),
                    avatar: const Icon(Icons.local_shipping_outlined, size: 16),
                    label: Text(model.areas.where((a) => a.countries.length == 1 && a.countries.first == code).firstOrNull?.name ?? quickCountries[code]?.$1 ?? code),
                    onPressed: () => unawaited(model.runQuick(r.input.prompt, country: code)),
                  ),
              ],
            ),
          ],
        ),
      ));
    } else if (r.status == 'failed') {
      children.add(NoteCard(key: const ValueKey('quick-failed'), level: NoteLevel.warning, title: tr('This can’t be watched like this'), text: _failText(r.message)));
    } else {
      switch (r.view) {
        case 'ready':
          final c = r.candidates.first;
          children.add(QuickProductCard(key: const ValueKey('quick-ready'), model: model, result: r, candidate: c, full: true, include: include, onInclude: _toggle));
          if (c.best == null) children.addAll(_nothing(context, r));
          if (r.candidates.length > 1) {
            children.add(_heading(context, tr('Other products found')));
            for (final o in r.candidates.skip(1)) {
              children.add(QuickProductCard(key: ValueKey('quick-other-${r.candidates.indexOf(o)}'), model: model, result: r, candidate: o, include: include, onInclude: _toggle));
            }
          }
        case 'choices':
          children.add(_heading(context, tr('Several products match: which one?')));
          for (final (i, c) in r.candidates.indexed) {
            children.add(QuickProductCard(key: ValueKey('quick-choice-$i'), model: model, result: r, candidate: c, include: include, onInclude: _toggle));
          }
        case 'wish':
          children.add(_wishHead(context, r));
          for (final (i, c) in r.candidates.indexed) {
            children.add(QuickProductCard(key: ValueKey('quick-wish-$i'), model: model, result: r, candidate: c, include: include, onInclude: _toggle, target: target ? r.suggestedTarget : null));
          }
          if (r.candidates.isEmpty) children.addAll(_nothing(context, r));
      }
      if (r.message == 'no_rate_target') {
        children.add(NoteCard(key: const ValueKey('quick-no-rate'), level: NoteLevel.warning, title: tr('No target price set'), text: trf('The price you named could not be converted to {0} (no exchange rate yet).', [r.area.currency])));
      }
      if (r.aiReason == 'off' || r.aiReason == 'no_web') children.add(_webOff(context));
      if (r.aiReason == 'no_helper' && r.aiMessage.isNotEmpty) {
        children.add(NoteCard(key: const ValueKey('quick-no-helper'), level: NoteLevel.info, title: tr('The AI helper can’t be used'), text: r.aiMessage, action: TextButton(onPressed: () => unawaited(model.services.openAi()), child: Text(tr('Open Maprisma Settings')))));
      }
      if (model.services.quick.canContinue(r)) {
        children.add(Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(key: const ValueKey('quick-continue'), onPressed: () => unawaited(model.services.quick.continueSearch(r).whenComplete(model.reload)), icon: const Icon(Icons.play_arrow, size: 18), label: Text(tr('Continue checking'))),
        ));
      }
    }
    return Column(
      key: const ValueKey('quick-results'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(trf('For “{0}”', [r.input.prompt]), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))),
            IconButton(key: const ValueKey('quick-close'), tooltip: tr('Close (Esc)'), onPressed: model.closeQuick, icon: const Icon(Icons.close, size: 18)),
          ],
        ),
        for (final c in children) ...[c, const SizedBox(height: AppSpace.sm)],
      ],
    );
  }

  void _toggle(String url) => setState(() => include.contains(url) ? include.remove(url) : include.add(url));

  Widget _heading(BuildContext context, String text) => Padding(padding: const EdgeInsets.only(top: AppSpace.xs), child: Text(text, style: Theme.of(context).textTheme.titleSmall));

  Widget _wishHead(BuildContext context, QuickResult r) {
    final t = r.suggestedTarget;
    return Wrap(
      spacing: AppSpace.sm,
      runSpacing: AppSpace.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(r.candidates.length == 1 ? tr('1 product to choose from') : trf('{0} products to choose from', [r.candidates.length]), style: Theme.of(context).textTheme.titleSmall),
        if (t != null)
          FilterChip(
            key: const ValueKey('quick-set-target'),
            selected: target,
            onSelected: (v) => setState(() => target = v),
            label: Text(trf('Set target ≤ {0}', [money(t, r.area.currency)])),
            tooltip: tr('Your budget is only used for the search; with this a drop below it alerts you.'),
          ),
      ],
    );
  }

  Widget _running(BuildContext context) {
    final f = model.findJob;
    final s = model.services.search?.job;
    final q = model.services.quick.job;
    final lines = <String>[
      if (q?.phase == 'reading') tr('Reading the page…'),
      if (q?.phase == 'creating') tr('Making the watch…'),
      if (f != null) trf('Looking in the shops: {0} of {1}', [f.done, f.total]),
      if (s != null) s.phase == 'asking' ? trf('Asking {0}…', [s.helperName.isEmpty ? tr('the AI') : s.helperName]) : trf('Reading the AI’s pages: {0} of {1}', [s.done, s.total]),
    ];
    return SectionCard(
      key: const ValueKey('quick-running'),
      child: Row(
        children: [
          const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: AppSpace.md),
          Expanded(child: Text(lines.isEmpty ? tr('Looking…') : lines.join(' · '), style: Theme.of(context).textTheme.bodyMedium)),
          TextButton(key: const ValueKey('quick-cancel'), onPressed: model.cancelQuick, child: Text(tr('Cancel'))),
        ],
      ),
    );
  }

  /// Nothing verified: browser searches, a field to paste a product page.
  List<Widget> _nothing(BuildContext context, QuickResult r) => [
    if (r.browserLinks.isNotEmpty)
      Wrap(
        key: const ValueKey('quick-browser-links'),
        spacing: AppSpace.xs,
        runSpacing: AppSpace.xs,
        children: [
          for (final l in r.browserLinks.take(8))
            ActionChip(avatar: const Icon(Icons.open_in_new, size: 14), label: Text(l.name), tooltip: tr('Search in the browser'), onPressed: () => model.services.open(l.url)),
        ],
      ),
    TextField(
      key: const ValueKey('quick-paste'),
      controller: paste,
      decoration: InputDecoration(isDense: true, hintText: tr('Found it in a shop? Paste the product page here'), prefixIcon: const Icon(Icons.link, size: 18)),
      onSubmitted: (v) {
        if (v.trim().isEmpty) return;
        widget.onPrompt(v.trim());
        paste.clear();
      },
    ),
  ];

  Widget _webOff(BuildContext context) => NoteCard(
    key: const ValueKey('quick-web-off'),
    level: NoteLevel.info,
    title: tr('Web search is off'),
    text: tr('Price Watch looked in the shops’ own search pages. Switch web search on in Maprisma Settings › AI and the AI looks in more shops too.'),
    action: TextButton(key: const ValueKey('quick-open-ai'), onPressed: () => unawaited(model.services.openAi()), child: Text(tr('Open Maprisma Settings'))),
  );

  String _failText(String code) => switch (code) {
    'not_https' => tr('Only https:// addresses can be read.'),
    'search_page' => tr('That is a search page, not a product page.'),
    'link_only' => tr('This shop is not read automatically: type the product’s name and Price Watch looks in shops that are.'),
    'bad_gtin' => tr('That is no valid EAN/GTIN: its check digit is wrong.'),
    _ => tr('That is not the address of a shop page.'),
  };
}

/// One product: picture, name, identity, the best checked delivered price and the number of
/// shops, the shops' trust, the chips ([full]: the Ready card), possible matches with Include,
/// and Watch (or Watching · Open).
class QuickProductCard extends StatefulWidget {
  const QuickProductCard({super.key, required this.model, required this.result, required this.candidate, this.full = false, required this.include, required this.onInclude, this.target});
  final PriceModel model;
  final QuickResult result;
  final QuickCandidate candidate;
  final bool full;
  final Set<String> include;
  final ValueChanged<String> onInclude;

  /// A wish's "Set target ≤ N" is on: the watch alerts below it.
  final int? target;

  @override
  State<QuickProductCard> createState() => _QuickProductCardState();
}

class _QuickProductCardState extends State<QuickProductCard> {
  bool possibleOpen = false;

  @override
  Widget build(BuildContext context) {
    final model = widget.model, c = widget.candidate, r = widget.result;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    // the best price the watch would count (the prompt's delivery time, payment …), else the
    // best one at all, said so
    final fitting = c.bestFor(r.draft);
    final best = fitting ?? c.best, cheapest = c.cheapest;
    final watching = c.watchId != null && model.watches.any((w) => w.id == c.watchId);
    final identity = [if (c.model.isNotEmpty) trf('Model {0}', [c.model]), if (c.variant.isNotEmpty) trf('Variant {0}', [c.variant]), if (c.gtin.isNotEmpty) trf('EAN {0}', [c.gtin])].join(' · ');
    final shops = c.confirmed.length;
    final price = best != null
        ? Text.rich(
            TextSpan(children: [
              TextSpan(text: money(best.offer.comparedMinor!, best.offer.comparedCurrency!), style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
              TextSpan(text: '  ${best.offer.shippingMinor == null ? trf('at {0} · shipping unknown', [best.shopName]) : trf('delivered at {0}', [best.shopName])}', style: muted),
              if (fitting == null) TextSpan(text: ' · ${tr('not within the parameters')}', style: muted?.copyWith(color: markColors(context).fresh)),
            ]),
            key: ValueKey('quick-price-${c.title}'),
          )
        : Text(
            cheapest != null ? trf('{0} at {1}, but out of stock', [money(cheapest.offer.comparedMinor!, cheapest.offer.comparedCurrency!), cheapest.shopName]) : tr('No verified price yet'),
            key: ValueKey('quick-price-${c.title}'),
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          );
    final trust = <Widget>[
      for (final p in c.confirmed.take(4))
        if (model.shopByKey[p.shopKeyOf] case final shop?)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(p.shopName, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant))),
              const SizedBox(width: AppSpace.xs),
              TrustBadge(assessment: model.assessmentOf(shop), onTap: () => showEvidenceDialog(context, model, shop.id)),
            ],
          ),
    ];
    final busy = model.checking.contains(0);
    final Widget action = watching
        ? OutlinedButton.icon(
            key: ValueKey('quick-open-${c.watchId}'),
            onPressed: () => model.select(c.watchId!),
            icon: Icon(Icons.check, size: 18, color: markColors(context).running),
            label: Text(tr('Watching · Open')),
          )
        : best != null || c.confirmed.isNotEmpty
        ? FilledButton.icon(
            key: ValueKey('quick-watch-${r.candidates.indexOf(c)}'),
            onPressed: busy ? null : () => unawaited(model.quickWatch(c, include: widget.include, target: widget.target)),
            icon: const Icon(Icons.visibility_outlined, size: 18),
            label: Text(widget.full ? tr('Watch (Enter)') : tr('Watch')),
          )
        : OutlinedButton.icon(
            key: ValueKey('quick-watch-anyway-${r.candidates.indexOf(c)}'),
            onPressed: busy ? null : () => unawaited(model.quickWatch(c, include: widget.include, target: widget.target)),
            icon: const Icon(Icons.travel_explore, size: 18),
            label: Text(tr('Watch anyway (keep looking)')),
          );
    final possible = c.possible;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(corners(context)), side: BorderSide(color: widget.full ? scheme.primary : scheme.outlineVariant, width: widget.full ? 1.5 : 1)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.full || c.image.isNotEmpty) ...[ProductPicture(model: model, url: c.image), const SizedBox(width: AppSpace.md)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.full) Text(tr('Ready to watch'), style: text.labelSmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700)),
                      Text(c.title, style: text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                      if (identity.isNotEmpty) Text(identity, style: muted),
                      const SizedBox(height: AppSpace.xs),
                      price,
                      Text(
                        [
                          shops == 1 ? tr('1 shop checked') : trf('{0} shops checked', [shops]),
                          if (possible.isNotEmpty) possible.length == 1 ? tr('1 possible match') : trf('{0} possible matches', [possible.length]),
                          if (c.searchTerms.isNotEmpty && shops == 0) tr('suggested by the AI, not checked'),
                        ].join(' · '),
                        style: muted,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (trust.isNotEmpty) ...[const SizedBox(height: AppSpace.sm), Wrap(spacing: AppSpace.md, runSpacing: AppSpace.xs, children: trust)],
            if (widget.full && !watching) ...[
              const SizedBox(height: AppSpace.sm),
              ParamChips(
                key: const ValueKey('ready-chips'),
                model: model,
                watch: r.draft,
                areaName: r.areaNew && r.draft.areaId == 0 ? r.area.name : null,
                chips: [
                  for (final f in r.made) (field: f, fromPrompt: true, removable: r.differs(f)),
                  for (final f in quickFields)
                    if (!r.made.contains(f) && f != 'condition') (field: f, fromPrompt: false, removable: false),
                ],
                onRemove: (f) => setState(() => r.revertDraft(f)),
                onSet: (f, v) => setState(() => r.setDraft(f, v)),
                onSettings: () => _settings(context),
              ),
            ],
            if (possible.isNotEmpty) ...[
              const SizedBox(height: AppSpace.sm),
              InkWell(
                key: ValueKey('quick-possible-${r.candidates.indexOf(c)}'),
                onTap: () => setState(() => possibleOpen = !possibleOpen),
                child: Row(
                  children: [
                    Icon(possibleOpen ? Icons.expand_more : Icons.chevron_right, size: 18, color: markColors(context).fresh),
                    const SizedBox(width: AppSpace.xs),
                    Expanded(child: Text(tr('Possible matches — check variant'), style: text.bodySmall?.copyWith(color: markColors(context).fresh, fontWeight: FontWeight.w600))),
                  ],
                ),
              ),
              if (possibleOpen)
                for (final p in possible)
                  CheckboxListTile(
                    key: ValueKey('quick-include-${p.url}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: widget.include.contains(p.url),
                    onChanged: watching ? null : (_) => widget.onInclude(p.url),
                    title: Text('${p.shopName} · ${p.offer.comparedMinor == null ? tr('no price') : money(p.offer.comparedMinor!, p.offer.comparedCurrency!)}', style: text.bodyMedium),
                    subtitle: Text('${p.offer.title.isEmpty ? p.url : p.offer.title} — ${_reason(p.reason)}', style: muted, maxLines: 2, overflow: TextOverflow.ellipsis),
                    secondary: IconButton(tooltip: tr('Open in the browser'), onPressed: () => model.services.open(p.url), icon: const Icon(Icons.open_in_new, size: 16)),
                  ),
            ],
            for (final t in c.searchTerms.take(2))
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: () => model.services.open(browserSearchUrl(t)), icon: const Icon(Icons.open_in_new, size: 14), label: Text(trf('Search “{0}” in the browser', [t]))),
              ),
            const SizedBox(height: AppSpace.sm),
            Align(alignment: Alignment.centerRight, child: action),
          ],
        ),
      ),
    );
  }

  String _reason(String code) => switch (code) {
    'gtin_differs' => tr('another EAN than the others'),
    'variant_unconfirmed' => tr('the variant isn’t named on the page'),
    'title_only' => tr('only the name matches'),
    'aggregate' => tr('the lowest of several offers'),
    'no_price' => tr('no price on the page'),
    'no_rate' => tr('no exchange rate yet'),
    _ => tr('not confirmed'),
  };

  /// ⚙ on the Ready card: the whole parameter dialog with the product filled in (its Save makes
  /// the watch the usual way).
  Future<void> _settings(BuildContext context) async {
    final r = widget.result, c = widget.candidate;
    final w = r.draft.copyWith(
      title: c.title,
      gtin: c.gtin,
      model: c.model,
      variant: c.variant,
      areaId: r.draft.areaId == 0 ? r.set?.areaId : null,
      seedUrls: [for (final p in c.confirmed) p.url, for (final p in c.pages) if (widget.include.contains(p.url)) p.url],
    );
    await showWatchDialog(context, widget.model, initial: w);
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
    final looking = model.findJob?.watchId == w.id || model.services.quick.background.containsKey(w.id) && model.checking.isEmpty && model.findJob != null;
    final line = [
      w.seedUrls.isEmpty ? tr('no shop yet') : (w.seedUrls.length == 1 ? tr('1 shop') : trf('{0} shops', [w.seedUrls.length])),
      if (w.lastCheckAt != null) tr('checked now'),
      if (next != null) trf('next check {0}', [fromNow(next, model.now)]),
      if (looking) tr('looking for more shops…'),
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
  const ParamChips({super.key, required this.model, required this.watch, required this.chips, required this.onRemove, required this.onSet, required this.onSettings, this.areaName});
  final PriceModel model;
  final Watch watch;
  final List<QuickChip> chips;
  final ValueChanged<String> onRemove;
  final void Function(String field, Object? value) onSet;
  final VoidCallback onSettings;

  /// The name of an area not stored yet (a prompt's new country).
  final String? areaName;

  String label(String f) {
    final w = watch;
    final currency = model.area(w.areaId)?.currency ?? 'EUR';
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
