/// Shops as Price Watch knows them: one per registrable domain (a marketplace's sellers each one
/// of their own), the signals found about each (value, source, observed date, expiry,
/// confidence), warnings the user attached, and the user's private notes. See trust.dart for how
/// they become a level.
library;

/// A shop: [domain] is the registrable domain ("thomann.de"); [seller] is set for a seller on a
/// marketplace (then [domain] is the marketplace's).
final class Shop {
  Shop({this.id = 0, required this.key, required this.domain, this.seller = '', this.name = '', this.notes = '', DateTime? createdAt, DateTime? updatedAt, this.unassigned = false})
    : createdAt = createdAt ?? DateTime.now(),
      updatedAt = updatedAt ?? createdAt ?? DateTime.now();
  final int id;
  final String key, domain, seller, name;

  /// The user's own notes: private, never sent anywhere, no weight in the level.
  final String notes;
  final DateTime createdAt, updatedAt;

  /// Notes and warnings from before the shop list was corrected (migration 5) that couldn't be
  /// given to one shop: the user assigns them to a shop or deletes them.
  final bool unassigned;

  bool get isSeller => seller.isNotEmpty;

  /// How the shop is named: its name, else the seller, else the domain.
  String get label => name.isNotEmpty ? name : (seller.isNotEmpty ? seller : domain);

  Map<String, Object?> toJson() => {
    'id': id,
    'key': key,
    'domain': domain,
    'seller': seller,
    'name': name,
    'notes': notes,
    'unassigned': unassigned,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
  };
}

/// The signals a shop can have.
const signalKinds = <String>['rdap', 'impressum', 'tls', 'payment', 'price', 'safe_browsing'];

/// What a signal found: concern (counts towards "Review advised"), reassure (a small credit),
/// ok (checked, nothing found that counts), unknown (could not be checked), not_expected (does
/// not apply to this shop), threat (Safe Browsing: a separate security warning).
const signalStates = <String>['concern', 'reassure', 'ok', 'unknown', 'not_expected', 'threat'];

/// One thing found about a shop, with where and when it was found and until when it holds.
final class ShopSignal {
  ShopSignal({
    required this.shopId,
    required this.kind,
    required this.state,
    this.detail = const {},
    this.source = '',
    required this.observedAt,
    required this.expiresAt,
    this.confidence = 'medium',
  });
  final int shopId;
  final String kind, state;

  /// The value and its particulars (a registration date, the page read, the methods named, …).
  final Map<String, Object?> detail;

  /// Where it comes from: a registry's RDAP server, the shop's page, Google Safe Browsing, the
  /// offers of the watches.
  final String source;
  final DateTime observedAt, expiresAt;

  /// high · medium · low
  final String confidence;

  bool expired(DateTime now) => !now.isBefore(expiresAt);

  Map<String, Object?> toJson() => {
    'shop_id': shopId,
    'kind': kind,
    'state': state,
    'detail': detail,
    'source': source,
    'observed_at': observedAt.toUtc().toIso8601String(),
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'confidence': confidence,
  };
}

/// Kinds of warnings a user can attach: a fake-shop or fraud warning, or problem reports
/// (complaints about delivery, refunds, …).
const warningKinds = <String>['fraud', 'problems'];

/// A warning the user found and attached (e.g. on Watchlist Internet or with the
/// Fakeshop-Finder): its source, address and date. It makes the level "Source warning".
final class ShopWarning {
  ShopWarning({this.id = 0, required this.shopId, required this.source, this.url = '', required this.date, this.kind = 'fraud', this.note = '', DateTime? addedAt})
    : addedAt = addedAt ?? DateTime.now();
  final int id, shopId;
  final String source, url, kind, note;

  /// The day the source published it (or the user saw it).
  final DateTime date;
  final DateTime addedAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'shop_id': shopId,
    'source': source,
    'url': url,
    'date': '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
    'kind': kind,
    'note': note,
    'added_at': addedAt.toUtc().toIso8601String(),
  };
}
