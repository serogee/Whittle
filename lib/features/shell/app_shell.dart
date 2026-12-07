import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../state/review_controller.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/tab_visibility.dart';
import '../cleanup/group_cleanup_screen.dart';
import '../duplicates/duplicate_images_screen.dart';
import '../files/files_screen.dart';
import '../history/history_screen.dart';
import '../home/home_screen.dart';
import '../review/review_screen.dart';
import '../sessions/sessions_screen.dart';
import '../settings/settings_screen.dart';
import '../statistics/statistics_screen.dart';

/// Descendant access to app-wide workspace tab navigation and drawer when enabled.
class AppShellController {
  const AppShellController({
    required this.openDrawer,
    required this.openGroupCleanup,
    required this.openFiles,
    required this.openFolderLocation,
    required this.openDuplicates,
    required this.openSessions,
    required this.openStatistics,
    required this.openHistory,
    required this.openReview,
    required this.setIndividualReviewActive,
  });

  final VoidCallback openDrawer;
  final VoidCallback openGroupCleanup;
  final VoidCallback openFiles;
  final void Function({
    required String uri,
    required String title,
    required String displayPath,
  })
  openFolderLocation;
  final VoidCallback openDuplicates;
  final VoidCallback openSessions;
  final VoidCallback openStatistics;
  final VoidCallback openHistory;
  final void Function(String sessionId, String title, {bool startInIndividual})
  openReview;
  final ValueChanged<bool> setIndividualReviewActive;
}

class AppShellScope extends InheritedWidget {
  const AppShellScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final AppShellController controller;

  static AppShellController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppShellScope>()
        ?.controller;
  }

  @override
  bool updateShouldNotify(AppShellScope oldWidget) => false;
}

/// Unified multi-tab app shell.
///
/// `Home` is the sole permanent pinned tab on the far left; Group Cleanup,
/// Sessions, Duplicates, Review sessions, and Folder tabs open as closable
/// flat underline tabs with per-tab nested Navigators, Back handling, a left
/// tab-actions menu (`⌄`), and a slide-out navigation drawer (`☰`).
/// When `settings.appWideTabs` is disabled, renders `HomeScreen` directly.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final Map<String, GlobalKey<NavigatorState>> _navKeys = {};
  final Map<String, _ShellRouteObserver> _observers = {};
  final Map<String, bool> _tabInIndividualReview = {};
  final Map<String, int> _tabRouteDepth = {};

  GlobalKey<NavigatorState> _keyFor(String tabId) =>
      _navKeys.putIfAbsent(tabId, () => GlobalKey<NavigatorState>());

  _ShellRouteObserver _observerFor(String tabId) => _observers.putIfAbsent(
    tabId,
    () => _ShellRouteObserver(
      onDepthChanged: (depth) {
        if (!mounted) return;
        _tabRouteDepth[tabId] = depth;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() {});
        });
      },
    ),
  );

  void _setIndividualMode(String tabId, bool active) {
    if (_tabInIndividualReview[tabId] == active) return;
    _tabInIndividualReview[tabId] = active;
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  void _pruneClosedTabs(List<WorkspaceTab> tabs) {
    final ids = tabs.map((t) => t.id).toSet();
    _navKeys.removeWhere((k, _) => !ids.contains(k));
    _observers.removeWhere((k, _) => !ids.contains(k));
    _tabInIndividualReview.removeWhere((k, _) => !ids.contains(k));
    _tabRouteDepth.removeWhere((k, _) => !ids.contains(k));
  }

  Future<void> _handleBack(WhittleAppState state) async {
    if (_scaffoldKey.currentState?.isDrawerOpen == true) {
      _scaffoldKey.currentState!.closeDrawer();
      return;
    }
    final activeTab = state.activeWorkspaceTab;
    final nav = _navKeys[activeTab.id]?.currentState;
    if (nav != null) {
      final popped = await nav.maybePop();
      if (popped) return;
    }
    if (activeTab.id != WorkspaceTab.homeId) {
      final openerId = activeTab.openerTabId;
      if (openerId != null &&
          openerId != activeTab.id &&
          state.workspaceTabs.any((t) => t.id == openerId)) {
        state.selectWorkspaceTab(openerId);
      } else {
        state.selectWorkspaceTab(WorkspaceTab.homeId);
      }
    }
  }

  Future<void> _openTabActionsSheet(
    BuildContext context,
    WhittleAppState state,
  ) async {
    final activeTab = state.activeWorkspaceTab;
    final activeIdx = state.workspaceTabs.indexWhere(
      (t) => t.id == activeTab.id,
    );
    final isFolder = activeTab.kind == WorkspaceTabKind.folder;
    var leftCount = 0;
    var rightCount = 0;
    for (var i = 0; i < state.workspaceTabs.length; i++) {
      final t = state.workspaceTabs[i];
      if (!t.closable) continue;
      if (i < activeIdx) leftCount++;
      if (i > activeIdx) rightCount++;
    }
    final hasOtherClosable = leftCount + rightCount > 0;

    await showWBottomSheet<void>(
      context: context,
      title: 'Tabs',
      scrollable: false,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.add_rounded),
            title: 'New folder tab',
            subtitle: 'Open Internal Storage in a new tab',
            onTap: () {
              Navigator.of(ctx).pop();
              state.openWorkspaceTab(
                WorkspaceTabKind.folder,
                forceNewFolder: true,
              );
            },
          ),
          if (isFolder)
            WListRow(
              leading: const WRowIcon(Symbols.tab_duplicate_rounded),
              title: 'Clone current folder tab',
              subtitle: 'Open another tab at ${activeTab.title}',
              onTap: () {
                Navigator.of(ctx).pop();
                state.cloneFolderWorkspaceTab(activeTab.id);
              },
            ),
          if (leftCount > 0)
            WListRow(
              leading: const WRowIcon(
                Symbols.keyboard_double_arrow_left_rounded,
              ),
              title: 'Close left tabs',
              subtitle:
                  'Close $leftCount ${leftCount == 1 ? 'tab' : 'tabs'} to the left',
              onTap: () {
                Navigator.of(ctx).pop();
                state.closeLeftWorkspaceTabs(activeTab.id);
              },
            ),
          if (rightCount > 0)
            WListRow(
              leading: const WRowIcon(
                Symbols.keyboard_double_arrow_right_rounded,
              ),
              title: 'Close right tabs',
              subtitle:
                  'Close $rightCount ${rightCount == 1 ? 'tab' : 'tabs'} to the right',
              onTap: () {
                Navigator.of(ctx).pop();
                state.closeRightWorkspaceTabs(activeTab.id);
              },
            ),
          if (hasOtherClosable)
            WListRow(
              leading: const WRowIcon(Symbols.close_rounded),
              title: 'Close other tabs',
              subtitle: activeTab.kind == WorkspaceTabKind.home
                  ? 'Close all open tabs'
                  : 'Keep Home and ${activeTab.title}',
              onTap: () {
                Navigator.of(ctx).pop();
                state.closeOtherWorkspaceTabs(activeTab.id);
              },
            ),
        ],
      ),
    );
  }

  void _openSettings(BuildContext context, WhittleAppState state) {
    Navigator.of(context, rootNavigator: true)
        .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()))
        .then((_) => state.refreshSessions());
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);

    // Single-tab preference: use standard navigation from Home while Files
    // keeps its own folder tabs.
    if (!state.settings.appWideTabs) {
      return const HomeScreen();
    }

    final tabs = state.workspaceTabs;
    _pruneClosedTabs(tabs);
    final activeTab = state.activeWorkspaceTab;
    final activeIndex = tabs
        .indexWhere((t) => t.id == activeTab.id)
        .clamp(0, tabs.length - 1);

    final activeDepth = _tabRouteDepth[activeTab.id] ?? 1;
    final inIndividual = _tabInIndividualReview[activeTab.id] ?? false;
    final hideTabStrip =
        activeDepth <= 1 &&
        inIndividual &&
        state.settings.hideTabsInIndividualReview;
    final canSystemPop =
        activeTab.id == WorkspaceTab.homeId && activeDepth <= 1;

    final controller = AppShellController(
      openDrawer: () => _scaffoldKey.currentState?.openDrawer(),
      openGroupCleanup: () =>
          state.openWorkspaceTab(WorkspaceTabKind.groupCleanup),
      openFiles: () => state.openWorkspaceTab(WorkspaceTabKind.folder),
      openFolderLocation:
          ({
            required String uri,
            required String title,
            required String displayPath,
          }) => state.openWorkspaceTab(
            WorkspaceTabKind.folder,
            folderUri: uri,
            folderTitle: title,
            folderDisplayPath: displayPath,
          ),
      openDuplicates: () => state.openWorkspaceTab(WorkspaceTabKind.duplicates),
      openSessions: () => state.openWorkspaceTab(WorkspaceTabKind.sessions),
      openStatistics: () => state.openWorkspaceTab(WorkspaceTabKind.statistics),
      openHistory: () => state.openWorkspaceTab(WorkspaceTabKind.history),
      openReview: (sessionId, title, {bool startInIndividual = false}) =>
          state.openWorkspaceTab(
            WorkspaceTabKind.review,
            sessionId: sessionId,
            title: title,
            startInIndividual: startInIndividual,
          ),
      setIndividualReviewActive: (active) =>
          _setIndividualMode(activeTab.id, active),
    );

    return AppShellScope(
      controller: controller,
      child: PopScope(
        canPop: canSystemPop,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _handleBack(state);
        },
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: c.paper,
          drawer: _AppShellDrawer(
            state: state,
            onSelectHome: () => state.openWorkspaceTab(WorkspaceTabKind.home),
            onSelectGroupCleanup: controller.openGroupCleanup,
            onSelectSessions: controller.openSessions,
            onSelectDuplicates: controller.openDuplicates,
            onSelectStatistics: controller.openStatistics,
            onSelectHistory: controller.openHistory,
            onOpenInternalStorage: () =>
                state.openWorkspaceTab(WorkspaceTabKind.folder),
            onOpenNewFolderTab: () => state.openWorkspaceTab(
              WorkspaceTabKind.folder,
              forceNewFolder: true,
            ),
            onOpenSettings: () => _openSettings(context, state),
          ),
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                if (!hideTabStrip)
                  _WorkspaceTabBar(
                    tabs: tabs,
                    activeTabId: activeTab.id,
                    onSelect: state.selectWorkspaceTab,
                    onClose: state.closeWorkspaceTab,
                    onOpenMenu: () => _openTabActionsSheet(context, state),
                  ),
                Expanded(
                  child: IndexedStack(
                    index: activeIndex,
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        TickerMode(
                          key: ValueKey(tabs[i].id),
                          enabled: i == activeIndex,
                          child: AppTabVisibility(
                            isActive: i == activeIndex,
                            child: _TabNavigatorHost(
                              navigatorKey: _keyFor(tabs[i].id),
                              observer: _observerFor(tabs[i].id),
                              child: _buildTabRoot(state, tabs[i]),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabRoot(WhittleAppState state, WorkspaceTab tab) {
    return switch (tab.kind) {
      WorkspaceTabKind.home => const HomeScreen(embeddedInShell: true),
      WorkspaceTabKind.groupCleanup => const GroupCleanupScreen(
        showBackButton: false,
      ),
      WorkspaceTabKind.sessions => const SessionsScreen(showBackButton: false),
      WorkspaceTabKind.duplicates => const DuplicateImagesScreen(
        showBackButton: false,
      ),
      WorkspaceTabKind.statistics => const StatisticsScreen(
        showBackButton: false,
      ),
      WorkspaceTabKind.history => const HistoryScreen(showBackButton: false),
      WorkspaceTabKind.review => ReviewScreen(
        sessionId: tab.sessionId ?? '',
        initialMode: tab.startInIndividual ? ReviewMode.cards : ReviewMode.grid,
        onIndividualModeChanged: (active) => _setIndividualMode(tab.id, active),
      ),
      WorkspaceTabKind.folder => FilesScreen(
        folderTabId: tab.folderTabId,
        embeddedInShell: true,
      ),
    };
  }
}

class _AppShellDrawer extends StatelessWidget {
  const _AppShellDrawer({
    required this.state,
    required this.onSelectHome,
    required this.onSelectGroupCleanup,
    required this.onSelectSessions,
    required this.onSelectDuplicates,
    required this.onSelectStatistics,
    required this.onSelectHistory,
    required this.onOpenInternalStorage,
    required this.onOpenNewFolderTab,
    required this.onOpenSettings,
  });

  final WhittleAppState state;
  final VoidCallback onSelectHome;
  final VoidCallback onSelectGroupCleanup;
  final VoidCallback onSelectSessions;
  final VoidCallback onSelectDuplicates;
  final VoidCallback onSelectStatistics;
  final VoidCallback onSelectHistory;
  final VoidCallback onOpenInternalStorage;
  final VoidCallback onOpenNewFolderTab;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final activeKind = state.activeWorkspaceTab.kind;

    void pick(VoidCallback action) {
      Navigator.of(context).pop();
      action();
    }

    return Drawer(
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WSpace.gutter,
                WSpace.md,
                WSpace.gutter,
                WSpace.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Whittle', style: WType.title.copyWith(color: c.ink)),
                  const SizedBox(height: 2),
                  Text(
                    'Offline file cleanup',
                    style: WType.caption.copyWith(color: c.inkMuted),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: c.hairline),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: WSpace.xs),
                children: [
                  _DrawerItem(
                    icon: Symbols.home_rounded,
                    label: 'Home',
                    selected: activeKind == WorkspaceTabKind.home,
                    onTap: () => pick(onSelectHome),
                  ),
                  _DrawerItem(
                    icon: Symbols.tune_rounded,
                    label: 'Group cleanup',
                    selected: activeKind == WorkspaceTabKind.groupCleanup,
                    onTap: () => pick(onSelectGroupCleanup),
                  ),
                  _DrawerItem(
                    icon: Symbols.layers_rounded,
                    label: 'Sessions',
                    trailing: state.sessions.isEmpty
                        ? null
                        : '${state.sessions.length}',
                    selected: activeKind == WorkspaceTabKind.sessions,
                    onTap: () => pick(onSelectSessions),
                  ),
                  _DrawerItem(
                    icon: Symbols.photo_library_rounded,
                    label: 'Duplicate files',
                    selected: activeKind == WorkspaceTabKind.duplicates,
                    onTap: () => pick(onSelectDuplicates),
                  ),
                  _DrawerItem(
                    icon: Symbols.bar_chart_rounded,
                    label: 'Statistics',
                    selected: activeKind == WorkspaceTabKind.statistics,
                    onTap: () => pick(onSelectStatistics),
                  ),
                  _DrawerItem(
                    icon: Symbols.history_rounded,
                    label: 'History',
                    trailing: state.historyBatchCount == 0
                        ? null
                        : '${state.historyBatchCount}',
                    selected: activeKind == WorkspaceTabKind.history,
                    onTap: () => pick(onSelectHistory),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WSpace.gutter,
                      WSpace.md,
                      WSpace.gutter,
                      WSpace.xxs,
                    ),
                    child: Text(
                      'Files',
                      style: WType.caption.copyWith(
                        color: c.inkSubtle,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  _DrawerItem(
                    icon: Symbols.folder_rounded,
                    label: 'Internal Storage',
                    selected: activeKind == WorkspaceTabKind.folder,
                    onTap: () => pick(onOpenInternalStorage),
                  ),
                  _DrawerItem(
                    icon: Symbols.create_new_folder_rounded,
                    label: 'New folder tab',
                    onTap: () => pick(onOpenNewFolderTab),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: c.hairline),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: WSpace.xxs),
              child: _DrawerItem(
                icon: Symbols.settings_rounded,
                label: 'Settings',
                onTap: () => pick(onOpenSettings),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? trailing;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: WSpace.xs, vertical: 2),
      child: Material(
        color: selected ? c.sunken : Colors.transparent,
        borderRadius: WRadius.mdAll,
        child: InkWell(
          borderRadius: WRadius.mdAll,
          onTap: onTap,
          child: SizedBox(
            height: 48,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: WSpace.sm),
              child: Row(
                children: [
                  Icon(icon, size: 20, color: selected ? c.ink : c.inkMuted),
                  const SizedBox(width: WSpace.sm),
                  Expanded(
                    child: Text(
                      label,
                      style: WType.label.copyWith(
                        color: selected ? c.ink : c.inkMuted,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                  if (trailing != null)
                    Text(
                      trailing!,
                      style: WType.figures(WType.caption)
                          .copyWith(color: c.inkMuted),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabNavigatorHost extends StatelessWidget {
  const _TabNavigatorHost({
    required this.navigatorKey,
    required this.observer,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final NavigatorObserver observer;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navigatorKey,
      observers: [observer],
      onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => child),
    );
  }
}

class _ShellRouteObserver extends NavigatorObserver {
  _ShellRouteObserver({required this.onDepthChanged});

  final ValueChanged<int> onDepthChanged;
  int _depth = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _depth++;
    onDepthChanged(_depth);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _depth = (_depth - 1).clamp(0, 999);
    onDepthChanged(_depth);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _depth = (_depth - 1).clamp(0, 999);
    onDepthChanged(_depth);
  }
}

class _WorkspaceTabBar extends StatefulWidget {
  const _WorkspaceTabBar({
    required this.tabs,
    required this.activeTabId,
    required this.onSelect,
    required this.onClose,
    required this.onOpenMenu,
  });

  final List<WorkspaceTab> tabs;
  final String activeTabId;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;
  final VoidCallback onOpenMenu;

  @override
  State<_WorkspaceTabBar> createState() => _WorkspaceTabBarState();
}

class _WorkspaceTabBarState extends State<_WorkspaceTabBar> {
  final Map<String, GlobalKey> _itemKeys = {};

  @override
  void initState() {
    super.initState();
    _scheduleScrollToActive();
  }

  @override
  void didUpdateWidget(covariant _WorkspaceTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final liveIds = widget.tabs.map((t) => t.id).toSet();
    _itemKeys.removeWhere((id, _) => !liveIds.contains(id));
    if (oldWidget.activeTabId != widget.activeTabId ||
        oldWidget.tabs.length != widget.tabs.length) {
      _scheduleScrollToActive();
    }
  }

  void _scheduleScrollToActive() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _itemKeys[widget.activeTabId]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: WMotion.duration(context, WDurations.page),
        curve: WCurves.standard,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final isHomeActive = widget.activeTabId == WorkspaceTab.homeId;
    final closableTabs = [
      for (final tab in widget.tabs)
        if (tab.kind != WorkspaceTabKind.home) tab,
    ];

    return Container(
      height: 49,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        children: [
          Semantics(
            key: const ValueKey('workspace_tab_${WorkspaceTab.homeId}'),
            container: true,
            button: true,
            selected: isHomeActive,
            label: 'Home tab',
            onTap: () => widget.onSelect(WorkspaceTab.homeId),
            excludeSemantics: true,
            child: InkWell(
              onTap: () => widget.onSelect(WorkspaceTab.homeId),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Stack(
                  children: [
                    Center(
                      child: Icon(
                        Symbols.home_rounded,
                        size: 21,
                        fill: isHomeActive ? 1 : 0,
                        color: isHomeActive ? c.ink : c.inkMuted,
                      ),
                    ),
                    if (isHomeActive)
                      Positioned(
                        left: 8,
                        right: 8,
                        bottom: 0,
                        child: Container(
                          height: 3,
                          decoration: BoxDecoration(
                            color: c.ink,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(2),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Container(width: 1, height: 22, color: c.hairline),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final tab in closableTabs)
                    _WorkspaceTabItem(
                      key: _itemKeys.putIfAbsent(tab.id, GlobalKey.new),
                      tab: tab,
                      active: tab.id == widget.activeTabId,
                      onTap: () => widget.onSelect(tab.id),
                      onClose: tab.closable
                          ? () => widget.onClose(tab.id)
                          : null,
                    ),
                ],
              ),
            ),
          ),
          Container(width: 1, height: 22, color: c.hairline),
          Semantics(
            key: const ValueKey('workspace_tab_menu'),
            button: true,
            label: 'Tab menu',
            child: InkWell(
              onTap: widget.onOpenMenu,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(
                  Symbols.keyboard_arrow_down_rounded,
                  size: 20,
                  color: c.ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceTabItem extends StatelessWidget {
  const _WorkspaceTabItem({
    super.key,
    required this.tab,
    required this.active,
    required this.onTap,
    required this.onClose,
  });

  final WorkspaceTab tab;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final fg = active ? c.ink : c.inkMuted;
    return SizedBox(
      height: 48,
      child: Stack(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                key: ValueKey('workspace_tab_${tab.id}'),
                container: true,
                button: true,
                selected: active,
                label: '${tab.title} tab',
                onTap: onTap,
                excludeSemantics: true,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onTap,
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: 14,
                        right: onClose != null ? 2 : 14,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 112),
                          child: Text(
                            tab.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: WType.label.copyWith(
                              fontSize: 13,
                              color: fg,
                              fontWeight: active
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (onClose != null)
                Semantics(
                  key: ValueKey('close_tab_${tab.id}'),
                  container: true,
                  button: true,
                  label: 'Close ${tab.title}',
                  onTap: onClose,
                  excludeSemantics: true,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: onClose,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Icon(
                            Symbols.close_rounded,
                            size: 16,
                            color: active ? c.ink : c.inkSubtle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (active)
            Positioned(
              left: 8,
              right: 8,
              bottom: 0,
              child: Container(
                height: 3,
                decoration: BoxDecoration(
                  color: c.ink,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
