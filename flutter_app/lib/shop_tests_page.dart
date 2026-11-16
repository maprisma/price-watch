import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'services.dart';
import 'settings_widgets.dart';

/// Shop tests of one area (as Shop Watch 0.3): Find shops searches only the shops whose search
/// answers an automated request; the schedule says how often they are tested again.
class ShopTestsPage extends StatelessWidget {
  const ShopTestsPage({super.key, required this.model, required this.areaId});
  final PriceModel model;
  final int? areaId;

  static const statusText = {
    'works': 'Search works',
    'no_results': 'Answers, test product not found',
    'blocked': 'Blocks automated requests',
    'robots': 'robots.txt forbids its search',
    'no_search_page': 'No search page found',
    'error': 'Could not be reached',
    'link_only': 'Browser link only',
    'unchecked': 'Not tested yet',
  };

  static String ago(String? iso) {
    final at = iso == null ? null : DateTime.tryParse(iso);
    if (at == null) return '';
    final d = DateTime.now().difference(at.toLocal());
    final future = d.isNegative;
    final a = d.abs();
    final text = a.inMinutes < 60
        ? trf('{0} min', [a.inMinutes])
        : a.inHours < 48
        ? trf('{0} h', [a.inHours])
        : trf('{0} days', [a.inDays]);
    return future ? trf('in {0}', [text]) : trf('{0} ago', [text]);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final area = model.areas.where((a) => a.id == areaId).firstOrNull ?? model.areas.firstOrNull;
    if (area == null) return SettingsPage(title: tr('Shop tests'), children: [Text(tr('No area yet'))]);
    final list = model.shopList(area.id) ?? const <String, Object?>{};
    final shops = (list['shops'] as List? ?? const []).cast<Map<String, Object?>>();
    final ours = model.shopTests[area.id];
    final external = ours == null && list['refreshing'] == true;
    final searched = shops.where((s) => s['searched'] == true).length;
    final works = shops.where((s) => s['status'] == 'works').length;
    final schedule = list['schedule'] as String? ?? 'monthly';
    final info = [
      trf('{0} shops are searched', [searched]),
      trf('{0} work', [works]),
      if (list['refreshed_at'] != null) trf('tested {0}', [ago(list['refreshed_at'] as String?)]) else tr('not tested yet'),
      if (schedule != 'off' && list['next_at'] != null) trf('next {0}', [ago(list['next_at'] as String?)]),
    ].join(' · ');
    final progress = ours == null
        ? (external ? tr('Testing shops…') : null)
        : ours.total == 0
        ? tr('Testing shops…')
        : '${trf('Testing shops… {0} of {1}', [ours.done, ours.total])}${ours.shop.isEmpty ? '' : ' · ${ours.shop}'}';
    return SettingsPage(
      title: '${tr('Shop tests')} · ${area.name}',
      actions: [
        if (progress != null) Padding(padding: const EdgeInsets.only(right: 12), child: Text(progress, style: TextStyle(color: scheme.onSurfaceVariant))),
        FilledButton.icon(
          key: const ValueKey('shop-test-now'),
          onPressed: external ? null : () => ours != null ? model.stopShopTest(area.id) : model.testShops(area.id),
          icon: Icon(ours != null ? Icons.stop : Icons.refresh),
          label: Text(ours != null ? tr('Stop') : tr('Test now')),
        ),
      ],
      children: [
        SettingsSection(
          note: tr('Shops are tested by this schedule: does their search answer an automated request and show a product with a price? Find shops then searches only the shops that work; the others become browser links.'),
          children: [
            SettingsChoice<String>(
              key: const ValueKey('shop-test-schedule'),
              title: tr('Test the shops'),
              description: info,
              value: schedule,
              choices: [('off', tr('Off')), ('weekly', tr('Weekly')), ('monthly', tr('Monthly'))],
              onChanged: (v) => model.setShopSchedule(area.id, v),
            ),
          ],
        ),
        SettingsSection(
          title: tr('Shops'),
          children: [
            for (final s in shops) _row(context, area.id, s),
          ],
        ),
      ],
    );
  }

  Widget _row(BuildContext context, int areaId, Map<String, Object?> s) {
    final scheme = Theme.of(context).colorScheme;
    final status = s['status'] as String? ?? 'unchecked';
    final (bg, fg) = switch (status) {
      'works' => (Colors.green.withValues(alpha: 0.16), Colors.green.shade400),
      'blocked' || 'robots' => (scheme.error.withValues(alpha: 0.14), scheme.error),
      'no_results' || 'error' || 'no_search_page' => (Colors.amber.withValues(alpha: 0.18), Colors.amber.shade700),
      _ => (scheme.onSurface.withValues(alpha: 0.08), scheme.onSurfaceVariant),
    };
    final meta = [
      s['domain'] as String? ?? '',
      s['source'] == 'starter' ? tr('built in') : tr('candidate'),
      if (s['checked_at'] != null) trf('tested {0}', [ago(s['checked_at'] as String?)]),
    ].join(' · ');
    final row = SettingsItem(
      key: ValueKey('shop-test-${s['domain']}'),
      title: s['name'] as String? ?? s['domain'] as String? ?? '',
      description: meta,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
            child: Text(tr(statusText[status] ?? statusText['unchecked']!), style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 12),
          Tooltip(
            message: tr('Off: Find shops never searches this shop'),
            child: Switch(
              key: ValueKey('shop-use-${s['domain']}'),
              value: s['use'] != 'off',
              onChanged: (on) => model.setShopUse(areaId, s['domain'] as String, on),
            ),
          ),
        ],
      ),
    );
    final reason = s['reason'] as String?;
    final dim = s['searched'] != true;
    final shown = dim ? Opacity(opacity: 0.6, child: row) : row;
    return reason == null || status == 'works' ? shown : Tooltip(message: reason, child: shown);
  }
}
