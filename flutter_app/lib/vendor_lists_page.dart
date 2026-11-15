import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'app_look.dart';
import 'home.dart';
import 'labels.dart';
import 'services.dart';
import 'settings_widgets.dart';
import 'trust_widgets.dart';
import 'watches_page.dart' show Badge2, EmptyState;

/// The vendor lists: without [listId] an overview of all lists; with it that list's editor
/// (rename, prefer/only, ordered vendors, delete with a confirmation).
class VendorListsPage extends StatelessWidget {
  const VendorListsPage({super.key, required this.model, required this.listId, required this.onOpen, required this.onNewList});
  final PriceModel model;
  final int? listId;
  final ValueChanged<int> onOpen;
  final Future<void> Function() onNewList;

  @override
  Widget build(BuildContext context) {
    final list = model.vendorList(listId);
    if (list == null) return _overview(context);
    return VendorListEditor(key: ValueKey('editor-${list.id}'), model: model, list: list);
  }

  Widget _overview(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (model.vendorLists.isEmpty) {
      return EmptyState(
        icon: Icons.storefront_outlined,
        title: tr('No vendor lists yet'),
        text: tr('A vendor list names shops you prefer, or the only ones to check. Pin a shop from its card, or start a list here.'),
        action: FilledButton.icon(key: const ValueKey('overview-new-list'), onPressed: onNewList, icon: const Icon(Icons.playlist_add), label: Text(tr('New list…'))),
      );
    }
    final hasStarter = model.vendorLists.any((l) => l.starter);
    return SettingsPage(
      title: tr('Vendor lists'),
      actions: [
        if (!hasStarter)
          OutlinedButton.icon(key: const ValueKey('restore-starter'), onPressed: model.restoreStarter, icon: const Icon(Icons.storefront_outlined), label: Text(tr('Add the starter shops'))),
        FilledButton.icon(key: const ValueKey('overview-new-list'), onPressed: onNewList, icon: const Icon(Icons.playlist_add), label: Text(tr('New list…'))),
      ],
      children: [
        SettingsSection(
          note: tr('A watch can name one list (in its parameters). Find shops searches the starter shops of a watch’s area when it names none.'),
          children: [
            for (final l in model.vendorLists)
              SettingsItem(
                key: ValueKey('overview-list-${l.id}'),
                leading: Icon(Icons.list_alt_outlined, size: 20, color: scheme.onSurfaceVariant),
                title: l.name,
                description: [if (l.starter) tr('Price Watch’s starter shops'), l.mode == 'only' ? tr('Only these shops') : tr('Prefer these shops'), trf('{0} shops', [l.vendors.length]), if (l.vendors.isNotEmpty) l.vendors.take(4).map((v) => v.name).join(', ')].join(' · '),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => onOpen(l.id),
              ),
          ],
        ),
      ],
    );
  }
}

class VendorListEditor extends StatelessWidget {
  const VendorListEditor({super.key, required this.model, required this.list});
  final PriceModel model;
  final VendorList list;

  Future<void> _rename(BuildContext context) async {
    final name = await askName(context, title: tr('Rename the list'), label: tr('Name'), initial: list.name);
    if (name == null || name.trim().isEmpty) return;
    model.updateList(list.id, name: name.trim());
  }

  Future<void> _delete(BuildContext context) async {
    final used = model.watches.where((w) => w.vendorListId == list.id).length;
    final ok = await confirmDelete(
      context,
      title: trf('Delete {0}?', [list.name]),
      text: used == 0 ? tr('The list and its shops are deleted. Watches are not changed.') : trf('The list and its shops are deleted; {0} watches then go on without a vendor list.', [used]),
    );
    if (ok) model.removeList(list.id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SettingsPage(
      title: list.name,
      actions: [
        IconButton(key: const ValueKey('list-rename'), tooltip: tr('Rename'), onPressed: () => _rename(context), icon: const Icon(Icons.edit_outlined)),
        IconButton(key: const ValueKey('list-delete'), tooltip: tr('Delete the list'), onPressed: () => _delete(context), icon: Icon(Icons.delete_outline, color: scheme.error)),
      ],
      children: [
        SettingsSection(
          children: [
            SettingsItem(
              title: tr('Mode'),
              description: list.mode == 'only' ? tr('Watches with this list check only these shops.') : tr('These shops are checked and shown first.'),
              trailing: SegmentedButton<String>(
                key: const ValueKey('list-mode'),
                showSelectedIcon: false,
                segments: [ButtonSegment(value: 'prefer', label: Text(tr('Prefer'))), ButtonSegment(value: 'only', label: Text(tr('Only')))],
                selected: {list.mode},
                onSelectionChanged: (s) => model.updateList(list.id, mode: s.first),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: tr('Shops'),
          note: tr('Drag to change the order: the first shops are checked and shown first.'),
          children: [
            if (list.vendors.isEmpty)
              SettingsItem(title: tr('No shops yet'), description: tr('Add one here, or pin it from a vendor card.')),
            if (list.vendors.isNotEmpty)
              ReorderableListView(
                key: const ValueKey('vendor-order'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderItem: (from, to) => model.moveVendor(list.vendors[from].id, to),
                children: [
                  for (var i = 0; i < list.vendors.length; i++)
                    _VendorRow(key: ValueKey('vendor-row-${list.vendors[i].id}'), index: i, model: model, list: list, vendor: list.vendors[i]),
                ],
              ),
            SettingsItem(
              key: const ValueKey('add-vendor'),
              leading: Icon(Icons.add, size: 20, color: scheme.onSurfaceVariant),
              title: tr('Add a shop'),
              onTap: () => showVendorDialog(context, model, list.id),
            ),
          ],
        ),
      ],
    );
  }
}

class _VendorRow extends StatelessWidget {
  const _VendorRow({super.key, required this.index, required this.model, required this.list, required this.vendor});
  final int index;
  final PriceModel model;
  final VendorList list;
  final Vendor vendor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: SettingsItem(
        leading: ReorderableDragStartListener(index: index, child: Icon(Icons.drag_indicator, size: 20, color: scheme.onSurfaceVariant)),
        title: vendor.name,
        description: [
          vendor.domains.join(', '),
          if (vendor.countries.isNotEmpty) vendor.countries.length > 8 ? trf('{0} countries', [vendor.countries.length]) : vendor.countries.join(', '),
          if (vendor.searchUrl.isNotEmpty) tr('search page known') else if (vendor.searchSource == 'none') tr('no search page found'),
          if (vendor.note.isNotEmpty) vendor.note,
        ].join(' · '),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (model.shopOfVendor(vendor) case final shop?) ...[
              TrustBadge(key: ValueKey('vendor-trust-${vendor.id}'), assessment: model.assessmentOf(shop), onTap: () => showEvidenceDialog(context, model, shop.id)),
              const SizedBox(width: AppSpace.sm),
            ],
            if (vendor.linkOnly) ...[Badge2(tr('Link only'), icon: Icons.open_in_new), const SizedBox(width: AppSpace.sm)],
            IconButton(key: ValueKey('vendor-edit-${vendor.id}'), tooltip: tr('Edit'), onPressed: () => showVendorDialog(context, model, list.id, vendor: vendor), icon: const Icon(Icons.edit_outlined, size: 18)),
            IconButton(
              key: ValueKey('vendor-remove-${vendor.id}'),
              tooltip: tr('Remove'),
              onPressed: () => model.removeVendor(vendor.id),
              icon: Icon(Icons.close, size: 18, color: scheme.error),
            ),
          ],
        ),
      ),
    );
  }
}

/// Adds or edits a shop of a list: name, domains, note, link only.
Future<void> showVendorDialog(BuildContext context, PriceModel model, int listId, {Vendor? vendor}) => showDialog<void>(
  context: context,
  builder: (_) => _VendorDialog(model: model, listId: listId, vendor: vendor),
);

class _VendorDialog extends StatefulWidget {
  const _VendorDialog({required this.model, required this.listId, this.vendor});
  final PriceModel model;
  final int listId;
  final Vendor? vendor;
  @override
  State<_VendorDialog> createState() => _VendorDialogState();
}

class _VendorDialogState extends State<_VendorDialog> {
  late final name = TextEditingController(text: widget.vendor?.name ?? '');
  late final domains = TextEditingController(text: widget.vendor?.domains.join(', ') ?? '');
  late final note = TextEditingController(text: widget.vendor?.note ?? '');
  late final search = TextEditingController(text: widget.vendor?.searchUrl ?? '');
  late final countries = TextEditingController(text: widget.vendor?.countries.join(', ') ?? '');
  late bool linkOnly = widget.vendor?.linkOnly ?? false;
  String? error;
  bool detecting = false;
  String? detected;

  @override
  void dispose() {
    name.dispose();
    domains.dispose();
    note.dispose();
    search.dispose();
    countries.dispose();
    super.dispose();
  }

  /// Detect: the shop's search page from its home page (SearchAction, OpenSearch, a form).
  Future<void> _detect() async {
    final d = domains.text.split(RegExp(r'[,\s]+')).where((d) => d.isNotEmpty).firstOrNull;
    if (d == null) {
      setState(() => error = tr('The shop needs its web address (thomann.de).'));
      return;
    }
    setState(() {
      detecting = true;
      detected = null;
    });
    final r = await widget.model.detectSearch(d.replaceFirst(RegExp(r'^[a-z]+://'), '').split('/').first);
    if (!mounted) return;
    setState(() {
      detecting = false;
      if (r.template != null) {
        search.text = r.template!;
        detected = tr('Found on the shop’s home page.');
      } else {
        detected = r.error.isEmpty ? tr('The home page names no search page.') : trf('The home page could not be read: {0}', [problemText(r.error)]);
      }
    });
  }

  void _save() {
    final v = (widget.vendor ?? Vendor(name: '', domains: const [])).copyWith(
      name: name.text,
      domains: domains.text.split(RegExp(r'[,\s]+')).where((d) => d.isNotEmpty).toList(),
      note: note.text,
      linkOnly: linkOnly,
      searchUrl: search.text.trim(),
      countries: countries.text.split(RegExp(r'[,\s]+')).where((c) => c.isNotEmpty).toList(),
    );
    try {
      widget.model.saveVendor(widget.listId, v);
      Navigator.pop(context);
    } on StoreError catch (e) {
      setState(() => error = switch (e.message) {
        'a vendor needs a name' => tr('The shop needs a name.'),
        'a vendor needs a domain' => tr('The shop needs its web address (thomann.de).'),
        'countries must be ISO 3166 alpha-2 codes' => tr('Countries as two-letter codes: DE, AT, FR …'),
        final m when m.startsWith('not a search address') => tr('The search page must be an https:// address of the shop with {q} where the search goes.'),
        _ => trf('Not a domain: {0}', [e.message.replaceFirst('not a domain: ', '')]),
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.vendor == null ? tr('Add a shop') : tr('Edit the shop')),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(key: const ValueKey('vendor-name'), controller: name, autofocus: true, decoration: InputDecoration(labelText: tr('Name'))),
          const SizedBox(height: AppSpace.md),
          TextField(key: const ValueKey('vendor-domains'), controller: domains, decoration: InputDecoration(labelText: tr('Domains'), hintText: 'thomann.de, thomann.at')),
          const SizedBox(height: AppSpace.md),
          TextField(key: const ValueKey('vendor-note'), controller: note, decoration: InputDecoration(labelText: tr('Note'))),
          const SizedBox(height: AppSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('vendor-search'),
                  controller: search,
                  decoration: InputDecoration(labelText: tr('Search page (Find shops)'), hintText: 'https://www.thomann.de/de/search.html?sw={q}', helperText: detected ?? tr('{q} is where the search goes; empty: found on the home page when needed.'), helperMaxLines: 2),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Padding(
                padding: const EdgeInsets.only(top: AppSpace.sm),
                child: detecting
                    ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : OutlinedButton(key: const ValueKey('vendor-detect'), onPressed: _detect, child: Text(tr('Detect'))),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          TextField(key: const ValueKey('vendor-countries'), controller: countries, decoration: InputDecoration(labelText: tr('Delivers to (countries)'), hintText: 'DE, AT', helperText: tr('Empty: any area. Find shops searches a shop only for watches whose area it serves.'), helperMaxLines: 2)),
          const SizedBox(height: AppSpace.sm),
          SwitchListTile(
            key: const ValueKey('vendor-link-only'),
            contentPadding: EdgeInsets.zero,
            value: linkOnly,
            onChanged: (v) => setState(() => linkOnly = v),
            title: Text(tr('Link only')),
            subtitle: Text(tr('Never read automatically (Amazon and others): shown as a link to check in the browser.')),
          ),
          if (error != null) Text(error!, key: const ValueKey('vendor-error'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
      FilledButton(key: const ValueKey('vendor-save'), onPressed: _save, child: Text(tr('Save'))),
    ],
  );
}
