// Simple first (Shop Watch 0.6's concept): what the field's Enter (or a watch's Find more offers)
// found — the web search's links as cards at once, each card's price as it is read, hints
// (accessory, B-stock, used, refurbished), Open and a checkbox; nothing is ticked for the user.
// Watch selected makes the watch from the picked pages; its first check reads them (the cards'
// prices are only shown).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'app_look.dart';
import 'ask_page.dart' show NoteCard, NoteLevel;
import 'labels.dart';
import 'quick_watch_view.dart' show ParamChips;
import 'services.dart';
import 'theme.dart';

String hintText(String hint) => switch (hint) {
  'accessory' => tr('Probably an accessory'),
  'b_stock' => tr('B-stock or demo'),
  'used' => tr('Used'),
  'refurbished' => tr('Refurbished'),
  _ => hint,
};

/// The results under the field.
class OffersResults extends StatelessWidget {
  const OffersResults({super.key, required this.model});
  final PriceModel model;

  @override
  Widget build(BuildContext context) {
    final s = model.offerSearch;
    if (s == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final r = s.result;
    final cards = r?.cards ?? const <OfferCard>[];
    final products = [for (final c in cards) if (c.kind == 'product') c];
    final others = [for (final c in cards) if (c.kind != 'product') c];
    final watch = s.watchId == null ? null : model.watches.where((w) => w.id == s.watchId).firstOrNull;
    final left = s.reading.length + s.pending.length;
    final status = s.searching
        ? ''
        : left > 0
        ? trf('Reading prices… {0} left', [left])
        : cards.isNotEmpty
        ? (r?.source == null || r!.source == 'url' ? tr('Select the pages that show your product.') : trf('Results from {0}. Select the pages that show your product.', [r.source!.split('+').map((e) => const {'duckduckgo': 'DuckDuckGo', 'brave': 'Brave Search', 'google': 'Google', 'searxng': 'SearXNG'}[e] ?? e).join(', ')]))
        : '';
    final n = s.picked.length;
    final watchLabel = s.watchId != null
        ? (n == 0 ? tr('Add selected pages') : (n == 1 ? tr('Add 1 page to this watch') : trf('Add {0} pages to this watch', [n])))
        : (n == 0 ? tr('Watch selected') : (n == 1 ? tr('Watch 1 selected page') : trf('Watch {0} selected pages', [n])));
    final chips = r?.quick;
    return Column(
      key: const ValueKey('offers-results'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                watch != null ? trf('More offers for “{0}”', [watch.title]) : trf('For “{0}”', [s.prompt]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
            IconButton(key: const ValueKey('offers-close'), tooltip: tr('Close (Esc)'), onPressed: model.closeOffers, icon: const Icon(Icons.close, size: 18)),
          ],
        ),
        if (chips != null && s.watchId == null) ...[
          IgnorePointer(
            // nothing changes while the watch is being made
            ignoring: s.saving,
            child: ParamChips(
            key: const ValueKey('offers-chips'),
            model: model,
            watch: chips.draft,
            areaName: chips.areaNew && chips.draft.areaId == 0 ? chips.area.name : null,
            areaCurrency: chips.area.currency,
            chips: [
              // the prompt's chip (×) only where it differs from the set; else a normal chip with
              // its choices
              for (final f in chips.made)
                if (chips.differs(f)) (field: f, fromPrompt: true, removable: true),
              for (final f in quickFields)
                if (!(chips.made.contains(f) && chips.differs(f)) && f != 'condition') (field: f, fromPrompt: false, removable: false),
            ],
            onRemove: model.revertOfferChip,
            onSet: (field, value) => model.setOfferChip(field, value),
          ),
          ),
          const SizedBox(height: AppSpace.sm),
        ],
        if (s.searching)
          Row(
            key: const ValueKey('offers-searching'),
            children: [
              const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: AppSpace.sm),
              Text(tr('Searching the web…'), style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        if (status.isNotEmpty)
          Row(
            children: [
              Expanded(child: Text(status, key: const ValueKey('offers-status'), style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant))),
              // only the price reading stops; the links stay
              if (!s.searching && left > 0)
                TextButton(key: const ValueKey('offers-stop-reading'), onPressed: model.stopReading, child: Text(tr('Stop reading'))),
            ],
          ),
        if (s.error != null) NoteCard(key: const ValueKey('offers-error'), level: NoteLevel.warning, title: tr('This can’t be watched like this'), text: s.error!),
        if (r != null && r.status == 'ask')
          NoteCard(key: const ValueKey('offers-ask'), level: NoteLevel.info, title: tr('Where do the goods go? The words name more than one country.'), text: tr('Name one country in the words and search again.')),
        if (r != null && r.status == 'invalid')
          NoteCard(key: const ValueKey('offers-invalid'), level: NoteLevel.warning, title: tr('This can’t be watched like this'), text: r.query.isEmpty ? tr('Type what you are looking for.') : RegExp(r'^\d+$').hasMatch(r.query) ? tr('That number is no valid EAN/GTIN (its check digit is wrong).') : tr('That is not the address of a shop page.')),
        if (chips != null && chips.message == 'no_rate_target')
          NoteCard(key: const ValueKey('offers-no-rate'), level: NoteLevel.warning, title: tr('No target price set'), text: trf('The price you named could not be converted to {0} (no exchange rate yet).', [chips.area.currency])),
        if (r != null && r.status == 'no_words')
          NoteCard(key: const ValueKey('offers-no-words'), level: NoteLevel.info, title: tr('This watch has no product name yet'), text: tr('Give it a name, a model or an EAN (⚙ on the watch), then search again.')),
        if (r != null && r.status == 'empty')
          NoteCard(
            key: const ValueKey('offers-empty'),
            level: NoteLevel.info,
            title: tr('The web search did not answer or found nothing.'),
            text: model.engines.asked.isEmpty
                ? tr('No search engine is ready: switch one on in Settings › Web search. Or search in the browser and paste the product page you like into the field.')
                : tr('Search in the browser, then paste the product page you like into the field. More search engines with your own free keys (Settings › Web search) find more.'),
          ),
        const SizedBox(height: AppSpace.sm),
        for (final c in products) ...[OfferResultCard(model: model, card: c), const SizedBox(height: AppSpace.sm)],
        if (others.isNotEmpty)
          ExpansionTile(
            key: const ValueKey('offers-others'),
            tilePadding: EdgeInsets.zero,
            title: Text(others.length == 1 ? tr('1 other result') : trf('{0} other results', [others.length]), style: text.bodySmall),
            subtitle: Text(tr('Pages that are probably not a shop’s product page: search and category pages, encyclopedias, classifieds, price comparisons'), style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
            children: [for (final c in others) Padding(padding: const EdgeInsets.only(bottom: AppSpace.sm), child: OfferResultCard(model: model, card: c))],
          ),
        const SizedBox(height: AppSpace.sm),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpace.sm,
          runSpacing: AppSpace.xs,
          children: [
            if ((r?.browser ?? '').isNotEmpty)
              TextButton.icon(
                key: const ValueKey('offers-browser'),
                onPressed: () => model.services.open(r!.browser),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: Text(tr('Search in the browser')),
              ),
            FilledButton.icon(
              key: const ValueKey('offers-watch'),
              onPressed: n == 0 || s.saving ? null : () => unawaited(model.watchPicked()),
              icon: s.saving ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.visibility_outlined, size: 18),
              label: Text(watchLabel),
            ),
          ],
        ),
      ],
    );
  }
}

/// One result: title, address, price as read, short description, hints, Open, Select.
class OfferResultCard extends StatelessWidget {
  const OfferResultCard({super.key, required this.model, required this.card});
  final PriceModel model;
  final OfferCard card;

  @override
  Widget build(BuildContext context) {
    final s = model.offerSearch!;
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final url = card.url;
    final p = s.previews[url];
    final failed = s.failed[url];
    final inThisWatch = s.watchId != null && card.inWatch.contains(s.watchId);
    final removedHere = s.watchId != null && card.removedFrom.contains(s.watchId);
    final hints = {...card.hints, ...?p?.hints}.toList();
    String price;
    if (p != null) {
      final o = p.offer;
      if (o.status == 'ok' && o.comparedMinor != null) {
        final m = money(o.comparedMinor!, o.comparedCurrency!);
        price = o.shippingMinor != null ? trf('{0} delivered', [m]) : trf('{0} + shipping unknown', [m]);
        if (o.availability == 'out_of_stock') price += ' · ${tr('out of stock')}';
        if (o.ships == false) price += ' · ${tr('does not ship to your area')}';
        if (o.title.isNotEmpty && (p.match ?? 1) < .6) price += '\n${trf('Shows: {0}', [o.title])}';
      } else if (o.error == 'no_rate' && o.priceMinor != null) {
        price = '${money(o.priceMinor!, o.currency!)} · ${tr('not comparable (no exchange rate)')}';
      } else {
        price = switch (o.status) {
          'no_price' => tr('No price on the page'),
          'mismatch' => tr('Shows another product?'),
          'blocked' => o.error == 'robots_disallowed'
              ? tr('The shop asks not to be read automatically')
              : o.error == 'not_in_list'
              ? tr('Not in the watch’s vendor list (“only these shops”)')
              : tr('Leads to another site'),
          'link_only' => tr('Open it in the browser'),
          _ => tr('Could not read the page'),
        };
      }
    } else if (failed != null) {
      price = failed == 'timeout'
          ? tr('Not read in time (open the page to see it)')
          : failed == 'cancelled'
          ? tr('Price not read (open the page to see it)')
          : tr('Could not read the page');
    } else if (card.kind == 'product' && (s.pending.contains(url) || s.reading.contains(url) || s.searching)) {
      price = tr('Reading the price…');
    } else {
      price = card.kind == 'product' ? tr('Price not read (open the page to see it)') : '';
    }
    final pickable = model.mayPick(url);
    if (!pickable) price = tr('Not in the watch’s vendor list (“only these shops”)');
    final picked = s.picked.contains(url) && pickable;
    return Material(
      key: ValueKey('offer-$url'),
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(corners(context)), side: BorderSide(color: picked ? scheme.primary : scheme.outlineVariant, width: picked ? 1.5 : 1)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.sm, AppSpace.md, AppSpace.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Tooltip(
              message: inThisWatch ? tr('Already in this watch') : tr('Select this page: it is the product'),
              child: Checkbox(
                key: ValueKey('offer-pick-$url'),
                value: picked || inThisWatch,
                // a shop outside the watch's "only" list would never be checked: not pickable
                onChanged: inThisWatch || s.saving || !pickable ? null : (_) => model.togglePick(url),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(card.result.title, style: text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (price.isNotEmpty) Text(price, key: ValueKey('offer-price-$url'), style: text.bodyMedium?.copyWith(fontWeight: p?.offer.status == 'ok' ? FontWeight.w700 : null)),
                  Text(card.result.domain, style: text.labelSmall?.copyWith(color: scheme.primary)),
                  if (card.result.snippet.isNotEmpty)
                    Text(card.result.snippet, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  if (hints.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.xs),
                    Wrap(
                      spacing: AppSpace.xs,
                      runSpacing: AppSpace.xs,
                      children: [
                        for (final h in hints)
                          Tooltip(
                            message: tr('Check that this is the product you want before selecting it'),
                            child: Chip(
                              key: ValueKey('offer-hint-$h-$url'),
                              visualDensity: VisualDensity.compact,
                              label: Text(hintText(h), style: text.labelSmall),
                              side: BorderSide(color: markColors(context).fresh),
                            ),
                          ),
                      ],
                    ),
                  ],
                  Row(
                    children: [
                      TextButton(key: ValueKey('offer-open-$url'), onPressed: () => model.services.open(url), child: Text(tr('Open'))),
                      if (inThisWatch)
                        Text(tr('In this watch'), style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant))
                      else if (removedHere)
                        Tooltip(message: tr('Select it only if you want it back'), child: Text(tr('You removed it from this watch'), style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant)))
                      else if (s.watchId == null && card.inWatch.isNotEmpty)
                        Text(tr('Already watched'), style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A watch without product pages: Find offers, and a field to paste a product page.
class NoPagesView extends StatefulWidget {
  const NoPagesView({super.key, required this.model, required this.watch, required this.onFindMore});
  final PriceModel model;
  final Watch watch;
  final VoidCallback onFindMore;

  @override
  State<NoPagesView> createState() => _NoPagesViewState();
}

class _NoPagesViewState extends State<NoPagesView> {
  final paste = TextEditingController();
  String? pasteError;

  @override
  void dispose() {
    paste.dispose();
    super.dispose();
  }

  void _paste() {
    final e = widget.model.pastePage(widget.watch.id, paste.text);
    setState(() => pasteError = e);
    if (e == null) paste.clear();
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model, w = widget.watch;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final removed = model.services.store.removedPages(w.id);
    return ListView(
      key: const ValueKey('no-pages-view'),
      padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.xs, AppSpace.lg, AppSpace.lg),
      children: [
        SectionCard(
          key: const ValueKey('find-offers-card'),
          child: Column(
            children: [
              const SizedBox(height: AppSpace.sm),
              Icon(Icons.travel_explore, size: 40, color: scheme.onSurfaceVariant),
              const SizedBox(height: AppSpace.md),
              Text(tr('No product pages yet'), style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600), textAlign: TextAlign.center),
              const SizedBox(height: AppSpace.xs),
              Text(
                tr('Find offers searches the web for this product; you pick the pages that show it. You can also paste a product page below.'),
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpace.lg),
              FilledButton.icon(key: const ValueKey('find-offers'), onPressed: widget.onFindMore, icon: const Icon(Icons.travel_explore), label: Text(tr('Find offers'))),
              const SizedBox(height: AppSpace.sm),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        SectionCard(
          title: tr('Paste a product page'),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('find-paste'),
                  controller: paste,
                  onSubmitted: (_) => _paste(),
                  decoration: InputDecoration(hintText: 'https://…', errorText: pasteError, fillColor: scheme.surfaceContainerHighest),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              OutlinedButton(key: const ValueKey('find-paste-add'), onPressed: _paste, child: Text(tr('Add'))),
            ],
          ),
        ),
        if (removed.isNotEmpty) ...[
          const SizedBox(height: AppSpace.lg),
          Text(tr('Removed pages'), style: text.titleSmall),
          for (final page in removed)
            ListTile(
              key: ValueKey('removed-${page['url']}'),
              dense: true,
              title: Text(page['shop'] as String),
              subtitle: Text('${switch (page['why']) { 'gone' => tr('Page gone'), 'other_product' => tr('Other product'), 'user' => tr('Removed by you'), _ => tr('Page failing') }} · ${day(page['at'] as DateTime)}'),
              trailing: IconButton(tooltip: tr('Open in the browser'), icon: const Icon(Icons.open_in_new), onPressed: () => model.services.open(page['url'] as String)),
              onTap: () => model.services.open(page['url'] as String),
            ),
        ],
      ],
    );
  }
}
