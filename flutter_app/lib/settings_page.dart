import 'dart:io';

import 'package:flutter/material.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';
import 'package:maprisma_ui/settings.dart';
import 'package:maprisma_ui/update.dart';

import 'labels.dart';
import 'runs_page.dart' show batchLine;
import 'services.dart';
import 'skin.dart';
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
  const PriceSettingsPage({super.key, required this.model, required this.settings, required this.onSetting, required this.onOpenParams, this.updater});
  final PriceModel model;
  final Map<String, dynamic> settings;
  final void Function(String key, Object? value) onSetting;
  final VoidCallback onOpenParams;
  final Updater? updater;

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
            SettingsChoice<String>(
              key: const ValueKey('settings-skin'),
              title: tr('App skin'),
              description: tr('Visual accent for cards and borders; Native keeps your desktop theme untouched.'),
              value: normalizeSkin(settings[skinKey] as String?),
              choices: [for (final id in appSkins) (id, skinLabel(id, tr))],
              leading: skinSwatchDot,
              onChanged: (v) => onSetting(skinKey, v),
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
        if (widget.updater case final updater?)
          UpdateSettingsSection(
            updater: updater,
            language: currentLanguage,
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
            SettingsItem(title: tr('Your data'), description: tr('Watches and prices: ~/.local/state/maprisma-price-watch/watch.db; settings: ~/.config/maprisma-price-watch. What Price Watch sends: the page requests to the shops; your search words to the search engines you switched on (DuckDuckGo; with your keys Brave Search and Google; your SearXNG server); the shops’ domains to their registries; with a Safe Browsing key, their addresses to Google; and with Ask AI, your request to the AI helper you chose in Maprisma Settings, which may pass it on to other services (for example a cloud model). Search results are not kept.')),
          ],
        ),
      ],
    );
  }

  Widget _webSearchSection(BuildContext context) {
    final set = model.defaultSet;
    final e = model.engines;
    String state(String engine) => !e.isOn(engine)
        ? tr('Off')
        : e.isSetUp(engine)
        ? tr('Ready')
        : engine == 'searxng'
        ? tr('Switched on, but its address is missing')
        : tr('Switched on, but its key is missing');
    return SettingsSection(
      title: tr('Web search'),
      note: tr('Price Watch asks every search engine you switch on and shows their results together. DuckDuckGo needs no key; Brave and Google need your own free key (none comes with the app), SearXNG the address of a server.'),
      children: [
        SettingsChoice<int>(
          key: const ValueKey('settings-search-area'),
          title: tr('Area for searches and new watches'),
          description: tr('Delivery and currency of the prices; a watch can use another one in its parameters.'),
          value: model.areas.any((a) => a.id == set.areaId) ? set.areaId : model.areas.first.id,
          choices: [for (final a in model.areas) (a.id, a.name)],
          onChanged: (v) => setState(() => model.setDefaultArea(v)),
        ),
        for (final g in engineSetup) ...[
          SettingsToggle(
            key: ValueKey('settings-engine-${g.engine}'),
            title: g.name,
            description: g.engine == 'duckduckgo' ? '${state(g.engine)} · ${g.steps.first}' : state(g.engine),
            value: e.isOn(g.engine),
            onChanged: (v) => setState(() => model.setEngine(g.engine, v)),
          ),
          if (g.fields.isNotEmpty)
            SettingsItem(
              key: ValueKey('settings-engine-${g.engine}-setup'),
              title: g.engine == 'searxng' ? tr('Server address') : g.engine == 'google' ? tr('API key and search engine ID') : tr('API key'),
              description: _engineSaved(e, g.engine),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(key: ValueKey('settings-engine-${g.engine}-help'), onPressed: () => _engineHelp(context, g), child: Text(g.engine == 'searxng' ? tr('How to set it up') : tr('How to get a free key'))),
                  TextButton(key: ValueKey('settings-engine-${g.engine}-edit'), onPressed: () => _engineEdit(context, g), child: Text(e.isSetUp(g.engine) ? tr('Change…') : tr('Set…'))),
                ],
              ),
            ),
        ],
      ],
    );
  }

  String _engineSaved(EngineSettings e, String engine) {
    String end(String k) => k.length <= 4 ? k : k.substring(k.length - 4);
    return switch (engine) {
      'brave' => e.braveKey.isEmpty ? tr('None yet') : trf('Saved, ending in {0}', [end(e.braveKey)]),
      'google' => e.googleKey.isEmpty || e.googleCx.isEmpty ? tr('None yet') : trf('Saved, ending in {0}', [end(e.googleKey)]),
      _ => e.searxngUrl.isEmpty ? tr('None yet') : e.searxngUrl,
    };
  }

  Future<void> _engineHelp(BuildContext context, EngineSetup g) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(g.name),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final t in g.steps) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t)),
            Wrap(
              spacing: 8,
              children: [
                for (final (label, url) in g.links)
                  TextButton(key: ValueKey('engine-link-$url'), onPressed: () => model.services.open(url), child: Text(label)),
              ],
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Close')))],
    ),
  );

  Future<void> _engineEdit(BuildContext context, EngineSetup g) async {
    final e = model.engines;
    final current = {braveKeyMeta: e.braveKey, googleKeyMeta: e.googleKey, googleCxMeta: e.googleCx, searxngMeta: e.searxngUrl};
    final result = await showDialog<Map<String, String>>(context: context, builder: (_) => _EngineDialog(setup: g, current: current));
    if (result == null || !context.mounted) return;
    if (result.isEmpty) {
      model.removeEngine(g.engine);
    } else {
      final why = model.saveEngine(g.engine, result);
      if (why != null) {
        final field = why.contains(':') ? why.substring(why.indexOf(':') + 1) : '';
        final label = g.fields.where((f) => f.$1 == field).map((f) => f.$2).firstOrNull ?? '';
        final text = why == 'not_public'
            ? tr('The server must be reachable on the internet; Price Watch reads only public addresses.')
            : why.startsWith('missing:')
            ? trf('{0} is missing.', [label])
            : field == searxngMeta
            ? tr('That is not an https address of a server')
            : trf('{0} is not valid.', [label]);
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(key: const ValueKey('engine-error'), content: Text(text)));
      }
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

/// One search engine in Settings › Web search: its fields (meta key, label, secret), the steps
/// to get a free key and the pages they name.
typedef EngineSetup = ({String engine, String name, List<(String, String, bool)> fields, List<String> steps, List<(String, String)> links});

/// The engines' set-up, in the interface's language. No key comes with the app: each user
/// brings their own (public code, the services' terms).
List<EngineSetup> get engineSetup => [
  (engine: 'duckduckgo', name: 'DuckDuckGo', fields: [], steps: [
    tr('No key needed. DuckDuckGo answers automated searches only at times (it shows a bot check instead); Price Watch never works around that, the other engines answer then.'),
  ], links: []),
  (engine: 'brave', name: 'Brave Search', fields: [(braveKeyMeta, tr('API key'), true)], steps: [
    tr('1. Open Brave’s API dashboard and create an account.'),
    tr('2. Choose the Free plan of the Search API (about 2,000 searches a month; Brave may ask for a card to prevent abuse, the free plan costs nothing).'),
    tr('3. Under API Keys, create a key and copy it.'),
    tr('4. Press Set…, paste it and press Save.'),
  ], links: [(tr('Open Brave’s API dashboard'), braveKeyPage)]),
  (engine: 'google', name: 'Google', fields: [(googleKeyMeta, tr('API key'), true), (googleCxMeta, tr('Search engine ID'), false)], steps: [
    tr('Google’s official Programmable Search API: real Google results, 100 searches a day free.'),
    tr('1. Create a search engine at Google Programmable Search, choose “Search the entire web” and copy its Search engine ID.'),
    tr('2. On the Custom Search JSON API page press “Get a Key”, pick or create a project and copy the key.'),
    tr('3. Press Set…, paste both and press Save. Google may no longer offer this to new projects; then use Brave.'),
  ], links: [(tr('Create a search engine'), googleEnginePage), (tr('Get a Google API key'), googleKeyPage)]),
  (engine: 'searxng', name: 'SearXNG', fields: [(searxngMeta, tr('Server address (https://…)'), false)], steps: [
    tr('SearXNG combines many search engines and needs no key: enter the address of your own SearXNG server. Its settings must allow the JSON format (search: formats: [html, json]); public servers usually don’t.'),
  ], links: [(tr('SearXNG settings'), searxngPage)]),
];

/// An engine's keys or address: secret fields hidden (empty keeps the saved key), Save, Remove.
/// Pops the values (meta key → text), {} for Remove, null for Cancel.
class _EngineDialog extends StatefulWidget {
  const _EngineDialog({required this.setup, required this.current});
  final EngineSetup setup;
  final Map<String, String> current;
  @override
  State<_EngineDialog> createState() => _EngineDialogState();
}

class _EngineDialogState extends State<_EngineDialog> {
  // a secret field starts empty (the saved key is never shown); an empty one keeps it
  late final fields = {for (final (k, _, secret) in widget.setup.fields) k: TextEditingController(text: secret ? '' : widget.current[k] ?? '')};

  bool get saved => widget.setup.fields.any((f) => (widget.current[f.$1] ?? '').isNotEmpty);

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.setup.name),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Kept in Price Watch’s private database and sent only to this service.'), style: Theme.of(context).textTheme.bodySmall),
          for (final (k, label, secret) in widget.setup.fields) ...[
            const SizedBox(height: 12),
            TextField(
              key: ValueKey('engine-field-$k'),
              controller: fields[k],
              autofocus: k == widget.setup.fields.first.$1,
              obscureText: secret,
              decoration: InputDecoration(labelText: label, helperText: secret && (widget.current[k] ?? '').isNotEmpty ? tr('Empty: the saved key stays') : null),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
      if (saved) TextButton(key: const ValueKey('engine-remove'), onPressed: () => Navigator.pop(context, <String, String>{}), child: Text(tr('Remove'))),
      FilledButton(key: const ValueKey('engine-save'), onPressed: () => Navigator.pop(context, {for (final e in fields.entries) e.key: e.value.text}), child: Text(tr('Save'))),
    ],
  );
}
