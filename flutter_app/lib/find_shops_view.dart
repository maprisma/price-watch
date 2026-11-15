import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'app_look.dart';
import 'labels.dart';
import 'services.dart';
import 'theme.dart';

/// What one shop's search said, in words.
String shopRunText(ShopRun s) => switch (s.status) {
  'found' => tr('Found: the product page was added.'),
  'maybe' => tr('Found pages that may be the product: not confirmed.'),
  'no_match' => tr('Pages read: none is this product.'),
  'no_results' => tr('No product page in the shop’s search results.'),
  'no_search_page' => tr('No search page known: add one in the vendor list.'),
  'robots' => tr('The shop asks not to be searched automatically.'),
  'link_only' => tr('Link only: search there in the browser.'),
  'not_reached' => tr('Not reached: the time ran out.'),
  'cancelled' => tr('Stopped.'),
  'error' when const {'http_400', 'http_401', 'http_403', 'http_429'}.contains(s.error) => trf('The shop refused the request ({0}).', [s.error.replaceFirst('http_', 'HTTP ')]),
  'error' => trf('Could not be read: {0}', [problemText(s.error.startsWith('http_') ? 'http_status' : s.error)]),
  _ => s.status,
};

/// Why a page found is not confirmed.
String foundReasonText(String reason) => switch (reason) {
  'gtin_differs' => tr('The page shows another EAN/GTIN: it may be another version — check it.'),
  'variant_unconfirmed' => tr('The page doesn’t name the variant: it may be another one — check it.'),
  'title_only' => tr('The page names the watch’s title; with only a title nothing is added by itself.'),
  'aggregate' => tr('The lowest of several offers on the page: may be another variant.'),
  'no_price' => tr('The product is on the page, but no price.'),
  'no_rate' => tr('No exchange rate for its currency.'),
  _ => reason,
};

/// Why the AI's web search took no part.
String aiReasonText(String reason) => switch (reason) {
  'off' => tr('The AI’s web search is off (Maprisma Settings › AI).'),
  'no_web' => tr('The AI helper can’t search the web.'),
  'no_helper' => tr('No AI helper is ready (Maprisma Settings › AI).'),
  'busy' => tr('An Ask AI search was running.'),
  'failed' => tr('The AI helper did not answer.'),
  'no_time' => tr('No time was left for the AI.'),
  _ => '',
};

/// Find shops while it runs: progress, the shops being searched, Cancel.
class FindingCard extends StatelessWidget {
  const FindingCard({super.key, required this.model, required this.job});
  final PriceModel model;
  final ShopFindJob job;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return SectionCard(
      key: const ValueKey('finding'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: AppSpace.md),
              Expanded(child: Text(job.phase == 'ai' ? tr('Asking the AI for more shops…') : tr('Looking for shops…'), style: text.titleSmall)),
              OutlinedButton(key: const ValueKey('find-cancel'), onPressed: job.cancelled ? null : model.cancelFind, child: Text(tr('Cancel'))),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          ClipRRect(
            borderRadius: BorderRadius.circular(cornerSizes(context).small),
            child: LinearProgressIndicator(value: job.total == 0 ? null : job.done / job.total, minHeight: 4, backgroundColor: scheme.surfaceContainerHighest),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            [trf('{0} of {1} shops', [job.done, job.total]), if (job.found > 0) trf('{0} found', [job.found]), if (job.current.isNotEmpty) job.current.join(', ')].join(' · '),
            key: const ValueKey('finding-progress'),
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(tr('Each shop is asked politely, one page at a time; robots.txt is honoured.'), style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// The vendor column of a watch without product pages: Find shops, what the last search did
/// (each shop with its reason), pages that may be the product with Add, browser search links
/// and a field to paste a product page.
class FindShopsView extends StatefulWidget {
  const FindShopsView({super.key, required this.model, required this.watch});
  final PriceModel model;
  final Watch watch;
  @override
  State<FindShopsView> createState() => _FindShopsViewState();
}

class _FindShopsViewState extends State<FindShopsView> {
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
    final job = model.findJob;
    final mine = job != null && job.watchId == w.id;
    final r = model.lastFind[w.id];
    final web = model.services.search?.webSearchAllowed ?? false;
    final busy = job != null || model.checking.contains(w.id) || model.checkingAll;
    final removed = model.services.store.removedPages(w.id);
    return ListView(
      key: const ValueKey('find-shops-view'),
      padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.xs, AppSpace.lg, AppSpace.lg),
      children: [
        if (removed.isNotEmpty) ...[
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
          const SizedBox(height: AppSpace.sm),
        ],
        if (mine)
          FindingCard(model: model, job: job)
        else
          SectionCard(
            key: const ValueKey('find-shops-card'),
            child: Column(
              children: [
                const SizedBox(height: AppSpace.sm),
                Icon(Icons.travel_explore, size: 40, color: scheme.onSurfaceVariant),
                const SizedBox(height: AppSpace.md),
                Text(tr('No product pages yet'), style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600), textAlign: TextAlign.center),
                const SizedBox(height: AppSpace.xs),
                Text(
                  web
                      ? tr('Price Watch can look for this product in the shops’ own search pages and with the AI’s web search, and adds the pages that are surely this product.')
                      : tr('Price Watch can look for this product in the shops’ own search pages and adds the pages that are surely this product.'),
                  style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
                if (w.gtin.isEmpty && w.model.isEmpty) ...[
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    tr('This watch has only a name: pages are offered to add, never added by themselves. An EAN/GTIN or a model in its parameters lets them be confirmed.'),
                    key: const ValueKey('find-title-only'),
                    style: text.bodySmall?.copyWith(color: markColors(context).fresh),
                    textAlign: TextAlign.center,
                  ),
                ],
                const SizedBox(height: AppSpace.lg),
                FilledButton.icon(
                  key: const ValueKey('find-shops'),
                  onPressed: busy ? null : () => unawaited(model.findShops(w.id)),
                  icon: const Icon(Icons.travel_explore),
                  label: Text(tr('Find shops')),
                ),
                const SizedBox(height: AppSpace.sm),
              ],
            ),
          ),
        if (!mine && r != null) ...[
          const SizedBox(height: AppSpace.lg),
          FindResultSummary(model: model, watch: w, result: r),
        ],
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
      ],
    );
  }
}

/// What a Find shops run did: the searches, pages to add, each shop and why, browser links.
class FindResultSummary extends StatelessWidget {
  const FindResultSummary({super.key, required this.model, required this.watch, required this.result, this.onlyOffered = false});
  final PriceModel model;
  final Watch watch;
  final ShopFindResult result;

  /// Only the pages that may be the product (the vendor column of a watch with pages).
  final bool onlyOffered;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final marks = markColors(context);
    final r = result;
    final muted = text.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final offered = [for (final p in r.offered) if (!p.added && !watch.seedUrls.contains(p.url)) p];
    final full = watch.seedUrls.length >= watch.sellerLimit;
    final offeredCard = offered.isEmpty
        ? null
        : SectionCard(
            key: const ValueKey('find-offered'),
            title: trf('May be the product ({0})', [offered.length]),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final p in offered)
                  Padding(
                    key: ValueKey('offered-${p.url}'),
                    padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.help_outline, size: 18, color: marks.fresh),
                        const SizedBox(width: AppSpace.sm),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                [p.shop, if (p.comparedMinor != null && p.comparedCurrency != null) money(p.comparedMinor!, p.comparedCurrency!)].join(' · '),
                                style: text.titleSmall,
                              ),
                              if (p.title.isNotEmpty) Text(p.title, style: muted, maxLines: 2, overflow: TextOverflow.ellipsis),
                              Text(foundReasonText(p.reason), style: text.bodySmall?.copyWith(color: marks.fresh)),
                              InkWell(
                                onTap: () => model.services.open(p.url),
                                child: Text(p.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodySmall?.copyWith(color: scheme.primary, decoration: TextDecoration.underline, decorationColor: scheme.primary)),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Tooltip(
                          message: full ? tr('The watch has as many shops as “Shops to check” allows.') : tr('Add this page to the watch'),
                          child: OutlinedButton(
                            key: ValueKey('offered-add-${p.url}'),
                            onPressed: full ? null : () => model.addFoundPage(watch.id, p.url, searchId: r.searchId),
                            child: Text(tr('Add')),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          );
    if (onlyOffered) return offeredCard ?? const SizedBox.shrink();
    final searched = r.shops.where((s) => const {'found', 'maybe', 'no_match', 'no_results'}.contains(s.status)).length;
    final skipped = r.shops.where((s) => s.status == 'robots' || s.status == 'no_search_page' || s.status == 'error').length;
    String headline;
    if (r.status == 'stale') {
      headline = tr('The watch changed during the search: nothing was added. Search again.');
    } else if (r.added > 0) {
      headline = trf('{0} pages found and added', [r.added]);
    } else if (r.confirmed.isNotEmpty) {
      headline = tr('Found, but the watch already has as many shops as “Shops to check” allows.');
    } else if (offered.isNotEmpty) {
      headline = tr('Nothing confirmed: pages that may be the product are below.');
    } else {
      headline = tr('Nothing found');
    }
    IconData icon(String status) => switch (status) {
      'found' => Icons.check_circle_outline,
      'maybe' => Icons.help_outline,
      'robots' => Icons.block,
      'link_only' => Icons.open_in_new,
      'error' => Icons.error_outline,
      'no_search_page' => Icons.search_off,
      _ => Icons.remove_circle_outline,
    };
    Color? color(String status) => switch (status) {
      'found' => marks.running,
      'maybe' || 'robots' => marks.fresh,
      'error' => scheme.error,
      _ => scheme.onSurfaceVariant,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          key: const ValueKey('find-result'),
          title: trf('Last search: {0}', [stamp(r.finishedAt ?? r.startedAt)]),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(headline, key: const ValueKey('find-headline'), style: text.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: AppSpace.xs),
              Text(trf('Searched for: {0}', [r.queries.map((q) => '“$q”').join(', ')]), style: muted),
              Text(
                [
                  trf('{0} shops searched', [searched]),
                  if (skipped > 0) trf('{0} skipped', [skipped]),
                  if (r.status == 'timeout') tr('the time ran out'),
                  if (r.status == 'cancelled') tr('stopped'),
                ].join(' · '),
                style: muted,
              ),
              Text(r.aiUsed ? trf('The AI’s web search proposed {0} pages.', [r.aiPages]) : aiReasonText(r.aiReason), style: muted),
            ],
          ),
        ),
        if (offeredCard != null) ...[const SizedBox(height: AppSpace.lg), offeredCard],
        const SizedBox(height: AppSpace.lg),
        SectionCard(
          key: const ValueKey('find-shops-list'),
          title: tr('Shops'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final s in r.shops)
                Padding(
                  key: ValueKey('find-shop-${s.domain}'),
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(icon(s.status), size: 18, color: color(s.status)),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.name == s.domain ? s.domain : '${s.name} · ${s.domain}', style: text.bodyMedium),
                            Text(shopRunText(s), style: text.bodySmall?.copyWith(color: color(s.status))),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (r.browserLinks.isNotEmpty) ...[
          const SizedBox(height: AppSpace.lg),
          SectionCard(
            key: const ValueKey('find-browser'),
            title: tr('Search in the browser'),
            child: Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.sm,
              children: [
                for (final l in r.browserLinks)
                  ActionChip(
                    key: ValueKey('find-link-${l.name}'),
                    avatar: const Icon(Icons.open_in_new, size: 16),
                    label: Text(l.name),
                    tooltip: l.url,
                    onPressed: () => model.services.open(l.url),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
