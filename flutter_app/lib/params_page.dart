import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/settings.dart';

import 'home.dart';
import 'services.dart';
import 'watch_dialog.dart';
import 'watches_page.dart' show Badge2;

/// Default parameters: named sets; one is the default new watches start from.
class ParamsPage extends StatelessWidget {
  const ParamsPage({super.key, required this.model});
  final PriceModel model;

  Future<void> _remove(BuildContext context, ParamSet s) async {
    if (!await confirmDelete(context, title: trf('Delete {0}?', [s.name]), text: tr('Watches made from it keep their parameters.'))) return;
    model.removeParamSet(s.id);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SettingsPage(
      title: tr('Default parameters'),
      actions: [FilledButton.icon(key: const ValueKey('set-add'), onPressed: () => showParamSetDialog(context, model), icon: const Icon(Icons.add), label: Text(tr('New set')))],
      children: [
        SettingsSection(
          note: tr('A new watch starts from the default set; its dialog can start from any set.'),
          children: [
            for (final s in model.paramSets)
              SettingsItem(
                key: ValueKey('set-${s.id}'),
                leading: Icon(s.isDefault ? Icons.star : Icons.star_outline, size: 20, color: s.isDefault ? scheme.primary : scheme.onSurfaceVariant),
                title: s.name,
                description: paramSummary(model, s),
                onTap: () => showParamSetDialog(context, model, set: s),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (s.isDefault)
                      Badge2(tr('Default'), color: scheme.primary)
                    else
                      TextButton(key: ValueKey('set-make-default-${s.id}'), onPressed: () => model.makeDefault(s.id), child: Text(tr('Make default'))),
                    if (model.paramSets.length > 1)
                      IconButton(key: ValueKey('set-remove-${s.id}'), tooltip: tr('Delete'), onPressed: () => _remove(context, s), icon: Icon(Icons.delete_outline, size: 18, color: scheme.error)),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
