import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/settings.dart';

import 'app_look.dart';
import 'home.dart';
import 'services.dart';

/// Currencies the ECB publishes rates for (and the euro): an area compares prices in one.
const ecbCurrencies = ['EUR', 'USD', 'JPY', 'GBP', 'CHF', 'PLN', 'CZK', 'DKK', 'SEK', 'NOK', 'HUF', 'RON', 'BGN', 'ISK', 'TRY', 'AUD', 'CAD', 'NZD', 'CNY', 'HKD', 'SGD', 'KRW', 'INR', 'BRL', 'MXN', 'ZAR', 'ILS', 'IDR', 'MYR', 'PHP', 'THB'];

/// The areas: where the goods go and the currency prices are compared in.
class AreasPage extends StatelessWidget {
  const AreasPage({super.key, required this.model});
  final PriceModel model;

  Future<void> _remove(BuildContext context, Area a) async {
    if (!await confirmDelete(context, title: trf('Delete {0}?', [a.name]), text: tr('Watches that use this area keep it; it can only go when none does.'))) return;
    try {
      model.removeArea(a.id);
    } on StoreError catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.code == 'in_use' ? tr('Watches use this area: change them first.') : e.message)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SettingsPage(
      title: tr('Areas'),
      actions: [FilledButton.icon(key: const ValueKey('area-add'), onPressed: () => showAreaDialog(context, model), icon: const Icon(Icons.add), label: Text(tr('New area')))],
      children: [
        SettingsSection(
          note: tr('Shipping is taken for the area’s countries; prices from other currencies are converted with the day’s ECB reference rate.'),
          children: [
            for (final a in model.areas)
              SettingsItem(
                key: ValueKey('area-${a.id}'),
                leading: Icon(Icons.public, size: 20, color: scheme.onSurfaceVariant),
                title: a.name,
                description: '${a.countries.join(', ')} · ${a.currency}',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(key: ValueKey('area-edit-${a.id}'), tooltip: tr('Edit'), onPressed: () => showAreaDialog(context, model, area: a), icon: const Icon(Icons.edit_outlined, size: 18)),
                    IconButton(key: ValueKey('area-remove-${a.id}'), tooltip: tr('Delete'), onPressed: () => _remove(context, a), icon: Icon(Icons.delete_outline, size: 18, color: scheme.error)),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

Future<void> showAreaDialog(BuildContext context, PriceModel model, {Area? area}) => showDialog<void>(context: context, builder: (_) => _AreaDialog(model: model, area: area));

class _AreaDialog extends StatefulWidget {
  const _AreaDialog({required this.model, this.area});
  final PriceModel model;
  final Area? area;
  @override
  State<_AreaDialog> createState() => _AreaDialogState();
}

class _AreaDialogState extends State<_AreaDialog> {
  late final name = TextEditingController(text: widget.area?.name ?? '');
  late final countries = TextEditingController(text: widget.area?.countries.join(', ') ?? '');
  late String currency = widget.area?.currency ?? 'EUR';
  String? error;

  @override
  void dispose() {
    name.dispose();
    countries.dispose();
    super.dispose();
  }

  void _save() {
    final codes = [for (final c in countries.text.split(RegExp(r'[,\s]+'))) if (c.isNotEmpty) c.toUpperCase()];
    if (name.text.trim().isEmpty) return setState(() => error = tr('The area needs a name.'));
    if (codes.isEmpty || codes.any((c) => !RegExp(r'^[A-Z]{2}$').hasMatch(c))) {
      return setState(() => error = tr('Countries as two-letter codes: DE, AT, FR …'));
    }
    final a = (widget.area ?? Area(name: '', countries: const [], currency: currency)).copyWith(name: name.text.trim(), countries: codes, currency: currency);
    widget.model.saveArea(a);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.area == null ? tr('New area') : tr('Edit the area')),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(key: const ValueKey('area-name'), controller: name, autofocus: true, decoration: InputDecoration(labelText: tr('Name'))),
          const SizedBox(height: AppSpace.md),
          TextField(key: const ValueKey('area-countries'), controller: countries, decoration: InputDecoration(labelText: tr('Destination countries'), hintText: 'DE, AT')),
          const SizedBox(height: AppSpace.md),
          DropdownButtonFormField<String>(
            key: const ValueKey('area-currency'),
            initialValue: currency,
            decoration: InputDecoration(labelText: tr('Currency')),
            items: [for (final c in {...ecbCurrencies, currency}) DropdownMenuItem(value: c, child: Text(c))],
            onChanged: (v) => setState(() => currency = v ?? currency),
          ),
          if (error != null) ...[const SizedBox(height: AppSpace.sm), Text(error!, key: const ValueKey('area-error'), style: TextStyle(color: Theme.of(context).colorScheme.error))],
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
      FilledButton(key: const ValueKey('area-save'), onPressed: _save, child: Text(tr('Save'))),
    ],
  );
}
