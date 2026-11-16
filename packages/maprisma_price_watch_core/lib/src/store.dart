/// The SQLite store (`~/.local/state/maprisma-price-watch/watch.db`, system libsqlite3 through
/// FFI): schema migrations by `PRAGMA user_version`, WAL, a busy timeout so the window and a
/// background run (step 2) can share the file, and every multi-row write in one transaction.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'domains.dart';
import 'fetcher.dart' show FetchError, checkUrl;
import 'models.dart';
import 'permissions.dart';
import 'shop_search.dart' show cleanSearchTemplate;
import 'shops.dart';
import 'starter_shops.dart';

/// Each step brings the schema from version i to i + 1; never edit a released one.
const _migrations = <String>[
  // 1: everything of step 1; runs/alert_events are filled from step 2 on.
  '''
  CREATE TABLE areas (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    countries TEXT NOT NULL DEFAULT '[]',
    currency TEXT NOT NULL,
    builtin INTEGER NOT NULL DEFAULT 0,
    position INTEGER NOT NULL DEFAULT 0
  );
  CREATE TABLE vendor_lists (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    mode TEXT NOT NULL DEFAULT 'prefer' CHECK (mode IN ('prefer', 'only')),
    position INTEGER NOT NULL DEFAULT 0
  );
  CREATE TABLE vendors (
    id INTEGER PRIMARY KEY,
    list_id INTEGER NOT NULL REFERENCES vendor_lists(id) ON DELETE CASCADE,
    position INTEGER NOT NULL DEFAULT 0,
    name TEXT NOT NULL,
    domains TEXT NOT NULL DEFAULT '[]',
    note TEXT NOT NULL DEFAULT '',
    link_only INTEGER NOT NULL DEFAULT 0
  );
  CREATE INDEX vendors_list ON vendors(list_id, position);
  CREATE TABLE watches (
    id INTEGER PRIMARY KEY,
    title TEXT NOT NULL,
    gtin TEXT NOT NULL DEFAULT '',
    model TEXT NOT NULL DEFAULT '',
    variant TEXT NOT NULL DEFAULT '',
    condition TEXT NOT NULL DEFAULT 'new',
    seed_urls TEXT NOT NULL DEFAULT '[]',
    area_id INTEGER NOT NULL REFERENCES areas(id),
    period_from TEXT,
    period_to TEXT,
    period_days INTEGER NOT NULL DEFAULT 30,
    interval_minutes INTEGER NOT NULL DEFAULT 1440,
    max_delivery_days INTEGER,
    payment_methods TEXT NOT NULL DEFAULT '[]',
    unknown_handling TEXT NOT NULL DEFAULT 'flag',
    seller_limit INTEGER NOT NULL DEFAULT 10,
    vendor_list_id INTEGER REFERENCES vendor_lists(id) ON DELETE SET NULL,
    drop_rule TEXT NOT NULL DEFAULT '{"kind":"any"}',
    notify INTEGER NOT NULL DEFAULT 1,
    paused INTEGER NOT NULL DEFAULT 0,
    snoozed_until TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    last_check_at TEXT,
    last_check_status TEXT NOT NULL DEFAULT ''
  );
  CREATE TABLE offers (
    id INTEGER PRIMARY KEY,
    watch_id INTEGER NOT NULL REFERENCES watches(id) ON DELETE CASCADE,
    url TEXT NOT NULL,
    domain TEXT NOT NULL,
    shop_name TEXT NOT NULL DEFAULT '',
    title TEXT NOT NULL DEFAULT '',
    image TEXT NOT NULL DEFAULT '',
    price_minor INTEGER,
    currency TEXT,
    shipping_minor INTEGER,
    delivery_min_days INTEGER,
    delivery_max_days INTEGER,
    availability TEXT,
    payment_methods TEXT,
    seller TEXT NOT NULL DEFAULT '',
    gtin TEXT NOT NULL DEFAULT '',
    mpn TEXT NOT NULL DEFAULT '',
    sku TEXT NOT NULL DEFAULT '',
    brand TEXT NOT NULL DEFAULT '',
    aggregate INTEGER NOT NULL DEFAULT 0,
    compared_minor INTEGER,
    compared_currency TEXT,
    fx_date TEXT,
    last_checked_at TEXT,
    status TEXT NOT NULL DEFAULT 'pending',
    error TEXT NOT NULL DEFAULT '',
    link_only INTEGER NOT NULL DEFAULT 0,
    UNIQUE (watch_id, url)
  );
  CREATE TABLE runs (
    id INTEGER PRIMARY KEY,
    watch_id INTEGER REFERENCES watches(id) ON DELETE CASCADE,
    started_at TEXT NOT NULL,
    finished_at TEXT,
    status TEXT NOT NULL DEFAULT 'running',
    trigger TEXT NOT NULL DEFAULT 'manual',
    note TEXT NOT NULL DEFAULT ''
  );
  CREATE TABLE samples (
    id INTEGER PRIMARY KEY,
    offer_id INTEGER NOT NULL REFERENCES offers(id) ON DELETE CASCADE,
    watch_id INTEGER NOT NULL REFERENCES watches(id) ON DELETE CASCADE,
    run_id INTEGER REFERENCES runs(id) ON DELETE SET NULL,
    at TEXT NOT NULL,
    price_minor INTEGER NOT NULL,
    currency TEXT NOT NULL,
    shipping_minor INTEGER,
    compared_minor INTEGER,
    compared_currency TEXT,
    fx_rate REAL,
    fx_date TEXT,
    availability TEXT,
    eligible INTEGER NOT NULL DEFAULT 1
  );
  CREATE INDEX samples_watch ON samples(watch_id, at);
  CREATE INDEX samples_offer ON samples(offer_id, at);
  CREATE TABLE alert_events (
    id INTEGER PRIMARY KEY,
    watch_id INTEGER NOT NULL REFERENCES watches(id) ON DELETE CASCADE,
    run_id INTEGER REFERENCES runs(id) ON DELETE SET NULL,
    at TEXT NOT NULL,
    kind TEXT NOT NULL,
    old_minor INTEGER,
    new_minor INTEGER,
    currency TEXT,
    seen INTEGER NOT NULL DEFAULT 0
  );
  CREATE TABLE fx_rates (
    date TEXT NOT NULL,
    currency TEXT NOT NULL,
    rate REAL NOT NULL,
    PRIMARY KEY (date, currency)
  );
  CREATE TABLE http_cache (
    url TEXT PRIMARY KEY,
    etag TEXT,
    last_modified TEXT,
    content_type TEXT,
    final_url TEXT,
    body BLOB NOT NULL,
    fetched_at TEXT NOT NULL
  );
  CREATE TABLE robots (
    host TEXT PRIMARY KEY,
    fetched_at TEXT NOT NULL,
    status INTEGER NOT NULL,
    body TEXT NOT NULL DEFAULT ''
  );
  CREATE TABLE param_sets (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    is_default INTEGER NOT NULL DEFAULT 0,
    params TEXT NOT NULL DEFAULT '{}',
    position INTEGER NOT NULL DEFAULT 0
  );
  CREATE TABLE meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
  );
  ''',
  // 2: whether a shop delivers to the area, and where a product page led (Codex review).
  '''
  ALTER TABLE offers ADD COLUMN ships INTEGER;
  ALTER TABLE offers ADD COLUMN final_url TEXT NOT NULL DEFAULT '';
  ''',
  // 3 (step 2): runs grouped into batches (one per timer tick, Check all now or Check now),
  // samples that may raise an alert, and alert events with the shop that dropped.
  '''
  CREATE TABLE batches (
    id INTEGER PRIMARY KEY,
    started_at TEXT NOT NULL,
    finished_at TEXT,
    trigger TEXT NOT NULL DEFAULT 'manual',
    status TEXT NOT NULL DEFAULT 'running',
    watches INTEGER NOT NULL DEFAULT 0,
    drops INTEGER NOT NULL DEFAULT 0,
    errors INTEGER NOT NULL DEFAULT 0,
    blocked INTEGER NOT NULL DEFAULT 0,
    note TEXT NOT NULL DEFAULT ''
  );
  ALTER TABLE runs ADD COLUMN batch_id INTEGER REFERENCES batches(id) ON DELETE SET NULL;
  ALTER TABLE runs ADD COLUMN errors INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE runs ADD COLUMN blocked INTEGER NOT NULL DEFAULT 0;
  CREATE INDEX runs_batch ON runs(batch_id);
  CREATE INDEX runs_watch ON runs(watch_id, id);
  ALTER TABLE samples ADD COLUMN alertable INTEGER NOT NULL DEFAULT 0;
  -- step 1's samples stay not alertable: it counted flagged unknowns as eligible, so they can't
  -- be a baseline for alerts; the first check after the upgrade sets a fresh one
  CREATE INDEX samples_run ON samples(run_id);
  ALTER TABLE alert_events ADD COLUMN offer_id INTEGER REFERENCES offers(id) ON DELETE SET NULL;
  ALTER TABLE alert_events ADD COLUMN shop TEXT NOT NULL DEFAULT '';
  ALTER TABLE alert_events ADD COLUMN url TEXT NOT NULL DEFAULT '';
  ALTER TABLE alert_events ADD COLUMN rule TEXT NOT NULL DEFAULT '';
  ALTER TABLE alert_events ADD COLUMN batch_id INTEGER REFERENCES batches(id) ON DELETE SET NULL;
  ALTER TABLE alert_events ADD COLUMN muted INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE alert_events ADD COLUMN notified INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE alert_events ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE alert_events ADD COLUMN last_attempt_at TEXT;
  ALTER TABLE alert_events ADD COLUMN gave_up INTEGER NOT NULL DEFAULT 0;
  CREATE INDEX alert_events_watch ON alert_events(watch_id, seen);
  ''',
  // 4 (step 3): shops by registrable domain (a marketplace's sellers separately), what was found
  // about each (signals with source, date, expiry, confidence), warnings the user attached, and
  // the user's notes; offers and vendors link to their shop. Filled from the offers and vendors
  // there are (see _linkShops).
  '''
  CREATE TABLE shops (
    id INTEGER PRIMARY KEY,
    key TEXT NOT NULL UNIQUE,
    domain TEXT NOT NULL,
    seller TEXT NOT NULL DEFAULT '',
    name TEXT NOT NULL DEFAULT '',
    notes TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
  );
  CREATE INDEX shops_domain ON shops(domain);
  CREATE TABLE shop_signals (
    shop_id INTEGER NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    kind TEXT NOT NULL,
    state TEXT NOT NULL,
    detail TEXT NOT NULL DEFAULT '{}',
    source TEXT NOT NULL DEFAULT '',
    observed_at TEXT NOT NULL,
    expires_at TEXT NOT NULL,
    confidence TEXT NOT NULL DEFAULT 'medium',
    PRIMARY KEY (shop_id, kind)
  );
  CREATE TABLE shop_warnings (
    id INTEGER PRIMARY KEY,
    shop_id INTEGER NOT NULL REFERENCES shops(id) ON DELETE CASCADE,
    source TEXT NOT NULL,
    url TEXT NOT NULL DEFAULT '',
    date TEXT NOT NULL,
    kind TEXT NOT NULL CHECK (kind IN ('fraud', 'problems')),
    note TEXT NOT NULL DEFAULT '',
    added_at TEXT NOT NULL
  );
  CREATE INDEX shop_warnings_shop ON shop_warnings(shop_id);
  ALTER TABLE offers ADD COLUMN shop_id INTEGER REFERENCES shops(id) ON DELETE SET NULL;
  ALTER TABLE vendors ADD COLUMN shop_id INTEGER REFERENCES shops(id) ON DELETE SET NULL;
  CREATE INDEX offers_shop ON offers(shop_id);
  ''',
  // 5 (Codex review of step 3): the marketplace's own seller identity (a profile URL or seller
  // id, never a display name) on offers, and every shop key made again with the complete Public
  // Suffix List and the exact marketplace list (see _relinkShops).
  // Shops whose notes and warnings can't be given to one shop are kept apart (unassigned) for the
  // user to assign or delete. (Schema 5 was never installed when this was added in review round 2.)
  '''
  ALTER TABLE offers ADD COLUMN seller_id TEXT NOT NULL DEFAULT '';
  ALTER TABLE shops ADD COLUMN unassigned INTEGER NOT NULL DEFAULT 0;
  ''',
  // 6 (step 4): Ask AI's search sessions (the request, the app's reading of it, how products
  // were found), the products the helper proposed and the offers the app read on their pages.
  // A product a watch was defined from keeps the watch's id ("Watching"). A running session names
  // the process that runs it (pid + its start time): one whose process is gone is "interrupted".
  // (Changed during step 4's review; schema 6 was never installed before.)
  '''
  CREATE TABLE search_sessions (
    id INTEGER PRIMARY KEY,
    query TEXT NOT NULL,
    constraints TEXT NOT NULL DEFAULT '{}',
    mode TEXT NOT NULL DEFAULT 'web' CHECK (mode IN ('web', 'suggest')),
    status TEXT NOT NULL DEFAULT 'discovering',
    helper TEXT NOT NULL DEFAULT '',
    helper_name TEXT NOT NULL DEFAULT '',
    error TEXT NOT NULL DEFAULT '',
    note TEXT NOT NULL DEFAULT '',
    owner_pid INTEGER,
    owner_start TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    checked_at TEXT
  );
  CREATE TABLE search_products (
    id INTEGER PRIMARY KEY,
    session_id INTEGER NOT NULL REFERENCES search_sessions(id) ON DELETE CASCADE,
    position INTEGER NOT NULL DEFAULT 0,
    title TEXT NOT NULL,
    brand TEXT NOT NULL DEFAULT '',
    model TEXT NOT NULL DEFAULT '',
    variant TEXT NOT NULL DEFAULT '',
    gtin TEXT NOT NULL DEFAULT '',
    condition TEXT NOT NULL DEFAULT 'new',
    search_terms TEXT NOT NULL DEFAULT '[]',
    watch_id INTEGER REFERENCES watches(id) ON DELETE SET NULL
  );
  CREATE INDEX search_products_session ON search_products(session_id, position);
  CREATE TABLE search_offers (
    id INTEGER PRIMARY KEY,
    product_id INTEGER NOT NULL REFERENCES search_products(id) ON DELETE CASCADE,
    position INTEGER NOT NULL DEFAULT 0,
    source TEXT NOT NULL DEFAULT 'ai' CHECK (source IN ('ai', 'user')),
    url TEXT NOT NULL,
    named_shop TEXT NOT NULL DEFAULT '',
    final_url TEXT NOT NULL DEFAULT '',
    domain TEXT NOT NULL DEFAULT '',
    shop_name TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'pending',
    error TEXT NOT NULL DEFAULT '',
    identity TEXT NOT NULL DEFAULT '',
    page_title TEXT NOT NULL DEFAULT '',
    page_gtin TEXT NOT NULL DEFAULT '',
    page_mpn TEXT NOT NULL DEFAULT '',
    image TEXT NOT NULL DEFAULT '',
    price_minor INTEGER,
    currency TEXT,
    shipping_minor INTEGER,
    ships INTEGER,
    compared_minor INTEGER,
    compared_currency TEXT,
    fx_date TEXT,
    delivery_min_days INTEGER,
    delivery_max_days INTEGER,
    availability TEXT,
    payment_methods TEXT,
    seller TEXT NOT NULL DEFAULT '',
    seller_id TEXT NOT NULL DEFAULT '',
    aggregate INTEGER NOT NULL DEFAULT 0,
    checked_at TEXT,
    shop_id INTEGER REFERENCES shops(id) ON DELETE SET NULL,
    UNIQUE (product_id, url)
  );
  CREATE INDEX search_offers_product ON search_offers(product_id, position);
  CREATE INDEX search_offers_shop ON search_offers(shop_id);
  ''',
  // 7 (Find shops): a vendor's own search page (a URL template with {q}, where it came from and
  // when it was looked for) and the countries it serves; the starter shops' list kind; on a
  // watch how many pages Find shops added by itself and when; each shop search's result.
  '''
  ALTER TABLE vendors ADD COLUMN search_url TEXT NOT NULL DEFAULT '';
  ALTER TABLE vendors ADD COLUMN search_source TEXT NOT NULL DEFAULT '';
  ALTER TABLE vendors ADD COLUMN search_checked_at TEXT;
  ALTER TABLE vendors ADD COLUMN countries TEXT NOT NULL DEFAULT '[]';
  ALTER TABLE vendor_lists ADD COLUMN kind TEXT NOT NULL DEFAULT '';
  ALTER TABLE watches ADD COLUMN shops_found INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE watches ADD COLUMN shops_found_at TEXT;
  CREATE TABLE shop_searches (
    id INTEGER PRIMARY KEY,
    watch_id INTEGER NOT NULL REFERENCES watches(id) ON DELETE CASCADE,
    trigger TEXT NOT NULL DEFAULT 'manual',
    status TEXT NOT NULL DEFAULT 'running',
    started_at TEXT NOT NULL,
    finished_at TEXT,
    added INTEGER NOT NULL DEFAULT 0,
    result TEXT NOT NULL DEFAULT '{}'
  );
  CREATE INDEX shop_searches_watch ON shop_searches(watch_id, id);
  ''',
  // 8 (Quick watch): how a watch made from the one prompt came about (JSON: the prompt, its
  // kind, the parameter set's values it started from, the fields the prompt set, an area it
  // made) — the chips that go back to the set's value and Undo read it. '' for other watches.
  '''
  ALTER TABLE watches ADD COLUMN quick TEXT NOT NULL DEFAULT '';
  ''',
  // 9 (Codex review of Quick watch): what each sample was judged by (delivery, payment claims,
  // delivery to the area, an AggregateOffer), so a later change of the watch's parameters judges
  // that check again from its own evidence; areas made by a prompt (collected when no watch or
  // set uses them any more); a prompt's results kept for a while (CLI `watch --session <id> --pick`).
  '''
  ALTER TABLE samples ADD COLUMN evidence INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE samples ADD COLUMN delivery_max_days INTEGER;
  ALTER TABLE samples ADD COLUMN payment_methods TEXT;
  ALTER TABLE samples ADD COLUMN ships INTEGER;
  ALTER TABLE samples ADD COLUMN aggregate INTEGER NOT NULL DEFAULT 0;
  ALTER TABLE areas ADD COLUMN provisional INTEGER NOT NULL DEFAULT 0;
  CREATE TABLE quick_results (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    prompt TEXT NOT NULL,
    result TEXT NOT NULL,
    created_at TEXT NOT NULL
  );
  ''',
  // 10: page failures and permanent automatic-search exclusions for this watch.
  '''
  CREATE TABLE page_failures (
    watch_id INTEGER NOT NULL REFERENCES watches(id) ON DELETE CASCADE,
    url TEXT NOT NULL,
    count INTEGER NOT NULL,
    PRIMARY KEY (watch_id, url)
  );
  CREATE TABLE removed_pages (
    watch_id INTEGER NOT NULL REFERENCES watches(id) ON DELETE CASCADE,
    url TEXT NOT NULL,
    shop TEXT NOT NULL,
    why TEXT NOT NULL CHECK (why IN ('gone', 'other_product', 'failing', 'user')),
    at TEXT NOT NULL,
    PRIMARY KEY (watch_id, url)
  );
  ''',
  // 11: per-area shop-list controls and shared sample-search status.
  '''
  ALTER TABLE areas ADD COLUMN shop_schedule TEXT NOT NULL DEFAULT 'monthly' CHECK (shop_schedule IN ('off','weekly','monthly'));
  ALTER TABLE areas ADD COLUMN shops_refreshed_at TEXT;
  CREATE TABLE shop_status (
    domain TEXT PRIMARY KEY,
    status TEXT NOT NULL,
    reason TEXT,
    template TEXT,
    checked_at TEXT NOT NULL
  );
  CREATE TABLE area_shops (
    area_id INTEGER NOT NULL REFERENCES areas(id) ON DELETE CASCADE,
    domain TEXT NOT NULL,
    use TEXT NOT NULL DEFAULT 'auto' CHECK (use IN ('auto','off')),
    PRIMARY KEY (area_id,domain)
  );
  ''',
];

/// The newest schema this build knows.
int get schemaVersion => _migrations.length;

/// A store problem the CLI and the window can name: not_found, newer_schema, invalid.
/// A best price as a drop is judged: in the area's currency ([compared], at that check's rate)
/// and as the shop asked for it ([shopTotal] = item + known shipping, in [shopCurrency]).
final class AlertPrice {
  AlertPrice({
    required this.compared,
    required this.comparedCurrency,
    required this.offerId,
    required this.shopTotal,
    required this.shopCurrency,
  });
  final int compared, offerId, shopTotal;
  final String comparedCurrency, shopCurrency;
}

final class StoreError implements Exception {
  StoreError(this.code, [this.message = '']);
  final String code, message;
  @override
  String toString() =>
      'StoreError($code${message.isEmpty ? '' : ': $message'})';
}

final class PriceStore {
  PriceStore._(this.db);

  final Database db;

  /// Opens (or creates) the database at [path] and migrates it. The folder must be ours and is
  /// made 0700, the database ours and 0600 (also when they existed with other modes); a link
  /// or someone else's file is refused (StoreError not_private).
  static PriceStore open(String path) {
    final dir = Directory(p.dirname(path));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    try {
      ensurePrivateDir(dir.path);
      ensurePrivateFile(path);
      for (final side in ['$path-wal', '$path-shm']) {
        if (FileSystemEntity.typeSync(side, followLinks: false) !=
            FileSystemEntityType.notFound)
          ensurePrivateFile(side);
      }
    } on PrivacyError catch (e) {
      throw StoreError(
        e.code == 'chmod_failed' ? 'chmod_failed' : 'not_private',
        e.path,
      );
    }
    final db = sqlite3.open(path);
    return PriceStore._(db).._prepare(wal: true);
  }

  /// An in-memory store (tests).
  static PriceStore memory() =>
      PriceStore._(sqlite3.openInMemory()).._prepare(wal: false);

  /// An in-memory store at an older schema [version] (migration tests); [migrate] brings it up.
  static PriceStore memoryAt(int version) {
    final s = PriceStore._(sqlite3.openInMemory());
    s.db.execute('PRAGMA foreign_keys = ON');
    s.migrate(upTo: version);
    return s;
  }

  void _prepare({required bool wal}) {
    db.execute('PRAGMA busy_timeout = 5000');
    db.execute('PRAGMA foreign_keys = ON');
    // Switching to WAL and a lock upgrade between two first openers can answer SQLITE_BUSY at
    // once (no busy handler for a would-be deadlock): wait a little and try again.
    _retryBusy(() {
      if (wal) db.execute('PRAGMA journal_mode = WAL');
      migrate();
    });
  }

  static void _retryBusy(void Function() body) {
    for (var attempt = 0; ; attempt++) {
      try {
        return body();
      } on SqliteException catch (e) {
        if ((e.extendedResultCode & 0xff) != 5 || attempt >= 100) rethrow;
        sleep(const Duration(milliseconds: 50));
      }
    }
  }

  /// Brings the schema up to [schemaVersion], each step in its own transaction; refuses a
  /// database made by a newer build (it would not know its tables).
  void migrate({int? upTo}) {
    // The version is read inside the write lock (BEGIN IMMEDIATE): a window and a CLI opening a
    // new database at once must not both see version 0 and both run step 1.
    while (true) {
      final done = transaction(() {
        final v = db.userVersion;
        if (v > _migrations.length)
          throw StoreError(
            'newer_schema',
            'database version $v, this build knows ${_migrations.length}',
          );
        if (v == (upTo ?? _migrations.length)) return true;
        db.execute(_migrations[v]);
        if (v == 0) _seed();
        if (v == 2) _legacyTimesToUtc();
        if (v == 3) _linkShops();
        if (v == 4) _relinkShops();
        db.userVersion = v + 1;
        return false;
      });
      if (done) return;
    }
  }

  /// The moments step 1 stored, as columns.
  static const _momentColumns = {
    'watches': ['snoozed_until', 'created_at', 'updated_at', 'last_check_at'],
    'offers': ['last_checked_at'],
    'runs': ['started_at', 'finished_at'],
    'samples': ['at'],
    'alert_events': ['at'],
    'http_cache': ['fetched_at'],
    'robots': ['fetched_at'],
  };

  /// Step 1 stored local times without an offset. Migration 3 converts them once, in the time
  /// zone of this moment (the one they were most likely written in; an hour repeated by a DST
  /// change can't be told apart), and records that zone in meta `legacy_times_zone`. From then
  /// on every moment is UTC, so moving to another time zone never shifts a stored one.
  void _legacyTimesToUtc() {
    var converted = 0;
    for (final MapEntry(key: table, value: columns) in _momentColumns.entries) {
      for (final column in columns) {
        for (final r in db.select(
          'SELECT rowid AS id, $column AS v FROM $table WHERE $column IS NOT NULL',
        )) {
          final v = r['v'];
          final t = v is String ? DateTime.tryParse(v) : null;
          if (t == null || t.isUtc) continue;
          db.execute('UPDATE $table SET $column = ? WHERE rowid = ?', [
            stamp(t),
            r['id'],
          ]);
          converted++;
        }
      }
    }
    if (converted > 0) {
      final now = DateTime.now();
      final offset = now.timeZoneOffset;
      final sign = offset.isNegative ? '-' : '+';
      final hhmm =
          '${offset.inHours.abs().toString().padLeft(2, '0')}:${(offset.inMinutes.abs() % 60).toString().padLeft(2, '0')}';
      setMeta(
        'legacy_times_zone',
        '${now.timeZoneName} (UTC$sign$hhmm), $converted values',
      );
    }
  }

  /// Migration 4: a shop for every offer's and vendor's domain (a seller on a marketplace one
  /// of its own), and the links to them.
  void _linkShops() {
    for (final r in db.select(
      'SELECT id, domain, seller, shop_name FROM offers',
    )) {
      final (domain, seller) = shopIdentity(
        r['domain'] as String,
        r['seller'] as String,
      );
      if (domain.isEmpty) continue;
      final shop = ensureShop(
        domain,
        seller: seller,
        name: offerShopName(
          r['shop_name'] as String,
          r['domain'] as String,
          seller,
        ),
      );
      db.execute('UPDATE offers SET shop_id = ? WHERE id = ?', [
        shop.id,
        r['id'],
      ]);
    }
    for (final r in db.select('SELECT id, name, domains FROM vendors')) {
      final domains = _strings(r['domains']);
      if (domains.isEmpty) continue;
      final shop = ensureShop(
        registrableDomain(domains.first),
        name: r['name'] as String,
      );
      db.execute('UPDATE vendors SET shop_id = ? WHERE id = ?', [
        shop.id,
        r['id'],
      ]);
    }
  }

  /// Migration 5: every offer and vendor linked again by the complete Public Suffix List and the
  /// exact marketplace list (step 3's subset merged tenants of hosting suffixes; display names
  /// were taken for sellers). Existing offers have no seller identity yet, so they belong to the
  /// marketplace page. An old shop that now maps to exactly one shop hands over its notes and
  /// warnings; one that maps to none or to several keeps them (shown, without links) when it has
  /// any and goes otherwise. Signals are found again at the next check (identities changed).
  void _relinkShops() {
    final newKeys = <int, Set<String>>{};
    void link(int? old, Shop shop) {
      if (old != null) (newKeys[old] ??= {}).add(shop.key);
    }

    for (final r in db.select(
      'SELECT id, domain, seller, seller_id, shop_name, shop_id FROM offers',
    )) {
      final host = r['domain'] as String;
      final (domain, sellerId) = shopIdentity(host, r['seller_id'] as String);
      if (domain.isEmpty) continue;
      final name = sellerId.isNotEmpty
          ? r['seller'] as String
          : offerShopName(r['shop_name'] as String, host, '');
      final shop = ensureShop(domain, seller: sellerId, name: name);
      link(r['shop_id'] as int?, shop);
      db.execute('UPDATE offers SET shop_id = ? WHERE id = ?', [
        shop.id,
        r['id'],
      ]);
    }
    for (final r in db.select(
      'SELECT id, name, domains, shop_id FROM vendors',
    )) {
      final domains = _strings(r['domains']);
      if (domains.isEmpty) continue;
      final shop = ensureShop(
        registrableDomain(domains.first),
        name: r['name'] as String,
      );
      link(r['shop_id'] as int?, shop);
      db.execute('UPDATE vendors SET shop_id = ? WHERE id = ?', [
        shop.id,
        r['id'],
      ]);
    }
    db.execute('DELETE FROM shop_signals');
    final linked = {
      for (final r in db.select(
        'SELECT key FROM shops WHERE id IN (SELECT shop_id FROM offers UNION SELECT shop_id FROM vendors)',
      ))
        r['key'] as String,
    };
    for (final old in shops()) {
      // a shop something links to now stays as it is
      if (linked.contains(old.key)) continue;
      final warned =
          (db.select(
                'SELECT COUNT(*) AS n FROM shop_warnings WHERE shop_id = ?',
                [old.id],
              ).first['n']
              as int) >
          0;
      if (old.notes.isEmpty && !warned) {
        db.execute('DELETE FROM shops WHERE id = ?', [old.id]);
        continue;
      }
      // Evidence moves only where the old shop's own key, made again with the complete list, is
      // the new shop's key: which tenant (or seller) a merged shop's note or warning was about
      // can't be known from the links that are left (an offer may have gone since).
      final recomputed = old.isSeller ? null : registrableDomain(old.domain);
      final keys = newKeys[old.id] ?? const <String>{};
      // still a valid shop of its own, just without offers now (a public suffix itself, such as
      // "duckdns.org" that held its tenants, is none)
      if (recomputed == old.key && publicSuffix(old.key) != old.key) continue;
      if (recomputed != null && keys.length == 1 && keys.single == recomputed) {
        final target = shopByKey(recomputed)!;
        if (old.notes.isNotEmpty) {
          db.execute('UPDATE shops SET notes = ? WHERE id = ?', [
            target.notes.isEmpty ? old.notes : '${target.notes}\n${old.notes}',
            target.id,
          ]);
        }
        db.execute('UPDATE shop_warnings SET shop_id = ? WHERE shop_id = ?', [
          target.id,
          old.id,
        ]);
        db.execute('DELETE FROM shops WHERE id = ?', [old.id]);
        continue;
      }
      // kept apart for the user: assign to a shop or delete (its key freed for a real shop)
      db.execute(
        "UPDATE shops SET unassigned = 1, key = 'unassigned:' || id || ':' || key WHERE id = ?",
        [old.id],
      );
    }
  }

  /// The name an offer gives its shop (the seller on a marketplace), unless it is only its
  /// host or domain.
  static String offerShopName(String shopName, String host, String seller) {
    if (seller.isNotEmpty) return seller;
    // on a marketplace an offer's name is its seller's: never the marketplace's own name
    if (isMarketplace(registrableDomain(host))) return '';
    final n = shopName.trim();
    String bare(String h) =>
        h.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    if (n.isEmpty ||
        bare(n) == bare(host) ||
        bare(n) == registrableDomain(host))
      return '';
    return n;
  }

  void _seed() {
    for (var i = 0; i < defaultAreas.length; i++) {
      final a = defaultAreas[i];
      db.execute(
        'INSERT INTO areas (name, countries, currency, builtin, position) VALUES (?, ?, ?, 1, ?)',
        [a.name, jsonEncode(a.countries), a.currency, i],
      );
    }
    db.execute(
      'INSERT INTO param_sets (name, is_default, params, position) VALUES (?, 1, ?, 0)',
      ['Standard', jsonEncode(ParamSet.standard.toJson()['params'])],
    );
  }

  /// Runs [body] in one IMMEDIATE transaction (rolled back when it throws). Nested calls join
  /// the outer one.
  T transaction<T>(T Function() body) {
    if (!db.autocommit) return body();
    db.execute('BEGIN IMMEDIATE');
    try {
      final result = body();
      db.execute('COMMIT');
      return result;
    } on Object {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
  }

  void close() => db.dispose();

  // --- meta -------------------------------------------------------------------------------

  String? meta(String key) {
    final r = db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  void setMeta(String key, String value) => db.execute(
    'INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
    [key, value],
  );

  // --- areas ------------------------------------------------------------------------------

  List<Area> areas() => [
    for (final r in db.select('SELECT * FROM areas ORDER BY position, id'))
      _area(r),
  ];

  Area? area(int id) {
    final r = db.select('SELECT * FROM areas WHERE id = ?', [id]);
    return r.isEmpty ? null : _area(r.first);
  }

  static Area _area(Row r) => Area(
    id: r['id'] as int,
    name: r['name'] as String,
    countries: _strings(r['countries']),
    currency: r['currency'] as String,
    builtin: r['builtin'] == 1,
    position: r['position'] as int,
  );

  static void _checkArea(Area a) {
    if (a.name.trim().isEmpty)
      throw StoreError('invalid', 'an area needs a name');
    if (!RegExp(r'^[A-Z]{3}$').hasMatch(a.currency))
      throw StoreError('invalid', 'currency must be an ISO 4217 code');
    if (a.countries.isEmpty ||
        a.countries.any((c) => !RegExp(r'^[A-Z]{2}$').hasMatch(c))) {
      throw StoreError('invalid', 'countries must be ISO 3166 alpha-2 codes');
    }
  }

  /// [provisional]: made by a prompt (Quick watch); it goes again when no watch or parameter set
  /// uses it ([collectProvisionalAreas]), unless the user edits it.
  Area addArea(Area a, {bool provisional = false}) {
    _checkArea(a);
    final next =
        (db
                .select(
                  'SELECT COALESCE(MAX(position), -1) + 1 AS n FROM areas',
                )
                .first['n']
            as int);
    db.execute(
      'INSERT INTO areas (name, countries, currency, builtin, position, provisional) VALUES (?, ?, ?, 0, ?, ?)',
      [
        a.name.trim(),
        jsonEncode(a.countries),
        a.currency,
        next,
        provisional ? 1 : 0,
      ],
    );
    return area(db.lastInsertRowId)!;
  }

  bool areaProvisional(int id) =>
      db.select('SELECT provisional FROM areas WHERE id = ?', [
        id,
      ]).firstOrNull?['provisional'] ==
      1;

  /// Areas a prompt made that no watch and no parameter set uses any more: removed.
  int collectProvisionalAreas() {
    final used = {
      for (final r in db.select('SELECT DISTINCT area_id FROM watches'))
        r['area_id'] as int,
      for (final set in paramSets()) set.areaId,
    };
    var gone = 0;
    for (final r in db.select('SELECT id FROM areas WHERE provisional = 1')) {
      final id = r['id'] as int;
      if (used.contains(id) ||
          (db.select('SELECT COUNT(*) AS n FROM areas').first['n'] as int) <= 1)
        continue;
      db.execute('DELETE FROM areas WHERE id = ?', [id]);
      gone++;
    }
    return gone;
  }

  Area updateArea(Area a) {
    _checkArea(a);
    // edited by the user: it is theirs now
    db.execute(
      'UPDATE areas SET name = ?, countries = ?, currency = ?, provisional = 0 WHERE id = ?',
      [a.name.trim(), jsonEncode(a.countries), a.currency, a.id],
    );
    if (db.updatedRows == 0) throw StoreError('not_found', 'area ${a.id}');
    return area(a.id)!;
  }

  /// Removes an area no watch uses (in_use otherwise); at least one stays.
  void removeArea(int id) {
    transaction(() {
      if (area(id) == null) throw StoreError('not_found', 'area $id');
      if ((db.select('SELECT COUNT(*) AS n FROM watches WHERE area_id = ?', [
                id,
              ]).first['n']
              as int) >
          0)
        throw StoreError('in_use', 'watches use this area');
      if ((db.select('SELECT COUNT(*) AS n FROM areas').first['n'] as int) <= 1)
        throw StoreError('in_use', 'the last area stays');
      db.execute('DELETE FROM areas WHERE id = ?', [id]);
    });
  }

  // --- vendor lists -----------------------------------------------------------------------

  List<VendorList> vendorLists() {
    final vendors = <int, List<Vendor>>{};
    for (final r in db.select('SELECT * FROM vendors ORDER BY position, id')) {
      final v = _vendor(r);
      (vendors[v.listId] ??= []).add(v);
    }
    return [
      for (final r in db.select(
        'SELECT * FROM vendor_lists ORDER BY position, id',
      ))
        VendorList(
          id: r['id'] as int,
          name: r['name'] as String,
          mode: r['mode'] as String,
          position: r['position'] as int,
          vendors: vendors[r['id']] ?? const [],
          kind: r['kind'] as String? ?? '',
        ),
    ];
  }

  VendorList? vendorList(int id) {
    for (final l in vendorLists()) {
      if (l.id == id) return l;
    }
    return null;
  }

  static Vendor _vendor(Row r) => Vendor(
    id: r['id'] as int,
    listId: r['list_id'] as int,
    name: r['name'] as String,
    domains: _strings(r['domains']),
    note: r['note'] as String,
    linkOnly: r['link_only'] == 1,
    position: r['position'] as int,
    searchUrl: r['search_url'] as String? ?? '',
    searchSource: r['search_source'] as String? ?? '',
    searchCheckedAt: _date(r['search_checked_at']),
    countries: _strings(r['countries']),
  );

  VendorList addVendorList(
    String name, {
    String mode = 'prefer',
    String kind = '',
  }) {
    if (name.trim().isEmpty) throw StoreError('invalid', 'a list needs a name');
    if (mode != 'prefer' && mode != 'only')
      throw StoreError('invalid', 'mode is prefer or only');
    final next =
        db
                .select(
                  'SELECT COALESCE(MAX(position), -1) + 1 AS n FROM vendor_lists',
                )
                .first['n']
            as int;
    db.execute(
      'INSERT INTO vendor_lists (name, mode, position, kind) VALUES (?, ?, ?, ?)',
      [name.trim(), mode, next, kind],
    );
    return vendorList(db.lastInsertRowId)!;
  }

  VendorList updateVendorList(int id, {String? name, String? mode}) {
    if (name != null && name.trim().isEmpty)
      throw StoreError('invalid', 'a list needs a name');
    if (mode != null && mode != 'prefer' && mode != 'only')
      throw StoreError('invalid', 'mode is prefer or only');
    final old = vendorList(id);
    if (old == null) throw StoreError('not_found', 'vendor list $id');
    db.execute('UPDATE vendor_lists SET name = ?, mode = ? WHERE id = ?', [
      name?.trim() ?? old.name,
      mode ?? old.mode,
      id,
    ]);
    return vendorList(id)!;
  }

  /// Removes a list and its vendors; watches that named it keep going without one.
  void removeVendorList(int id) {
    db.execute('DELETE FROM vendor_lists WHERE id = ?', [id]);
    if (db.updatedRows == 0) throw StoreError('not_found', 'vendor list $id');
  }

  static List<String> cleanDomains(List<String> domains) {
    final out = <String>[];
    for (var d in domains) {
      d = d.trim().toLowerCase();
      d = d
          .replaceFirst(RegExp(r'^[a-z]+://'), '')
          .split('/')
          .first
          .replaceFirst(RegExp(r'^www\.'), '');
      if (d.isEmpty) continue;
      if (!RegExp(
        r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$',
      ).hasMatch(d))
        throw StoreError('invalid', 'not a domain: $d');
      if (!out.contains(d)) out.add(d);
    }
    return out;
  }

  /// A vendor's search template and countries as given: the template must be one
  /// ([cleanSearchTemplate]: https on the vendor's domain with `{q}` once), the countries ISO codes.
  static (String, List<String>) _checkSearch(Vendor v, List<String> domains) {
    final t = v.searchUrl.trim();
    if (t.isNotEmpty && cleanSearchTemplate(t, domain: domains.first) == null)
      throw StoreError('invalid', 'not a search address: $t');
    final countries = [
      for (final c in v.countries) c.trim().toUpperCase(),
    ].where((c) => c.isNotEmpty).toSet().toList();
    if (countries.any((c) => !RegExp(r'^[A-Z]{2}$').hasMatch(c)))
      throw StoreError('invalid', 'countries must be ISO 3166 alpha-2 codes');
    return (t, countries);
  }

  Vendor addVendor(int listId, Vendor v) {
    if (v.name.trim().isEmpty)
      throw StoreError('invalid', 'a vendor needs a name');
    final domains = cleanDomains(v.domains);
    if (domains.isEmpty) throw StoreError('invalid', 'a vendor needs a domain');
    final (template, countries) = _checkSearch(v, domains);
    final source = template.isEmpty
        ? (v.searchSource == 'none' ? 'none' : '')
        : (v.searchSource.isEmpty ? 'user' : v.searchSource);
    return transaction(() {
      if (vendorList(listId) == null)
        throw StoreError('not_found', 'vendor list $listId');
      final next =
          db.select(
                'SELECT COALESCE(MAX(position), -1) + 1 AS n FROM vendors WHERE list_id = ?',
                [listId],
              ).first['n']
              as int;
      final shop = ensureShop(
        registrableDomain(domains.first),
        name: v.name.trim(),
      );
      db.execute(
        'INSERT INTO vendors (list_id, position, name, domains, note, link_only, shop_id, search_url, search_source, search_checked_at, countries) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        [
          listId,
          next,
          v.name.trim(),
          jsonEncode(domains),
          v.note.trim(),
          v.linkOnly ? 1 : 0,
          shop.id,
          template,
          source,
          v.searchCheckedAt == null ? null : stamp(v.searchCheckedAt!),
          jsonEncode(countries),
        ],
      );
      return _vendor(
        db.select('SELECT * FROM vendors WHERE id = ?', [
          db.lastInsertRowId,
        ]).first,
      );
    });
  }

  Vendor updateVendor(Vendor v) {
    if (v.name.trim().isEmpty)
      throw StoreError('invalid', 'a vendor needs a name');
    final domains = cleanDomains(v.domains);
    if (domains.isEmpty) throw StoreError('invalid', 'a vendor needs a domain');
    final (template, countries) = _checkSearch(v, domains);
    return transaction(() {
      final old = db.select(
        'SELECT search_url, search_source FROM vendors WHERE id = ?',
        [v.id],
      );
      if (old.isEmpty) throw StoreError('not_found', 'vendor ${v.id}');
      // a template the user typed is theirs; one unchanged keeps where it came from
      final same = old.first['search_url'] == template;
      final source = same
          ? old.first['search_source'] as String
          : (template.isEmpty ? '' : 'user');
      final shop = ensureShop(
        registrableDomain(domains.first),
        name: v.name.trim(),
      );
      db.execute(
        'UPDATE vendors SET name = ?, domains = ?, note = ?, link_only = ?, shop_id = ?, search_url = ?, search_source = ?, countries = ? WHERE id = ?',
        [
          v.name.trim(),
          jsonEncode(domains),
          v.note.trim(),
          v.linkOnly ? 1 : 0,
          shop.id,
          template,
          source,
          jsonEncode(countries),
          v.id,
        ],
      );
      if (db.updatedRows == 0) throw StoreError('not_found', 'vendor ${v.id}');
      return _vendor(
        db.select('SELECT * FROM vendors WHERE id = ?', [v.id]).first,
      );
    });
  }

  /// Records what looking for a vendor's search page found: [template] ('' with source 'none':
  /// not found) at [at]. A template the user set is never replaced by a detected one.
  void setVendorSearch(int id, String template, String source, DateTime at) {
    db.execute(
      "UPDATE vendors SET search_url = ?, search_source = ?, search_checked_at = ? WHERE id = ? AND NOT (search_source = 'user' AND search_url != '' AND ? != 'user')",
      [template, source, stamp(at), id, source],
    );
  }

  /// Every vendor of every list with one of [domain]'s hosts (by registrable domain).
  List<Vendor> vendorsForDomain(String domain) {
    final d = registrableDomain(domain);
    return [
      for (final l in vendorLists())
        for (final v in l.vendors)
          if (v.domains.any((x) => registrableDomain(x) == d)) v,
    ];
  }

  /// The starter shops' list ([starterShops], built in): made the first time Find shops needs it
  /// (meta `starter_shops` then holds its version), never again once the user deleted it.
  /// [restore]: make it again (Vendor lists › Restore the starter shops).
  VendorList? starterList({bool restore = false}) {
    final existing = vendorLists().where((l) => l.starter).firstOrNull;
    if (existing != null) return existing;
    if (!restore && meta('starter_shops') != null) return null;
    return transaction(() {
      final l = addVendorList('Starter shops', kind: 'starter');
      for (final s in starterShops()) {
        addVendor(l.id, s);
      }
      setMeta('starter_shops', '${starterShopsVersion()}');
      return vendorList(l.id);
    });
  }

  void removeVendor(int id) {
    db.execute('DELETE FROM vendors WHERE id = ?', [id]);
    if (db.updatedRows == 0) throw StoreError('not_found', 'vendor $id');
  }

  /// Puts vendor [id] at [position] (0 = first) in its list; the others keep their order.
  void moveVendor(int id, int position) {
    transaction(() {
      final r = db.select('SELECT list_id FROM vendors WHERE id = ?', [id]);
      if (r.isEmpty) throw StoreError('not_found', 'vendor $id');
      final listId = r.first['list_id'] as int;
      final ids = [
        for (final row in db.select(
          'SELECT id FROM vendors WHERE list_id = ? ORDER BY position, id',
          [listId],
        ))
          row['id'] as int,
      ]..remove(id);
      ids.insert(position.clamp(0, ids.length), id);
      for (var i = 0; i < ids.length; i++) {
        db.execute('UPDATE vendors SET position = ? WHERE id = ?', [i, ids[i]]);
      }
    });
  }

  // --- parameter sets (named defaults for new watches) -------------------------------------

  List<ParamSet> paramSets() => [
    for (final r in db.select('SELECT * FROM param_sets ORDER BY position, id'))
      ParamSet.fromParams(
        id: r['id'] as int,
        name: r['name'] as String,
        isDefault: r['is_default'] == 1,
        params: _json(r['params']),
        position: r['position'] as int,
      ),
  ];

  ParamSet? paramSet(int id) {
    for (final s in paramSets()) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// The set new watches start from (the first one when none is marked).
  ParamSet defaultParamSet() {
    final all = paramSets();
    if (all.isEmpty) return ParamSet.standard;
    return all.firstWhere((s) => s.isDefault, orElse: () => all.first);
  }

  void _checkParamSet(ParamSet s) {
    if (s.name.trim().isEmpty)
      throw StoreError('invalid', 'a set needs a name');
    if (area(s.areaId) == null)
      throw StoreError('invalid', 'no area ${s.areaId}');
    if (s.vendorListId != null && vendorList(s.vendorListId!) == null)
      throw StoreError('invalid', 'no vendor list ${s.vendorListId}');
  }

  ParamSet addParamSet(ParamSet s) {
    _checkParamSet(s);
    return transaction(() {
      final next =
          db
                  .select(
                    'SELECT COALESCE(MAX(position), -1) + 1 AS n FROM param_sets',
                  )
                  .first['n']
              as int;
      if (s.isDefault) db.execute('UPDATE param_sets SET is_default = 0');
      db.execute(
        'INSERT INTO param_sets (name, is_default, params, position) VALUES (?, ?, ?, ?)',
        [
          s.name.trim(),
          s.isDefault ? 1 : 0,
          jsonEncode(s.toJson()['params']),
          next,
        ],
      );
      return paramSet(db.lastInsertRowId)!;
    });
  }

  ParamSet updateParamSet(ParamSet s) {
    _checkParamSet(s);
    return transaction(() {
      if (s.isDefault)
        db.execute('UPDATE param_sets SET is_default = 0 WHERE id != ?', [
          s.id,
        ]);
      db.execute(
        'UPDATE param_sets SET name = ?, is_default = ?, params = ? WHERE id = ?',
        [
          s.name.trim(),
          s.isDefault ? 1 : 0,
          jsonEncode(s.toJson()['params']),
          s.id,
        ],
      );
      if (db.updatedRows == 0)
        throw StoreError('not_found', 'parameter set ${s.id}');
      return paramSet(s.id)!;
    });
  }

  void setDefaultParamSet(int id) => transaction(() {
    if (paramSet(id) == null)
      throw StoreError('not_found', 'parameter set $id');
    db.execute('UPDATE param_sets SET is_default = (id = ?)', [id]);
  });

  /// Removes a set; the last one stays, and when the default goes the first left becomes it.
  void removeParamSet(int id) => transaction(() {
    if (paramSet(id) == null)
      throw StoreError('not_found', 'parameter set $id');
    if (paramSets().length <= 1)
      throw StoreError('in_use', 'the last set stays');
    db.execute('DELETE FROM param_sets WHERE id = ?', [id]);
    if (!paramSets().any((s) => s.isDefault))
      db.execute(
        'UPDATE param_sets SET is_default = 1 WHERE id = (SELECT id FROM param_sets ORDER BY position, id LIMIT 1)',
      );
  });

  // --- watches ----------------------------------------------------------------------------

  List<Watch> watches() => [
    for (final r in db.select('SELECT * FROM watches ORDER BY id')) _watch(r),
  ];

  Watch? watch(int id) {
    final r = db.select('SELECT * FROM watches WHERE id = ?', [id]);
    return r.isEmpty ? null : _watch(r.first);
  }

  static Watch _watch(Row r) => Watch(
    id: r['id'] as int,
    title: r['title'] as String,
    gtin: r['gtin'] as String,
    model: r['model'] as String,
    variant: r['variant'] as String,
    condition: r['condition'] as String,
    seedUrls: _strings(r['seed_urls']),
    areaId: r['area_id'] as int,
    periodFrom: _date(r['period_from']),
    periodTo: _date(r['period_to']),
    periodDays: r['period_days'] as int,
    intervalMinutes: r['interval_minutes'] as int,
    maxDeliveryDays: r['max_delivery_days'] as int?,
    paymentMethods: _strings(r['payment_methods']),
    unknownHandling: r['unknown_handling'] as String,
    sellerLimit: r['seller_limit'] as int,
    vendorListId: r['vendor_list_id'] as int?,
    dropRule: DropRule.fromJson(_json(r['drop_rule'])),
    notify: r['notify'] == 1,
    paused: r['paused'] == 1,
    snoozedUntil: _date(r['snoozed_until']),
    createdAt: _date(r['created_at']) ?? DateTime.now(),
    updatedAt: _date(r['updated_at']) ?? DateTime.now(),
    lastCheckAt: _date(r['last_check_at']),
    lastCheckStatus: r['last_check_status'] as String,
    shopsFound: r['shops_found'] as int? ?? 0,
    shopsFoundAt: _date(r['shops_found_at']),
  );

  void _checkWatch(Watch w) {
    if (w.title.trim().isEmpty)
      throw StoreError('invalid', 'a watch needs a title');
    if (area(w.areaId) == null)
      throw StoreError('invalid', 'no area ${w.areaId}');
    if (w.vendorListId != null && vendorList(w.vendorListId!) == null)
      throw StoreError('invalid', 'no vendor list ${w.vendorListId}');
    if (w.periodTo != null && w.periodTo!.isBefore(w.periodStart))
      throw StoreError('invalid', 'the period ends before it starts');
    for (final u in w.seedUrls) {
      try {
        checkUrl(u);
      } on FetchError {
        throw StoreError('invalid', 'not an https URL: $u');
      }
    }
  }

  List<Object?> _watchValues(Watch w) => [
    w.title.trim(),
    w.gtin,
    w.model,
    w.variant,
    w.condition,
    jsonEncode(w.seedUrls),
    w.areaId,
    w.toJson()['period_from'],
    w.toJson()['period_to'],
    w.periodDays,
    w.intervalMinutes,
    w.maxDeliveryDays,
    jsonEncode(w.paymentMethods),
    w.unknownHandling,
    w.sellerLimit,
    w.vendorListId,
    jsonEncode(w.dropRule.toJson()),
    w.notify ? 1 : 0,
    w.paused ? 1 : 0,
    w.snoozedUntil == null ? null : stamp(w.snoozedUntil!),
  ];

  static const _watchColumns =
      'title, gtin, model, variant, condition, seed_urls, area_id, period_from, period_to, period_days, '
      'interval_minutes, max_delivery_days, payment_methods, unknown_handling, seller_limit, vendor_list_id, drop_rule, '
      'notify, paused, snoozed_until';

  /// A new watch. Its id is never one a deleted watch had (meta `watch_id_high`): work still
  /// running for a deleted watch (a check, Find shops, Undo's) can never write into a new one.
  Watch addWatch(Watch w, {DateTime? now}) {
    _checkWatch(w);
    final at = stamp(now ?? DateTime.now());
    return transaction(() {
      final high = int.tryParse(meta('watch_id_high') ?? '') ?? 0;
      final max =
          db.select('SELECT COALESCE(MAX(id), 0) AS m FROM watches').first['m']
              as int;
      final id = (high > max ? high : max) + 1;
      db.execute(
        'INSERT INTO watches (id, $_watchColumns, created_at, updated_at) VALUES (${List.filled(23, '?').join(', ')})',
        [id, ..._watchValues(w), at, at],
      );
      setMeta('watch_id_high', '$id');
      return watch(id)!;
    });
  }

  Watch updateWatch(Watch w, {DateTime? now}) => transaction(() {
    _checkWatch(w);
    final before = watch(w.id);
    final sets = _watchColumns.split(', ').map((c) => '$c = ?').join(', ');
    db.execute('UPDATE watches SET $sets, updated_at = ? WHERE id = ?', [
      ..._watchValues(w),
      stamp(now ?? DateTime.now()),
      w.id,
    ]);
    if (db.updatedRows == 0) throw StoreError('not_found', 'watch ${w.id}');
    for (final url in w.seedUrls) {
      if (before?.seedUrls.contains(url) == true) continue;
      db.execute('DELETE FROM removed_pages WHERE watch_id = ? AND url = ?', [w.id, url]);
      db.execute('DELETE FROM page_failures WHERE watch_id = ? AND url = ?', [w.id, url]);
    }
    return watch(w.id)!;
  });

  /// Removes a watch with its offers, samples, runs and events.
  void removeWatch(int id) => transaction(() {
    db.execute('DELETE FROM watches WHERE id = ?', [id]);
    if (db.updatedRows == 0) throw StoreError('not_found', 'watch $id');
    // an area a prompt made for watches that are all gone now goes too
    collectProvisionalAreas();
  });

  /// Adds product pages Find shops confirmed to the watch (each once, up to its seller limit) and
  /// notes how many it found by itself ([auto]); returns the pages added.
  List<String> addFoundPages(
    int watchId,
    List<String> urls, {
    required DateTime at,
    bool note = true,
    bool user = false,
  }) => transaction(() {
    final w = watch(watchId);
    if (w == null) return const <String>[];
    final seeds = [...w.seedUrls];
    final added = <String>[];
    for (final u in urls) {
      if (seeds.length >= w.sellerLimit) break;
      if (seeds.contains(u)) continue;
      if (!user && wasRemoved(watchId, u)) continue;
      if (user)
        db.execute('DELETE FROM removed_pages WHERE watch_id = ? AND url = ?', [
          watchId,
          u,
        ]);
      seeds.add(u);
      added.add(u);
    }
    if (added.isEmpty) return added;
    db.execute('UPDATE watches SET seed_urls = ? WHERE id = ?', [
      jsonEncode(seeds),
      watchId,
    ]);
    if (note)
      db.execute(
        'UPDATE watches SET shops_found = shops_found + ?, shops_found_at = ? WHERE id = ?',
        [added.length, stamp(at), watchId],
      );
    return added;
  });

  /// Takes one product page out of a watch (a vendor card's Remove), with its offer.
  void removeSeedUrl(
    int watchId,
    String url, {
    String why = 'user',
    DateTime? at,
  }) => transaction(() {
    final w = watch(watchId);
    if (w == null || !w.seedUrls.contains(url)) return;
    final offer = offers(watchId).where((o) => o.url == url).firstOrNull;
    final shop = offer?.shopName.isNotEmpty == true
        ? offer!.shopName
        : (Uri.tryParse(url)?.host ?? url);
    db.execute(
      'INSERT OR REPLACE INTO removed_pages (watch_id, url, shop, why, at) VALUES (?, ?, ?, ?, ?)',
      [watchId, url, shop, why, stamp(at ?? DateTime.now())],
    );
    db.execute('DELETE FROM page_failures WHERE watch_id = ? AND url = ?', [
      watchId,
      url,
    ]);
    final seeds = [
      for (final u in w.seedUrls)
        if (u != url) u,
    ];
    db.execute('UPDATE watches SET seed_urls = ? WHERE id = ?', [
      jsonEncode(seeds),
      watchId,
    ]);
    pruneOffers(watchId, seeds);
  });

  bool wasRemoved(int watchId, String url) => db.select(
    'SELECT 1 FROM removed_pages WHERE watch_id = ? AND url = ?',
    [watchId, url],
  ).isNotEmpty;

  List<Map<String, Object?>> removedPages(int watchId) => [
    for (final r in db.select(
      'SELECT url, shop, why, at FROM removed_pages WHERE watch_id = ? ORDER BY at DESC',
      [watchId],
    ))
      {
        'url': r['url'] as String,
        'shop': r['shop'] as String,
        'why': r['why'] as String,
        'at': _date(r['at'])!,
      },
  ];

  int autoRemovedCount(int watchId) =>
      db.select(
            "SELECT COUNT(*) AS n FROM removed_pages WHERE watch_id = ? AND why != 'user'",
            [watchId],
          ).first['n']
          as int;

  /// Returns true on the third consecutive unsuccessful check of this page.
  bool recordPageCheck(int watchId, String url, String? why) {
    if (why == null) {
      db.execute('DELETE FROM page_failures WHERE watch_id = ? AND url = ?', [
        watchId,
        url,
      ]);
      return false;
    }
    final prior = db.select(
      'SELECT count FROM page_failures WHERE watch_id = ? AND url = ?',
      [watchId, url],
    );
    final count = (prior.isEmpty ? 0 : prior.first['count'] as int) + 1;
    if (count >= 3) return true;
    db.execute(
      'INSERT OR REPLACE INTO page_failures (watch_id, url, count) VALUES (?, ?, ?)',
      [watchId, url, count],
    );
    return false;
  }

  /// How a Quick watch came about (null: made otherwise, or no such watch).
  Map<String, Object?>? watchQuick(int id) {
    final r = db.select('SELECT quick FROM watches WHERE id = ?', [id]);
    if (r.isEmpty) return null;
    final j = _json(r.first['quick']);
    return j is Map ? Map<String, Object?>.from(j) : null;
  }

  /// Every Quick watch's record (the window's chips).
  Map<int, Map<String, Object?>> watchQuicks() => {
    for (final r in db.select(
      "SELECT id, quick FROM watches WHERE quick != ''",
    ))
      if (_json(r['quick']) case final Map j)
        r['id'] as int: Map<String, Object?>.from(j),
  };

  void setWatchQuick(int id, Map<String, Object?>? quick) => db.execute(
    'UPDATE watches SET quick = ? WHERE id = ?',
    [quick == null ? '' : jsonEncode(quick), id],
  );

  // --- shop searches (Find shops) --------------------------------------------------------

  int startShopSearch(
    int watchId, {
    required String trigger,
    required DateTime at,
  }) {
    db.execute(
      'INSERT INTO shop_searches (watch_id, trigger, status, started_at) VALUES (?, ?, ?, ?)',
      [watchId, trigger, 'running', stamp(at)],
    );
    final id = db.lastInsertRowId;
    // the newest few are kept per watch
    db.execute(
      'DELETE FROM shop_searches WHERE watch_id = ? AND id NOT IN (SELECT id FROM shop_searches WHERE watch_id = ? ORDER BY id DESC LIMIT 5)',
      [watchId, watchId],
    );
    return id;
  }

  void finishShopSearch(
    int id, {
    required String status,
    required int added,
    required Map<String, Object?> result,
    required DateTime at,
  }) => db.execute(
    'UPDATE shop_searches SET status = ?, added = ?, result = ?, finished_at = ? WHERE id = ?',
    [status, added, jsonEncode(result), stamp(at), id],
  );

  /// The newest shop search of [watchId] (null: never): id, trigger, status, times, result.
  Map<String, Object?>? lastShopSearch(int watchId, {bool autoOnly = false}) {
    final r = db.select(
      'SELECT * FROM shop_searches WHERE watch_id = ?${autoOnly ? " AND trigger IN ('auto', 'timer')" : ''} ORDER BY id DESC LIMIT 1',
      [watchId],
    );
    if (r.isEmpty) return null;
    final row = r.first;
    return {
      'id': row['id'],
      'trigger': row['trigger'],
      'status': row['status'],
      'started_at': _date(row['started_at']),
      'finished_at': _date(row['finished_at']),
      'added': row['added'],
      'result': _json(row['result']),
    };
  }

  /// Marks a candidate of a shop search as added (the result's "Add").
  void markCandidateAdded(int searchId, String url) {
    final r = db.select('SELECT result FROM shop_searches WHERE id = ?', [
      searchId,
    ]);
    if (r.isEmpty) return;
    final j = _json(r.first['result']);
    if (j is! Map) return;
    for (final c in (j['pages'] as List? ?? const [])) {
      if (c is Map && c['url'] == url) c['added'] = true;
    }
    db.execute('UPDATE shop_searches SET result = ? WHERE id = ?', [
      jsonEncode(j),
      searchId,
    ]);
  }

  void setLastCheck(int watchId, DateTime at, String status) => db.execute(
    'UPDATE watches SET last_check_at = ?, last_check_status = ? WHERE id = ?',
    [stamp(at), status, watchId],
  );

  // --- offers and samples -----------------------------------------------------------------

  List<Offer> offers(int watchId) => [
    for (final r in db.select(
      'SELECT * FROM offers WHERE watch_id = ? ORDER BY id',
      [watchId],
    ))
      _offer(r),
  ];

  static Offer _offer(Row r) => Offer(
    id: r['id'] as int,
    watchId: r['watch_id'] as int,
    url: r['url'] as String,
    domain: r['domain'] as String,
    shopName: r['shop_name'] as String,
    title: r['title'] as String,
    image: r['image'] as String,
    priceMinor: r['price_minor'] as int?,
    currency: r['currency'] as String?,
    shippingMinor: r['shipping_minor'] as int?,
    deliveryMinDays: r['delivery_min_days'] as int?,
    deliveryMaxDays: r['delivery_max_days'] as int?,
    availability: r['availability'] as String?,
    paymentMethods: r['payment_methods'] == null
        ? null
        : _strings(r['payment_methods']),
    seller: r['seller'] as String,
    gtin: r['gtin'] as String,
    mpn: r['mpn'] as String,
    sku: r['sku'] as String,
    brand: r['brand'] as String,
    aggregate: r['aggregate'] == 1,
    comparedMinor: r['compared_minor'] as int?,
    comparedCurrency: r['compared_currency'] as String?,
    fxDate: r['fx_date'] as String?,
    lastCheckedAt: _date(r['last_checked_at']),
    status: r['status'] as String,
    error: r['error'] as String,
    linkOnly: r['link_only'] == 1,
    ships: r['ships'] == null ? null : r['ships'] == 1,
    finalUrl: r['final_url'] as String,
    shopId: r['shop_id'] as int?,
    sellerId: r['seller_id'] as String? ?? '',
  );

  /// Writes the offer for (watch, url), new or replacing the last state; returns its id.
  int upsertOffer(Offer o) {
    db.execute(
      '''INSERT INTO offers (watch_id, url, domain, shop_name, title, image, price_minor, currency, shipping_minor,
           delivery_min_days, delivery_max_days, availability, payment_methods, seller, gtin, mpn, sku, brand, aggregate,
           compared_minor, compared_currency, fx_date, last_checked_at, status, error, link_only, ships, final_url, seller_id)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(watch_id, url) DO UPDATE SET domain = excluded.domain, shop_name = excluded.shop_name,
           title = excluded.title, image = excluded.image, price_minor = excluded.price_minor, currency = excluded.currency,
           shipping_minor = excluded.shipping_minor, delivery_min_days = excluded.delivery_min_days,
           delivery_max_days = excluded.delivery_max_days, availability = excluded.availability,
           payment_methods = excluded.payment_methods, seller = excluded.seller, gtin = excluded.gtin, mpn = excluded.mpn,
           sku = excluded.sku, brand = excluded.brand, aggregate = excluded.aggregate, compared_minor = excluded.compared_minor,
           compared_currency = excluded.compared_currency, fx_date = excluded.fx_date,
           last_checked_at = excluded.last_checked_at, status = excluded.status, error = excluded.error,
           link_only = excluded.link_only, ships = excluded.ships, final_url = excluded.final_url,
           seller_id = excluded.seller_id''',
      [
        o.watchId,
        o.url,
        o.domain,
        o.shopName,
        o.title,
        o.image,
        o.priceMinor,
        o.currency,
        o.shippingMinor,
        o.deliveryMinDays,
        o.deliveryMaxDays,
        o.availability,
        o.paymentMethods == null ? null : jsonEncode(o.paymentMethods),
        o.seller,
        o.gtin,
        o.mpn,
        o.sku,
        o.brand,
        o.aggregate ? 1 : 0,
        o.comparedMinor,
        o.comparedCurrency,
        o.fxDate,
        o.lastCheckedAt == null ? null : stamp(o.lastCheckedAt!),
        o.status,
        o.error,
        o.linkOnly ? 1 : 0,
        o.ships == null ? null : (o.ships! ? 1 : 0),
        o.finalUrl,
        o.sellerId,
      ],
    );
    return db.select('SELECT id FROM offers WHERE watch_id = ? AND url = ?', [
          o.watchId,
          o.url,
        ]).first['id']
        as int;
  }

  /// Drops offers of [watchId] whose URL is no longer among its seed URLs.
  void pruneOffers(int watchId, List<String> keep) {
    final placeholders = List.filled(keep.length, '?').join(', ');
    db.execute(
      keep.isEmpty
          ? 'DELETE FROM offers WHERE watch_id = ?'
          : 'DELETE FROM offers WHERE watch_id = ? AND url NOT IN ($placeholders)',
      [watchId, ...keep],
    );
  }

  int addSample(PriceSample s) {
    db.execute(
      'INSERT INTO samples (offer_id, watch_id, run_id, at, price_minor, currency, shipping_minor, compared_minor, compared_currency, fx_rate, fx_date, availability, eligible, alertable, '
      'evidence, delivery_max_days, payment_methods, ships, aggregate) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        s.offerId,
        s.watchId,
        s.runId,
        stamp(s.at),
        s.priceMinor,
        s.currency,
        s.shippingMinor,
        s.comparedMinor,
        s.comparedCurrency,
        s.fxRate,
        s.fxDate,
        s.availability,
        s.eligible ? 1 : 0,
        s.alertable ? 1 : 0,
        s.evidence ? 1 : 0,
        s.deliveryMaxDays,
        s.paymentMethods == null ? null : jsonEncode(s.paymentMethods),
        s.ships == null ? null : (s.ships! ? 1 : 0),
        s.aggregate ? 1 : 0,
      ],
    );
    return db.lastInsertRowId;
  }

  List<PriceSample> samples(int watchId, {int limit = 500}) => [
    for (final r in db.select(
      'SELECT * FROM samples WHERE watch_id = ? ORDER BY at DESC, id DESC LIMIT ?',
      [watchId, limit],
    ))
      PriceSample(
        id: r['id'] as int,
        offerId: r['offer_id'] as int,
        watchId: r['watch_id'] as int,
        runId: r['run_id'] as int?,
        at: _date(r['at'])!,
        priceMinor: r['price_minor'] as int,
        currency: r['currency'] as String,
        shippingMinor: r['shipping_minor'] as int?,
        comparedMinor: r['compared_minor'] as int?,
        comparedCurrency: r['compared_currency'] as String?,
        fxRate: (r['fx_rate'] as num?)?.toDouble(),
        fxDate: r['fx_date'] as String?,
        availability: r['availability'] as String?,
        eligible: r['eligible'] == 1,
        alertable: r['alertable'] == 1,
        evidence: r['evidence'] == 1,
        deliveryMaxDays: r['delivery_max_days'] as int?,
        paymentMethods: _stringsOrNull(r['payment_methods']),
        ships: r['ships'] == null ? null : r['ships'] == 1,
        aggregate: r['aggregate'] == 1,
      ),
  ];

  /// The lowest eligible compared price of the last two runs that found one (for best price + change).
  BestPrice? bestPrice(int watchId) {
    final rows = db.select(
      '''SELECT run_id, MIN(compared_minor) AS best, compared_currency AS cur, offer_id
         FROM samples WHERE watch_id = ? AND compared_minor IS NOT NULL AND run_id IS NOT NULL AND eligible = 1
         GROUP BY run_id ORDER BY run_id DESC LIMIT 2''',
      [watchId],
    );
    if (rows.isEmpty) return null;
    final now = rows.first;
    final before = rows.length > 1 && rows[1]['cur'] == now['cur']
        ? rows[1]['best'] as int
        : null;
    return BestPrice(
      minor: now['best'] as int,
      currency: now['cur'] as String,
      previousMinor: before,
      offerId: now['offer_id'] as int?,
    );
  }

  // --- exchange rates, page cache, robots.txt --------------------------------------------

  void putRates(String date, Map<String, double> rates) => transaction(() {
    for (final e in rates.entries) {
      db.execute(
        'INSERT OR REPLACE INTO fx_rates (date, currency, rate) VALUES (?, ?, ?)',
        [date, e.key, e.value],
      );
    }
  });

  /// The newest stored day's rates: (date, rates), or null.
  (String, Map<String, double>)? latestRates() {
    final d =
        db.select('SELECT MAX(date) AS d FROM fx_rates').first['d'] as String?;
    if (d == null) return null;
    return (
      d,
      {
        for (final r in db.select(
          'SELECT currency, rate FROM fx_rates WHERE date = ?',
          [d],
        ))
          r['currency'] as String: (r['rate'] as num).toDouble(),
      },
    );
  }

  Row? cachedPageRow(String url) {
    final r = db.select('SELECT * FROM http_cache WHERE url = ?', [url]);
    return r.isEmpty ? null : r.first;
  }

  void putCachedPage(
    String url, {
    String? etag,
    String? lastModified,
    required String contentType,
    required String finalUrl,
    required List<int> body,
    required DateTime at,
  }) => db.execute(
    'INSERT OR REPLACE INTO http_cache (url, etag, last_modified, content_type, final_url, body, fetched_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [url, etag, lastModified, contentType, finalUrl, body, stamp(at)],
  );

  Row? robotsRow(String host) {
    final r = db.select('SELECT * FROM robots WHERE host = ?', [host]);
    return r.isEmpty ? null : r.first;
  }

  void putRobots(
    String host,
    int status,
    String body,
    DateTime at,
  ) => db.execute(
    'INSERT OR REPLACE INTO robots (host, fetched_at, status, body) VALUES (?, ?, ?, ?)',
    [host, stamp(at), status, body],
  );

  // --- runs and batches ------------------------------------------------------------------

  /// A batch: one timer tick, Check all now, or Check now (one watch); its runs are the
  /// watches it checked.
  int startBatch({String trigger = 'manual', DateTime? at}) {
    db.execute('INSERT INTO batches (started_at, trigger) VALUES (?, ?)', [
      stamp(at ?? DateTime.now()),
      trigger,
    ]);
    return db.lastInsertRowId;
  }

  void finishBatch(
    int id,
    String status, {
    int watches = 0,
    int drops = 0,
    int errors = 0,
    int blocked = 0,
    String note = '',
    DateTime? at,
  }) => db.execute(
    'UPDATE batches SET finished_at = ?, status = ?, watches = ?, drops = ?, errors = ?, blocked = ?, note = ? WHERE id = ?',
    [
      stamp(at ?? DateTime.now()),
      status,
      watches,
      drops,
      errors,
      blocked,
      note,
      id,
    ],
  );

  /// The newest batches first.
  List<RunBatch> batches({int limit = 50}) => [
    for (final r in db.select(
      'SELECT * FROM batches ORDER BY id DESC LIMIT ?',
      [limit],
    ))
      _batch(r),
  ];

  RunBatch? batch(int id) {
    final r = db.select('SELECT * FROM batches WHERE id = ?', [id]);
    return r.isEmpty ? null : _batch(r.first);
  }

  /// The newest finished batch.
  RunBatch? lastBatch() {
    final r = db.select(
      'SELECT * FROM batches WHERE finished_at IS NOT NULL ORDER BY id DESC LIMIT 1',
    );
    return r.isEmpty ? null : _batch(r.first);
  }

  static RunBatch _batch(Row r) => RunBatch(
    id: r['id'] as int,
    startedAt: _date(r['started_at'])!,
    finishedAt: _date(r['finished_at']),
    trigger: r['trigger'] as String,
    status: r['status'] as String,
    watches: r['watches'] as int,
    drops: r['drops'] as int,
    errors: r['errors'] as int,
    blocked: r['blocked'] as int,
    note: r['note'] as String,
  );

  int startRun(
    int? watchId, {
    String trigger = 'manual',
    DateTime? at,
    int? batchId,
  }) {
    db.execute(
      'INSERT INTO runs (watch_id, started_at, trigger, batch_id) VALUES (?, ?, ?, ?)',
      [watchId, stamp(at ?? DateTime.now()), trigger, batchId],
    );
    return db.lastInsertRowId;
  }

  void finishRun(
    int id,
    String status, {
    String note = '',
    DateTime? at,
    int errors = 0,
    int blocked = 0,
  }) => db.execute(
    'UPDATE runs SET finished_at = ?, status = ?, note = ?, errors = ?, blocked = ? WHERE id = ?',
    [stamp(at ?? DateTime.now()), status, note, errors, blocked, id],
  );

  List<Map<String, Object?>> runs({
    int? watchId,
    int? batchId,
    int limit = 50,
  }) {
    final where = [
      if (watchId != null) 'watch_id = ?',
      if (batchId != null) 'batch_id = ?',
    ];
    return [
      for (final r in db.select(
        'SELECT * FROM runs ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY id DESC LIMIT ?',
        [?watchId, ?batchId, limit],
      ))
        {for (final c in r.keys) c: r[c]},
    ];
  }

  // --- drops ------------------------------------------------------------------------------

  static AlertPrice _alertPrice(Row r) => AlertPrice(
    compared: r['compared_minor'] as int,
    comparedCurrency: r['compared_currency'] as String,
    offerId: r['offer_id'] as int,
    shopTotal: (r['price_minor'] as int) + ((r['shipping_minor'] as int?) ?? 0),
    shopCurrency: r['currency'] as String,
  );

  /// The lowest compared price of run [runId] among the samples that may raise an alert, or null.
  AlertPrice? alertBest(int runId) {
    final r = db.select(
      '''SELECT compared_minor, compared_currency, offer_id, price_minor, shipping_minor, currency FROM samples
         WHERE run_id = ? AND alertable = 1 AND compared_minor IS NOT NULL AND compared_currency IS NOT NULL
         ORDER BY compared_minor, id LIMIT 1''',
      [runId],
    );
    return r.isEmpty ? null : _alertPrice(r.first);
  }

  /// What a drop is compared with: the best alertable price of [watchId]'s newest successful
  /// run (ok or partial) before [runId] that had one. Null: no baseline yet.
  AlertPrice? previousAlertBest(int watchId, int runId) {
    final r = db.select(
      '''SELECT s.compared_minor, s.compared_currency, s.offer_id, s.price_minor, s.shipping_minor, s.currency
         FROM samples s JOIN runs r ON r.id = s.run_id
         WHERE s.watch_id = ? AND s.run_id < ? AND s.alertable = 1 AND s.compared_minor IS NOT NULL
           AND s.compared_currency IS NOT NULL AND r.status IN ('ok', 'partial')
         ORDER BY s.run_id DESC, s.compared_minor, s.id LIMIT 1''',
      [watchId, runId],
    );
    return r.isEmpty ? null : _alertPrice(r.first);
  }

  AlertEvent addAlert(AlertEvent e) {
    db.execute(
      '''INSERT INTO alert_events (watch_id, run_id, batch_id, at, kind, old_minor, new_minor, currency, offer_id, shop, url, rule, muted, notified, seen)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 0)''',
      [
        e.watchId,
        e.runId,
        e.batchId,
        stamp(e.at),
        e.kind,
        e.oldMinor,
        e.newMinor,
        e.currency,
        e.offerId,
        e.shop,
        e.url,
        e.rule,
        e.muted ? 1 : 0,
      ],
    );
    return alert(db.lastInsertRowId)!;
  }

  AlertEvent? alert(int id) {
    final r = db.select('SELECT * FROM alert_events WHERE id = ?', [id]);
    return r.isEmpty ? null : _alert(r.first);
  }

  /// Alert events, newest first: of one watch, of one batch, only the unread ones.
  List<AlertEvent> alerts({
    int? watchId,
    int? batchId,
    bool unreadOnly = false,
    int limit = 200,
  }) {
    final where = [
      if (watchId != null) 'watch_id = ?',
      if (batchId != null) 'batch_id = ?',
      if (unreadOnly) 'seen = 0',
    ];
    return [
      for (final r in db.select(
        'SELECT * FROM alert_events ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'} ORDER BY id DESC LIMIT ?',
        [?watchId, ?batchId, limit],
      ))
        _alert(r),
    ];
  }

  /// Unread drops per watch (watch id → count).
  Map<int, int> unreadCounts() => {
    for (final r in db.select(
      'SELECT watch_id, COUNT(*) AS n FROM alert_events WHERE seen = 0 GROUP BY watch_id',
    ))
      r['watch_id'] as int: r['n'] as int,
  };

  /// Marks the drops of [watchId] (null: all) as read; returns how many changed.
  int markRead({int? watchId}) {
    db.execute(
      watchId == null
          ? 'UPDATE alert_events SET seen = 1 WHERE seen = 0'
          : 'UPDATE alert_events SET seen = 1 WHERE seen = 0 AND watch_id = ?',
      [?watchId],
    );
    return db.updatedRows;
  }

  void markNotified(Iterable<int> ids) => transaction(() {
    for (final id in ids) {
      db.execute('UPDATE alert_events SET notified = 1 WHERE id = ?', [id]);
    }
  });

  /// The notification queue: drops neither muted, nor notified, nor given up, oldest first.
  List<AlertEvent> pendingAlerts() => [
    for (final r in db.select(
      'SELECT * FROM alert_events WHERE muted = 0 AND notified = 0 AND gave_up = 0 ORDER BY id',
    ))
      _alert(r),
  ];

  /// A delivery attempt that failed.
  void recordAttempts(Iterable<int> ids, DateTime at) => transaction(() {
    for (final id in ids) {
      db.execute(
        'UPDATE alert_events SET attempts = attempts + 1, last_attempt_at = ? WHERE id = ?',
        [stamp(at), id],
      );
    }
  });

  void giveUp(Iterable<int> ids) => transaction(() {
    for (final id in ids) {
      db.execute('UPDATE alert_events SET gave_up = 1 WHERE id = ?', [id]);
    }
  });

  /// Muted after the fact (the watch was snoozed or its alerts turned off before delivery).
  void mute(Iterable<int> ids) => transaction(() {
    for (final id in ids) {
      db.execute('UPDATE alert_events SET muted = 1 WHERE id = ?', [id]);
    }
  });

  static AlertEvent _alert(Row r) => AlertEvent(
    id: r['id'] as int,
    watchId: r['watch_id'] as int,
    runId: r['run_id'] as int?,
    batchId: r['batch_id'] as int?,
    at: _date(r['at'])!,
    kind: r['kind'] as String,
    oldMinor: r['old_minor'] as int?,
    newMinor: r['new_minor'] as int?,
    currency: r['currency'] as String? ?? '',
    offerId: r['offer_id'] as int?,
    shop: r['shop'] as String,
    url: r['url'] as String,
    rule: r['rule'] as String,
    muted: r['muted'] == 1,
    notified: r['notified'] == 1,
    seen: r['seen'] == 1,
    attempts: r['attempts'] as int,
    lastAttemptAt: _date(r['last_attempt_at']),
    gaveUp: r['gave_up'] == 1,
  );

  /// Alerts of these watches muted until [until] (null: not snoozed); checks go on.
  void setSnoozed(Iterable<int> ids, DateTime? until) => transaction(() {
    for (final id in ids) {
      db.execute('UPDATE watches SET snoozed_until = ? WHERE id = ?', [
        until == null ? null : stamp(until),
        id,
      ]);
    }
  });

  void removeBatch(int id) =>
      db.execute('DELETE FROM batches WHERE id = ?', [id]);

  /// Paused: no checks at all.
  void setPaused(int id, bool paused) => db.execute(
    'UPDATE watches SET paused = ? WHERE id = ?',
    [paused ? 1 : 0, id],
  );

  /// Changes whenever another connection (the timer's run, the CLI) committed: the window
  /// reloads then.
  int get dataVersion =>
      db.select('PRAGMA data_version').first.values.first as int;

  // --- shops (step 3) ----------------------------------------------------------------------

  static Shop _shop(Row r) => Shop(
    id: r['id'] as int,
    key: r['key'] as String,
    domain: r['domain'] as String,
    seller: r['seller'] as String,
    name: r['name'] as String,
    notes: r['notes'] as String,
    createdAt: _date(r['created_at']),
    updatedAt: _date(r['updated_at']),
    unassigned: (r['unassigned'] as int? ?? 0) == 1,
  );

  /// The shop of [domain] (registrable) and [seller] (on a marketplace), made when it is new; a
  /// [name] fills in a missing one.
  Shop ensureShop(
    String domain, {
    String seller = '',
    String name = '',
    DateTime? now,
  }) {
    final key = shopKey(domain, seller);
    final at = stamp(now ?? DateTime.now());
    db.execute(
      'INSERT OR IGNORE INTO shops (key, domain, seller, name, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?)',
      [key, domain, seller.trim(), name.trim(), at, at],
    );
    if (name.trim().isNotEmpty)
      db.execute("UPDATE shops SET name = ? WHERE key = ? AND name = ''", [
        name.trim(),
        key,
      ]);
    return shopByKey(key)!;
  }

  List<Shop> shops() => [
    for (final r in db.select('SELECT * FROM shops ORDER BY domain, seller'))
      _shop(r),
  ];

  Shop? shop(int id) {
    final r = db.select('SELECT * FROM shops WHERE id = ?', [id]);
    return r.isEmpty ? null : _shop(r.first);
  }

  Shop? shopByKey(String key) {
    final r = db.select('SELECT * FROM shops WHERE key = ?', [key]);
    return r.isEmpty ? null : _shop(r.first);
  }

  /// The shop a host (or URL) belongs to, when there is one (not a marketplace's seller).
  Shop? shopForHost(String host) => shopByKey(registrableDomain(host));

  /// The user's notes on a shop (private; '' clears them).
  Shop setShopNotes(int id, String notes, {DateTime? now}) {
    db.execute('UPDATE shops SET notes = ?, updated_at = ? WHERE id = ?', [
      notes.trim(),
      stamp(now ?? DateTime.now()),
      id,
    ]);
    if (db.updatedRows == 0) throw StoreError('not_found', 'shop $id');
    return shop(id)!;
  }

  /// An unassigned shop's notes and warnings (from before the shop list was corrected) given to
  /// shop [toId]; the unassigned one goes.
  Shop assignShopEvidence(int fromId, int toId, {DateTime? now}) => transaction(
    () {
      final from = shop(fromId), to = shop(toId);
      if (from == null || !from.unassigned)
        throw StoreError('not_found', 'unassigned shop $fromId');
      if (to == null || to.unassigned)
        throw StoreError('not_found', 'shop $toId');
      if (from.notes.isNotEmpty) {
        db.execute('UPDATE shops SET notes = ?, updated_at = ? WHERE id = ?', [
          to.notes.isEmpty ? from.notes : '${to.notes}\n${from.notes}',
          stamp(now ?? DateTime.now()),
          to.id,
        ]);
      }
      db.execute('UPDATE shop_warnings SET shop_id = ? WHERE shop_id = ?', [
        to.id,
        from.id,
      ]);
      db.execute('DELETE FROM shops WHERE id = ?', [from.id]);
      return shop(to.id)!;
    },
  );

  /// Deletes an unassigned shop with its notes and warnings.
  void deleteUnassignedShop(int id) {
    db.execute('DELETE FROM shops WHERE id = ? AND unassigned = 1', [id]);
    if (db.updatedRows == 0)
      throw StoreError('not_found', 'unassigned shop $id');
  }

  void linkOffer(int offerId, int shopId) => db.execute(
    'UPDATE offers SET shop_id = ? WHERE id = ?',
    [shopId, offerId],
  );

  /// Every offer of the shop, over all watches.
  List<Offer> offersOfShop(int shopId) => [
    for (final r in db.select(
      'SELECT * FROM offers WHERE shop_id = ? ORDER BY watch_id, id',
      [shopId],
    ))
      _offer(r),
  ];

  /// The watches the shop appears in: (id, title).
  List<(int, String)> watchesOfShop(int shopId) => [
    for (final r in db.select(
      'SELECT DISTINCT w.id, w.title FROM watches w JOIN offers o ON o.watch_id = w.id WHERE o.shop_id = ? ORDER BY w.id',
      [shopId],
    ))
      (r['id'] as int, r['title'] as String),
  ];

  /// The destination countries of the areas of the watches the shop appears in.
  Set<String> shopCountries(int shopId) => {
    for (final r in db.select(
      'SELECT DISTINCT a.countries FROM areas a JOIN watches w ON w.area_id = a.id JOIN offers o ON o.watch_id = w.id WHERE o.shop_id = ?',
      [shopId],
    ))
      ..._strings(r['countries']),
  };

  /// The vendors (in lists) that name the shop.
  List<Vendor> vendorsOfShop(int shopId) => [
    for (final r in db.select(
      'SELECT * FROM vendors WHERE shop_id = ? ORDER BY list_id, position',
      [shopId],
    ))
      _vendor(r),
  ];

  static ShopSignal _signal(Row r) => ShopSignal(
    shopId: r['shop_id'] as int,
    kind: r['kind'] as String,
    state: r['state'] as String,
    detail: switch (_json(r['detail'])) {
      final Map m => Map<String, Object?>.from(m),
      _ => const {},
    },
    source: r['source'] as String,
    observedAt: _date(r['observed_at'])!,
    expiresAt: _date(r['expires_at'])!,
    confidence: r['confidence'] as String,
  );

  List<ShopSignal> signals(int shopId) => [
    for (final r in db.select(
      'SELECT * FROM shop_signals WHERE shop_id = ? ORDER BY kind',
      [shopId],
    ))
      _signal(r),
  ];

  /// Every shop's signals (shop id → signals), for the lists.
  Map<int, List<ShopSignal>> allSignals() {
    final out = <int, List<ShopSignal>>{};
    for (final r in db.select(
      'SELECT * FROM shop_signals ORDER BY shop_id, kind',
    )) {
      final s = _signal(r);
      (out[s.shopId] ??= []).add(s);
    }
    return out;
  }

  /// Stores [s] in place of the shop's earlier signal of that kind.
  void putSignal(ShopSignal s) {
    if (!signalKinds.contains(s.kind) || !signalStates.contains(s.state))
      throw StoreError('invalid', 'signal ${s.kind}/${s.state}');
    db.execute(
      'INSERT OR REPLACE INTO shop_signals (shop_id, kind, state, detail, source, observed_at, expires_at, confidence) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        s.shopId,
        s.kind,
        s.state,
        jsonEncode(s.detail),
        s.source,
        stamp(s.observedAt),
        stamp(s.expiresAt),
        s.confidence,
      ],
    );
  }

  static ShopWarning _warning(Row r) => ShopWarning(
    id: r['id'] as int,
    shopId: r['shop_id'] as int,
    source: r['source'] as String,
    url: r['url'] as String,
    date: DateTime.tryParse(r['date'] as String) ?? DateTime(2000),
    kind: r['kind'] as String,
    note: r['note'] as String,
    addedAt: _date(r['added_at']),
  );

  List<ShopWarning> warnings(int shopId) => [
    for (final r in db.select(
      'SELECT * FROM shop_warnings WHERE shop_id = ? ORDER BY date DESC, id DESC',
      [shopId],
    ))
      _warning(r),
  ];

  Map<int, List<ShopWarning>> allWarnings() {
    final out = <int, List<ShopWarning>>{};
    for (final r in db.select(
      'SELECT * FROM shop_warnings ORDER BY date DESC, id DESC',
    )) {
      final w = _warning(r);
      (out[w.shopId] ??= []).add(w);
    }
    return out;
  }

  /// Attaches a warning: a source name, an https address (or none), the day, fraud or problems.
  ShopWarning addWarning(ShopWarning w) {
    if (w.source.trim().isEmpty)
      throw StoreError('invalid', 'a warning needs its source');
    if (!warningKinds.contains(w.kind))
      throw StoreError('invalid', 'kind is fraud or problems');
    if (w.url.trim().isNotEmpty) {
      final u = Uri.tryParse(w.url.trim());
      if (u == null ||
          (u.scheme != 'https' && u.scheme != 'http') ||
          u.host.isEmpty)
        throw StoreError('invalid', 'not a web address: ${w.url}');
    }
    if (shop(w.shopId) == null)
      throw StoreError('not_found', 'shop ${w.shopId}');
    // a day (local, as the source gave it), not a moment
    db.execute(
      'INSERT INTO shop_warnings (shop_id, source, url, date, kind, note, added_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
      [
        w.shopId,
        w.source.trim(),
        w.url.trim(),
        w.toJson()['date'],
        w.kind,
        w.note.trim(),
        stamp(w.addedAt),
      ],
    );
    return _warning(
      db.select('SELECT * FROM shop_warnings WHERE id = ?', [
        db.lastInsertRowId,
      ]).first,
    );
  }

  void removeWarning(int id) {
    db.execute('DELETE FROM shop_warnings WHERE id = ?', [id]);
    if (db.updatedRows == 0) throw StoreError('not_found', 'warning $id');
  }

  /// The shop of an offer (the notification names its level).
  int? offerShop(int offerId) {
    final r = db.select('SELECT shop_id FROM offers WHERE id = ?', [offerId]);
    return r.isEmpty ? null : r.first['shop_id'] as int?;
  }

  // --- helpers ----------------------------------------------------------------------------

  static List<String> _strings(Object? v) {
    final j = _json(v);
    return j is List
        ? [
            for (final e in j)
              if (e is String) e,
          ]
        : const [];
  }

  static List<String>? _stringsOrNull(Object? v) {
    final j = _json(v);
    return j is List
        ? [
            for (final e in j)
              if (e is String) e,
          ]
        : null;
  }

  static Object? _json(Object? v) {
    if (v is! String) return null;
    try {
      return jsonDecode(v);
    } on FormatException {
      return null;
    }
  }

  /// Stored times are UTC (with a Z; step 1's were converted by migration 3) and read back as
  /// local times, so a change of time zone never moves a stored moment.
  static DateTime? _date(Object? v) =>
      v is String ? DateTime.tryParse(v)?.toLocal() : null;

  /// A moment as stored: UTC, ISO 8601 with a Z.
  static String stamp(DateTime t) => t.toUtc().toIso8601String();
}
