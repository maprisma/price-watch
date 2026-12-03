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
import 'trust.dart';

const appName = 'Maprisma Price Watch';
const desktopEntry = 'com.maprisma.PriceWatch';
const notificationIcon = 'com.maprisma.PriceWatch';

/// The bar process's relay on the session bus.
const trayBusName = 'com.maprisma.PriceWatch.Tray';
const trayObjectPath = '/com/maprisma/PriceWatch/Tray';
const trayInterface = 'com.maprisma.PriceWatch.Tray';

/// One drop with the names it is shown with.
final class NamedDrop {
  NamedDrop(this.event, this.title, {this.trust});
  final AlertEvent event;
  final String title;

  /// The level of the shop it dropped at (the notification says "Review advised" or the
  /// source's warning).
  final TrustAssessment? trust;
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

/// [s] as plain notification text: notification servers read markup (`<b>`, `<a>`, `<img>`) and
/// entities in a body, and a product's title or shop name comes from a web page. `<`, `>` and `&`
/// become look-alikes that mean nothing to them, control characters spaces (newlines too unless
/// [lines]), and it is cut to [max] characters.
String plainText(String s, int max, {bool lines = false}) {
  final out = StringBuffer();
  var n = 0;
  for (final rune in s.runes) {
    if (n >= max) {
      out.write('…');
      break;
    }
    out.write(switch (rune) {
      0x3c => '‹',
      0x3e => '›',
      0x26 => '＆',
      0x0a when lines => '\n',
      < 0x20 || 0x7f || >= 0x80 && < 0xa0 || 0x2028 || 0x2029 => ' ',
      _ => String.fromCharCode(rune),
    });
    n++;
  }
  return out.toString();
}

/// Longest product title or shop name a notification names.
const _nameMax = 120;

/// One drop as a line: "`<product>` now €249.00 (−14 %) at `<shop>`".
String dropLine(NamedDrop d) {
  final e = d.event;
  final price = _price(e.newMinor!, e.currency);
  final title = plainText(d.title, _nameMax), shop = plainText(e.shop, _nameMax);
  final line = shop.isEmpty
      ? trf('{0} now {1} ({2})', [title, price, percentText(e.percent)])
      : trf('{0} now {1} ({2}) at {3}', [title, price, percentText(e.percent), shop]);
  final t = d.trust;
  if (!trustWorthMentioning(t)) return line;
  return '$line · ${t!.security != null ? tr('Security warning') : t.level.label}';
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
      summary: plainText(dropLine(sorted.single), 400),
      body: plainText([
        if (e.oldMinor != null) trf('Before: {0}', [_price(e.oldMinor!, e.currency)]),
        if (trustWorthMentioning(sorted.single.trust)) trustNotice(sorted.single.trust),
      ].join('\n'), 1000, lines: true),
      watchIds: watches,
      openWatch: e.watchId,
    );
  }
  final lines = [for (final d in sorted.take(groupTop)) dropLine(d)];
  if (sorted.length > groupTop) lines.add(trf('and {0} more', [sorted.length - groupTop]));
  return NotificationText(
    summary: trf('{0} products dropped in price', [sorted.length]),
    body: plainText(lines.join('\n'), 1600, lines: true),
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

/// The most watches one notification names (the bar's relay limit, relay.rs MAX_WATCHES).
const maxNotificationWatches = 100;

/// Delivery gives up on a drop after this many failed attempts or when it is this old.
const maxAttempts = 8;
const maxAge = Duration(hours: 24);

/// When a drop that failed [attempts] times may be tried again: 1, 2, 4, … minutes, at most an hour.
Duration retryAfter(int attempts) => Duration(minutes: attempts <= 0 ? 0 : (1 << (attempts - 1)).clamp(1, 60));

/// The notification queue: every drop that is neither muted, nor notified, nor given up
/// (from this run or an earlier one that failed or was killed) is shown in one notification.
/// Each watch is read again first: deleted → given up, snoozed or alerts off now → muted. A
/// failed send is recorded and retried later (retryAfter), given up after [maxAttempts] or
/// [maxAge]. Returns: none · tray · plain · failed · waiting (a retry isn't due yet).
Future<String> deliverPending(PriceStore store, Notifier notifier, DateTime now) async {
  final ready = <NamedDrop>[];
  var waiting = false;
  for (final d in store.pendingAlerts()) {
    final w = store.watch(d.watchId);
    if (w == null || d.newMinor == null || now.difference(d.at) > maxAge || d.attempts >= maxAttempts) {
      store.giveUp([d.id]);
    } else if (w.snoozed(now) || !w.notify) {
      store.mute([d.id]);
    } else if (d.lastAttemptAt != null && now.isBefore(d.lastAttemptAt!.add(retryAfter(d.attempts)))) {
      waiting = true;
    } else {
      final shopId = d.offerId == null ? null : store.offerShop(d.offerId!);
      ready.add(NamedDrop(d, w.title, trust: shopId == null ? null : assessShop(store, shopId, now: now)));
    }
  }
  if (ready.isEmpty) return waiting ? 'waiting' : 'none';
  // At least once: the attempt is counted before sending, so a crash between showing and
  // marking may show a drop twice, but never loses it and still uses up its retries.
  var how = 'none';
  for (final chunk in chunksByWatch(ready)) {
    final ids = [for (final d in chunk) d.event.id];
    store.recordAttempts(ids, now);
    final sent = await notifier.send(notificationFor(chunk)!);
    if (sent != 'failed') store.markNotified(ids);
    // one failed part makes the whole delivery 'failed'
    how = how == 'failed' ? how : sent;
  }
  return how;
}

/// [drops] split so that no notification names more than [maxNotificationWatches] watches
/// (the bar's relay refuses more; a refused one would fall back to a plain notification
/// without buttons). The drops of one watch stay together.
List<List<NamedDrop>> chunksByWatch(List<NamedDrop> drops) {
  final byWatch = <int, List<NamedDrop>>{};
  for (final d in drops) {
    (byWatch[d.event.watchId] ??= []).add(d);
  }
  final out = <List<NamedDrop>>[];
  var current = <NamedDrop>[];
  var watches = 0;
  for (final group in byWatch.values) {
    if (watches == maxNotificationWatches) {
      out.add(current);
      current = [];
      watches = 0;
    }
    current.addAll(group);
    watches++;
  }
  if (current.isNotEmpty) out.add(current);
  return out;
}
