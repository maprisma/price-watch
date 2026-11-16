import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maprisma_price_watch_core/maprisma_price_watch_core.dart';

import 'app_look.dart';
import 'areas_page.dart';
import 'ask_page.dart';
import 'params_page.dart';
import 'runs_page.dart';
import 'services.dart';
import 'settings_page.dart';
import 'shop_tests_page.dart';
import 'theme.dart';
import 'appearance.dart';
import 'trust_widgets.dart';
import 'vendor_lists_page.dart';
import 'watch_dialog.dart';
import 'watches_page.dart';

/// The window's pages, in the sidebar's order.
enum Section { ask, watches, runs, vendorLists, shops, areas, shopTests, params, settings }

/// Three parts like Maprisma Settings: a collapsible sidebar (actions, pages, the vendor lists),
/// then the page: on Watches the watch cards and the selected watch's vendor cards side by side.
/// Ctrl+N a new watch (all parameters), Ctrl+K or `/` the field "What would you like to watch?", F5 checks the selected watch, Ctrl+, the settings, ] hides
/// or shows the vendor column.
class PriceHome extends StatefulWidget {
  const PriceHome({super.key, required this.model, required this.settings, required this.onSetting});
  final PriceModel model;
  final Map<String, dynamic> settings;
  final void Function(String key, Object? value) onSetting;
  @override
  State<PriceHome> createState() => PriceHomeState();
}

class PriceHomeState extends State<PriceHome> {
  Section section = Section.watches;

  /// The vendor list open on the Vendor lists page (null: the overview).
  int? listId;

  /// The shop open on the Shops page (null: all shops).
  int? shopId;

  /// The area shown on Shop tests (null: the first).
  int? testAreaId;

  /// Ask AI: the session shown (null: the prompt), and the request being typed. Both stay while
  /// other pages are open.
  int? askSession;
  final askRequest = TextEditingController();

  /// Quick watch's field "What would you like to watch?" (the Watches page's top).
  final quickText = TextEditingController();
  final quickFocus = FocusNode(debugLabel: 'quick-field');

  PriceModel get model => widget.model;

  /// Esc's side page: anything but the watches, or a prompt's results over them.
  bool get hasSidePage => section != Section.watches || model.quickResult != null || model.quickRunning;

  /// A hidden window opens on Watches again, without carrying a prompt or Undo over.
  void resetForClose() {
    if (model.quickRunning) model.cancelQuick();
    model.closeQuick();
    model.lastCreated = null;
    setState(() {
      section = Section.watches;
      listId = null;
      shopId = null;
      askSession = null;
    });
  }

  /// The field "What would you like to watch?" gets the keyboard (Ctrl+K, `/`, the sidebar's
  /// Ask AI, the bar's New watch… = `--focus-prompt`).
  void focusPrompt() {
    setState(() {
      section = Section.watches;
      listId = null;
      shopId = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      quickFocus.requestFocus();
      quickText.selection = TextSelection(baseOffset: 0, extentOffset: quickText.text.length);
    });
  }

  /// Esc / Back: from a shop's evidence to all shops, from a search's list to the prompt, a
  /// prompt's results closed, else to the watches.
  void back() => setState(() {
    if (section == Section.watches && (model.quickResult != null || model.quickRunning)) {
      if (model.quickRunning) {
        model.cancelQuick();
      } else {
        model.closeQuick();
      }
      return;
    }
    if (section == Section.shops && shopId != null) {
      shopId = null;
      return;
    }
    if (section == Section.ask && askSession != null) {
      _closeSession();
      return;
    }
    section = Section.watches;
    listId = null;
    shopId = null;
  });

  /// From a session back to its prompt: the request is the session's when the field is empty.
  void _closeSession() {
    final s = askSession == null ? null : model.store.searchSession(askSession!);
    if (s != null && askRequest.text.trim().isEmpty) askRequest.text = s.query;
    askSession = null;
  }

  void openSession(int? id) => setState(() {
    section = Section.ask;
    if (id == null) {
      _closeSession();
    } else {
      askSession = id;
    }
  });

  void open(Section s, {int? list, int? shop, int? area}) => setState(() {
    section = s;
    listId = list;
    shopId = shop;
    testAreaId = area;
  });

  /// A notification's Open (`--show-watch <id>`): the Watches page with that watch selected.
  void showWatch(int id) {
    if (model.watches.any((w) => w.id == id)) model.select(id);
    open(Section.watches);
  }

  /// The words of a start (`--show-watch 3`, `--page settings|runs|watches`).
  void openWords(List<String> words) {
    if (words.contains('--focus-prompt')) focusPrompt();
    for (var i = 0; i + 1 < words.length; i++) {
      if (words[i] == '--show-watch') {
        final id = int.tryParse(words[i + 1]);
        if (id != null) showWatch(id);
      } else if (words[i] == '--page') {
        final page = Section.values.where((s) => s.name == words[i + 1]).firstOrNull;
        if (page != null) open(page);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    model.addListener(_changed);
    HardwareKeyboard.instance.addHandler(_slash);
  }

  /// `/` when no field has the keyboard and no dialog is open: the field "What would you like
  /// to watch?" (wherever the focus is).
  bool _slash(KeyEvent event) {
    if (event is! KeyDownEvent || event.character != '/' || !mounted) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null && (focus.widget is EditableText || focus.findAncestorStateOfType<EditableTextState>() != null)) return false;
    focusPrompt();
    return true;
  }

  @override
  void dispose() {
    model.removeListener(_changed);
    HardwareKeyboard.instance.removeHandler(_slash);
    askRequest.dispose();
    quickText.dispose();
    quickFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final notice = model.notice;
    if (notice != null) {
      model.notice = null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(notice == 'shops_busy' ? tr('The shops are being tested already') : tr('Another check is running; try again in a moment.'))));
    }
    if (listId != null && model.vendorList(listId) == null) listId = null;
    if (shopId != null && model.shopById[shopId] == null) shopId = null;
    if (testAreaId != null && !model.areas.any((a) => a.id == testAreaId)) testAreaId = null;
    if (askSession != null && model.services.search?.job?.sessionId != askSession && model.store.searchSession(askSession!) == null) askSession = null;
    setState(() {});
  }

  Future<void> newWatch() async {
    await showWatchDialog(context, model);
  }

  Future<void> newList() async {
    final name = await askName(context, title: tr('New vendor list'), label: tr('Name'));
    if (name == null || name.trim().isEmpty) return;
    final l = model.addList(name.trim());
    open(Section.vendorLists, list: l.id);
  }

  void _setVendors(bool collapsed) => widget.onSetting('vendors_collapsed', collapsed);

  /// `]`: the vendor column away or back (on the Watches page).
  void _toggleVendors() {
    if (section == Section.watches) _setVendors(widget.settings['vendors_collapsed'] != true);
  }

  void _checkSelected() {
    final w = model.selectedWatch;
    if (w != null && !model.checking.contains(w.id)) unawaited(model.check(w.id));
  }

  Widget _page() => switch (section) {
    Section.ask => AskPage(
      key: const ValueKey('ask-page'),
      model: model,
      request: askRequest,
      sessionId: askSession,
      onSession: openSession,
      onShowWatch: showWatch,
    ),
    Section.watches => WatchesPage(
      key: const ValueKey('watches-page'),
      model: model,
      columnWidth: (widget.settings['watch_column_width'] as int).toDouble(),
      onColumnWidth: (w) => widget.onSetting('watch_column_width', w),
      vendorsCollapsed: widget.settings['vendors_collapsed'] == true,
      onVendorsCollapsed: _setVendors,
      onNewWatch: newWatch,
      onNewList: newList,
      quickController: quickText,
      quickFocus: quickFocus,
      onOpenSession: openSession,
    ),
    Section.vendorLists => VendorListsPage(key: ValueKey('lists-$listId'), model: model, listId: listId, onOpen: (id) => open(Section.vendorLists, list: id), onNewList: newList),
    Section.shops => ShopsPage(key: ValueKey('shops-$shopId'), model: model, shopId: shopId, onOpen: (id) => open(Section.shops, shop: id)),
    Section.runs => RunsPage(key: const ValueKey('runs-page'), model: model, onShowWatch: showWatch),
    Section.areas => AreasPage(key: const ValueKey('areas-page'), model: model),
    Section.shopTests => ShopTestsPage(key: ValueKey('shop-tests-$testAreaId'), model: model, areaId: testAreaId),
    Section.params => ParamsPage(key: const ValueKey('params-page'), model: model),
    Section.settings => PriceSettingsPage(
      key: const ValueKey('settings-page'),
      model: model,
      settings: widget.settings,
      onSetting: widget.onSetting,
      onOpenParams: () => open(Section.params),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final collapsed = widget.settings['sidebar_collapsed'] == true;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): newWatch,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): focusPrompt,
        const SingleActivator(LogicalKeyboardKey.f5): _checkSelected,
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () => open(Section.settings),
        const CharacterActivator(']'): _toggleVendors,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PriceSidebar(
                model: model,
                collapsed: collapsed,
                section: section,
                listId: listId,
                testAreaId: testAreaId,
                appearance: widget.settings['appearance'] as String? ?? 'desktop',
                onCollapse: () => widget.onSetting('sidebar_collapsed', !collapsed),
                onOpen: open,
                onNewWatch: newWatch,
                onNewList: newList,
                onAppearance: (v) => widget.onSetting('appearance', v),
                onAsk: focusPrompt,
              ),
              Expanded(child: _page()),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small dialog asking for one name (a new list, a rename).
Future<String?> askName(BuildContext context, {required String title, required String label, String initial = ''}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 380,
        child: TextField(
          key: const ValueKey('name-field'),
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        FilledButton(key: const ValueKey('name-ok'), onPressed: () => Navigator.pop(context, controller.text), child: Text(tr('Save'))),
      ],
    ),
  );
}

/// Asks before something is deleted; true: go ahead.
Future<bool> confirmDelete(BuildContext context, {required String title, required String text}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SizedBox(width: 420, child: Text(text)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancel'))),
        FilledButton(
          key: const ValueKey('confirm-delete'),
          style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error, foregroundColor: Theme.of(context).colorScheme.onError),
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('Delete')),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Maprisma Settings' sidebar: a rounded panel of entries; collapsed, an icon rail with the
/// names as tooltips. Actions first, then the pages (the vendor lists under theirs), Settings
/// at the bottom with the light/dark button.
class PriceSidebar extends StatelessWidget {
  const PriceSidebar({
    super.key,
    required this.model,
    required this.collapsed,
    required this.section,
    required this.listId,
    this.testAreaId,
    required this.appearance,
    required this.onCollapse,
    required this.onOpen,
    required this.onNewWatch,
    required this.onNewList,
    required this.onAppearance,
    required this.onAsk,
  });
  final PriceModel model;

  /// The sidebar's Ask AI: the field "What would you like to watch?" (Ask AI's earlier searches
  /// are in its clock menu).
  final VoidCallback onAsk;
  final bool collapsed;
  final Section section;
  final int? listId;
  final String appearance;
  final VoidCallback onCollapse, onNewWatch, onNewList;
  final void Function(Section s, {int? list, int? shop, int? area}) onOpen;
  final int? testAreaId;
  final ValueChanged<String> onAppearance;

  static const width = 240.0, railWidth = 56.0, itemHeight = 32.0, gap = 4.0;

  /// The sidebar's schedule option at a glance: how often the area's shops are tested.
  static String? _scheduleBadge(String? schedule) => switch (schedule) {
    'weekly' => tr('weekly'),
    'monthly' => tr('monthly'),
    'off' => tr('off'),
    _ => null,
  };

  static IconData icon(Section s, {bool on = false}) => switch (s) {
    Section.ask => on ? Icons.auto_awesome : Icons.auto_awesome_outlined,
    Section.watches => on ? Icons.local_offer : Icons.local_offer_outlined,
    Section.runs => on ? Icons.history : Icons.history_outlined,
    Section.vendorLists => on ? Icons.storefront : Icons.storefront_outlined,
    Section.shops => on ? Icons.verified_user : Icons.verified_user_outlined,
    Section.areas => on ? Icons.public : Icons.public_outlined,
    Section.shopTests => on ? Icons.fact_check : Icons.fact_check_outlined,
    Section.params => on ? Icons.tune : Icons.tune_outlined,
    Section.settings => on ? Icons.settings : Icons.settings_outlined,
  };

  static String name(Section s) => switch (s) {
    Section.ask => tr('Ask AI'),
    Section.watches => tr('Watches'),
    Section.runs => tr('Runs'),
    Section.vendorLists => tr('Vendor lists'),
    Section.shops => tr('Shops'),
    Section.areas => tr('Areas'),
    Section.shopTests => tr('Shop tests'),
    Section.params => tr('Default parameters'),
    Section.settings => tr('Settings'),
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = cornerSizes(context);
    final pill = min(radius.radius, 16.0);
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget entry(String key, IconData icon, String label, bool on, VoidCallback onTap, {String? badge, String? alert, double indent = 0, Widget? busy, VoidCallback? onLongPress}) => Padding(
      padding: const EdgeInsets.only(bottom: gap),
      child: SidebarEntry(key: ValueKey(key), icon: icon, label: label, on: on, radius: pill, rail: collapsed, onTap: onTap, badge: badge, alert: alert, indent: indent, busy: busy, onLongPress: onLongPress),
    );
    final unread = model.unreadTotal;
    // shops a source warns about or Safe Browsing lists
    final warned = model.assessments.values.where((a) => a.level == TrustLevel.sourceWarning || a.security != null).length;
    final divider = Divider(height: AppSpace.md, color: scheme.outlineVariant.withValues(alpha: .6));
    final checking = model.checkingAll || model.checking.isNotEmpty;
    return AnimatedContainer(
      key: const ValueKey('sidebar'),
      duration: const Duration(milliseconds: 160),
      width: collapsed ? railWidth : width,
      margin: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.sm, 0, AppSpace.sm),
      padding: EdgeInsets.all(collapsed ? AppSpace.xs : AppSpace.sm),
      decoration: BoxDecoration(color: scheme.surfaceContainer, borderRadius: BorderRadius.circular(radius.control)),
      clipBehavior: Clip.antiAlias,
      child: FocusTraversalGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            entry('sidebar-toggle', collapsed ? Icons.menu : Icons.menu_open, collapsed ? tr('Show the sidebar') : tr('Hide the sidebar'), false, onCollapse),
            divider,
            Expanded(
              child: ListView(
                children: [
                  entry('action-new-watch', Icons.add, tr('New watch'), false, onNewWatch),
                  entry(
                    'action-check-all',
                    Icons.refresh,
                    checking ? tr('Checking…') : tr('Check all now'),
                    false,
                    checking ? () {} : () => unawaited(model.checkAll()),
                    busy: checking ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)) : null,
                  ),
                  divider,
                  entry(
                    'nav-ask',
                    icon(Section.ask, on: section == Section.ask),
                    name(Section.ask),
                    section == Section.ask,
                    onAsk,
                    busy: model.services.search?.job != null || model.quickRunning ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)) : null,
                  ),
                  entry(
                    'nav-watches',
                    icon(Section.watches, on: section == Section.watches),
                    name(Section.watches),
                    section == Section.watches,
                    () => onOpen(Section.watches),
                    badge: model.watches.isEmpty ? null : '${model.watches.length}',
                    alert: unread == 0 ? null : trf('{0} new', [unread]),
                  ),
                  entry('nav-runs', icon(Section.runs, on: section == Section.runs), name(Section.runs), section == Section.runs, () => onOpen(Section.runs)),
                  entry('nav-vendorLists', icon(Section.vendorLists, on: section == Section.vendorLists && listId == null), name(Section.vendorLists), section == Section.vendorLists && listId == null, () => onOpen(Section.vendorLists)),
                  if (!collapsed)
                    for (final l in model.vendorLists)
                      entry('nav-list-${l.id}', section == Section.vendorLists && listId == l.id ? Icons.list_alt : Icons.list_alt_outlined, l.name, section == Section.vendorLists && listId == l.id, () => onOpen(Section.vendorLists, list: l.id), badge: '${l.vendors.length}', indent: AppSpace.md),
                  if (!collapsed) entry('nav-new-list', Icons.playlist_add, tr('New list…'), false, onNewList, indent: AppSpace.md),
                  entry(
                    'nav-shops',
                    icon(Section.shops, on: section == Section.shops),
                    name(Section.shops),
                    section == Section.shops,
                    () => onOpen(Section.shops),
                    badge: model.shops.isEmpty ? null : '${model.shops.length}',
                    alert: warned == 0 ? null : trf('{0} warned', [warned]),
                  ),
                  entry('nav-areas', icon(Section.areas, on: section == Section.areas), name(Section.areas), section == Section.areas, () => onOpen(Section.areas)),
                  entry(
                    'nav-shopTests',
                    icon(Section.shopTests, on: section == Section.shopTests && testAreaId == null),
                    name(Section.shopTests),
                    section == Section.shopTests && testAreaId == null,
                    () => onOpen(Section.shopTests),
                    busy: model.shopTests.isEmpty ? null : const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                  ),
                  if (!collapsed)
                    for (final a in model.areas)
                      entry(
                        'nav-tests-${a.id}',
                        section == Section.shopTests && testAreaId == a.id ? Icons.storefront : Icons.storefront_outlined,
                        a.name,
                        section == Section.shopTests && testAreaId == a.id,
                        () => onOpen(Section.shopTests, area: a.id),
                        indent: AppSpace.md,
                        badge: _scheduleBadge(model.shopList(a.id)?['schedule'] as String?),
                        busy: model.shopTests.containsKey(a.id) ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)) : null,
                      ),
                  entry('nav-params', icon(Section.params, on: section == Section.params), name(Section.params), section == Section.params, () => onOpen(Section.params)),
                ],
              ),
            ),
            divider,
            entry(
              'appearance-toggle',
              dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              appearance == 'desktop' ? (dark ? tr('Light mode') : tr('Dark mode')) : (dark ? tr('Light mode (hold: follow the desktop)') : tr('Dark mode (hold: follow the desktop)')),
              false,
              () => onAppearance(toggledAppearance(Theme.of(context).brightness)),
              onLongPress: () => onAppearance('desktop'),
            ),
            entry('nav-settings', icon(Section.settings, on: section == Section.settings), name(Section.settings), section == Section.settings, () => onOpen(Section.settings)),
          ],
        ),
      ),
    );
  }
}

class SidebarEntry extends StatelessWidget {
  const SidebarEntry({
    super.key,
    required this.icon,
    required this.label,
    required this.on,
    required this.radius,
    required this.onTap,
    this.badge,
    this.alert,
    this.rail = false,
    this.indent = 0,
    this.busy,
    this.onLongPress,
  });
  final IconData icon;
  final String label;
  final String? badge;

  /// A highlighted count (unread drops); on the rail a dot on the icon.
  final String? alert;
  final bool on, rail;
  final double radius, indent;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = on ? scheme.primary : scheme.onSurface;
    final text = Theme.of(context).textTheme;
    // while the sidebar animates its width the names come and go with the room
    final entry = LayoutBuilder(builder: (context, box) => _entry(context, rail || box.maxWidth < 120, color, text));
    final tip = rail ? (alert == null ? label : '$label · $alert') : '';
    return Semantics(selected: on, button: true, label: label, child: Tooltip(message: tip, waitDuration: const Duration(milliseconds: 600), child: entry));
  }

  Widget _entry(BuildContext context, bool rail, Color color, TextTheme text) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: on ? scheme.onSurface.withValues(alpha: .12) : Colors.transparent,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        canRequestFocus: false,
        hoverColor: scheme.onSurface.withValues(alpha: .08),
        child: SizedBox(
          height: PriceSidebar.itemHeight,
          child: rail
              ? Center(
                  child: Badge(
                    key: alert == null ? null : ValueKey('${(key as ValueKey?)?.value}-alert'),
                    isLabelVisible: alert != null,
                    backgroundColor: scheme.primary,
                    smallSize: 7,
                    child: busy ?? Icon(icon, size: 18, color: color),
                  ),
                )
              : Padding(
                  padding: EdgeInsets.only(left: AppSpace.md + indent, right: AppSpace.md),
                  child: Row(
                    children: [
                      busy ?? Icon(icon, size: 16, color: color),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyMedium?.copyWith(color: color, fontWeight: on ? FontWeight.w600 : FontWeight.w400)),
                      ),
                      if (alert != null)
                        Container(
                          key: ValueKey('${(key as ValueKey?)?.value}-alert'),
                          margin: const EdgeInsets.only(right: AppSpace.xs),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(radius)),
                          child: Text(alert!, style: text.labelSmall?.copyWith(color: scheme.onPrimary, fontWeight: FontWeight.w600)),
                        ),
                      if (badge != null)
                        Text(badge!, style: text.labelSmall?.copyWith(color: on ? scheme.primary : scheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()])),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
