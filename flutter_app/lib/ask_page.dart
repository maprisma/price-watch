import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/settings.dart';
import 'package:maprisma_ui/voice.dart';

import 'app_look.dart';
import 'home.dart' show askName, confirmDelete;
import 'labels.dart';
import 'services.dart';
import 'theme.dart';
import 'trust_widgets.dart';
import 'watch_dialog.dart';

/// Ask AI (step 4): a request becomes a list of products, each with Define watch.
///
/// - The prompt: the request (with the family's mic button), the app's reading of it as chips
///   the user can change (category, budget, area, condition, vendor list), Search, and the
///   earlier searches (open, delete).
/// - A session: what the helper proposed, every page as the app read it (only page-confirmed
///   prices show as "checked"), grouped by product and sorted by the best checked price. Define
///   watch opens the parameter dialog filled in; after Save the product shows "Watching" and
///   **the list stays** until Back (Esc: the list → the prompt → the watches). No silent re-run:
///   Search again makes a new session.
class AskPage extends StatefulWidget {
  const AskPage({
    super.key,
    required this.model,
    required this.request,
    required this.sessionId,
    required this.onSession,
    required this.onShowWatch,
  });
  final PriceModel model;

  /// The request's field (kept by the window while the page changes).
  final TextEditingController request;

  /// The session shown (null: the prompt).
  final int? sessionId;
  final ValueChanged<int?> onSession;
  final ValueChanged<int> onShowWatch;

  @override
  State<AskPage> createState() => AskPageState();
}

/// The changes the user made to the app's reading (null: as read).
final class ReadingEdits {
  String? category;
  String? condition;
  ({String kind, int? minor, int? max, String currency})? budget;
  int? areaId;
  int? vendorListId;
  bool listTouched = false;
}

class AskPageState extends State<AskPage> with WidgetsBindingObserver {
  final focus = FocusNode();
  final edits = ReadingEdits();

  /// The reading of a shown session, changed for Search again (null: the session's).
  SearchConstraints? again;
  String heard = '';
  final _paste = <int, TextEditingController>{};
  final _adding = <int>{};

  PriceModel get model => widget.model;
  PriceSearch? get search => model.services.search;

  /// Why the shared helper can't be used now (null: it can, or not known yet).
  String? helperIssue;

  /// The helper a search would use now, named before Search (null: not known, or none).
  SearchHelper? helperNow;

  /// The exact destination named on the page for [helperNow] (checked before sending).
  String? helperDestination;

  bool _checkingHelper = false;
  bool _recheckHelper = false;
  bool _recheckFresh = false;
  DateTime _lastFreshCheck = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _canSend =>
      search != null && helperNow != null && helperDestination != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.request.addListener(_typed);
    unawaited(_checkHelper(fresh: true));
  }

  Future<void> _checkHelper({bool fresh = false}) async {
    final s = search;
    if (s == null) return;
    if (_checkingHelper) {
      _recheckHelper = true;
      _recheckFresh = _recheckFresh || fresh;
      return;
    }
    _checkingHelper = true;
    var wantFresh = fresh;
    try {
      while (true) {
        _recheckHelper = false;
        _recheckFresh = false;
        if (wantFresh) _lastFreshCheck = DateTime.now();
        try {
          final h = await s.helper(fresh: wantFresh);
          final dest = s.destinationOf(h);
          if (mounted) {
            setState(() {
              helperIssue = null;
              helperNow = h;
              helperDestination = dest;
            });
          }
        } on SearchUnavailable catch (e) {
          if (mounted) {
            setState(() {
              helperIssue = e.message;
              helperNow = null;
              helperDestination = null;
            });
          }
        }
        if (!mounted || !_recheckHelper) break;
        wantFresh = _recheckFresh;
      }
    } finally {
      _checkingHelper = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkHelper(fresh: true));
    }
  }

  @override
  void didUpdateWidget(AskPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request) {
      oldWidget.request.removeListener(_typed);
      widget.request.addListener(_typed);
    }
    if (oldWidget.sessionId != widget.sessionId) {
      again = null;
      if (search?.job == null) unawaited(_checkHelper(fresh: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.request.removeListener(_typed);
    focus.dispose();
    for (final c in _paste.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _typed() {
    setState(() {});
    // the helper named above Search follows Maprisma Settings (its states are cached a minute;
    // when no helper was usable, probe fresh at most every few seconds so a newly signed-in one shows up)
    final fresh =
        helperNow == null &&
        DateTime.now().difference(_lastFreshCheck) >= const Duration(seconds: 3);
    unawaited(_checkHelper(fresh: fresh));
  }

  Area get _defaultArea =>
      model.area(model.defaultSet.areaId) ?? model.areas.first;

  /// The app's reading of the request with the user's changes.
  SearchConstraints reading() {
    final picked = edits.areaId == null ? null : model.area(edits.areaId!);
    final listId = edits.listTouched
        ? edits.vendorListId
        : model.defaultSet.vendorListId;
    var c = readRequest(
      widget.request.text,
      area: picked ?? _defaultArea,
      areas: model.areas,
      vendorListId: model.vendorList(listId)?.id,
    );
    if (picked != null) c = c.copyWith(area: picked);
    return _applyEdits(c, edits);
  }

  static SearchConstraints _applyEdits(SearchConstraints c, ReadingEdits e) {
    var out = c;
    if (e.category != null) out = out.copyWith(category: e.category);
    if (e.condition != null) out = out.copyWith(condition: e.condition);
    final b = e.budget;
    if (b != null) {
      out = out.copyWith(
        budgetKind: b.kind,
        budgetMinor: () => b.minor,
        budgetMaxMinor: () => b.max,
        budgetCurrency: b.currency,
      );
    }
    return out;
  }

  Future<void> _run(String query, SearchConstraints c) async {
    final s = search;
    final h = helperNow;
    final dest = helperDestination;
    if (s == null || h == null || dest == null) return;
    try {
      await s.search(
        query,
        c,
        onSession: (id) {
          if (mounted) widget.onSession(id);
        },
        // only the helper and destination named on the page: one that changed since is not asked
        expectedHelper: h.id,
        expectedDestination: dest,
      );
    } on SearchUnavailable catch (e) {
      unawaited(_checkHelper(fresh: true));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          action: e.settings
              ? SnackBarAction(
                  label: tr('Open Maprisma Settings'),
                  onPressed: () => unawaited(model.services.openAi()),
                )
              : null,
        ),
      );
    }
  }

  void startSearch() {
    final text = widget.request.text.trim();
    if (text.isEmpty || search?.job != null || !_canSend) return;
    unawaited(_run(text, reading()));
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.sessionId;
    final session = id == null ? null : model.store.searchSession(id);
    if (session != null) return _session(context, session);
    return _prompt(context);
  }

  // --- the prompt ---------------------------------------------------------------------------

  Widget _prompt(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = reading();
    final running = search?.job != null;
    final sessions = model.store.searchSessions();
    return SettingsPage(
      key: const ValueKey('ask-prompt'),
      title: tr('Ask AI'),
      actions: [if (search != null) AiPill(search: search!)],
      children: [
        SettingsSection(
          note: tr(
            'The AI only proposes products. Price Watch opens every page itself and shows only the prices it found there; a watch is made only when you save one.',
          ),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.lg,
                AppSpace.md,
                AppSpace.lg,
                AppSpace.sm,
              ),
              child: TextField(
                key: const ValueKey('ask-request'),
                controller: widget.request,
                focusNode: focus,
                autofocus: true,
                minLines: 2,
                maxLines: 5,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => startSearch(),
                decoration: InputDecoration(
                  hintText: tr(
                    'What are you looking for? E.g. “a nylon string guitar for around 1000 euro”',
                  ),
                  helperText: heard.isEmpty ? null : heard,
                  helperStyle: TextStyle(
                    color: scheme.onSurfaceVariant.withValues(alpha: .7),
                    fontStyle: FontStyle.italic,
                  ),
                  fillColor: scheme.surfaceContainerHighest,
                  suffixIcon: MicButton(
                    appId: 'com.maprisma.PriceWatch',
                    tr: tr,
                    controller: widget.request,
                    focusNode: focus,
                    onPartial: (t) => setState(() => heard = t),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.lg,
                AppSpace.xs,
                AppSpace.lg,
                AppSpace.md,
              ),
              child: ReadingChips(
                key: const ValueKey('ask-reading'),
                model: model,
                constraints: c,
                onEdit: (e) => setState(() => e(edits)),
                editable: true,
              ),
            ),
            SettingsChoice<int>(
              key: const ValueKey('ask-area'),
              title: tr('Area'),
              description: tr(
                'Where the goods go: shipping and currency are taken for it.',
              ),
              value: c.areaId,
              choices: [for (final a in model.areas) (a.id, a.name)],
              onChanged: (v) => setState(() => edits.areaId = v),
            ),
            SettingsChoice<int>(
              key: const ValueKey('ask-list'),
              title: tr('Vendor list'),
              description: tr(
                'Shops the AI should prefer (or only use, when the list says “only”).',
              ),
              value: c.vendorListId ?? 0,
              choices: [
                (0, tr('None')),
                for (final l in model.vendorLists) (l.id, l.name),
              ],
              onChanged: (v) => setState(() {
                edits.listTouched = true;
                edits.vendorListId = v == 0 ? null : v;
              }),
            ),
            SettingsItem(
              key: const ValueKey('ask-destination'),
              title: _helperLine(),
              description: '${_webLine()}\n${forwardingWarning(helperNow?.name)}',
              trailing: FilledButton.icon(
                key: const ValueKey('ask-search'),
                onPressed:
                    running ||
                        widget.request.text.trim().isEmpty ||
                        !_canSend
                    ? null
                    : startSearch,
                icon: running
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.travel_explore, size: 18),
                label: Text(tr('Search')),
              ),
            ),
          ],
        ),
        if (helperIssue != null)
          NoteCard(
            key: const ValueKey('ask-helper-issue'),
            level: NoteLevel.warning,
            title: tr('The AI helper can’t be used'),
            text: helperIssue!,
            action: TextButton(onPressed: () => unawaited(model.services.openAi()), child: Text(tr('Open Maprisma Settings'))),
          ),
        if (search != null && !search!.webSearchAllowed) _webOffNote(context),
        if (sessions.isNotEmpty)
          SettingsSection(
            title: tr('Earlier searches'),
            children: [
              for (final s in sessions)
                SettingsItem(
                  key: ValueKey('session-${s.id}'),
                  leading: Icon(
                    s.mode == 'web'
                        ? Icons.travel_explore
                        : Icons.lightbulb_outline,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  title: s.query,
                  description: [
                    stamp(s.createdAt),
                    s.products == 1
                        ? tr('1 product')
                        : trf('{0} products', [s.products]),
                    if (s.mode == 'web')
                      trf('{0} with a checked price', [s.checked])
                    else
                      tr('suggestions only'),
                    if (s.watching > 0) trf('{0} watched', [s.watching]),
                    if (s.status != 'done') sessionStatusName(s.status),
                  ].join(' · '),
                  onTap: () => widget.onSession(s.id),
                  trailing: IconButton(
                    key: ValueKey('session-delete-${s.id}'),
                    tooltip: tr('Delete'),
                    icon: Icon(
                      Icons.delete_outline,
                      size: 18,
                      color: scheme.error,
                    ),
                    onPressed: search?.job?.sessionId == s.id
                        ? null
                        : () async {
                            if (!await confirmDelete(
                              context,
                              title: trf('Delete {0}?', [s.query]),
                              text: tr(
                                'The list and what was read on its pages go; watches defined from it stay.',
                              ),
                            )) {
                              return;
                            }
                            model.removeSession(s.id);
                          },
                  ),
                ),
            ],
          ),
      ],
    );
  }

  String _helperLine() {
    final j = search?.job;
    if (j != null && j.helperName.isNotEmpty) {
      return trf('Asking {0}…', [j.helperName]);
    }
    final d = helperDestination;
    if (helperNow != null && d != null) return trf('Sent to {0}.', [d]);
    return tr('The AI helper of Maprisma Settings › AI');
  }

  String _webLine() => search?.webSearchAllowed == true
      ? tr(
          'Web search is on: the helper looks for product pages, Price Watch reads each one.',
        )
      : tr(
          'Web search is off: the helper only suggests models and search terms.',
        );

  Widget _webOffNote(BuildContext context) => NoteCard(
    key: const ValueKey('ask-web-off'),
    level: NoteLevel.info,
    title: tr('Web search is off'),
    text: tr(
      'Without it the AI can only suggest models and search terms; you search in the browser and paste the product pages. Switch it on in Maprisma Settings › AI.',
    ),
    action: TextButton(
      key: const ValueKey('ask-open-ai'),
      onPressed: () => unawaited(model.services.openAi()),
      child: Text(tr('Open Maprisma Settings')),
    ),
  );

  // --- a session ----------------------------------------------------------------------------

  Widget _session(BuildContext context, SearchSession s) {
    final j = search?.job;
    final mine = j != null && j.sessionId == s.id;
    final c = again ?? s.constraints;
    return SettingsPage(
      key: ValueKey('ask-session-${s.id}'),
      title: tr('Ask AI'),
      actions: [
        if (search != null) AiPill(search: search!),
        OutlinedButton.icon(
          key: const ValueKey('ask-again'),
          onPressed: j != null || !_canSend
              ? null
              : () => unawaited(_run(s.query, c)),
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(tr('Search again')),
        ),
        TextButton.icon(
          key: const ValueKey('ask-back'),
          onPressed: () => widget.onSession(null),
          icon: const Icon(Icons.arrow_back),
          label: Text(tr('Back')),
        ),
      ],
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.query,
              key: const ValueKey('session-query'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpace.sm),
            // Search again: where it goes, with the warning, before the click
            if (search != null) ...[
              Text(
                search!.sendNote(helperNow, destination: helperDestination),
                key: const ValueKey('session-destination'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpace.sm),
            ],
            ReadingChips(
              key: const ValueKey('session-reading'),
              model: model,
              constraints: c,
              editable: j == null,
              onEdit: (e) => setState(() {
                final ed = ReadingEdits();
                e(ed);
                var next = _applyEdits(c, ed);
                if (ed.areaId != null && model.area(ed.areaId!) != null) {
                  next = next.copyWith(area: model.area(ed.areaId!));
                }
                if (ed.listTouched) {
                  next = next.copyWith(vendorListId: () => ed.vendorListId);
                }
                again = next;
              }),
            ),
          ],
        ),
        if (helperIssue != null)
          NoteCard(
            key: const ValueKey('ask-helper-issue'),
            level: NoteLevel.warning,
            title: tr('The AI helper can’t be used'),
            text: helperIssue!,
            action: TextButton(
              onPressed: () => unawaited(model.services.openAi()),
              child: Text(tr('Open Maprisma Settings')),
            ),
          ),
        if (mine) _progress(context, j),
        ..._status(context, s, mine),
        for (final p in s.sorted) _product(context, s, p),
      ],
    );
  }

  Widget _progress(BuildContext context, SearchJob j) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final (label, value) = switch (j.phase) {
      'checking' => (
        trf('Reading the product pages: {0} of {1}', [j.done, j.total]),
        j.total == 0 ? null : j.done / j.total,
      ),
      'shops' => (
        trf('Looking up the shops: {0} of {1}', [j.done, j.total]),
        j.total == 0 ? null : j.done / j.total,
      ),
      _ => (trf('Asking {0}…', [j.helperName]), null),
    };
    return Container(
      key: const ValueKey('ask-progress'),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(cornerSizes(context).control),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  label,
                  style: text.bodyMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                ClipRRect(
                  borderRadius: BorderRadius.circular(
                    cornerSizes(context).small,
                  ),
                  child: LinearProgressIndicator(value: value),
                ),
                if (j.phase == 'asking') ...[
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    tr('A web search can take a few minutes.'),
                    style: text.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppSpace.md),
          OutlinedButton(
            key: const ValueKey('ask-cancel'),
            onPressed: j.cancelled ? null : () => search?.cancel(),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
  }

  List<Widget> _status(BuildContext context, SearchSession s, bool running) {
    final out = <Widget>[];
    if (s.status == 'failed') {
      out.add(
        NoteCard(
          key: const ValueKey('ask-failed'),
          level: NoteLevel.error,
          title: tr('The search did not work'),
          text: s.error.isEmpty ? tr('Something went wrong.') : s.error,
        ),
      );
    } else if (s.status == 'cancelled' || s.status == 'interrupted') {
      final unread = s.mode == 'web' && s.products.any((p) => p.offers.any((o) => o.status == 'cancelled'));
      out.add(
        NoteCard(
          key: ValueKey(s.status == 'cancelled' ? 'ask-cancelled' : 'ask-interrupted'),
          level: NoteLevel.info,
          title: s.status == 'cancelled' ? tr('Stopped') : tr('Interrupted'),
          text: s.status == 'cancelled'
              ? tr('What was read before stays; pages not read yet say so.')
              : tr('Price Watch was closed while this search ran. What was read before stays; pages not read yet say so.'),
          action: unread && search?.job == null
              ? TextButton(
                  key: const ValueKey('ask-continue'),
                  onPressed: () => unawaited(_continue(s.id)),
                  child: Text(tr('Continue checking')),
                )
              : null,
        ),
      );
    }
    if (s.mode == 'suggest' && s.products.isNotEmpty) {
      out.add(
        NoteCard(
          key: const ValueKey('ask-suggest-note'),
          level: NoteLevel.info,
          title: tr('Suggestions only'),
          text: tr(
            'The AI could not search the web, so these are models it knows, without prices. Search for them in the browser and paste a product page: Price Watch reads it and shows its price. Web search is switched on in Maprisma Settings › AI.',
          ),
          action: TextButton(
            onPressed: () => unawaited(model.services.openAi()),
            child: Text(tr('Open Maprisma Settings')),
          ),
        ),
      );
    }
    if (s.note.isNotEmpty) {
      out.add(
        Text(
          s.note,
          key: const ValueKey('ask-note'),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );
    }
    if (!running && s.products.isEmpty && s.status == 'done') {
      out.add(
        NoteCard(
          level: NoteLevel.info,
          title: tr('Nothing found'),
          text: tr('Try other words, a wider budget or another area.'),
        ),
      );
    }
    return out;
  }

  Widget _product(BuildContext context, SearchSession s, SearchProduct p) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final best = p.best;
    final c = s.constraints;
    final ident = [
      p.brand,
      p.model,
      p.variant,
    ].where((x) => x.isNotEmpty).join(' · ');
    final watching =
        p.watchId != null && model.watches.any((w) => w.id == p.watchId);
    // a budget fits only a delivered total with known shipping
    final fit = best == null ? null : fitsBudget(c, best);
    final bestLine = best == null
        ? (s.mode == 'web'
              ? tr('No price confirmed yet')
              : tr('No price yet: paste a product page'))
        : [
            best.shippingMinor == null
                ? trf('from {0} + shipping unknown', [money(best.comparedMinor!, best.comparedCurrency!)])
                : trf('from {0}', [money(best.comparedMinor!, best.comparedCurrency!)]),
            best.displayShop,
            if (fit == true) tr('within your budget'),
            if (fit == false) tr('outside your budget'),
          ].join(' · ');
    final paste = _paste.putIfAbsent(p.id, () => TextEditingController());
    return SettingsSection(
      key: ValueKey('product-${p.id}'),
      children: [
        Padding(
          padding: SettingsMetrics.rowPadding.copyWith(
            top: AppSpace.md,
            bottom: AppSpace.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.title, style: text.titleSmall),
                    if (ident.isNotEmpty || p.condition != 'new')
                      Text(
                        [
                          if (ident.isNotEmpty) ident,
                          if (p.condition != 'new') conditionName(p.condition),
                        ].join(' · '),
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      bestLine,
                      key: ValueKey('product-best-${p.id}'),
                      style: text.bodyMedium?.copyWith(
                        fontWeight: best == null ? null : FontWeight.w600,
                        color: best == null ? scheme.onSurfaceVariant : null,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpace.md),
              if (watching) ...[
                Chip(
                  key: ValueKey('product-watching-${p.id}'),
                  avatar: Icon(
                    Icons.visibility,
                    size: 16,
                    color: markColors(context).running,
                  ),
                  label: Text(tr('Watching')),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: AppSpace.xs),
                TextButton(
                  key: ValueKey('product-open-watch-${p.id}'),
                  onPressed: () => widget.onShowWatch(p.watchId!),
                  child: Text(tr('Open watch')),
                ),
              ] else
                FilledButton.tonalIcon(
                  key: ValueKey('product-define-${p.id}'),
                  onPressed: () => _define(s, p),
                  icon: const Icon(Icons.add_alert_outlined, size: 18),
                  label: Text(tr('Define watch')),
                ),
            ],
          ),
        ),
        for (final o in p.offers) _offer(context, o),
        for (final t in p.searchTerms)
          SettingsItem(
            leading: Icon(
              Icons.search,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            title: t,
            description: tr('Search in the browser'),
            trailing: IconButton(
              key: ValueKey('product-search-${p.id}-$t'),
              tooltip: tr('Search in the browser'),
              icon: const Icon(Icons.open_in_new, size: 18),
              onPressed: () => model.services.open(browserSearchUrl(t)),
            ),
          ),
        Padding(
          padding: SettingsMetrics.rowPadding,
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('product-paste-${p.id}'),
                  controller: paste,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: tr('Paste a product page (https://…)'),
                    fillColor: scheme.surfaceContainerHighest,
                  ),
                  onSubmitted: (_) => _add(s, p, paste),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              _adding.contains(p.id)
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : TextButton(
                      key: ValueKey('product-add-${p.id}'),
                      onPressed: () => _add(s, p, paste),
                      child: Text(tr('Add')),
                    ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _continue(int id) async {
    try {
      await search?.continueChecking(id);
    } on SearchUnavailable catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _add(
    SearchSession s,
    SearchProduct p,
    TextEditingController c,
  ) async {
    final url = c.text.trim();
    final search = this.search;
    if (url.isEmpty || search == null || _adding.contains(p.id)) return;
    setState(() => _adding.add(p.id));
    try {
      await search.addUrl(s.id, p.id, url);
      c.clear();
    } on SearchUnavailable catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      _adding.remove(p.id);
      model.reload();
    }
  }

  Future<void> _define(SearchSession s, SearchProduct p) async {
    final draft = watchDraft(
      s,
      p,
      model.defaultSet,
      areas: model.areas,
      lists: model.vendorLists,
    );
    final saved = await showWatchDialog(context, model, initial: draft);
    if (saved == null || !mounted) return;
    model.watchDefined(p.id, saved.id);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          trf(
            'Watching {0}. The list stays: define more watches from it, or go Back.',
            [saved.title],
          ),
        ),
      ),
    );
  }

  Widget _offer(BuildContext context, SearchOffer o) {
    final scheme = Theme.of(context).colorScheme;
    final shop = o.shopId == null ? null : model.shopById[o.shopId];
    final assessment = shop == null ? null : model.assessments[shop.id];
    final (icon, color) = switch (o.status) {
      'checked' when o.ships == false => (
        Icons.local_shipping_outlined,
        scheme.onSurfaceVariant,
      ),
      'checked' => (Icons.check_circle_outline, markColors(context).running),
      'pending' => (Icons.hourglass_empty, scheme.onSurfaceVariant),
      'link_only' => (Icons.open_in_new, scheme.onSurfaceVariant),
      'mismatch' || 'blocked' => (Icons.block, scheme.onSurfaceVariant),
      'error' => (Icons.error_outline, scheme.error),
      _ => (Icons.help_outline, scheme.onSurfaceVariant),
    };
    return SettingsItem(
      key: ValueKey('offer-${o.id}'),
      leading: Icon(icon, size: 20, color: color),
      title: o.displayShop,
      description: offerText(o, model.now),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (shop != null)
            TrustBadge(
              key: ValueKey('offer-trust-${o.id}'),
              assessment: assessment,
              onTap: () => showEvidenceDialog(context, model, shop.id),
            ),
          IconButton(
            key: ValueKey('offer-open-${o.id}'),
            tooltip: tr('Open in the browser'),
            icon: const Icon(Icons.open_in_new, size: 18),
            onPressed: () => model.services.open(o.link),
          ),
        ],
      ),
    );
  }
}

/// What a session's status means.
String sessionStatusName(String status) => switch (status) {
  'discovering' => tr('asking the AI'),
  'checking' => tr('reading the pages'),
  'failed' => tr('did not work'),
  'cancelled' => tr('stopped'),
  'interrupted' => tr('interrupted'),
  _ => tr('done'),
};

/// An offer in words: a checked price with its parts, or why there is none.
String offerText(SearchOffer o, DateTime now) {
  if (o.status == 'checked' && o.comparedMinor != null) {
    final when = o.checkedAt == null
        ? ''
        : (day(o.checkedAt!) == day(now)
              ? '${twoDigits(o.checkedAt!.hour)}:${twoDigits(o.checkedAt!.minute)}'
              : stamp(o.checkedAt!));
    return [
      money(o.comparedMinor!, o.comparedCurrency!),
      if (o.currency != null &&
          o.currency != o.comparedCurrency &&
          o.priceMinor != null)
        trf('{0} at the ECB rate of {1}', [
          money(o.priceMinor! + (o.shippingMinor ?? 0), o.currency!),
          o.fxDate ?? '',
        ]),
      if (o.ships == false)
        tr('does not deliver to this area')
      else
        o.shippingMinor == null
            ? tr('shipping unknown')
            : (o.shippingMinor == 0
                  ? tr('free shipping')
                  : trf('incl. {0} shipping', [
                      money(o.shippingMinor!, o.currency!),
                    ])),
      deliveryText(o.deliveryMinDays, o.deliveryMaxDays),
      o.paymentMethods == null || o.paymentMethods!.isEmpty
          ? tr('payment not stated')
          : trf('pays with (the shop says): {0}', [
              o.paymentMethods!.map(paymentName).join(', '),
            ]),
      if (o.availability != null) availabilityName(o.availability),
      trf('checked {0}', [when]),
    ].where((x) => x.isNotEmpty).join(' · ');
  }
  final why = switch (o.status) {
    'pending' => tr('Not read yet.'),
    'cancelled' => tr('Not read: the search was stopped.'),
    'link_only' => tr(
      'Link only: not read automatically; check the price in the browser.',
    ),
    'mismatch' => tr('The page shows another product.'),
    _ => switch (o.error) {
      'no_identity' => tr('The page doesn’t show which model it is.'),
      'aggregate' => tr('The lowest of several offers: maybe another variant.'),
      'variant_unconfirmed' => tr('The page names the model but not the variant: it may be another variant. Check it.'),
      'gtin_differs' => tr('The page shows another EAN/GTIN than the proposed one: it may be another product. Check it.'),
      final e when e.isNotEmpty => problemText(e),
      _ => tr('Something went wrong.'),
    },
  };
  return o.status == 'link_only' || o.status == 'pending'
      ? why
      : trf('Price not confirmed: {0}', [why]);
}

/// The app's reading of a request as chips (category, budget, area, condition, vendor list);
/// with [editable] a tap changes one.
class ReadingChips extends StatelessWidget {
  const ReadingChips({
    super.key,
    required this.model,
    required this.constraints,
    required this.onEdit,
    this.editable = true,
  });
  final PriceModel model;
  final SearchConstraints constraints;
  final bool editable;

  /// Applies a change to the edits.
  final void Function(void Function(ReadingEdits e) change) onEdit;

  @override
  Widget build(BuildContext context) {
    final c = constraints;
    final scheme = Theme.of(context).colorScheme;
    Widget chip(String key, IconData icon, String label, VoidCallback? onTap) =>
        ActionChip(
          key: ValueKey(key),
          avatar: Icon(icon, size: 16, color: scheme.primary),
          label: Text(label),
          visualDensity: VisualDensity.compact,
          onPressed: editable ? onTap : null,
        );
    final list = model.vendorList(c.vendorListId);
    return Wrap(
      spacing: AppSpace.sm,
      runSpacing: AppSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          tr('Read as:'),
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        chip(
          'chip-category',
          Icons.category_outlined,
          c.category.isEmpty ? tr('any product') : c.category,
          () async {
            final v = await askName(
              context,
              title: tr('What is looked for'),
              label: tr('Category or product'),
              initial: c.category,
            );
            if (v != null) onEdit((e) => e.category = v.trim());
          },
        ),
        chip(
          'chip-budget',
          Icons.euro,
          c.hasBudget
              ? budgetText(c, language: currentLanguage)
              : tr('no budget'),
          () async {
            final b =
                await showDialog<
                  ({String kind, int? minor, int? max, String currency})
                >(
                  context: context,
                  builder: (_) => BudgetDialog(constraints: c),
                );
            if (b != null) onEdit((e) => e.budget = b);
          },
        ),
        chip(
          'chip-area',
          Icons.public,
          '${c.areaName} · ${c.currency}',
          () async {
            final v = await _pick<int>(context, [
              for (final a in model.areas) (a.id, a.name),
            ]);
            if (v != null) onEdit((e) => e.areaId = v);
          },
        ),
        chip(
          'chip-condition',
          Icons.new_releases_outlined,
          conditionName(c.condition),
          () async {
            final v = await _pick<String>(context, [
              for (final x in conditionIds) (x, conditionName(x)),
            ]);
            if (v != null) onEdit((e) => e.condition = v);
          },
        ),
        if (list != null)
          chip(
            'chip-list',
            Icons.storefront_outlined,
            list.mode == 'only'
                ? trf('only {0}', [list.name])
                : trf('prefer {0}', [list.name]),
            () async {
              final v = await _pick<int>(context, [
                (0, tr('None')),
                for (final l in model.vendorLists) (l.id, l.name),
              ]);
              if (v != null) {
                onEdit((e) {
                  e.listTouched = true;
                  e.vendorListId = v == 0 ? null : v;
                });
              }
            },
          ),
      ],
    );
  }

  static Future<T?> _pick<T>(BuildContext context, List<(T, String)> choices) =>
      showDialog<T>(
        context: context,
        builder: (context) => SimpleDialog(
          children: [
            for (final (v, label) in choices)
              SimpleDialogOption(
                key: ValueKey('pick-$v'),
                onPressed: () => Navigator.pop(context, v),
                child: Text(label),
              ),
          ],
        ),
      );
}

/// The budget: none, around (± 15 %), at most, at least, or from–to.
class BudgetDialog extends StatefulWidget {
  const BudgetDialog({super.key, required this.constraints});
  final SearchConstraints constraints;
  @override
  State<BudgetDialog> createState() => _BudgetDialogState();
}

class _BudgetDialogState extends State<BudgetDialog> {
  late String kind = widget.constraints.hasBudget
      ? widget.constraints.budgetKind
      : 'around';
  late final String currency = widget.constraints.hasBudget
      ? widget.constraints.budgetCurrency
      : widget.constraints.currency;
  late final amount = TextEditingController(
    text: _plain(widget.constraints.budgetMinor),
  );
  late final upTo = TextEditingController(
    text: _plain(widget.constraints.budgetMaxMinor),
  );
  String? error;

  String _plain(int? minor) {
    if (minor == null) return '';
    final exp = currencyExponent(currency);
    var unit = 1;
    for (var i = 0; i < exp; i++) {
      unit *= 10;
    }
    return minor % unit == 0
        ? '${minor ~/ unit}'
        : (minor / unit).toStringAsFixed(exp);
  }

  @override
  void dispose() {
    amount.dispose();
    upTo.dispose();
    super.dispose();
  }

  void _ok() {
    if (kind == 'none') {
      Navigator.pop(context, (
        kind: 'none',
        minor: null,
        max: null,
        currency: currency,
      ));
      return;
    }
    final a = budgetAmount(amount.text.trim(), currency);
    final b = kind == 'range' ? budgetAmount(upTo.text.trim(), currency) : null;
    if (a == null || a <= 0 || (kind == 'range' && (b == null || b <= a))) {
      setState(
        () =>
            error = tr('Type an amount (and for from–to a bigger second one).'),
      );
      return;
    }
    Navigator.pop(context, (kind: kind, minor: a, max: b, currency: currency));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      key: const ValueKey('budget-dialog'),
      title: Text(tr('Budget')),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('budget-kind'),
              initialValue: kind,
              items: [
                DropdownMenuItem(value: 'none', child: Text(tr('No budget'))),
                DropdownMenuItem(
                  value: 'around',
                  child: Text(
                    trf('Around (± {0} %)', [budgetTolerancePercent]),
                  ),
                ),
                DropdownMenuItem(value: 'under', child: Text(tr('At most'))),
                DropdownMenuItem(value: 'over', child: Text(tr('At least'))),
                DropdownMenuItem(value: 'range', child: Text(tr('From – to'))),
              ],
              onChanged: (v) => setState(() => kind = v ?? kind),
            ),
            if (kind != 'none') ...[
              const SizedBox(height: AppSpace.md),
              TextField(
                key: const ValueKey('budget-amount'),
                controller: amount,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: kind == 'range' ? tr('From') : tr('Amount'),
                  suffixText: currency,
                ),
                onSubmitted: (_) => _ok(),
              ),
            ],
            if (kind == 'range') ...[
              const SizedBox(height: AppSpace.md),
              TextField(
                key: const ValueKey('budget-to'),
                controller: upTo,
                decoration: InputDecoration(
                  labelText: tr('To'),
                  suffixText: currency,
                ),
                onSubmitted: (_) => _ok(),
              ),
            ],
            if (error != null) ...[
              const SizedBox(height: AppSpace.sm),
              Text(error!, style: TextStyle(color: scheme.error)),
            ],
            const SizedBox(height: AppSpace.sm),
            Text(
              tr(
                'The budget guides the search; it is never a watch’s target price.',
              ),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          key: const ValueKey('budget-ok'),
          onPressed: _ok,
          child: Text(tr('Save')),
        ),
      ],
    );
  }
}

enum NoteLevel { info, warning, error }

/// A level card (layout rules: a coloured mark before the heading and a coloured left edge).
class NoteCard extends StatelessWidget {
  const NoteCard({
    super.key,
    required this.level,
    required this.title,
    required this.text,
    this.action,
  });
  final NoteLevel level;
  final String title, text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (color, icon) = switch (level) {
      NoteLevel.error => (scheme.error, Icons.cancel_outlined),
      NoteLevel.warning => (
        markColors(context).fresh,
        Icons.warning_amber_rounded,
      ),
      NoteLevel.info => (scheme.primary, Icons.info_outline),
    };
    final r = cornerSizes(context).control;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(r),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 4, color: color),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(icon, size: 18, color: color),
                        const SizedBox(width: AppSpace.sm),
                        Expanded(
                          child: Text(
                            title,
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      text,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (action != null)
                      Align(alignment: Alignment.centerRight, child: action),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "1.3 KB → Claude Code": the last search's prompt; a tap shows exactly what was sent.
class AiPill extends StatelessWidget {
  const AiPill({super.key, required this.search});
  final PriceSearch search;

  static String size(int bytes) =>
      bytes < 1024 ? '$bytes B' : '${(bytes / 1024).toStringAsFixed(1)} KB';

  @override
  Widget build(BuildContext context) {
    final last = search.log.firstOrNull;
    final j = search.job;
    if (last == null && (j == null || j.helperName.isEmpty)) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final asking = j != null && j.phase == 'asking' && j.helperName.isNotEmpty;
    final label = last == null || asking && last.result != 'running'
        ? trf('{0}…', [j!.helperName])
        : '${size(last.promptBytes)} → ${last.helperName}';
    return ActionChip(
      key: const ValueKey('ai-pill'),
      visualDensity: VisualDensity.compact,
      avatar: asking
          ? const SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(strokeWidth: 1.5),
            )
          : Icon(Icons.auto_awesome, size: 14, color: scheme.primary),
      label: Text(label, style: Theme.of(context).textTheme.bodySmall),
      tooltip: tr('What was sent to the AI'),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => AiLogDialog(search: search),
      ),
    );
  }
}

class AiLogDialog extends StatelessWidget {
  const AiLogDialog({super.key, required this.search});
  final PriceSearch search;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    String result(String r) => switch (r) {
      'done' => tr('answered'),
      'failed' => tr('failed'),
      'cancelled' => tr('cancelled'),
      _ => tr('running'),
    };
    return AlertDialog(
      key: const ValueKey('ai-log'),
      title: Text(tr('AI log')),
      content: SizedBox(
        width: 680,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr(
                'Exactly what Maprisma Price Watch sent, this session only (kept in memory; the 24-hour debug log is in Settings).',
              ),
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpace.sm),
            Expanded(
              child: search.log.isEmpty
                  ? Center(child: Text(tr('Nothing was sent yet.')))
                  : ListView(
                      children: [
                        for (final e in search.log)
                          ExpansionTile(
                            tilePadding: EdgeInsets.zero,
                            title: Text(
                              '${e.helperName}${e.web ? ' · ${tr('web search')}' : ''}',
                              style: text.bodyMedium,
                            ),
                            subtitle: Text(
                              '${stamp(e.time)} · ${AiPill.size(e.promptBytes)} · ${result(e.result)}',
                              style: text.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            children: [
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(AppSpace.sm),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(
                                    cornerSizes(context).control,
                                  ),
                                ),
                                child: SelectableText(
                                  e.prompt,
                                  style: text.bodySmall?.copyWith(
                                    fontFamily: monoFont(context),
                                  ),
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('ai-log-close'),
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Close')),
        ),
      ],
    );
  }
}
