import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/tab_visibility.dart';
import '../cleanup/group_cleanup_screen.dart';
import '../duplicates/duplicate_images_screen.dart';
import '../files/files_screen.dart';
import '../home/home_screen.dart';
import '../review/review_screen.dart';
import '../sessions/sessions_screen.dart';

/// Descendant access to app-wide workspace tab navigation when enabled.
class AppShellController {
  const AppShellController({
    required this.openGroupCleanup,
    required this.openFiles,
    required this.openDuplicates,
    required this.openSessions,
    required this.openReview,
    required this.setIndividualReviewActive,
  });

  final VoidCallback openGroupCleanup;
  final VoidCallback openFiles;
  final VoidCallback openDuplicates;
  final VoidCallback openSessions;
  final void Function(String sessionId, String title) openReview;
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

/// Unified browser-style app shell.
///
/// `Home` is the sole permanent pinned tab on the far left; Group Cleanup,
/// Sessions, Duplicates, Review sessions, and Folder tabs open as closable
/// workspace tabs with per-tab nested Navigators and Back handling.
/// When `settings.appWideTabs` is disabled, renders `HomeScreen` directly.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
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
      openGroupCleanup: () =>
          state.openWorkspaceTab(WorkspaceTabKind.groupCleanup),
      openFiles: () => state.openWorkspaceTab(WorkspaceTabKind.folder),
      openDuplicates: () => state.openWorkspaceTab(WorkspaceTabKind.duplicates),
      openSessions: () => state.openWorkspaceTab(WorkspaceTabKind.sessions),
      openReview: (sessionId, title) => state.openWorkspaceTab(
        WorkspaceTabKind.review,
        sessionId: sessionId,
        title: title,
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
          backgroundColor: c.paper,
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
                    onNewFolderTab: () => state.openWorkspaceTab(
                      WorkspaceTabKind.folder,
                      forceNewFolder: true,
                    ),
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
      WorkspaceTabKind.review => ReviewScreen(
        sessionId: tab.sessionId ?? '',
        onIndividualModeChanged: (active) => _setIndividualMode(tab.id, active),
      ),
      WorkspaceTabKind.folder => FilesScreen(
        folderTabId: tab.folderTabId,
        embeddedInShell: true,
      ),
    };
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

class _WorkspaceTabBar extends StatelessWidget {
  const _WorkspaceTabBar({
    required this.tabs,
    required this.activeTabId,
    required this.onSelect,
    required this.onClose,
    required this.onNewFolderTab,
  });

  final List<WorkspaceTab> tabs;
  final String activeTabId;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onClose;
  final VoidCallback onNewFolderTab;

  static IconData _iconFor(WorkspaceTabKind kind) => switch (kind) {
    WorkspaceTabKind.home => Symbols.home_rounded,
    WorkspaceTabKind.groupCleanup => Symbols.tune_rounded,
    WorkspaceTabKind.sessions => Symbols.layers_rounded,
    WorkspaceTabKind.duplicates => Symbols.photo_library_rounded,
    WorkspaceTabKind.review => Symbols.view_carousel_rounded,
    WorkspaceTabKind.folder => Symbols.folder_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      height: 49,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: WSpace.xs),
              itemCount: tabs.length,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (_, i) {
                final tab = tabs[i];
                final active = tab.id == activeTabId;
                return _WorkspaceTabPill(
                  tab: tab,
                  icon: _iconFor(tab.kind),
                  active: active,
                  onTap: () => onSelect(tab.id),
                  onClose: tab.closable ? () => onClose(tab.id) : null,
                );
              },
            ),
          ),
          Container(width: 1, height: 22, color: c.hairline),
          Semantics(
            button: true,
            label: 'New folder tab',
            child: InkWell(
              onTap: onNewFolderTab,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(Symbols.add_rounded, size: 20, color: c.ink),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WorkspaceTabPill extends StatelessWidget {
  const _WorkspaceTabPill({
    required this.tab,
    required this.icon,
    required this.active,
    required this.onTap,
    required this.onClose,
  });

  final WorkspaceTab tab;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final bg = active ? c.ink : c.sunken;
    final fg = active ? c.onInk : c.inkMuted;
    return SizedBox(
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            top: 6,
            bottom: 6,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: WRadius.pillAll,
              ),
            ),
          ),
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
                    borderRadius: WRadius.pillAll,
                    onTap: onTap,
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: 12,
                        right: onClose != null ? 0 : 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, size: 15, color: fg),
                          const SizedBox(width: 5),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 112),
                            child: Text(
                              tab.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: WType.caption.copyWith(
                                color: fg,
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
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
                      borderRadius: WRadius.pillAll,
                      onTap: onClose,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Icon(
                            Symbols.close_rounded,
                            size: 16,
                            color: fg,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
