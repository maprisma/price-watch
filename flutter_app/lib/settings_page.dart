import 'dart:io';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'labels.dart';
import 'runs_page.dart' show batchLine;
import 'services.dart';
import 'settings_widgets.dart';
import 'theme.dart';
import 'watch_dialog.dart' show paramSummary;

/// The timer's state in words.
String timerText(TimerStatus? t) => switch (t?.state) {
  null => tr('Asking systemd…'),
  'on' => tr('On: every minute the timer checks the watches that are due, also while this window is closed.'),
  'off' => tr('Off: checks run only when you press Check now or Check all now.'),
  'not_installed' => tr('The timer is not installed: run tools/install-local.'),
  _ => trf('systemd can’t be asked: {0}', [t!.error]),
};

/// Settings: the family's Window section (Language, Corners, Appearance, F12), checks
/// (politeness), background checks (the systemd user timer, its state, the last run, the next
/// check, Pause all, the bar icon), the default parameter sets, AI (a link to Maprisma
/// Settings) and About.
class PriceSettingsPage extends StatefulWidget {
  const PriceSettingsPage({super.key, required this.model, required this.settings, required this.onSetting, required this.onOpenParams});
  final PriceModel model;
  final Map<String, dynamic> settings;
  final void Function(String key, Object? value) onSetting;
  final VoidCallback onOpenParams;

  @override
  State<PriceSettingsPage> createState() => _PriceSettingsPageState();
}

class _PriceSettingsPageState extends State<PriceSettingsPage> {
  PriceModel get model => widget.model;
  Map<String, dynamic> get settings => widget.settings;
  void Function(String key, Object? value) get onSetting => widget.onSetting;
  VoidCallback get onOpenParams => widget.onOpenParams;

  @override
  void initState() {
    super.initState();
    model.refreshTimer();
  }

  Future<void> _background(bool on) async {
    final t = await model.setBackground(on);
    if (!mounted) return;
    if (t.error.isNotEmpty || !t.installed) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(timerText(t))));
    } else {
      onSetting('background_checks', on);
    }
  }

  @override
  Widget build(BuildContext context) {
    final politeness = settings['politeness_seconds'] as int;
    final defaultSet = model.defaultSet;
    return SettingsPage(
      title: tr('Settings'),
      children: [
        SettingsSection(
          title: tr('Window'),
          children: [
            SettingsChoice<String>(
              key: const ValueKey('settings-language'),
              title: tr('Language'),
              value: settings['language'] as String? ?? 'auto',
              choices: [
                ('auto', trf('System ({0})', [languageNames[systemLanguage(Platform.environment)]])),
                for (final e in languageNames.entries) (e.key, e.value),
              ],
              onChanged: (v) => onSetting('language', v),
            ),
            SettingsChoice<String>(
              key: const ValueKey('settings-appearance'),
              title: tr('Appearance'),
              description: tr('Light and Dark keep the desktop’s accent colour and corners.'),
              value: settings['appearance'] as String? ?? 'desktop',
              choices: [('desktop', tr('Follow the desktop')), ('light', tr('Light')), ('dark', tr('Dark'))],
              onChanged: (v) => onSetting('appearance', v),
            ),
            SettingsChoice<String>(
              key: const ValueKey('settings-corners'),
              title: tr('Corners'),
              value: settings['corners'] as String? ?? 'desktop',
              choices: [
                ('desktop', tr('Like the desktop')),
                ('slight', trf('Slightly rounded ({0} px)', [slightRadius])),
                ('rounded', trf('Rounded ({0} px)', [roundedRadius])),
                ('square', tr('Square')),
              ],
              onChanged: (v) => onSetting('corners', v),
            ),
            SettingsToggle(
              key: const ValueKey('settings-screenshot-key'),
              title: tr('F12 saves a screenshot'),
              description: tr('A picture of this window goes to ~/Pictures/Maprisma Price Watch; then you can add a note about what is wrong, saved next to it.'),
              value: settings['screenshot_key'] != false,
              onChanged: (v) => onSetting('screenshot_key', v),
            ),
          ],
        ),
        SettingsSection(
          title: tr('Checks'),
          note: tr('Pages are read as MaprismaPriceWatch/0.1, only over https, and never from addresses in your own network. Automatic checks follow each shop’s robots.txt.'),
          children: [
            SettingsSlider(
              key: const ValueKey('settings-politeness'),
              title: tr('Pause between requests to one shop'),
              description: tr('One request per shop at a time; shared by all watches.'),
              value: politeness.toDouble(),
              min: 2,
              max: 30,
              divisions: 28,
              label: (v) => trf('{0} s', [v.round()]),
              onChangeEnd: (v) => onSetting('politeness_seconds', v.round()),
            ),
          ],
        ),
        _webSearchSection(context),
        _trustSection(context),
        _backgroundSection(context),
        SettingsSection(
          title: tr('Default parameters'),
          children: [
            SettingsItem(
              key: const ValueKey('settings-params'),
              title: trf('{0} (default)', [defaultSet.name]),
              description: paramSummary(model, defaultSet),
              trailing: TextButton(key: const ValueKey('settings-params-open'), onPressed: onOpenParams, child: Text(tr('Edit the sets'))),
            ),
          ],
        ),
        SettingsSection(
          title: tr('AI'),
          children: [
            SettingsItem(
              key: const ValueKey('settings-ai'),
              title: tr('AI helper'),
              description: tr('The one chosen in Maprisma Settings › AI, shared by every Maprisma app; there web search is switched on too. Ask AI uses it to find products.'),
              trailing: TextButton(
                key: const ValueKey('settings-ai-open'),
                onPressed: () async {
                  final ok = await model.services.openAi();
                  if (!ok && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Maprisma Settings is not installed.'))));
                },
                child: Text(tr('Open')),
              ),
            ),
            SettingsToggle(
              key: const ValueKey('settings-ai-debug'),
              title: tr('Keep a debug log of Ask AI'),
              description: tr('What was sent to the AI, also kept for 24 hours in ~/.local/state/maprisma-price-watch/ai-log.jsonl (only you can read it). Off: only in memory, for this session.'),
              value: settings['ai_debug_log'] == true,
              onChanged: (v) {
                onSetting('ai_debug_log', v);
                model.services.search?.pruneDebugLog();
              },
            ),
          ],
        ),
        SettingsSection(
          title: tr('About'),
          children: [
            SettingsItem(title: tr('Maprisma Price Watch'), description: tr('Watches product prices in an area for a while, in the Maprisma family.')),
            SettingsItem(
              key: const ValueKey('settings-manual'),
              leading: const Icon(Icons.menu_book_outlined, size: 20),
              title: tr('Manual'),
              description: tr('The user manual (PDF) in the window’s language'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () {
                if (!model.services.openManual(currentLanguage)) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('The manual is not there'))));
                }
              },
            ),
            SettingsItem(title: tr('Your data'), description: tr('Watches and prices: ~/.local/state/maprisma-price-watch/watch.db; settings: ~/.config/maprisma-price-watch. What leaves this PC: the page requests to the shops; your search words to DuckDuckGo and, with your key, to Brave Search; the shops’ domains to their registries; with a Safe Browsing key, their addresses to Google; and with Ask AI, your request to the AI helper you chose in Maprisma Settings. Search results are not kept.')),
          ],
        ),
      ],
    );
  }

  Widget _webSearchSection(BuildContext context) {
    final key = model.braveKey;
    final set = model.defaultSet;
    return SettingsSection(
      title: tr('Web search'),
      note: tr('A search asks DuckDuckGo first. When DuckDuckGo refuses it, Brave Search answers with this key (yours, free for about 2,000 searches a month); it is sent only to Brave.'),
      children: [
        SettingsChoice<int>(
          key: const ValueKey('settings-search-area'),
          title: tr('Area for searches and new watches'),
          description: tr('Delivery and currency of the prices; a watch can use another one in its parameters.'),
          value: model.areas.any((a) => a.id == set.areaId) ? set.areaId : model.areas.first.id,
          choices: [for (final a in model.areas) (a.id, a.name)],
          onChanged: (v) => setState(() => model.setDefaultArea(v)),
        ),
        SettingsItem(
          key: const ValueKey('settings-brave'),
          title: tr('Brave Search API key'),
          description: key.isEmpty ? tr('No key: only DuckDuckGo is asked') : tr('Key saved: Brave answers when DuckDuckGo refuses'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(key: const ValueKey('settings-brave-get'), onPressed: () => model.services.open(braveKeyPage), child: Text(tr('Get a free key at Brave'))),
              TextButton(key: const ValueKey('settings-brave-edit'), onPressed: () => _braveKey(context), child: Text(key.isEmpty ? tr('Set…') : tr('Change…'))),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _braveKey(BuildContext context) async {
    final result = await showDialog<String>(context: context, builder: (_) => _BraveKeyDialog(current: model.braveKey));
    if (result == null || !context.mounted) return;
    if (!model.setBraveKey(result)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('That is not a Brave Search API key'))));
    }
    setState(() {});
  }

  Widget _trustSection(BuildContext context) {
    final key = model.safeBrowsingKey;
    final days = settings['trust_refresh_days'] as int? ?? 7;
    const choices = [1, 3, 7, 14, 30];
    return SettingsSection(
      title: tr('Shop trust'),
      note: tr('Google Safe Browsing is off until you enter a key. With a key, the addresses of the shops’ home and product pages go to Google to be checked. Google’s free API is for non-commercial use.'),
      children: [
        SettingsToggle(
          key: const ValueKey('settings-trust-checks'),
          title: tr('Look up shops during checks'),
          description: tr('The domain’s age from its registry (only the domain is sent), the Impressum on the shop’s home page, and Safe Browsing with a key. Payment and prices are always compared.'),
          value: settings['trust_checks'] != false,
          onChanged: (v) => onSetting('trust_checks', v),
        ),
        SettingsChoice<int>(
          key: const ValueKey('settings-trust-days'),
          title: tr('Look again after'),
          description: tr('What was found holds this long; Check again on a shop looks at once.'),
          value: choices.contains(days) ? days : 7,
          choices: [for (final d in choices) (d, d == 1 ? tr('1 day') : trf('{0} days', [d]))],
          onChanged: (v) => onSetting('trust_refresh_days', v),
        ),
        SettingsItem(
          key: const ValueKey('settings-safe-browsing'),
          title: tr('Google Safe Browsing key'),
          description: key.isEmpty ? tr('Off') : trf('On: key ending in {0}', [key.length <= 4 ? key : key.substring(key.length - 4)]),
          trailing: TextButton(key: const ValueKey('settings-safe-browsing-edit'), onPressed: () => _safeBrowsingKey(context), child: Text(key.isEmpty ? tr('Set…') : tr('Change…'))),
        ),
      ],
    );
  }

  Future<void> _safeBrowsingKey(BuildContext context) async {
    final result = await showDialog<String>(context: context, builder: (_) => _SafeBrowsingDialog(current: model.safeBrowsingKey));
    if (result != null) setState(() => model.setSafeBrowsingKey(result));
  }

  Widget _backgroundSection(BuildContext context) {
    final t = model.timer;
    final on = t == null ? settings['background_checks'] == true : t.state == 'on';
    final usable = t != null && t.error.isEmpty && t.installed && !model.timerBusy;
    final last = model.batches.where((b) => b.finishedAt != null).firstOrNull;
    final paused = settings['checks_paused'] == true;
    final next = paused || !on ? null : nextDue(model.watches, model.now);
    return SettingsSection(
      title: tr('Background checks'),
      note: tr('A systemd timer in your session (never system-wide); it runs while you are logged in and doesn’t wake the PC. After sleep each overdue watch is checked once.'),
      children: [
        SettingsToggle(
          key: const ValueKey('settings-background'),
          title: tr('Check while the window is closed'),
          description: timerText(t),
          value: on,
          onChanged: usable ? _background : null,
        ),
        SettingsToggle(
          key: const ValueKey('settings-pause-all'),
          title: tr('Pause all checks'),
          description: tr('The timer checks nothing until you resume; Check now still works.'),
          value: paused,
          onChanged: (v) => onSetting('checks_paused', v),
        ),
        SettingsItem(
          key: const ValueKey('settings-last-run'),
          title: tr('Last run'),
          description: last == null ? tr('None yet') : '${stamp(last.finishedAt!)} · ${batchLine(last)}',
        ),
        SettingsItem(
          key: const ValueKey('settings-next-due'),
          title: tr('Next check'),
          description: paused
              ? tr('Paused')
              : !on
              ? tr('Only when you check')
              : next == null
              ? tr('Nothing due: every watch is paused, over or without pages')
              : '${stamp(next)} (${fromNow(next, model.now)})',
        ),
        SettingsItem(
          key: const ValueKey('settings-bar-icon'),
          title: tr('Bar icon'),
          description: tr('COSMIC: add Maprisma Price Watch in the panel’s applets. KDE and Hyprland: the tray starts at login. A click opens or closes this window; the icon shows runs, new drops and pages that could not be read, and its notifications have Open and Snooze 1 day.'),
        ),
      ],
    );
  }
}

/// The Safe Browsing key: entered hidden, saved, or removed (Turn off).
class _SafeBrowsingDialog extends StatefulWidget {
  const _SafeBrowsingDialog({required this.current});
  final String current;
  @override
  State<_SafeBrowsingDialog> createState() => _SafeBrowsingDialogState();
}

class _SafeBrowsingDialogState extends State<_SafeBrowsingDialog> {
  late final controller = TextEditingController(text: widget.current);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Google Safe Browsing key')),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('An API key of the Safe Browsing Lookup API (v4) from the Google Cloud console. It is kept in Price Watch’s private database.'), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          TextField(key: const ValueKey('safe-browsing-field'), controller: controller, autofocus: true, obscureText: true, decoration: InputDecoration(labelText: tr('Key'))),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
      if (widget.current.isNotEmpty) TextButton(key: const ValueKey('safe-browsing-remove'), onPressed: () => Navigator.pop(context, ''), child: Text(tr('Turn off'))),
      FilledButton(key: const ValueKey('safe-browsing-save'), onPressed: () => Navigator.pop(context, controller.text), child: Text(tr('Save'))),
    ],
  );
}

class _BraveKeyDialog extends StatefulWidget {
  const _BraveKeyDialog({required this.current});
  final String current;
  @override
  State<_BraveKeyDialog> createState() => _BraveKeyDialogState();
}

class _BraveKeyDialogState extends State<_BraveKeyDialog> {
  late final controller = TextEditingController(text: widget.current);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Brave Search API key')),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('A key of the Brave Search API (free plan) from api-dashboard.search.brave.com. It is kept in Price Watch’s private database and sent only to Brave.'), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          TextField(key: const ValueKey('brave-field'), controller: controller, autofocus: true, obscureText: true, decoration: InputDecoration(labelText: tr('Key'))),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
      if (widget.current.isNotEmpty) TextButton(key: const ValueKey('brave-remove'), onPressed: () => Navigator.pop(context, ''), child: Text(tr('Remove'))),
      FilledButton(key: const ValueKey('brave-save'), onPressed: () => Navigator.pop(context, controller.text), child: Text(tr('Save'))),
    ],
  );
}
