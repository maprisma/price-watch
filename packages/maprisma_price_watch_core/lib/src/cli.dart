/// `maprisma-price-watch-core`: the core from the command line, JSON on stdout.
///
/// ```text
///   watches list | show <id> | add [flags] | edit <id> [flags] | remove <id>
///   preview <url>
///   check <watch-id>
///   areas list | add --name N --countries DE,AT --currency EUR | edit <id> [same] | remove <id>
///   vendors list | add-list --name N [--mode prefer|only] | edit-list <id> [--name] [--mode]
///           | remove-list <id> | add <list-id> --name N --domain d [--domain d2] [--note T] [--link-only]
///           | edit <vendor-id> [same] | remove <vendor-id> | move <vendor-id> <position>
///   params list | add --name N [watch parameter flags] [--default] | edit <id> [...] | remove <id> | default <id>
///   run --due | --all | <watch-id> [--trigger timer|tray|cli] [--no-notify]
///   deliver                 (the notification queue: drops not shown yet)
///   status
///   background on | off | status
///   alerts list [--unread] [--watch <id>] | read [--watch <id>]
///   snooze <watch-id>… [--for 1d|6h|<minutes>|off]
///   pause-all on | off
///   shops list | show <domain> | note <domain> <text|''> | warn <domain> --source S [--url U]
///         [--kind fraud|problems] [--date yyyy-mm-dd] [--note T] | unwarn <warning-id> | refresh <domain>
///         | assign <unassigned-id> <domain> | delete <unassigned-id>
///   ask "<request>" [--area <id|name>] [--vendor-list <id>] [--json]   (Ask AI: discovery + page checks)
///   sessions list | show <id> | delete <id>
///   find-shops <watch-id> [--json] [--no-ai]   (shops' own search pages, + the helper's web search when allowed)
///   watch "<prompt>" [--country XX] [--json] [--no-ai]   (Quick watch: one prompt → a watch; an
///         address or an EAN is watched at once; a name or a wish is kept as a session)
///   watch --session <id> (--pick <n> | --yes) [--json]   (watch one product of that session)
///   vendors search-url <domain> [--detect | --set <template>|'']
///   shops-tested [--area ID] | refresh --area ID | schedule --area ID off|weekly|monthly
///       | use --area ID DOMAIN auto|off
///
/// Watch flags: --title, --url (repeatable), --gtin, --model, --variant, --condition,
/// --area <id>, --days N, --from yyyy-mm-dd, --to yyyy-mm-dd, --interval 1h|3h|6h|12h|1d|7d|<minutes>,
/// --max-delivery N|any, --payment <id> (repeatable), --unknown flag|exclude|accept, --sellers N,
/// --vendor-list <id>|none, --drop any|below:<amount>|percent:<N>, --notify on|off, --paused on|off,
/// --params <set-id> (start from a parameter set), --json '<object>'.
/// ```
///
/// Success: {"ok": true, ...}, exit 0. Failure: {"ok": false, "error": code, "message": …}, exit 1
/// (2 for a usage error).
library;

import 'dart:convert';
import 'dart:io';

import 'background.dart';
import 'fetcher.dart';
import 'i18n.dart';
import 'money.dart';
import 'models.dart';
import 'notify.dart';
import 'paths.dart';
import 'runner_lock.dart';
import 'quick_prompt.dart';
import 'quick_watch.dart';
import 'search.dart';
import 'search_service.dart';
import 'search_store.dart';
import 'service.dart';
import 'domains.dart';
import 'settings.dart';
import 'shop_finder.dart';
import 'shop_search.dart';
import 'shops.dart';
import 'status.dart';
import 'store.dart';
import 'trust.dart';

final class UsageError implements Exception {
  UsageError(this.message);
  final String message;
}

/// Flags: `--name value` (repeatable ones collected), `--flag` alone = 'on'.
final class Args {
  Args(List<String> argv) {
    for (var i = 0; i < argv.length; i++) {
      final a = argv[i];
      if (a.startsWith('--')) {
        final eq = a.indexOf('=');
        String key, value;
        if (eq > 0) {
          key = a.substring(2, eq);
          value = a.substring(eq + 1);
        } else {
          key = a.substring(2);
          final takesNone =
              const {
                'link-only',
                'default',
                'due',
                'all',
                'unread',
                'no-notify',
                'json',
                'detect',
                'no-ai',
                'yes',
              }.contains(key) &&
              !(key == 'json' &&
                  i + 1 < argv.length &&
                  argv[i + 1].startsWith('{'));
          if (!takesNone &&
              i + 1 < argv.length &&
              !argv[i + 1].startsWith('--')) {
            value = argv[++i];
          } else {
            value = 'on';
          }
        }
        (flags[key] ??= []).add(value);
      } else {
        words.add(a);
      }
    }
  }
  final words = <String>[];
  final flags = <String, List<String>>{};
  String? one(String k) => flags[k]?.last;
  List<String> all(String k) => flags[k] ?? const [];
  bool has(String k) => flags.containsKey(k);
}

int intArg(String? v, String name) {
  final n = int.tryParse(v ?? '');
  if (n == null) throw UsageError('$name must be a number');
  return n;
}

bool onOff(String v, String name) => switch (v) {
  'on' || 'true' || 'yes' => true,
  'off' || 'false' || 'no' => false,
  _ => throw UsageError('$name is on or off'),
};

/// "1h", "6h", "1d", "7d" or minutes.
int parseInterval(String v) {
  final m = RegExp(r'^(\d+)\s*([mhdw]?)$').firstMatch(v.trim().toLowerCase());
  if (m == null) throw UsageError('interval: 1h, 6h, 1d, … or minutes');
  final n = int.parse(m[1]!);
  return switch (m[2]) {
    'h' => n * 60,
    'd' => n * 1440,
    'w' => n * 10080,
    _ => n,
  };
}

/// The watch JSON keys the flags set ([currency]: the area's, for `--drop below:<amount>`).
Map<String, Object?> watchFlags(Args a, {required String currency}) {
  final j = <String, Object?>{};
  if (a.has('json')) {
    final v = jsonDecode(a.one('json')!);
    if (v is! Map) throw UsageError('--json takes an object');
    j.addAll(Map<String, Object?>.from(v));
  }
  if (a.has('title')) j['title'] = a.one('title');
  if (a.has('url')) j['seed_urls'] = a.all('url');
  for (final k in ['gtin', 'model', 'variant', 'condition']) {
    if (a.has(k)) j[k] = a.one(k);
  }
  if (a.has('area')) j['area_id'] = intArg(a.one('area'), '--area');
  if (a.has('days')) {
    j['period_days'] = intArg(a.one('days'), '--days');
    j['period_to'] = null;
  }
  if (a.has('from')) j['period_from'] = a.one('from');
  if (a.has('to')) j['period_to'] = a.one('to');
  if (a.has('interval'))
    j['interval_minutes'] = parseInterval(a.one('interval')!);
  if (a.has('max-delivery'))
    j['max_delivery_days'] = a.one('max-delivery') == 'any'
        ? null
        : intArg(a.one('max-delivery'), '--max-delivery');
  if (a.has('payment'))
    j['payment_methods'] = [
      for (final p in a.all('payment')) ...p.split(','),
    ].where((p) => p.isNotEmpty && p != 'any').toList();
  if (a.has('unknown')) j['unknown_handling'] = a.one('unknown');
  if (a.has('sellers'))
    j['seller_limit'] = intArg(a.one('sellers'), '--sellers');
  if (a.has('vendor-list'))
    j['vendor_list_id'] = a.one('vendor-list') == 'none'
        ? null
        : intArg(a.one('vendor-list'), '--vendor-list');
  if (a.has('drop')) j['drop_rule'] = parseDrop(a.one('drop')!, currency);
  if (a.has('notify')) j['notify'] = onOff(a.one('notify')!, '--notify');
  if (a.has('paused')) j['paused'] = onOff(a.one('paused')!, '--paused');
  return j;
}

Map<String, Object?> parseDrop(String v, String currency) {
  if (v == 'any') return const {'kind': 'any'};
  final below = RegExp(r'^below:(.+)$').firstMatch(v);
  if (below != null) {
    final minor = parseAmount(
      below[1],
      currencyExponent(currency),
      strict: false,
    );
    if (minor == null || minor <= 0) throw UsageError('--drop below:<amount>');
    return {'kind': 'below', 'value': minor};
  }
  final pct = RegExp(r'^percent:(\d+)$').firstMatch(v);
  if (pct != null) return {'kind': 'percent', 'value': int.parse(pct[1]!)};
  throw UsageError('--drop any | below:<amount> | percent:<N>');
}

Map<String, Object?> _watchOut(PriceStore store, Watch w) => {
  ...w.toJson(),
  'next_check': w.nextCheck(DateTime.now())?.toUtc().toIso8601String(),
  'period_used': w.periodUsed(DateTime.now()),
  'best': switch (store.bestPrice(w.id)) {
    null => null,
    final b => {
      'minor': b.minor,
      'currency': b.currency,
      'previous_minor': b.previousMinor,
    },
  },
};

/// Runs one command; returns the exit code. [out] gets one JSON document.
Future<int> runCli(
  List<String> argv, {
  PricePaths? paths,
  Fetcher? fetcher,
  IOSink? out,
  Notifier? notifier,
  BackgroundControl? background,
  DateTime Function()? clock,
  Map<String, String>? environment,
  Future<String> Function(String helperId, String prompt, bool web)?
  askOverride,
  Future<List<Map<String, dynamic>>> Function()? helperStates,
}) async {
  final sink = out ?? stdout;
  void write(Map<String, Object?> j) =>
      sink.writeln(const JsonEncoder.withIndent('  ').convert(j));
  final a = Args(argv);
  if (a.words.isEmpty || a.has('help')) {
    write({
      'ok': true,
      'usage':
          'watches|preview|check|run|status|background|alerts|snooze|pause-all|areas|vendors|params|shops|shops-tested|ask|sessions|find-shops|watch; see docs/architecture.md',
    });
    return a.words.isEmpty && !a.has('help') ? 2 : 0;
  }
  final where = paths ?? PricePaths.fromEnvironment();
  where.ensure();
  final store = PriceStore.open(where.database);
  try {
    final settingsStore = SettingsStore(where.settingsFile);
    final settings = settingsStore.read();
    configureLanguage(settings['language'] as String?);
    final f =
        fetcher ??
        Fetcher(
          cache: StoreFetchCache(store),
          gap: Duration(seconds: settings['politeness_seconds'] as int),
        );
    final trust = ShopTrust(
      store: store,
      fetcher: f,
      clock: clock,
      options: trustOptionsFrom(settingsStore, store),
    );
    final core = PriceWatchCore(
      store: store,
      fetcher: f,
      lockPath: where.runnerLock,
      clock: clock,
      trust: trust,
    );
    final env = environment ?? Platform.environment;
    final search = PriceSearch(
      store: store,
      core: core,
      trust: trust,
      home: env['HOME'] ?? where.home,
      environment: env,
      sharedSettingsFile: sharedAiFileFor(env),
      stateDir: where.state,
      debugLog: () => settingsStore.read()['ai_debug_log'] == true,
      askOverride: askOverride,
      statesOverride: helperStates,
      clock: clock,
    );
    core.finder = ShopFinder(
      store: store,
      core: core,
      ai: search.pagesFor,
      clock: clock,
    )..aiCancel = search.cancelPages;
    final ctx = _Context(
      where,
      settingsStore,
      notifier ?? Notifier(),
      background ?? BackgroundControl(),
      clock ?? DateTime.now,
      trust,
      search,
    );
    final result = await _command(a, store, core, ctx);
    if (result['__text'] is String) {
      sink.write(result['__text']);
      return result['__exit'] as int? ?? 0;
    }
    write({'ok': true, ...result});
    return 0;
  } on SearchUnavailable catch (e) {
    write({
      'ok': false,
      'error': e.settings ? 'ai_settings' : 'unavailable',
      'message': e.message,
    });
    return 1;
  } on UsageError catch (e) {
    write({'ok': false, 'error': 'usage', 'message': e.message});
    return 2;
  } on StoreError catch (e) {
    write({'ok': false, 'error': e.code, 'message': e.message});
    return 1;
  } on FormatException catch (e) {
    write({'ok': false, 'error': 'invalid', 'message': e.message});
    return 1;
  } on FetchError catch (e) {
    write({'ok': false, 'error': e.code, 'message': e.message});
    return 1;
  } finally {
    store.close();
  }
}

/// The notification queue under the runner lock, so two processes never show the same drop
/// twice; when a run holds the lock it delivers itself ('busy').
Future<String> _deliver(PriceStore store, _Context ctx) async {
  final lock = RunnerLock.tryAcquire(ctx.paths.runnerLock);
  if (lock == null) return 'busy';
  try {
    return await deliverPending(store, ctx.notifier, ctx.clock());
  } finally {
    lock.release();
  }
}

final class _Context {
  _Context(
    this.paths,
    this.settings,
    this.notifier,
    this.background,
    this.clock,
    this.trust,
    this.search,
  );
  final ShopTrust trust;
  final PriceSearch search;
  final PricePaths paths;
  final SettingsStore settings;
  final Notifier notifier;
  final BackgroundControl background;
  final DateTime Function() clock;
}

/// A shop named on the command line: its id, its key ("ebay.de|seller"), a host or a URL.
Shop _shopArg(PriceStore store, String arg) {
  final id = int.tryParse(arg);
  final shop = id != null
      ? store.shop(id)
      : (arg.contains('|')
            ? store.shopByKey(arg.toLowerCase())
            : store.shopByKey(
                registrableDomain(
                  Uri.tryParse(arg)?.host.isNotEmpty == true
                      ? Uri.parse(arg).host
                      : arg,
                ),
              ));
  if (shop == null) throw StoreError('not_found', 'shop $arg');
  return shop;
}

/// A shop with its level and where it appears; [full]: also the signals, reasons and links.
Map<String, Object?> _shopOut(
  PriceStore store,
  Shop shop,
  DateTime now, {
  bool full = false,
}) {
  final a = assessShop(store, shop.id, now: now)!;
  return {
    ...shop.toJson(),
    'level': a.level.code,
    'label': a.level.label,
    'summary': a.summary,
    'security_warning': a.security != null,
    'watches': [
      for (final (id, title) in store.watchesOfShop(shop.id))
        {'id': id, 'title': title},
    ],
    'warnings': [for (final w in a.warnings) w.toJson()],
    if (full) ...{
      'assessment': a.toJson(),
      'signals': [for (final s in store.signals(shop.id)) s.toJson()],
      'links': [for (final l in lookupLinks(shop.domain)) l.toJson()],
    },
  };
}

/// "1d", "6h", "90" (minutes) as a span for snooze.
Duration parseSpan(String v) => Duration(minutes: parseInterval(v));

Future<Map<String, Object?>> _command(
  Args a,
  PriceStore store,
  PriceWatchCore core,
  _Context ctx,
) async {
  final w = a.words;
  String sub() => w.length > 1 ? w[1] : 'list';
  int id(int at, String what) =>
      w.length > at ? intArg(w[at], what) : throw UsageError('missing $what');
  switch (w.first) {
    case 'watches':
      switch (sub()) {
        case 'list':
          return {
            'watches': [for (final x in store.watches()) _watchOut(store, x)],
          };
        case 'show':
          final watchId = id(2, 'watch id');
          final found = store.watch(watchId);
          if (found == null) throw StoreError('not_found', 'watch $watchId');
          return {
            'watch': _watchOut(store, found),
            'removed_pages': [
              for (final page in store.removedPages(watchId))
                {
                  ...page,
                  'at': (page['at'] as DateTime).toUtc().toIso8601String(),
                },
            ],
          };
        case 'add':
          final set = a.has('params')
              ? store.paramSet(intArg(a.one('params'), '--params'))
              : store.defaultParamSet();
          if (set == null) throw StoreError('not_found', 'parameter set');
          var base = set.applyTo(Watch(title: '', areaId: set.areaId));
          final area = store.area(
            a.has('area') ? intArg(a.one('area'), '--area') : base.areaId,
          );
          final watch = Watch.fromJson(
            watchFlags(a, currency: area?.currency ?? 'EUR'),
            base: base,
          );
          return {
            'watch': _watchOut(store, store.addWatch(watch, now: ctx.clock())),
          };
        case 'edit':
          final old = store.watch(id(2, 'watch id'));
          if (old == null) throw StoreError('not_found', 'watch');
          var base = old;
          if (a.has('params')) {
            final set = store.paramSet(intArg(a.one('params'), '--params'));
            if (set == null) throw StoreError('not_found', 'parameter set');
            base = set.applyTo(old);
          }
          final area = store.area(
            a.has('area') ? intArg(a.one('area'), '--area') : base.areaId,
          );
          return {
            'watch': _watchOut(
              store,
              store.updateWatch(
                Watch.fromJson(
                  watchFlags(a, currency: area?.currency ?? 'EUR'),
                  base: base,
                ),
              ),
            ),
          };
        case 'remove':
          store.removeWatch(id(2, 'watch id'));
          return {};
      }
    case 'preview':
      if (w.length < 2) throw UsageError('preview <url>');
      final p = await core.preview(w[1]);
      return {'preview': p.toJson()};
    case 'check':
      final r = await core.check(id(1, 'watch id'));
      if (r.status == 'not_found') throw StoreError('not_found', 'watch');
      if (r.status == 'busy')
        throw StoreError('busy', 'another check is running');
      return {'check': r.toJson()};
    case 'run':
      final trigger = a.one('trigger') ?? (a.has('due') ? 'timer' : 'cli');
      if (!const {'timer', 'tray', 'cli', 'manual'}.contains(trigger))
        throw UsageError('--trigger timer|tray|cli');
      RunSummary r;
      if (a.has('due')) {
        // Pause all: the timer does nothing (Check all now still works when asked)
        if (ctx.settings.read()['checks_paused'] == true) {
          // nothing is checked, but drops still waiting for their notification go out
          final notified = a.has('no-notify')
              ? 'none'
              : await _deliver(store, ctx);
          return {
            'run': {'status': 'paused', 'notification': notified},
          };
        }
        r = await core.runDue(trigger: trigger);
      } else if (a.has('all')) {
        r = await core.checkAll(trigger: trigger);
      } else {
        final watchId = id(1, 'watch id (or --due, --all)');
        if (store.watch(watchId) == null)
          throw StoreError('not_found', 'watch');
        r = await core.runWatches(
          () => [watchId],
          trigger: trigger,
          still: (_, _) => true,
        );
      }
      // the queue: this run's drops and any an earlier run couldn't deliver
      final notified = a.has('no-notify') ? 'none' : await _deliver(store, ctx);
      return {
        'run': {...r.toJson(), 'notification': notified},
      };
    case 'deliver':
      return {'notification': await _deliver(store, ctx)};
    case 'status':
      return {
        'status': statusOf(
          store,
          lockPath: ctx.paths.runnerLock,
          settings: ctx.settings.read(),
          now: ctx.clock(),
        ),
      };
    case 'background':
      switch (sub() == 'list' ? 'status' : sub()) {
        case 'status':
          return {
            'background': ctx.settings.read()['background_checks'] == true,
            'timer': (await ctx.background.status()).toJson(),
          };
        case 'on' || 'off':
          final on = sub() == 'on';
          final t = await ctx.background.set(on);
          if (t.error.isNotEmpty) throw StoreError('systemctl', t.error);
          if (!t.installed)
            throw StoreError(
              'not_installed',
              'the timer is not installed: run tools/install-local',
            );
          ctx.settings.set('background_checks', on);
          return {'background': on, 'timer': t.toJson()};
      }
    case 'alerts':
      final watchId = a.has('watch') ? intArg(a.one('watch'), '--watch') : null;
      switch (sub()) {
        case 'list':
          return {
            'alerts': [
              for (final e in store.alerts(
                watchId: watchId,
                unreadOnly: a.has('unread'),
              ))
                e.toJson(),
            ],
          };
        case 'read':
          return {'marked': store.markRead(watchId: watchId)};
      }
    case 'snooze':
      final ids = [for (final x in w.skip(1)) intArg(x, 'watch id')];
      if (ids.isEmpty) throw UsageError('snooze <watch-id>… [--for 1d|off]');
      for (final i in ids) {
        if (store.watch(i) == null) throw StoreError('not_found', 'watch $i');
      }
      final span = a.one('for') ?? '1d';
      final until = span == 'off' ? null : ctx.clock().add(parseSpan(span));
      store.setSnoozed(ids, until);
      return {'snoozed': ids, 'until': until?.toUtc().toIso8601String()};
    case 'pause-all':
      if (w.length < 2) throw UsageError('pause-all on|off');
      ctx.settings.set('checks_paused', onOff(w[1], 'pause-all'));
      return {'paused': ctx.settings.read()['checks_paused']};
    case 'shops':
      String arg() => w.length > 2
          ? w[2]
          : throw UsageError('missing shop (domain, key or id)');
      switch (sub()) {
        case 'list':
          return {
            'shops': [
              for (final x in store.shops()) _shopOut(store, x, ctx.clock()),
            ],
          };
        case 'show':
          return {
            'shop': _shopOut(
              store,
              _shopArg(store, arg()),
              ctx.clock(),
              full: true,
            ),
          };
        case 'note':
          // the text is required; an explicit '' clears the notes, a missing one is a mistake
          if (w.length < 4)
            throw UsageError("shops note <domain> <text> ('' clears)");
          final shop = _shopArg(store, arg());
          return {
            'shop': _shopOut(
              store,
              store.setShopNotes(shop.id, w.skip(3).join(' ')),
              ctx.clock(),
            ),
          };
        case 'warn':
          final shop = _shopArg(store, arg());
          final kind = switch (a.one('kind') ?? 'fraud') {
            'fraud' || 'fake-shop' || 'fakeshop' || 'warning' => 'fraud',
            'problems' || 'problem' || 'reports' => 'problems',
            _ => throw UsageError('--kind fraud|problems'),
          };
          final date = a.has('date')
              ? DateTime.tryParse(a.one('date')!)
              : ctx.clock();
          if (date == null) throw UsageError('--date yyyy-mm-dd');
          final warning = store.addWarning(
            ShopWarning(
              shopId: shop.id,
              source: a.one('source') ?? '',
              url: a.one('url') ?? '',
              date: date,
              kind: kind,
              note: a.one('note') ?? '',
              addedAt: ctx.clock(),
            ),
          );
          return {
            'warning': warning.toJson(),
            'shop': _shopOut(store, shop, ctx.clock()),
          };
        case 'assign':
          // an unassigned shop's notes and warnings (from before the shop list was corrected)
          final from = intArg(w.length > 2 ? w[2] : null, 'unassigned shop id');
          if (w.length < 4)
            throw UsageError('shops assign <unassigned-id> <domain|id>');
          return {
            'shop': _shopOut(
              store,
              store.assignShopEvidence(
                from,
                _shopArg(store, w[3]).id,
                now: ctx.clock(),
              ),
              ctx.clock(),
            ),
          };
        case 'delete':
          store.deleteUnassignedShop(id(2, 'unassigned shop id'));
          return {};
        case 'unwarn':
          store.removeWarning(id(2, 'warning id'));
          return {};
        case 'refresh':
          final shop = _shopArg(store, arg());
          await ctx.trust.refresh(shop, force: true);
          return {'shop': _shopOut(store, shop, ctx.clock(), full: true)};
      }
    case 'ask':
      final request = w.skip(1).join(' ').trim();
      if (request.isEmpty)
        throw UsageError(
          'ask "<request>" [--area <id|name>] [--vendor-list <id>] [--json]',
        );
      final areas = store.areas();
      Area? area;
      if (a.has('area')) {
        final v = a.one('area')!;
        area = areas
            .where(
              (x) => '${x.id}' == v || x.name.toLowerCase() == v.toLowerCase(),
            )
            .firstOrNull;
        if (area == null) throw StoreError('not_found', 'area $v');
      }
      area ??= store.area(store.defaultParamSet().areaId) ?? areas.first;
      int? listId;
      if (a.has('vendor-list')) {
        listId = intArg(a.one('vendor-list'), '--vendor-list');
        if (store.vendorList(listId) == null)
          throw StoreError('not_found', 'vendor list $listId');
      }
      var c = readRequest(
        request,
        area: area,
        areas: areas,
        vendorListId: listId,
      );
      // an area given on the command line wins over a country in the words
      if (a.has('area')) c = c.copyWith(area: area);
      final session = await ctx.search.search(request, c);
      if (a.has('json')) return {'session': session.toJson()};
      return {
        '__text': sessionText(session),
        '__exit': session.status == 'failed' ? 1 : 0,
      };
    case 'sessions':
      ctx.search.reconcile();
      switch (sub()) {
        case 'list':
          return {
            'sessions': [
              for (final x in store.searchSessions())
                {
                  'id': x.id,
                  'query': x.query,
                  'status': x.status,
                  'mode': x.mode,
                  'created_at': x.createdAt.toUtc().toIso8601String(),
                  'products': x.products,
                  'checked': x.checked,
                  'watching': x.watching,
                },
            ],
          };
        case 'show':
          final s = store.searchSession(id(2, 'session id'));
          if (s == null) throw StoreError('not_found', 'session');
          return {'session': s.toJson()};
        case 'delete':
          store.removeSession(id(2, 'session id'));
          return {};
      }
    case 'watch':
      final prompt = w.skip(1).join(' ').trim();
      const usage =
          'watch "<prompt>" [--country XX] [--json] [--no-ai] | watch --session <id> (--pick <n> | --yes) [--json]';
      if (prompt.isEmpty && !a.has('session')) throw UsageError(usage);
      final f = core.finder!;
      if (a.has('no-ai')) f.ai = null;
      final quick = QuickWatch(
        store: store,
        core: core,
        finder: f,
        search: a.has('no-ai') ? null : ctx.search,
        clock: ctx.clock,
      );
      // a name or a wish becomes a watch only by the user's own word on a result they saw:
      // `--session <id>` (what an earlier `watch` printed, never searched again) with --pick
      // <n> or --yes (its Ready product)
      QuickResult r;
      int? sessionId;
      if (a.has('session')) {
        sessionId = intArg(a.one('session'), '--session');
        r =
            quick.loadResult(sessionId) ??
            (throw StoreError('not_found', 'session $sessionId'));
        QuickCandidate? chosen;
        if (a.has('pick')) {
          final n = intArg(a.one('pick'), '--pick');
          if (n < 1 || n > r.candidates.length)
            throw UsageError('--pick 1…${r.candidates.length}');
          chosen = r.candidates[n - 1];
        } else if (a.has('yes') && r.view == 'ready') {
          chosen = r.candidates.firstOrNull;
        } else {
          throw UsageError(usage);
        }
        if (chosen != null && chosen.watchId == null) {
          r.createdWatchId = await quick.createWatch(
            r,
            chosen,
            include: {
              for (final p in chosen.possible)
                if (r.input.kind == QuickKind.url) p.url,
            },
          );
        }
      } else {
        final country = a.one('country')?.toUpperCase();
        if (country != null &&
            !quickCountries.containsKey(country) &&
            country != 'EU')
          throw UsageError('--country ${quickCountries.keys.join('|')}|EU');
        r = await quick.run(prompt, country: country);
        sessionId = r.candidates.isEmpty || r.createdWatchId != null
            ? null
            : quick.saveResult(r);
      }
      // the background search of a watch made from an address or an EAN finishes before we end
      for (final b in quick.background.values.toList()) {
        await b;
      }
      if (a.has('json')) {
        return {
          'quick': r.toJson(),
          'session': sessionId,
          if (r.createdWatchId != null)
            'watch': store.watch(r.createdWatchId!)?.toJson(),
        };
      }
      return {
        '__text': quickText(r, store, session: sessionId),
        '__exit': r.status == 'failed' ? 1 : 0,
      };
    case 'find-shops':
      final watchId = id(1, 'watch id');
      final f = core.finder!;
      if (a.has('no-ai')) f.ai = null;
      final r = await core.findShops(watchId, trigger: 'cli', thenCheck: false);
      if (r == null) throw StoreError('busy', 'another check is running');
      if (a.has('json')) return {'find': r.result.toJson()};
      return {'__text': findText(r.result, store.watch(watchId))};
    case 'shops-tested':
      final areaId = a.has('area') ? intArg(a.one('area'), '--area') : null;
      switch (sub()) {
        case 'list' || 'shops-tested':
          return {
            'shop_lists': [
              for (final area in store.areas())
                if (areaId == null || area.id == areaId) core.shopList(area.id),
            ],
          };
        case 'refresh':
          if (areaId == null)
            throw UsageError('shops-tested refresh --area ID');
          return {'refresh': await core.refreshShops(areaId)};
        case 'schedule':
          if (areaId == null || w.length < 3)
            throw UsageError(
              'shops-tested schedule --area ID off|weekly|monthly',
            );
          core.setShopSchedule(areaId, w[2]);
          return {'shop_list': core.shopList(areaId)};
        case 'use':
          if (areaId == null || w.length < 4)
            throw UsageError('shops-tested use --area ID DOMAIN auto|off');
          core.setShopUse(areaId, w[2], w[3]);
          return {'shop_list': core.shopList(areaId)};
      }
      throw UsageError('shops-tested [refresh|schedule|use]');
    case 'areas':
      List<String> countries() => [
        for (final c in (a.one('countries') ?? '').split(RegExp(r'[,\s]+')))
          if (c.isNotEmpty) c.toUpperCase(),
      ];
      switch (sub()) {
        case 'list':
          return {
            'areas': [for (final x in store.areas()) x.toJson()],
          };
        case 'add':
          return {
            'area': store
                .addArea(
                  Area(
                    name: a.one('name') ?? '',
                    countries: countries(),
                    currency: (a.one('currency') ?? '').toUpperCase(),
                  ),
                )
                .toJson(),
          };
        case 'edit':
          final old = store.area(id(2, 'area id'));
          if (old == null) throw StoreError('not_found', 'area');
          return {
            'area': store
                .updateArea(
                  old.copyWith(
                    name: a.one('name'),
                    countries: a.has('countries') ? countries() : null,
                    currency: a.one('currency')?.toUpperCase(),
                  ),
                )
                .toJson(),
          };
        case 'remove':
          store.removeArea(id(2, 'area id'));
          return {};
      }
    case 'vendors':
      switch (sub()) {
        case 'list':
          return {
            'vendor_lists': [for (final l in store.vendorLists()) l.toJson()],
          };
        case 'add-list':
          return {
            'vendor_list': store
                .addVendorList(
                  a.one('name') ?? '',
                  mode: a.one('mode') ?? 'prefer',
                )
                .toJson(),
          };
        case 'edit-list':
          return {
            'vendor_list': store
                .updateVendorList(
                  id(2, 'list id'),
                  name: a.one('name'),
                  mode: a.one('mode'),
                )
                .toJson(),
          };
        case 'remove-list':
          store.removeVendorList(id(2, 'list id'));
          return {};
        case 'add':
          return {
            'vendor': store
                .addVendor(
                  id(2, 'list id'),
                  Vendor(
                    name: a.one('name') ?? '',
                    domains: a.all('domain'),
                    note: a.one('note') ?? '',
                    linkOnly: a.has('link-only'),
                  ),
                )
                .toJson(),
          };
        case 'edit':
          final vid = id(2, 'vendor id');
          final old = store
              .vendorLists()
              .expand((l) => l.vendors)
              .where((v) => v.id == vid)
              .firstOrNull;
          if (old == null) throw StoreError('not_found', 'vendor');
          return {
            'vendor': store
                .updateVendor(
                  old.copyWith(
                    name: a.one('name'),
                    domains: a.has('domain') ? a.all('domain') : null,
                    note: a.one('note'),
                    linkOnly: a.has('link-only')
                        ? true
                        : (a.has('no-link-only') ? false : null),
                  ),
                )
                .toJson(),
          };
        case 'remove':
          store.removeVendor(id(2, 'vendor id'));
          return {};
        case 'move':
          store.moveVendor(id(2, 'vendor id'), id(3, 'position'));
          return {};
        case 'search-url':
          if (w.length < 3)
            throw UsageError(
              "vendors search-url <domain> [--detect | --set <template>|'']",
            );
          final domain = registrableDomain(
            Uri.tryParse(w[2])?.host.isNotEmpty == true
                ? Uri.parse(w[2]).host
                : w[2],
          );
          final vendors = store.vendorsForDomain(domain);
          Map<String, Object?> out(Map<String, Object?> extra) => {
            'domain': domain,
            ...extra,
            'vendors': [
              for (final v in store.vendorsForDomain(domain))
                {
                  'id': v.id,
                  'list_id': v.listId,
                  'name': v.name,
                  'search_url': v.searchUrl,
                  'search_source': v.searchSource,
                  'search_checked_at': v.searchCheckedAt
                      ?.toUtc()
                      .toIso8601String(),
                },
            ],
          };
          if (a.has('set') && a.has('detect'))
            throw UsageError('vendors search-url: --detect or --set, not both');
          if (a.has('set')) {
            // a missing value is no template ('' clears one explicitly)
            if (a.one('set') == 'on')
              throw UsageError(
                "vendors search-url <domain> --set <template>|''",
              );
            final t = a.one('set')!.trim();
            if (t.isNotEmpty && cleanSearchTemplate(t, domain: domain) == null)
              throw StoreError(
                'invalid',
                'not a search address for $domain (https, {q} once): $t',
              );
            if (vendors.isEmpty)
              throw StoreError('not_found', 'no vendor list has $domain');
            for (final v in vendors) {
              store.setVendorSearch(
                v.id,
                t,
                t.isEmpty ? '' : 'user',
                ctx.clock(),
              );
            }
            return {'search_url': out({})};
          }
          if (a.has('detect')) {
            final d = await core.finder!.detectTemplate(domain);
            for (final v in vendors) {
              if (d.template != null) {
                store.setVendorSearch(
                  v.id,
                  d.template!,
                  'detected',
                  ctx.clock(),
                );
              } else if (d.error.isEmpty) {
                store.setVendorSearch(v.id, '', 'none', ctx.clock());
              }
            }
            return {
              'search_url': out({
                'detected': d.template,
                'how': d.how,
                if (d.error.isNotEmpty) 'error': d.error,
                'stored': d.template != null || d.error.isEmpty
                    ? vendors.length
                    : 0,
              }),
            };
          }
          return {'search_url': out({})};
      }
    case 'params':
      switch (sub()) {
        case 'list':
          return {
            'param_sets': [for (final s in store.paramSets()) s.toJson()],
          };
        case 'add' || 'edit':
          final editing = sub() == 'edit';
          final old = editing
              ? store.paramSet(id(2, 'set id'))
              : store.defaultParamSet();
          if (old == null) throw StoreError('not_found', 'parameter set');
          final area = store.area(
            a.has('area') ? intArg(a.one('area'), '--area') : old.areaId,
          );
          final w = Watch.fromJson(
            watchFlags(a, currency: area?.currency ?? 'EUR'),
            base: old.applyTo(Watch(title: old.name, areaId: old.areaId)),
          );
          final set = ParamSet.fromWatch(
            w,
            id: editing ? old.id : 0,
            name: a.one('name') ?? (editing ? old.name : ''),
            isDefault: a.has('default') || (editing && old.isDefault),
          );
          return {
            'param_set':
                (editing ? store.updateParamSet(set) : store.addParamSet(set))
                    .toJson(),
          };
        case 'remove':
          store.removeParamSet(id(2, 'set id'));
          return {};
        case 'default':
          store.setDefaultParamSet(id(2, 'set id'));
          return {};
      }
  }
  throw UsageError('unknown command: ${w.join(' ')}');
}

/// What a Find shops run did, as lines of text (`find-shops` without --json).
String findText(ShopFindResult r, Watch? w) {
  final b = StringBuffer();
  b.writeln('Find shops for ${w?.title ?? 'watch ${r.watchId}'}: ${r.status}');
  b.writeln('Searched: ${r.queries.join(' | ')}');
  if (r.identity == 'title')
    b.writeln(
      'Only a title: pages are offered, never added (name a model or EAN/GTIN to have them added).',
    );
  b.writeln(
    'AI web search: ${r.aiUsed ? 'used (${r.aiPages} pages proposed)' : 'not used (${r.aiReason.isEmpty ? 'off' : r.aiReason})'}',
  );
  b.writeln('');
  for (final s in r.shops) {
    final why = switch (s.status) {
      'found' => 'found',
      'maybe' => 'only pages that are not confirmed',
      'no_match' => 'pages read, none is the product',
      'no_results' => 'no product links on the result page',
      'no_search_page' => 'no search page known',
      'robots' => 'the shop asks not to be searched automatically',
      'link_only' => 'link only (search in the browser)',
      'error' => 'could not be read (${s.error})',
      'not_reached' => 'not reached (time ran out)',
      'cancelled' => 'cancelled',
      _ => s.status,
    };
    b.writeln(
      '  ${s.name} (${s.domain}): $why${s.query.isEmpty ? '' : ' · searched "${s.query}"'}${s.links > 0 ? ' · ${s.links} links' : ''}',
    );
  }
  if (r.pages.isNotEmpty) b.writeln('');
  for (final p in r.pages) {
    final price = p.comparedMinor != null && p.comparedCurrency != null
        ? formatMoney(p.comparedMinor!, p.comparedCurrency!)
        : 'no price';
    b.writeln(
      '  ${p.confirmed ? (p.added ? '+ added' : '+ confirmed') : '? not confirmed (${p.reason})'}: ${p.shop} · $price · ${p.title}  ${p.url}',
    );
  }
  if (r.browserLinks.isNotEmpty) b.writeln('');
  for (final l in r.browserLinks) {
    b.writeln('  search in the browser: ${l.name}  ${l.url}');
  }
  b.writeln('');
  b.writeln('${r.added} pages added to the watch.');
  return b.toString();
}

/// A Quick watch's result as lines of text (`watch` without --json).
String quickText(QuickResult r, PriceStore store, {int? session}) {
  final b = StringBuffer();
  final i = r.input;
  b.writeln('Quick watch: ${i.prompt}');
  final what = switch (i.kind) {
    QuickKind.url => 'a product page (${i.url})',
    QuickKind.gtin => 'an EAN/GTIN (${i.gtin})',
    QuickKind.name =>
      'a product\'s name: ${i.rest}${i.model.isEmpty ? '' : ' (brand ${i.brand.isEmpty ? '?' : i.brand}, model ${i.model})'}',
    QuickKind.wish => 'a wish: ${i.rest}',
  };
  b.writeln('Read as: $what');
  final values = quickValues(r.draft);
  String chip(String f) {
    final v = values[f];
    final text = switch (f) {
      'area' =>
        '${r.area.name} (${r.area.countries.join(',')}, ${r.area.currency}${r.areaNew ? ', made with the watch' : ''})',
      'period' =>
        r.draft.periodTo != null
            ? 'until ${r.draft.toJson()['period_to']}'
            : '${r.draft.periodDays} days',
      'interval' => switch (r.draft.intervalMinutes) {
        60 => 'hourly',
        1440 => 'daily',
        10080 => 'weekly',
        final m when m % 60 == 0 => 'every ${m ~/ 60} h',
        final m => 'every $m min',
      },
      'delivery' => v == null ? 'any delivery time' : 'delivery ≤ $v days',
      'payment' =>
        (v as List).isEmpty ? 'any payment' : 'pay with ${v.join(', ')}',
      'drop' => switch (r.draft.dropRule.kind) {
        'below' =>
          'alert below ${formatMoney(r.draft.dropRule.value!, r.area.currency)}',
        'percent' => 'alert at ${r.draft.dropRule.value} % lower',
        _ => 'any drop',
      },
      'condition' => r.draft.condition,
      _ => '$v',
    };
    return r.made.contains(f) ? (r.differs(f) ? '[$text ×]' : '[$text]') : text;
  }

  final fields = [
    ...r.made,
    for (final f in quickFields)
      if (!r.made.contains(f) && f != 'condition') f,
  ];
  b.writeln(
    'Parameters: ${fields.map(chip).join(' · ')}   ([…] from the prompt, × goes back to the set’s value; the rest from "${r.set?.name ?? 'the default set'}")',
  );
  if (r.suggestedTarget != null)
    b.writeln(
      'Budget: under ${formatMoney(r.suggestedTarget!, r.area.currency)} (a search budget, no target; --pick with "Set target" in the window)',
    );
  final ai = switch (r.aiReason) {
    '' => 'used (web search)',
    'not_needed' => 'not needed',
    'off' => 'not used: web search is off (Maprisma Settings › AI)',
    'no_helper' =>
      'not used: no AI helper${r.aiMessage.isEmpty ? '' : ' (${r.aiMessage})'}',
    'no_web' => 'suggestions only (no web search)',
    'failed' => 'failed${r.aiMessage.isEmpty ? '' : ': ${r.aiMessage}'}',
    final x => x,
  };
  b.writeln('AI: $ai');
  if (r.find != null) {
    final f = r.find!;
    b.writeln(
      'Find shops: ${f.shops.length} shops (${f.shops.where((s) => s.status == 'found').length} found, ${f.shops.where((s) => s.status == 'robots').length} skipped by robots.txt, ${f.shops.where((s) => s.status == 'link_only').length} link only) · ${f.status}',
    );
  }
  if (r.status == 'failed') b.writeln('Failed: ${r.message}');
  if (r.message == 'no_rate_target')
    b.writeln(
      'The target price could not be converted to ${r.area.currency} (no exchange rate): no target set.',
    );
  final view = switch (r.view) {
    'ready' => 'Ready',
    'choices' => 'Choose one',
    'wish' => 'Products',
    'created' => 'Watching',
    _ => r.view,
  };
  var n = 0;
  for (final c in r.candidates) {
    n++;
    final best = c.bestFor(r.draft) ?? c.best;
    b.writeln('');
    b.writeln(
      '${r.candidates.length > 1 ? '$n. ' : ''}$view: ${c.title}${[c.model, c.variant, c.gtin].where((x) => x.isNotEmpty).isEmpty ? '' : ' [${[if (c.model.isNotEmpty) 'model ${c.model}', if (c.variant.isNotEmpty) 'variant ${c.variant}', if (c.gtin.isNotEmpty) 'GTIN ${c.gtin}'].join(', ')}]'}',
    );
    final cheapest = c.cheapest;
    b.writeln(
      best == null && cheapest != null
          ? '   checked: ${formatMoney(cheapest.offer.comparedMinor!, cheapest.offer.comparedCurrency!)} at ${cheapest.shopName}, but ${cheapest.offer.ships == false ? 'it does not deliver to this area' : 'out of stock'}'
          : best == null
          ? '   No verified price yet'
          : '   from ${formatMoney(best.offer.comparedMinor!, best.offer.comparedCurrency!)} delivered at ${best.shopName} · ${c.confirmed.length} ${c.confirmed.length == 1 ? 'shop' : 'shops'}${best.offer.shippingMinor == null ? ' (shipping unknown)' : ''}${c.bestFor(r.draft) == null ? ' (not within the parameters)' : ''}',
    );
    for (final p in c.confirmed) {
      final o = p.offer;
      b.writeln(
        '   + ${p.shopName}: ${formatMoney(o.comparedMinor!, o.comparedCurrency!)}${o.paymentMethods == null ? '' : ' · ${o.paymentMethods!.join(', ')}'}${o.deliveryMaxDays == null ? '' : ' · ${o.deliveryMaxDays} days'}  ${p.url}',
      );
    }
    if (c.possible.isNotEmpty)
      b.writeln('   Possible matches — check variant:');
    for (final p in c.possible) {
      final o = p.offer;
      b.writeln(
        '   ? ${p.shopName}: ${o.comparedMinor == null ? 'no price' : formatMoney(o.comparedMinor!, o.comparedCurrency!)} · ${o.title} (${p.reason})  ${p.url}',
      );
    }
    for (final t in c.searchTerms) {
      b.writeln('   search: $t  ${browserSearchUrl(t)}');
    }
    if (c.watchId != null) b.writeln('   watching (watch ${c.watchId})');
  }
  if (r.candidates.every((c) => c.best == null) && r.browserLinks.isNotEmpty) {
    b.writeln('');
    for (final l in r.browserLinks) {
      b.writeln('Search in the browser: ${l.name}  ${l.url}');
    }
  }
  b.writeln('');
  final id = r.createdWatchId;
  if (id != null) {
    final w = store.watch(id);
    b.writeln(
      'Watching ${w?.title ?? id} (watch $id) · ${(w?.seedUrls.length ?? 0) == 1 ? '1 shop' : '${w?.seedUrls.length ?? 0} shops'}${w?.lastCheckAt == null ? '' : ' · checked now'}. Undo: maprisma-price-watch-core watches remove $id',
    );
  } else if (r.status == 'ask') {
    b.writeln(
      'Several destinations: which one? Run it again with --country ${r.countryChoices.join(' or --country ')}.',
    );
  } else if (r.view == 'ready' && r.status == 'done' && session != null) {
    b.writeln(
      'Nothing was created. Watch it: maprisma-price-watch-core watch --session $session --yes',
    );
  } else if ((r.view == 'choices' || r.view == 'wish') &&
      r.candidates.isNotEmpty &&
      session != null) {
    b.writeln(
      'Nothing was created. Watch one: maprisma-price-watch-core watch --session $session --pick <n>',
    );
  }
  return b.toString();
}

/// A session as lines of text (`ask` without --json).
String sessionText(SearchSession s) {
  final b = StringBuffer();
  final c = s.constraints;
  b.writeln('Session ${s.id}: ${s.query}');
  b.writeln(
    'Reading: ${[if (c.category.isNotEmpty) c.category, if (c.hasBudget) budgetText(c), c.areaName, c.condition].join(' · ')}',
  );
  b.writeln(
    'Helper: ${s.helperName.isEmpty ? s.helper : s.helperName} (${s.mode == 'web' ? 'web search' : 'suggestions only, no web search'}) · ${s.status}${s.error.isEmpty ? '' : ': ${s.error}'}',
  );
  if (s.note.isNotEmpty) b.writeln(s.note);
  for (final p in s.sorted) {
    final best = p.best;
    b.writeln('');
    b.writeln(
      '* ${p.title}${p.model.isEmpty ? '' : ' [${[p.brand, p.model, p.variant].where((x) => x.isNotEmpty).join(' ')}]'}'
      '${best == null ? '' : ' · from ${formatMoney(best.comparedMinor!, best.comparedCurrency!)}'}${p.watchId == null ? '' : ' · watching (watch ${p.watchId})'}',
    );
    for (final t in p.searchTerms) {
      b.writeln('    search: $t  ${browserSearchUrl(t)}');
    }
    for (final o in p.offers) {
      final price = o.checked
          ? formatMoney(o.comparedMinor!, o.comparedCurrency!)
          : 'price not confirmed';
      final why = o.checked
          ? (o.shippingMinor == null
                ? 'shipping unknown'
                : (o.shippingMinor == 0 ? 'free shipping' : 'incl. shipping'))
          : [o.status, if (o.error.isNotEmpty) o.error].join(': ');
      b.writeln('    - ${o.displayShop}: $price ($why)  ${o.link}');
    }
  }
  return b.toString();
}
