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
              description: tr('The one chosen in Maprisma Settings › AI, shared by every Maprisma app. Price Watch uses it from a later version on, to find products.'),
              trailing: TextButton(
                key: const ValueKey('settings-ai-open'),
                onPressed: () async {
                  final ok = await model.services.openAi();
                  if (!ok && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Maprisma Settings is not installed.'))));
                },
                child: Text(tr('Open')),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: tr('About'),
          children: [
            SettingsItem(title: tr('Maprisma Price Watch'), description: tr('Watches product prices in an area for a while, in the Maprisma family.')),
            SettingsItem(title: tr('Your data'), description: tr('Watches and prices: ~/.local/state/maprisma-price-watch/watch.db; settings: ~/.config/maprisma-price-watch. Nothing leaves this PC but the page requests.')),
          ],
        ),
      ],
    );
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
