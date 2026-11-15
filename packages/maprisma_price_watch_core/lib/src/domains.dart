/// Shop identity by registrable domain (eTLD+1, "www.shop.co.uk" → "shop.co.uk"), with a built-in
/// part of the Public Suffix List: the multi-label suffixes of the countries shops here sell from
/// and the hosting suffixes shops live under (myshopify.com, …). A name under a suffix that is not
/// listed takes its last label as the suffix (the list's default rule "*"). Marketplace sellers are
/// told apart from the marketplace (see [marketplaceDomains]).
library;

/// Public suffixes with more than one label (ICANN part, a subset; and private hosting suffixes).
const multiLabelSuffixes = <String>{
  // United Kingdom
  'co.uk', 'org.uk', 'me.uk', 'ltd.uk', 'plc.uk', 'net.uk', 'ac.uk', 'gov.uk', 'nhs.uk', 'sch.uk',
  // Australia, New Zealand
  'com.au', 'net.au', 'org.au', 'edu.au', 'gov.au', 'asn.au', 'id.au',
  'co.nz', 'net.nz', 'org.nz', 'ac.nz', 'govt.nz', 'geek.nz', 'gen.nz', 'kiwi.nz', 'maori.nz', 'school.nz',
  // Japan, Asia
  'co.jp', 'ne.jp', 'or.jp', 'ac.jp', 'ad.jp', 'ed.jp', 'go.jp', 'gr.jp', 'lg.jp',
  'com.cn', 'net.cn', 'org.cn', 'com.hk', 'org.hk', 'com.tw', 'org.tw', 'com.sg', 'org.sg', 'com.my',
  'co.kr', 'or.kr', 'co.in', 'net.in', 'org.in', 'firm.in', 'co.id', 'co.th', 'in.th', 'com.vn', 'com.ph',
  'co.il', 'org.il', 'com.tr', 'org.tr', 'com.sa', 'co.ae',
  // Americas
  'com.br', 'net.br', 'org.br', 'com.mx', 'org.mx', 'com.ar', 'com.co', 'com.pe', 'com.uy', 'com.ve', 'com.ec', 'cl.cl',
  // Africa
  'co.za', 'org.za', 'net.za', 'co.ke', 'com.ng', 'com.eg',
  // Europe
  'co.at', 'or.at', 'ac.at', 'gv.at', 'com.pl', 'net.pl', 'org.pl', 'biz.pl', 'info.pl', 'waw.pl',
  'com.es', 'org.es', 'nom.es', 'com.pt', 'org.pt', 'com.gr', 'com.cy', 'com.mt', 'com.ua', 'org.ua', 'com.ru',
  'co.hu', 'com.ro', 'com.hr', 'co.rs', 'com.ee', 'com.lv', 'com.de', 'com.fr', 'asso.fr', 'gouv.fr',
  // private hosting suffixes: each shop under them is its own site
  'myshopify.com', 'shopifypreview.com', 'wixsite.com', 'square.site', 'company.site', 'ecwid.com', 'jimdosite.com',
  'jimdofree.com', 'mystrikingly.com', 'weebly.com', 'webnode.page', 'bigcartel.com', 'storenvy.com', 'blogspot.com',
  'wordpress.com', 'github.io', 'netlify.app', 'vercel.app', 'pages.dev', 'herokuapp.com', 'web.app', 'firebaseapp.com',
  'azurewebsites.net', 'cloudfront.net', 'appspot.com', 'myshopware.com', 'shopware.store', 'tictail.com', 'sellfy.store',
};

/// The registrable domain of [host] (lower case, without a trailing dot or "www."): the public
/// suffix plus one label. An IP address or a single label stays as it is.
String registrableDomain(String host) {
  var h = host.trim().toLowerCase();
  if (h.endsWith('.')) h = h.substring(0, h.length - 1);
  h = h.replaceFirst(RegExp(r'^https?://'), '').split('/').first.split(':').first;
  if (h.isEmpty || RegExp(r'^[\d.]+$').hasMatch(h) || h.contains('[')) return h;
  final labels = h.split('.');
  if (labels.length <= 2) return h;
  // the longest listed suffix, else the last label
  var suffix = 1;
  for (var n = labels.length - 1; n >= 2; n--) {
    if (multiLabelSuffixes.contains(labels.sublist(labels.length - n).join('.'))) {
      suffix = n;
      break;
    }
  }
  if (labels.length <= suffix) return h;
  return labels.sublist(labels.length - suffix - 1).join('.');
}

/// The top-level label of [domain] ("de" for "shop.de", "uk" for "shop.co.uk").
String topLevel(String domain) => domain.split('.').last;

/// Marketplaces where many sellers sell: a seller the page names is a shop of its own there.
const marketplaceDomains = <String>[
  'ebay.', 'amazon.', 'kaufland.', 'otto.de', 'real.de', 'allegro.', 'etsy.com', 'cdiscount.com', 'bol.com',
  'rakuten.', 'manomano.', 'fnac.', 'zalando.', 'aliexpress.', 'galaxus.', 'digitec.ch', 'conrad.de', 'idealo.de',
];

/// Whether [domain] (registrable) is a marketplace.
bool isMarketplace(String domain) {
  final d = domain.toLowerCase();
  return marketplaceDomains.any((m) => m.endsWith('.') ? d.startsWith(m) : d == m);
}

/// The key a shop is stored under: its registrable domain, or for a seller on a marketplace
/// "`<domain>|<seller in lower case>`".
String shopKey(String domain, [String seller = '']) {
  final s = seller.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return s.isEmpty ? domain : '$domain|$s';
}

/// The shop an offer belongs to: (registrable domain, seller), the seller only on a marketplace
/// and when it is not the marketplace itself.
(String, String) shopIdentity(String host, String seller) {
  final domain = registrableDomain(host);
  final s = seller.trim();
  if (s.isEmpty || !isMarketplace(domain)) return (domain, '');
  final first = domain.split('.').first;
  if (s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '').startsWith(first)) return (domain, '');
  return (domain, s);
}
