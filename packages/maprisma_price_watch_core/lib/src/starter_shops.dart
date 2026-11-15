/// Price Watch's built-in starter shops (data/starter_shops.json, compiled into
/// starter_shops.g.dart by tools/gen-starter-shops): well-known shops per area with their own
/// search pages. Find shops searches them when a watch names no vendor list; they become the
/// vendor list "Starter shops", which the user can edit like any other.
library;

import 'dart:convert';

import 'models.dart';
import 'starter_shops.g.dart';

Map<String, dynamic> _data() => jsonDecode(starterShopsJson) as Map<String, dynamic>;

int starterShopsVersion() => _data()['version'] as int;

/// The starter shops as vendors ('EU' as the EU's members), templates marked `starter`.
List<Vendor> starterShops() => [
  for (final s in (_data()['shops'] as List).cast<Map<String, dynamic>>())
    Vendor(
      name: s['name'] as String,
      domains: (s['domains'] as List).cast<String>(),
      linkOnly: s['link_only'] == true,
      searchUrl: s['search_url'] as String? ?? '',
      searchSource: (s['search_url'] as String? ?? '').isEmpty ? '' : 'starter',
      countries: [
        for (final c in (s['countries'] as List).cast<String>()) ...(c == 'EU' ? euCountries : [c]),
      ],
    ),
];
