// Ask AI (step 4) in the window: prompt → list → Define watch → the list stays → Back; with a
// fake helper and fake shops (no network, no real helper).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide TestWindow;
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'helpers.dart';

/// Until the running search is over (its fake pages and helper answer).
Future<void> searchDone(WidgetTester tester, TestWindow w) async {
  for (var i = 0; i < 60 && w.search.job != null; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
  await settle(tester);
}

Future<SearchSession> ask(WidgetTester tester, TestWindow w, String request) async {
  await openAskPage(tester);
  await settle(tester);
  await tester.enterText(find.byKey(const ValueKey('ask-request')), request);
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('ask-search')));
  await tester.pump();
  await searchDone(tester, w);
  return w.store.searchSession(w.store.searchSessions().first.id)!;
}

SearchProduct product(TestWindow w, int sessionId, String model) => w.store.searchSession(sessionId)!.products.firstWhere((p) => p.model == model);

void main() {
  testWidgets('prompt → list → Define watch → the list stays → Back → prompt → watches', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1400));
    await openAskPage(tester);
    await settle(tester);
    expect(find.byKey(const ValueKey('ask-prompt')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('ask-request')), 'Look for a nylon string guitar for around 1000 euro');
    await tester.pump();
    // the app's reading, before the search
    expect(find.descendant(of: find.byKey(const ValueKey('chip-category')), matching: find.text('nylon string guitar')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('chip-budget')), matching: find.text('≈ €1,000.00 ± 15 %')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('chip-area')), matching: find.text('Germany · EUR')), findsOneWidget);
    // where it goes, named before Search, with the warning that is always shown
    const warning = 'may pass your request on to other services (for example a cloud model); Maprisma Price Watch cannot check this.';
    final destination = find.byKey(const ValueKey('ask-destination'));
    expect(find.descendant(of: destination, matching: find.text('Sent to Claude Code.')), findsOneWidget);
    expect(find.descendant(of: destination, matching: find.textContaining('Claude Code $warning')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ask-search')));
    await tester.pump();
    await searchDone(tester, w);
    final s = w.store.searchSessions().single;
    expect(find.byKey(ValueKey('ask-session-${s.id}')), findsOneWidget);
    // Search again names it too
    expect(find.text('Sent to Claude Code. Claude Code $warning'), findsOneWidget);
    expect(w.asked.single.$3, isTrue);
    expect(w.asked.single.$2, contains('nylon string guitar for around 1000 euro'));
    final yamaha = product(w, s.id, 'C40II'), cordoba = product(w, s.id, 'C10'), alhambra = product(w, s.id, '4P');
    // grouped by product, sorted by the best checked price
    final ys = tester.getTopLeft(find.byKey(ValueKey('product-${yamaha.id}'))).dy;
    final cs = tester.getTopLeft(find.byKey(ValueKey('product-${cordoba.id}'))).dy;
    final as = tester.getTopLeft(find.byKey(ValueKey('product-${alhambra.id}'))).dy;
    expect(ys < cs && cs < as, isTrue);
    expect(find.text('from €993.90 · musik.example · within your budget'), findsOneWidget);
    final mismatch = yamaha.offers.firstWhere((o) => o.url.contains('other.example'));
    expect(find.descendant(of: find.byKey(ValueKey('offer-${mismatch.id}')), matching: find.textContaining('Price not confirmed')), findsOneWidget);
    expect(find.textContaining('checked 10:00'), findsWidgets);
    expect(find.byKey(const ValueKey('ai-pill')), findsOneWidget);

    // Define watch: the dialog is filled in; Save makes the watch
    final watches = w.store.watches().length;
    await tester.tap(find.byKey(ValueKey('product-define-${yamaha.id}')));
    await settle(tester);
    expect(find.text('Define watch'), findsWidgets);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('watch-title'))).controller!.text, 'Yamaha C40 II');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('watch-model'))).controller!.text, 'C40II');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('watch-gtin'))).controller!.text, '4006381333931');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('watch-urls'))).controller!.text.split('\n').first, 'https://musik.example/yamaha-c40ii');
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    expect(w.store.watches().length, watches + 1);
    final saved = w.store.watches().last;
    expect([saved.title, saved.areaId, saved.dropRule.kind, saved.seedUrls.length], ['Yamaha C40 II', 1, 'any', 3]);
    // the list stays; the product says Watching, the others can still be defined
    expect(find.byKey(ValueKey('ask-session-${s.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('product-watching-${yamaha.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('product-define-${cordoba.id}')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('product-define-${cordoba.id}')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    expect(find.byKey(ValueKey('product-watching-${cordoba.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('ask-session-${s.id}')), findsOneWidget);
    // a cancelled dialog makes nothing
    await tester.tap(find.byKey(ValueKey('product-define-${alhambra.id}')));
    await settle(tester);
    await key(tester, LogicalKeyboardKey.escape);
    expect(w.store.watches().length, watches + 2);
    expect(find.byKey(ValueKey('product-define-${alhambra.id}')), findsOneWidget);

    // Esc: the list → the prompt (the earlier search listed) → the watches
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('ask-prompt')), findsOneWidget);
    expect(find.byKey(ValueKey('session-${s.id}')), findsOneWidget);
    expect(find.textContaining('2 watched'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.escape);
    expect(find.byKey(const ValueKey('watches-page')), findsOneWidget);
    // and back: the request is still there; the session opens again, no new search
    await openAskPage(tester);
    await settle(tester);
    expect(tester.widget<TextField>(find.byKey(const ValueKey('ask-request'))).controller!.text, 'Look for a nylon string guitar for around 1000 euro');
    await tester.tap(find.byKey(ValueKey('session-${s.id}')));
    await settle(tester);
    expect(find.byKey(ValueKey('product-watching-${yamaha.id}')), findsOneWidget);
    expect(w.asked.length, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Open watch shows it; Ask AI comes back to the same list; Search again is a new session', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1400));
    final s = await ask(tester, w, 'nylon guitar around 1000 euro');
    final yamaha = product(w, s.id, 'C40II');
    await tester.tap(find.byKey(ValueKey('product-define-${yamaha.id}')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('watch-save')));
    await settle(tester);
    final watchId = product(w, s.id, 'C40II').watchId!;
    await tester.tap(find.byKey(ValueKey('product-open-watch-${yamaha.id}')));
    await settle(tester);
    expect(find.byKey(const ValueKey('watches-page')), findsOneWidget);
    expect(w.state(tester).model.selected, watchId);
    await openAskPage(tester, session: s.id);
    expect(find.byKey(ValueKey('ask-session-${s.id}')), findsOneWidget);
    // a changed budget for Search again
    await tester.tap(find.byKey(const ValueKey('chip-budget')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('budget-kind')));
    await settle(tester);
    await tester.tap(find.text('At most').last);
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('budget-amount')), '1100');
    await tester.tap(find.byKey(const ValueKey('budget-ok')));
    await settle(tester);
    expect(find.text('≤ €1,100.00'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ask-again')));
    await tester.pump();
    await searchDone(tester, w);
    final sessions = w.store.searchSessions();
    expect(sessions.length, 2);
    expect(w.store.searchSession(sessions.first.id)!.constraints.budgetKind, 'under');
    expect(find.byKey(ValueKey('ask-session-${sessions.first.id}')), findsOneWidget);
    expect(w.asked.length, 2);
    // the old one deleted from the prompt; its watch stays
    await key(tester, LogicalKeyboardKey.escape);
    await tester.tap(find.byKey(ValueKey('session-delete-${s.id}')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('confirm-delete')));
    await settle(tester);
    expect(w.store.searchSession(s.id), isNull);
    expect(w.store.watch(watchId), isNotNull);
    expect(find.byKey(ValueKey('session-${s.id}')), findsNothing);
  });

  testWidgets('without web search: suggestions, browser search links, a pasted page is read', (tester) async {
    final w = await openWindow(tester, size: const Size(1280, 1200), webSearch: false);
    await openAskPage(tester);
    await settle(tester);
    expect(find.byKey(const ValueKey('ask-web-off')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ask-open-ai')));
    expect(w.opened.last, 'maprisma-settings --page ai');
    final s = await ask(tester, w, 'nylon guitar around 1000 euro');
    expect(w.asked.single.$3, isFalse);
    expect(s.mode, 'suggest');
    expect(find.byKey(const ValueKey('ask-suggest-note')), findsOneWidget);
    final yamaha = product(w, s.id, 'C40II');
    await tester.tap(find.byKey(ValueKey('product-search-${yamaha.id}-Yamaha C40II Konzertgitarre')));
    expect(w.opened.last, 'https://duckduckgo.com/?q=Yamaha+C40II+Konzertgitarre');
    await tester.enterText(find.byKey(ValueKey('product-paste-${yamaha.id}')), 'https://musik.example/yamaha-c40ii');
    await tester.tap(find.byKey(ValueKey('product-add-${yamaha.id}')));
    await settle(tester);
    await settle(tester);
    expect(product(w, s.id, 'C40II').best!.comparedMinor, 99390);
    expect(find.text('from €993.90 · musik.example · within your budget'), findsOneWidget);
    // an address that is no page: said so, nothing added
    await tester.enterText(find.byKey(ValueKey('product-paste-${yamaha.id}')), 'http://musik.example/x');
    await tester.tap(find.byKey(ValueKey('product-add-${yamaha.id}')));
    await settle(tester);
    expect(find.text('Only https:// addresses can be read.'), findsOneWidget);
    expect(product(w, s.id, 'C40II').offers.length, 1);
  });

  testWidgets('cancel while the helper is asked: stopped, nothing read; the AI log shows the prompt', (tester) async {
    final gate = Completer<void>();
    final w = await openWindow(tester, askGate: gate);
    await openAskPage(tester);
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('ask-request')), 'nylon guitar around 1000 euro');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ask-search')));
    // the progress bar moves: no settling while it runs
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const ValueKey('ask-progress')), findsOneWidget);
    expect(find.text('Asking Claude Code…'), findsOneWidget);
    expect(w.state(tester).model.busy, isTrue);
    await tester.tap(find.byKey(const ValueKey('ask-cancel')));
    await tester.pump();
    gate.complete();
    await searchDone(tester, w);
    expect(find.byKey(const ValueKey('ask-cancelled')), findsOneWidget);
    expect(w.transport.urls.where((u) => u.contains('gitarren')), isEmpty);
    await tester.tap(find.byKey(const ValueKey('ai-pill')));
    await settle(tester);
    expect(find.byKey(const ValueKey('ai-log')), findsOneWidget);
    expect(find.textContaining('cancelled'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('ai-log-close')));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Search and Enter stay disabled while no helper is named; resume refreshes', (tester) async {
    final gate = Completer<void>();
    var states = <Map<String, dynamic>>[];
    final w = await openWindow(
      tester,
      size: const Size(1280, 1200),
      helperStatesOverride: () async {
        await gate.future;
        return states;
      },
    );
    await openAskPage(tester);
    await tester.enterText(find.byKey(const ValueKey('ask-request')), 'nylon guitar around 1000 euro');
    await tester.pump();
    // probe still running: no destination named, Search disabled, Enter refused
    expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('ask-search'))).onPressed, isNull);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(w.asked, isEmpty);

    // probe completes with no ready helper: stays disabled
    gate.complete();
    await settle(tester);
    expect(find.byKey(const ValueKey('ask-helper-issue')), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('ask-search'))).onPressed, isNull);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await settle(tester);
    expect(w.asked, isEmpty);

    // helper becomes ready and user returns from Maprisma Settings: refreshed and enabled
    states = [
      {'id': 'claude', 'name': 'Claude Code', 'installed': true, 'signed_in': true, 'local': false},
    ];
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(find.byKey(const ValueKey('ask-helper-issue')), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('ask-destination')), matching: find.text('Sent to Claude Code.')), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('ask-search'))).onPressed, isNotNull);
  });

  testWidgets('destination/helper change fails closed, refreshes display, and recovers on Prompt and Search again', (tester) async {
    final w = await openWindow(
      tester,
      size: const Size(1280, 1400),
      helper: 'pi',
      helperStates: [
        {'id': 'pi', 'name': 'pi · gemma', 'installed': true, 'signed_in': true, 'local': false},
        {'id': 'codex', 'name': 'Codex', 'installed': true, 'signed_in': true, 'local': false},
      ],
    );
    void writePi(String baseUrl) {
      File('${w.dir.path}/.pi/agent/settings.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'defaultProvider': 'llama-local', 'defaultModel': 'gemma'}));
      File('${w.dir.path}/.pi/agent/models.json')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'providers': {
            'llama-local': {
              'baseUrl': baseUrl,
              'models': [
                {'id': 'gemma'},
              ],
            },
          },
        }));
    }

    writePi('http://127.0.0.1:8080/v1');
    await openAskPage(tester);
    await settle(tester);
    await tester.enterText(find.byKey(const ValueKey('ask-request')), 'nylon guitar around 1000 euro');
    await settle(tester);
    expect(
      find.descendant(of: find.byKey(const ValueKey('ask-destination')), matching: find.text('Sent to pi · gemma, with the model server at 127.0.0.1:8080.')),
      findsOneWidget,
    );

    // port changes behind AskPage's back without typing: fails closed and refreshes destination
    writePi('http://127.0.0.1:9090/v1');
    await tester.tap(find.byKey(const ValueKey('ask-search')));
    await settle(tester);
    expect(w.asked, isEmpty);
    expect(
      find.descendant(of: find.byKey(const ValueKey('ask-destination')), matching: find.text('Sent to pi · gemma, with the model server at 127.0.0.1:9090.')),
      findsOneWidget,
    );

    // now the user sees 9090 and searches again: succeeds
    await tester.tap(find.byKey(const ValueKey('ask-search')));
    await tester.pump();
    await searchDone(tester, w);
    expect(w.asked, hasLength(1));
    expect(w.asked.single.$1, 'pi');
    expect(find.byKey(const ValueKey('session-destination')), findsOneWidget);
    expect(find.textContaining('Sent to pi · gemma, with the model server at 127.0.0.1:9090.'), findsOneWidget);

    // on the session view, Maprisma Settings switches to Codex: Search again fails closed and refreshes
    File(w.search.sharedSettingsFile).writeAsStringSync(jsonEncode({'helper': 'codex', 'web_search': true}));
    await tester.tap(find.byKey(const ValueKey('ask-again')));
    await settle(tester);
    expect(w.asked, hasLength(1));
    expect(find.textContaining('Sent to Codex.'), findsOneWidget);

    // second click on Search again succeeds with Codex
    await tester.tap(find.byKey(const ValueKey('ask-again')));
    await tester.pump();
    await searchDone(tester, w);
    expect(w.asked, hasLength(2));
    expect(w.asked.last.$1, 'codex');

    // helper becomes unavailable on the session view: Search again fails closed and becomes disabled
    File(w.search.sharedSettingsFile).writeAsStringSync('not json');
    await tester.tap(find.byKey(const ValueKey('ask-again')));
    await settle(tester);
    expect(w.asked, hasLength(2));
    expect(find.byKey(const ValueKey('ask-helper-issue')), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('ask-again'))).onPressed, isNull);
  });
}
