/// Desktop notifications after a run with new drops: one per run, grouped ("3 products dropped
/// in price" with the top ones; one drop: "`<product>` now €249.00 (−14 %) at `<shop>`").
///
/// Sent over the session bus with `gdbus` (part of GLib, on every desktop here), in this order:
///
/// 1. through the bar process (`com.maprisma.PriceWatch.Tray`: the KDE/Hyprland tray or the
///    COSMIC applet), which shows it with the buttons **Open** and **Snooze 1 day** and stays
///    alive to receive them (a oneshot timer run can't);
/// 2. else straight to `org.freedesktop.Notifications` without buttons (whoever owns it: the
///    desktop's own, or Maprisma Notifier).
///
/// The texts are the core's (8 languages); the bar process only relays them.
library;

import 'dart:convert';
import 'dart:io';

import 'i18n.dart';
import 'models.dart';
import 'money.dart';
import 'store.dart';

const appName = 'Maprisma Price Watch';
const desktopEntry = 'com.maprisma.PriceWatch';
const notificationIcon = 'com.maprisma.PriceWatch';

/// The bar process's relay on the session bus.
const trayBusName = 'com.maprisma.PriceWatch.Tray';
const trayObjectPath = '/com/maprisma/PriceWatch/Tray';
const trayInterface = 'com.maprisma.PriceWatch.Tray';

/// One drop with the names it is shown with.
final class NamedDrop {
  NamedDrop(this.event, this.title);
  final AlertEvent event;
  final String title;
}

/// What one notification says, and which watches its buttons act on.
final class NotificationText {
  NotificationText({required this.summary, required this.body, required this.watchIds, required this.openWatch});
  final String summary, body;
  final List<int> watchIds;

  /// Open shows this watch (the biggest drop).
  final int openWatch;

  Map<String, Object?> toJson() => {
    'app_name': appName,
    'icon': notificationIcon,
    'desktop_entry': desktopEntry,
    'summary': summary,
    'body': body,
    'watches': watchIds,
    'open': openWatch,
    'actions': [
      ['default', tr('Open')],
      ['open', tr('Open')],
      ['snooze', tr('Snooze 1 day')],
    ],
  };
}

String _price(int minor, String currency) => formatMoney(minor, currency, language: currentLanguage);

/// "−14 %" (a real minus sign).
String percentText(int percent) => '−$percent %';

/// One drop as a line: "`<product>` now €249.00 (−14 %) at `<shop>`".
String dropLine(NamedDrop d) {
  final e = d.event;
  final price = _price(e.newMinor!, e.currency);
  return e.shop.isEmpty
      ? trf('{0} now {1} ({2})', [d.title, price, percentText(e.percent)])
      : trf('{0} now {1} ({2}) at {3}', [d.title, price, percentText(e.percent), e.shop]);
}

/// How many drops a grouped notification names before "and N more".
const groupTop = 3;

/// The notification for [drops] (the muted ones are left out by the caller); null: none.
NotificationText? notificationFor(List<NamedDrop> drops) {
  if (drops.isEmpty) return null;
  final sorted = [...drops]..sort((a, b) {
    final r = b.event.percent.compareTo(a.event.percent);
    return r != 0 ? r : a.event.watchId.compareTo(b.event.watchId);
  });
  final watches = <int>[];
  for (final d in sorted) {
    if (!watches.contains(d.event.watchId)) watches.add(d.event.watchId);
  }
  if (sorted.length == 1) {
    final e = sorted.single.event;
    return NotificationText(
      summary: dropLine(sorted.single),
      body: e.oldMinor == null ? '' : trf('Before: {0}', [_price(e.oldMinor!, e.currency)]),
      watchIds: watches,
      openWatch: e.watchId,
    );
  }
  final lines = [for (final d in sorted.take(groupTop)) dropLine(d)];
  if (sorted.length > groupTop) lines.add(trf('and {0} more', [sorted.length - groupTop]));
  return NotificationText(
    summary: trf('{0} products dropped in price', [sorted.length]),
    body: lines.join('\n'),
    watchIds: watches,
    openWatch: sorted.first.event.watchId,
  );
}

/// A string in GVariant's text form (what `gdbus call` reads): single quotes, with \ and '
/// escaped and control characters as \uXXXX.
String gvariantString(String s) {
  final out = StringBuffer("'");
  for (final rune in s.runes) {
    if (rune == 0x5c) {
      out.write(r'\\');
    } else if (rune == 0x27) {
      out.write(r"\'");
    } else if (rune < 0x20 || rune == 0x7f) {
      out.write('\\u${rune.toRadixString(16).padLeft(4, '0')}');
    } else {
      out.writeCharCode(rune);
    }
  }
  out.write("'");
  return out.toString();
}

/// Runs a program (argv, no shell) and gives its result; tests fake it.
typedef ProcessRunner = Future<ProcessResult> Function(String executable, List<String> arguments);

Future<ProcessResult> _run(String executable, List<String> arguments) => Process.run(executable, arguments);

/// Sends notifications through the bar process or plainly (see the library comment).
final class Notifier {
  Notifier({ProcessRunner? run, this.gdbus = 'gdbus'}) : _runner = run ?? _run;
  final ProcessRunner _runner;
  final String gdbus;

  /// The `gdbus call` arguments that hand [n] to the bar process.
  List<String> trayArgs(NotificationText n) => [
    'call', '--session', '--timeout', '5',
    '--dest', trayBusName, '--object-path', trayObjectPath,
    '--method', '$trayInterface.Notify', gvariantString(jsonEncode(n.toJson())),
  ];

  /// The `gdbus call` arguments of a plain notification (no buttons: nobody would hear them).
  List<String> plainArgs(NotificationText n) => [
    'call', '--session', '--timeout', '5',
    '--dest', 'org.freedesktop.Notifications', '--object-path', '/org/freedesktop/Notifications',
    '--method', 'org.freedesktop.Notifications.Notify',
    gvariantString(appName), '0', gvariantString(notificationIcon), gvariantString(n.summary), gvariantString(n.body),
    '@as []',
    "{'desktop-entry': <${gvariantString(desktopEntry)}>, 'category': <'x-maprisma.price-drop'>, 'urgency': <byte 1>}",
    'int32 -1',
  ];

  /// Shows [n]: 'tray' (with buttons), 'plain', or 'failed'.
  Future<String> send(NotificationText n) async {
    try {
      final viaTray = await _runner(gdbus, trayArgs(n));
      if (viaTray.exitCode == 0) return 'tray';
      final plain = await _runner(gdbus, plainArgs(n));
      return plain.exitCode == 0 ? 'plain' : 'failed';
    } on ProcessException {
      return 'failed';
    }
  }
}

/// After a batch: one notification for its drops that aren't muted (snoozed, alerts off) and
/// weren't shown yet; they are marked notified when it went out. Returns how it went: none ·
/// tray · plain · failed.
Future<String> notifyDrops(PriceStore store, Iterable<AlertEvent> drops, Notifier notifier) async {
  final fresh = [for (final d in drops) if (!d.muted && !d.notified && d.newMinor != null) d];
  final named = [
    for (final d in fresh)
      if (store.watch(d.watchId) case final w?) NamedDrop(d, w.title),
  ];
  final text = notificationFor(named);
  if (text == null) return 'none';
  final how = await notifier.send(text);
  if (how != 'failed') store.markNotified([for (final d in named) d.event.id]);
  return how;
}
