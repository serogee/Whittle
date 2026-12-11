import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/android_storage_gateway.dart';
import '../data/storage_gateway.dart';
import '../data/whittle_database.dart';
import '../domain/models/cleanup_history.dart';
import '../domain/models/cleanup_session.dart';
import '../domain/models/file_entry.dart';
import '../domain/search_query.dart';
import '../domain/session_engine.dart';
import 'library_index.dart';

enum WorkspaceTabKind {
  home,
  groupCleanup,
  sessions,
  duplicates,
  statistics,
  history,
  review,
  folder;

  static WorkspaceTabKind fromName(String value) {
    return WorkspaceTabKind.values.firstWhere(
      (e) => e.name == value,
      orElse: () => WorkspaceTabKind.home,
    );
  }
}

/// Snapshot of one page shown inside a [WorkspaceTab], used to restore prior
/// pages on Back without special-casing each parent screen.
class WorkspacePage {
  const WorkspacePage({
    required this.kind,
    required this.title,
    this.sessionId,
    this.folderUri,
    this.folderDisplayPath,
    this.folderViewMode,
    this.folderSortField,
    this.folderSortAscending,
    this.startInIndividual = true,
  });

  final WorkspaceTabKind kind;
  final String title;
  final String? sessionId;
  final String? folderUri;
  final String? folderDisplayPath;
  final FolderViewMode? folderViewMode;
  final SortField? folderSortField;
  final bool? folderSortAscending;
  final bool startInIndividual;

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'title': title,
    if (sessionId != null) 'sessionId': sessionId,
    if (folderUri != null) 'folderUri': folderUri,
    if (folderDisplayPath != null) 'folderDisplayPath': folderDisplayPath,
    if (folderViewMode != null) 'folderViewMode': folderViewMode!.name,
    if (folderSortField != null) 'folderSortField': folderSortField!.name,
    if (folderSortAscending != null) 'folderSortAscending': folderSortAscending,
    if (startInIndividual) 'startInIndividual': true,
  };

  static WorkspacePage? fromJson(Map<String, dynamic> m) {
    final kind = WorkspaceTabKind.fromName((m['kind'] as String?) ?? '');
    if (kind == WorkspaceTabKind.home) return null;
    final viewModeName = m['folderViewMode'] as String?;
    final sortFieldName = m['folderSortField'] as String?;
    return WorkspacePage(
      kind: kind,
      title: (m['title'] as String?) ?? 'Tab',
      sessionId: m['sessionId'] as String?,
      folderUri: m['folderUri'] as String?,
      folderDisplayPath: m['folderDisplayPath'] as String?,
      folderViewMode: viewModeName == null
          ? null
          : FolderViewMode.fromName(viewModeName),
      folderSortField: sortFieldName == null
          ? null
          : SortField.fromName(sortFieldName),
      folderSortAscending: m['folderSortAscending'] as bool?,
      startInIndividual: (m['startInIndividual'] as bool?) ?? true,
    );
  }
}

class WorkspaceTab {
  const WorkspaceTab({
    required this.id,
    required this.kind,
    required this.title,
    this.sessionId,
    this.folderTabId,
    this.openerTabId,
    this.startInIndividual = true,
    this.backStack = const [],
    this.pageVersion = 0,
  });

  static const String homeId = 'workspace_home';
  static const WorkspaceTab home = WorkspaceTab(
    id: homeId,
    kind: WorkspaceTabKind.home,
    title: 'Home',
  );

  final String id;
  final WorkspaceTabKind kind;
  final String title;
  final String? sessionId;
  final String? folderTabId;
  final String? openerTabId;
  final bool startInIndividual;
  final List<WorkspacePage> backStack;

  /// Incremented whenever the page rendered inside this tab changes so the
  /// nested navigator mounts the new screen cleanly.
  final int pageVersion;

  bool get closable => kind != WorkspaceTabKind.home;

  WorkspacePage toPage({FolderTabState? folder}) => WorkspacePage(
    kind: kind,
    title: folder?.title ?? title,
    sessionId: sessionId,
    folderUri: folder?.currentUri,
    folderDisplayPath: folder?.displayPath,
    folderViewMode: folder?.viewMode,
    folderSortField: folder?.sortField,
    folderSortAscending: folder?.sortAscending,
    startInIndividual: startInIndividual,
  );

  WorkspaceTab copyWith({
    WorkspaceTabKind? kind,
    String? title,
    String? sessionId,
    bool clearSessionId = false,
    String? folderTabId,
    bool clearFolderTabId = false,
    String? openerTabId,
    bool? startInIndividual,
    List<WorkspacePage>? backStack,
    int? pageVersion,
  }) => WorkspaceTab(
    id: id,
    kind: kind ?? this.kind,
    title: title ?? this.title,
    sessionId: clearSessionId ? null : (sessionId ?? this.sessionId),
    folderTabId: clearFolderTabId ? null : (folderTabId ?? this.folderTabId),
    openerTabId: openerTabId ?? this.openerTabId,
    startInIndividual: startInIndividual ?? this.startInIndividual,
    backStack: backStack ?? this.backStack,
    pageVersion: pageVersion ?? this.pageVersion,
  );

  Map<String, dynamic> toJson({FolderTabState? folder}) => {
    'id': id,
    'kind': kind.name,
    'title': title,
    'sessionId': sessionId,
    'folderTabId': folderTabId,
    'openerTabId': openerTabId,
    if (startInIndividual) 'startInIndividual': true,
    if (backStack.isNotEmpty)
      'backStack': [for (final p in backStack) p.toJson()],
    if (folder != null) ...{
      'folderUri': folder.currentUri,
      'folderDisplayPath': folder.displayPath,
      'isGridView': folder.isGridView,
      'viewMode': folder.viewMode.name,
    },
  };
}

class FolderTabState {
  FolderTabState({
    required this.id,
    required this.title,
    required this.currentUri,
    required this.displayPath,
    required this.sortField,
    required this.sortAscending,
    FolderViewMode? viewMode,
    bool isGridView = false,
    List<({String uri, String title, String displayPath})>? history,
    this.scrollOffset = 0,
  }) : viewMode =
           viewMode ??
           (isGridView ? FolderViewMode.grid : FolderViewMode.compact),
       history = history ?? [];

  final String id;
  String title;
  String currentUri;
  String displayPath;
  SortField sortField;
  bool sortAscending;
  FolderViewMode viewMode;
  bool get isGridView => viewMode.isGridLike;
  final List<({String uri, String title, String displayPath})> history;
  double scrollOffset;
  List<FileEntry> entries = const [];
  bool isLoading = false;
  int loadGeneration = 0;
  int metricsGeneration = 0;
  String? loadError;

  /// [entries] can be out of date, so the folder is read again when shown.
  bool needsReload = false;
  String searchQuery = '';
  final Set<String> selectedUris = {};
}

class WhittleAppState extends ChangeNotifier {
  WhittleAppState({WhittleDatabase? database, StorageGateway? gatewayOverride})
    : db = database ?? WhittleDatabase(),
      _injectedGateway = gatewayOverride;

  final WhittleDatabase db;
  final StorageGateway? _injectedGateway;

  late StorageGateway _gateway;
  late SessionEngine _sessionEngine;

  StorageGateway get gateway => _gateway;
  SessionEngine get sessionEngine => _sessionEngine;

  bool isInitialized = false;
  AccessStatus accessStatus = const AccessStatus(
    hasMediaAccess: false,
    locations: [],
  );
  WhittleSettingsData settings = const WhittleSettingsData();
  List<SessionSummary> sessions = const [];
  List<QuickMovePreset> quickMovePresets = const [];
  String? activeQuickMovePresetId;
  final List<FolderTabState> folderTabs = [];
  int activeTabIndex = 0;

  /// App-wide workspace tabs. `Home` is always pinned at index 0.
  final List<WorkspaceTab> workspaceTabs = [WorkspaceTab.home];
  String activeWorkspaceTabId = WorkspaceTab.homeId;
  bool _workspaceTabsRestored = false;
  Future<void> _pendingTabSave = Future.value();

  /// Completes once any queued workspace tab persistence writes finish.
  Future<void> get tabsPersisted => _pendingTabSave;

  bool get hasAllFilesAccess => accessStatus.hasAllFilesAccess;

  WorkspaceTab get activeWorkspaceTab => workspaceTabs.firstWhere(
    (t) => t.id == activeWorkspaceTabId,
    orElse: () => workspaceTabs.first,
  );

  /// Drives MaterialApp's themeMode without rebuilding the app on every change.
  final ValueNotifier<ThemeMode> themeModeListenable = ValueNotifier(
    ThemeMode.system,
  );

  @override
  void notifyListeners() {
    themeModeListenable.value = themeMode;
    super.notifyListeners();
  }

  /// Cached file index behind Home's suggestions.
  late final LibraryIndex libraryIndex = LibraryIndex(
    db: db,
    gateway: () => _gateway,
  );

  String? _accessSignature;
  DateTime? _lastLibraryIndexedAt;

  void _onLibraryIndexChanged() {
    final next = libraryIndex.indexedAt;
    if (next != null && next != _lastLibraryIndexedAt) {
      _lastLibraryIndexedAt = next;
      invalidateFolderMetrics();
    }
  }

  @override
  void dispose() {
    libraryIndex.removeListener(_onLibraryIndexChanged);
    libraryIndex.dispose();
    themeModeListenable.dispose();
    super.dispose();
  }

  ThemeMode get themeMode {
    switch (settings.themeMode) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  QuickMovePreset? get activeQuickMovePreset {
    if (quickMovePresets.isEmpty) return null;
    final id = activeQuickMovePresetId ?? settings.activeQuickMovePresetId;
    if (id != null) {
      for (final p in quickMovePresets) {
        if (p.id == id) return p;
      }
    }
    return quickMovePresets.first;
  }

  /// All configured Quick Move folders across every preset.
  List<QuickMoveFolder> get movePresets => [
    for (final p in quickMovePresets) ...p.folders,
  ];

  List<QuickMoveFolder> get visibleMovePresets =>
      activeQuickMovePreset?.visibleFolders ?? const [];

  /// Removes any leftover `whittle_demo_storage` directory left on disk by
  /// installs that enabled sample mode before it was removed.
  @visibleForTesting
  static Future<bool> cleanupLegacyDemoStorage({
    Directory? supportDirOverride,
  }) async {
    try {
      final base = supportDirOverride ?? await getApplicationSupportDirectory();
      final legacyDir = Directory(p.join(base.path, 'whittle_demo_storage'));
      if (await legacyDir.exists()) {
        await legacyDir.delete(recursive: true);
        return true;
      }
    } catch (_) {
      // Never block app startup if cleanup fails on a locked file.
    }
    return false;
  }

  Future<void> initialize() async {
    if (_injectedGateway == null) {
      await cleanupLegacyDemoStorage();
    }
    settings = await db.loadSettings();
    _gateway = _injectedGateway ?? AndroidStorageGateway();
    await _gateway.initialize();
    _sessionEngine = SessionEngine(db: db, gateway: _gateway);

    await db.deleteFinishedSessions();
    await refreshAccessAndData();
    final untouched = await db.deleteUntouchedSessions(except: _sessionsInTabs);
    if (untouched.isNotEmpty) sessions = await db.loadSessionSummaries();
    lifetimeStats = await db.loadLifetimeStats();
    historyBatchCount = await db.countHistoryBatches();
    libraryIndex.addListener(_onLibraryIndexChanged);
    isInitialized = true;
    notifyListeners();
    unawaited(libraryIndex.load());
  }

  Future<void> refreshAccessAndData() async {
    // Drop cached folder sizes on resume/refresh so deep subfolder changes
    // made outside Whittle (e.g. a new photo in DCIM/Camera) are picked up.
    invalidateFolderMetrics();
    accessStatus = await _gateway.getAccessStatus();
    final signature = [
      accessStatus.hasMediaAccess,
      accessStatus.hasAllFilesAccess,
      for (final l in accessStatus.locations) '${l.uri}:${l.isConnected}',
    ].join('|');
    // New or lost access changes what can be cleaned: rescan in the
    // background. The first load is handled by initialize().
    if (_accessSignature != null && signature != _accessSignature) {
      unawaited(libraryIndex.refresh());
    }
    _accessSignature = signature;
    sessions = await db.loadSessionSummaries();
    activeQuickMovePresetId = settings.activeQuickMovePresetId;
    await _loadAndVerifyPresets();

    if (!_workspaceTabsRestored) {
      _workspaceTabsRestored = true;
      await _restoreSavedWorkspaceTabs();
    }

    if (folderTabs.isEmpty) {
      final root = _defaultFolderRoot();
      if (root != null) {
        openNewFolderTab(
          uri: root.uri,
          title: root.title,
          displayPath: root.displayPath,
          switchTo: true,
          loadImmediately: false,
          persist: false,
        );
        await loadTabEntries(0);
      }
    } else {
      await loadTabEntries(activeTabIndex);
    }

    notifyListeners();
  }

  ({String uri, String title, String displayPath})? _defaultFolderRoot() {
    if (accessStatus.hasAllFilesAccess) {
      return (
        uri: _gateway.internalStorageRoot,
        title: 'Internal Storage',
        displayPath: 'Internal Storage',
      );
    }
    if (accessStatus.locations.isNotEmpty) {
      final first = accessStatus.locations.first;
      return (
        uri: first.uri,
        title: first.label,
        displayPath: first.displayPath,
      );
    }
    return null;
  }

  Future<void> _restoreSavedWorkspaceTabs() async {
    final raw = settings.savedWorkspaceTabsJson;
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw);
      if (list is! List) return;
      workspaceTabs
        ..clear()
        ..add(WorkspaceTab.home);
      folderTabs.clear();
      final rootFallback = _defaultFolderRoot();

      for (final item in list) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        final kind = WorkspaceTabKind.fromName((m['kind'] as String?) ?? '');
        if (kind == WorkspaceTabKind.home) continue;
        final id = (m['id'] as String?) ?? '';
        final title = (m['title'] as String?) ?? 'Tab';
        if (id.isEmpty) continue;

        final restoredBackStack = <WorkspacePage>[];
        final rawStack = m['backStack'];
        if (rawStack is List) {
          for (final entry in rawStack) {
            if (entry is! Map) continue;
            final page = WorkspacePage.fromJson(
              Map<String, dynamic>.from(entry),
            );
            if (page == null) continue;
            if (page.kind == WorkspaceTabKind.review &&
                (page.sessionId == null ||
                    !sessions.any((s) => s.id == page.sessionId))) {
              continue;
            }
            restoredBackStack.add(page);
          }
        }

        if (kind == WorkspaceTabKind.review) {
          final sid = m['sessionId'] as String?;
          if (sid == null || !sessions.any((s) => s.id == sid)) continue;
          workspaceTabs.add(
            WorkspaceTab(
              id: id,
              kind: kind,
              title: title,
              sessionId: sid,
              openerTabId: m['openerTabId'] as String?,
              startInIndividual: (m['startInIndividual'] as bool?) ?? true,
              backStack: restoredBackStack,
            ),
          );
        } else if (kind == WorkspaceTabKind.folder) {
          var folderUri = (m['folderUri'] as String?) ?? '';
          var folderTitle = title;
          var folderDisplay = (m['folderDisplayPath'] as String?) ?? title;
          final isGrid = (m['isGridView'] as bool?) ?? false;
          final savedModeName = m['viewMode'] as String?;
          final restoredMode = savedModeName != null
              ? FolderViewMode.fromName(savedModeName)
              : (isGrid ? FolderViewMode.grid : FolderViewMode.compact);

          var available = false;
          if (folderUri.isNotEmpty) {
            try {
              available = await _gateway.checkDestinationAvailable(folderUri);
            } catch (_) {}
          }
          if (!available && rootFallback != null) {
            folderUri = rootFallback.uri;
            folderTitle = rootFallback.title;
            folderDisplay = rootFallback.displayPath;
          }
          if (folderUri.isEmpty) continue;

          final folderTabId =
              (m['folderTabId'] as String?) ??
              'tab_restored_${folderTabs.length}';
          folderTabs.add(
            FolderTabState(
              id: folderTabId,
              title: folderTitle,
              currentUri: folderUri,
              displayPath: folderDisplay,
              sortField: settings.sortField,
              sortAscending: settings.sortAscending,
              viewMode: restoredMode,
            ),
          );
          workspaceTabs.add(
            WorkspaceTab(
              id: id,
              kind: WorkspaceTabKind.folder,
              title: folderTitle,
              folderTabId: folderTabId,
              openerTabId: m['openerTabId'] as String?,
              backStack: restoredBackStack,
            ),
          );
        } else {
          workspaceTabs.add(
            WorkspaceTab(
              id: id,
              kind: kind,
              title: title,
              openerTabId: m['openerTabId'] as String?,
              backStack: restoredBackStack,
            ),
          );
        }
      }

      final savedActive = settings.activeWorkspaceTabId;
      if (savedActive != null &&
          workspaceTabs.any((t) => t.id == savedActive)) {
        activeWorkspaceTabId = savedActive;
      } else {
        activeWorkspaceTabId = WorkspaceTab.homeId;
      }
      final activeWs = activeWorkspaceTab;
      if (activeWs.kind == WorkspaceTabKind.folder &&
          activeWs.folderTabId != null) {
        final idx = folderTabs.indexWhere((f) => f.id == activeWs.folderTabId);
        if (idx >= 0) activeTabIndex = idx;
      }
      if (folderTabs.isNotEmpty) {
        await loadTabEntries(activeTabIndex);
      }
    } catch (_) {
      workspaceTabs
        ..clear()
        ..add(WorkspaceTab.home);
      activeWorkspaceTabId = WorkspaceTab.homeId;
    }
  }

  Future<void> _persistWorkspaceTabs() {
    final encoded = jsonEncode([
      for (final t in workspaceTabs)
        if (t.kind != WorkspaceTabKind.home)
          t.toJson(
            folder: t.folderTabId == null
                ? null
                : folderTabs.where((f) => f.id == t.folderTabId).firstOrNull,
          ),
    ]);
    final activeId = activeWorkspaceTabId;
    settings = settings.copyWith(
      savedWorkspaceTabsJson: encoded,
      activeWorkspaceTabId: activeId,
    );
    return _pendingTabSave = _pendingTabSave.then((_) async {
      try {
        await db.saveSetting('saved_workspace_tabs_json', encoded);
        await db.saveSetting('active_workspace_tab_id', activeId);
      } catch (_) {
        // Ignore shutdown races if the database was already closed.
      }
    });
  }

  // ---------------- Storage Access ----------------

  Future<bool> requestMediaPermissions() async {
    final granted = await _gateway.requestMediaPermissions();
    await refreshAccessAndData();
    return granted;
  }

  Future<bool> requestAllFilesAccess() async {
    final granted = await _gateway.requestAllFilesAccess();
    await refreshAccessAndData();
    return granted;
  }

  Future<StorageLocation?> addLocalFolder() async {
    final picked = await _gateway.pickFolderTree();
    if (picked != null) {
      await refreshAccessAndData();
    }
    return picked;
  }

  Future<void> removeLocalFolder(String uri) async {
    await _gateway.releaseFolderTree(uri);
    await refreshAccessAndData();
  }

  // ---------------- Workspace Tabs & Folder Tabs ----------------

  FolderTabState? get activeTab =>
      folderTabs.isEmpty ? null : folderTabs[activeTabIndex];

  FolderTabState? folderTabById(String? id) {
    if (id == null) return null;
    return folderTabs.where((t) => t.id == id).firstOrNull;
  }

  int folderTabIndexById(String? id) {
    if (id == null) return -1;
    return folderTabs.indexWhere((t) => t.id == id);
  }

  String _defaultTitleForKind(WorkspaceTabKind kind) => switch (kind) {
    WorkspaceTabKind.home => 'Home',
    WorkspaceTabKind.groupCleanup => 'Group cleanup',
    WorkspaceTabKind.sessions => 'Sessions',
    WorkspaceTabKind.duplicates => 'Duplicates',
    WorkspaceTabKind.statistics => 'Statistics',
    WorkspaceTabKind.history => 'History',
    WorkspaceTabKind.review => 'Review',
    WorkspaceTabKind.folder =>
      _defaultFolderRoot()?.title ?? 'Internal Storage',
  };

  void _releaseFolderTabState(String? folderTabId) {
    if (folderTabId == null) return;
    if (workspaceTabs.any((t) => t.folderTabId == folderTabId)) return;
    final fIdx = folderTabs.indexWhere((f) => f.id == folderTabId);
    if (fIdx >= 0 && folderTabs.length > 1) {
      folderTabs.removeAt(fIdx);
      if (fIdx < activeTabIndex) {
        activeTabIndex--;
      } else if (activeTabIndex >= folderTabs.length) {
        activeTabIndex = folderTabs.length - 1;
      }
    }
  }

  FolderTabState _allocateFolderState({
    String? folderUri,
    String? folderTitle,
    String? folderDisplayPath,
    FolderViewMode? viewMode,
    SortField? sortField,
    bool? sortAscending,
    required bool forceNew,
  }) {
    final root = _defaultFolderRoot();
    final targetUri = folderUri ?? root?.uri ?? _gateway.internalStorageRoot;
    final targetTitle = folderTitle ?? root?.title ?? 'Internal Storage';
    final targetDisplay = folderDisplayPath ?? root?.displayPath ?? targetTitle;

    if (!forceNew &&
        folderUri == null &&
        folderTabs.isNotEmpty &&
        !workspaceTabs.any((w) => w.folderTabId == folderTabs.first.id)) {
      activeTabIndex = 0;
      return folderTabs.first;
    }

    final folderState = openNewFolderTab(
      uri: targetUri,
      title: targetTitle,
      displayPath: targetDisplay,
      switchTo: true,
      loadImmediately: true,
      persist: false,
    );
    if (viewMode != null) folderState.viewMode = viewMode;
    if (sortField != null) folderState.sortField = sortField;
    if (sortAscending != null) folderState.sortAscending = sortAscending;
    return folderState;
  }

  /// Opens a destination inside the workspace tab shell.
  ///
  /// - `Home` is permanent and pinned first; selecting it keeps existing tabs.
  /// - By default (`createNewTab == false` and `forceNewFolder == false`),
  ///   after one working tab exists, navigation overwrites the active non-Home
  ///   tab (pushing its previous page onto its `backStack`) or, when on Home,
  ///   overwrites the last opened non-Home tab with an empty `backStack`.
  /// - Additional tabs are created only when explicitly requested via
  ///   `createNewTab: true` or `forceNewFolder: true` from the tab bar menu.
  WorkspaceTab openWorkspaceTab(
    WorkspaceTabKind kind, {
    String? title,
    String? sessionId,
    String? folderUri,
    String? folderTitle,
    String? folderDisplayPath,
    bool forceNewFolder = false,
    bool createNewTab = false,
    bool startInIndividual = true,
  }) {
    if (kind == WorkspaceTabKind.home) {
      activeWorkspaceTabId = WorkspaceTab.homeId;
      notifyListeners();
      unawaited(_persistWorkspaceTabs());
      return WorkspaceTab.home;
    }

    final explicitNew = createNewTab || forceNewFolder;
    final openerId = activeWorkspaceTabId;

    // Explicit multi-tab creation (tab bar New folder tab / Clone).
    if (explicitNew) {
      if (kind == WorkspaceTabKind.folder) {
        final folderState = _allocateFolderState(
          folderUri: folderUri,
          folderTitle: folderTitle ?? title,
          folderDisplayPath: folderDisplayPath,
          forceNew: true,
        );
        final wsTab = WorkspaceTab(
          id: 'ws_folder_${DateTime.now().microsecondsSinceEpoch}_${workspaceTabs.length}',
          kind: WorkspaceTabKind.folder,
          title: folderState.title,
          folderTabId: folderState.id,
          openerTabId: openerId,
        );
        workspaceTabs.add(wsTab);
        activeWorkspaceTabId = wsTab.id;
        notifyListeners();
        unawaited(_persistWorkspaceTabs());
        return wsTab;
      }
      final wsTab = WorkspaceTab(
        id: 'ws_${kind.name}_${DateTime.now().microsecondsSinceEpoch}_${workspaceTabs.length}',
        kind: kind,
        title: title ?? _defaultTitleForKind(kind),
        sessionId: kind == WorkspaceTabKind.review ? sessionId : null,
        openerTabId: openerId,
        startInIndividual: startInIndividual,
      );
      workspaceTabs.add(wsTab);
      activeWorkspaceTabId = wsTab.id;
      notifyListeners();
      unawaited(_persistWorkspaceTabs());
      return wsTab;
    }

    // Decide whether to overwrite an existing tab or create the first tab.
    final activeIdx = workspaceTabs.indexWhere(
      (t) => t.id == activeWorkspaceTabId,
    );
    final bool fromHome =
        activeIdx <= 0 ||
        workspaceTabs[activeIdx].kind == WorkspaceTabKind.home;

    int targetIdx = -1;
    if (!fromHome) {
      targetIdx = activeIdx;
    } else if (workspaceTabs.length > 1) {
      targetIdx = workspaceTabs.length - 1;
    }

    if (targetIdx > 0) {
      final current = workspaceTabs[targetIdx];
      // No-op if overwriting the active tab with the exact same page.
      if (!fromHome &&
          current.kind == kind &&
          (kind != WorkspaceTabKind.review || current.sessionId == sessionId) &&
          (kind != WorkspaceTabKind.folder ||
              folderUri == null ||
              folderTabById(current.folderTabId)?.currentUri == folderUri)) {
        return current;
      }

      final currentFolder = folderTabById(current.folderTabId);
      final nextStack = fromHome
          ? const <WorkspacePage>[]
          : <WorkspacePage>[
              ...current.backStack,
              current.toPage(folder: currentFolder),
            ];

      String? nextFolderTabId;
      String nextTitle;
      if (kind == WorkspaceTabKind.folder) {
        final folderState = _allocateFolderState(
          folderUri: folderUri,
          folderTitle: folderTitle ?? title,
          folderDisplayPath: folderDisplayPath,
          forceNew: folderUri != null,
        );
        nextFolderTabId = folderState.id;
        nextTitle = folderState.title;
      } else {
        nextTitle = title ?? _defaultTitleForKind(kind);
      }

      final replacedFolderId = current.folderTabId;
      final updated = current.copyWith(
        kind: kind,
        title: nextTitle,
        sessionId: kind == WorkspaceTabKind.review ? sessionId : null,
        clearSessionId: kind != WorkspaceTabKind.review,
        folderTabId: nextFolderTabId,
        clearFolderTabId: kind != WorkspaceTabKind.folder,
        startInIndividual: kind == WorkspaceTabKind.review
            ? startInIndividual
            : false,
        backStack: nextStack,
        pageVersion: current.pageVersion + 1,
      );
      workspaceTabs[targetIdx] = updated;
      if (replacedFolderId != null && replacedFolderId != nextFolderTabId) {
        _releaseFolderTabState(replacedFolderId);
      }
      activeWorkspaceTabId = updated.id;
      notifyListeners();
      unawaited(_persistWorkspaceTabs());
      return updated;
    }

    // First working tab (only Home is open so far).
    if (kind == WorkspaceTabKind.folder) {
      final folderState = _allocateFolderState(
        folderUri: folderUri,
        folderTitle: folderTitle ?? title,
        folderDisplayPath: folderDisplayPath,
        forceNew: folderUri != null,
      );
      final wsTab = WorkspaceTab(
        id: 'ws_folder_${DateTime.now().microsecondsSinceEpoch}_${workspaceTabs.length}',
        kind: WorkspaceTabKind.folder,
        title: folderState.title,
        folderTabId: folderState.id,
        openerTabId: openerId,
      );
      workspaceTabs.add(wsTab);
      activeWorkspaceTabId = wsTab.id;
      notifyListeners();
      unawaited(_persistWorkspaceTabs());
      return wsTab;
    }

    final wsTab = WorkspaceTab(
      id: 'ws_${kind.name}_${DateTime.now().microsecondsSinceEpoch}_${workspaceTabs.length}',
      kind: kind,
      title: title ?? _defaultTitleForKind(kind),
      sessionId: kind == WorkspaceTabKind.review ? sessionId : null,
      openerTabId: openerId,
      startInIndividual: startInIndividual,
    );
    workspaceTabs.add(wsTab);
    activeWorkspaceTabId = wsTab.id;
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
    return wsTab;
  }

  /// Closes the current non-Home tab and switches to Home (used by Sidebar Home).
  void closeCurrentTabAndGoHome() {
    final active = activeWorkspaceTab;
    if (active.closable) {
      closeWorkspaceTab(active.id, focusHome: true);
      return;
    }
    if (activeWorkspaceTabId != WorkspaceTab.homeId) {
      activeWorkspaceTabId = WorkspaceTab.homeId;
      notifyListeners();
      unawaited(_persistWorkspaceTabs());
    }
  }

  /// Handles Back on [tabId]: pops its `backStack` to restore the previous page
  /// in place, or closes the tab and returns to Home when the stack is empty.
  bool navigateBackFromTab(String tabId) {
    final idx = workspaceTabs.indexWhere((t) => t.id == tabId);
    if (idx <= 0) return false;
    final current = workspaceTabs[idx];
    if (current.backStack.isEmpty) {
      closeWorkspaceTab(tabId, focusHome: true);
      return true;
    }

    final nextStack = List<WorkspacePage>.from(current.backStack);
    final prev = nextStack.removeLast();
    final replacedFolderId = current.folderTabId;

    String? restoredFolderId;
    String restoredTitle = prev.title;
    if (prev.kind == WorkspaceTabKind.folder) {
      final folderState = _allocateFolderState(
        folderUri: prev.folderUri,
        folderTitle: prev.title,
        folderDisplayPath: prev.folderDisplayPath,
        viewMode: prev.folderViewMode,
        sortField: prev.folderSortField,
        sortAscending: prev.folderSortAscending,
        forceNew: prev.folderUri != null,
      );
      restoredFolderId = folderState.id;
      restoredTitle = folderState.title;
    }

    final restored = current.copyWith(
      kind: prev.kind,
      title: restoredTitle,
      sessionId: prev.kind == WorkspaceTabKind.review ? prev.sessionId : null,
      clearSessionId: prev.kind != WorkspaceTabKind.review,
      folderTabId: restoredFolderId,
      clearFolderTabId: prev.kind != WorkspaceTabKind.folder,
      startInIndividual: prev.kind == WorkspaceTabKind.review
          ? prev.startInIndividual
          : false,
      backStack: nextStack,
      pageVersion: current.pageVersion + 1,
    );
    workspaceTabs[idx] = restored;
    if (replacedFolderId != null && replacedFolderId != restoredFolderId) {
      _releaseFolderTabState(replacedFolderId);
    }
    activeWorkspaceTabId = restored.id;
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
    return true;
  }

  void selectWorkspaceTab(String tabId) {
    final target = workspaceTabs.where((t) => t.id == tabId).firstOrNull;
    if (target == null) return;
    activeWorkspaceTabId = target.id;
    if (target.kind == WorkspaceTabKind.folder && target.folderTabId != null) {
      final idx = folderTabs.indexWhere((f) => f.id == target.folderTabId);
      if (idx >= 0) {
        activeTabIndex = idx;
      }
    }
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
  }

  bool hasOpenReviewTab(String sessionId) => workspaceTabs.any(
    (t) => t.kind == WorkspaceTabKind.review && t.sessionId == sessionId,
  );

  /// Sessions shown in a tab, or one Back away in it.
  Set<String> get _sessionsInTabs => {
    for (final t in workspaceTabs) ...[
      if (t.kind == WorkspaceTabKind.review) ?t.sessionId,
      for (final p in t.backStack)
        if (p.kind == WorkspaceTabKind.review) ?p.sessionId,
    ],
  };

  void closeWorkspaceTabsForSession(String sessionId) {
    // Strip any finished session from back stacks first so Back never returns
    // to a session that was already deleted.
    for (var i = 0; i < workspaceTabs.length; i++) {
      final tab = workspaceTabs[i];
      if (tab.backStack.any(
        (p) => p.kind == WorkspaceTabKind.review && p.sessionId == sessionId,
      )) {
        workspaceTabs[i] = tab.copyWith(
          backStack: [
            for (final p in tab.backStack)
              if (!(p.kind == WorkspaceTabKind.review &&
                  p.sessionId == sessionId))
                p,
          ],
        );
      }
    }

    final matchingIds = [
      for (final t in workspaceTabs)
        if (t.kind == WorkspaceTabKind.review && t.sessionId == sessionId) t.id,
    ];
    for (final id in matchingIds) {
      navigateBackFromTab(id);
    }
  }

  void closeWorkspaceTab(String tabId, {bool focusHome = false}) {
    final idx = workspaceTabs.indexWhere((t) => t.id == tabId);
    if (idx <= 0) return; // Home (index 0) is permanent and never closable.
    final removed = workspaceTabs.removeAt(idx);
    if (removed.kind == WorkspaceTabKind.folder &&
        removed.folderTabId != null) {
      _releaseFolderTabState(removed.folderTabId);
    }
    if (activeWorkspaceTabId == tabId) {
      if (focusHome) {
        activeWorkspaceTabId = WorkspaceTab.homeId;
      } else {
        final opener = removed.openerTabId == null
            ? null
            : workspaceTabs
                  .where((t) => t.id == removed.openerTabId)
                  .firstOrNull;
        final fallbackIdx = (idx - 1).clamp(0, workspaceTabs.length - 1);
        final next = opener ?? workspaceTabs[fallbackIdx];
        activeWorkspaceTabId = next.id;
        if (next.kind == WorkspaceTabKind.folder && next.folderTabId != null) {
          final fIdx = folderTabs.indexWhere((f) => f.id == next.folderTabId);
          if (fIdx >= 0) activeTabIndex = fIdx;
        }
      }
    }
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
  }

  WorkspaceTab? cloneFolderWorkspaceTab(String tabId) {
    final sourceWs = workspaceTabs.where((t) => t.id == tabId).firstOrNull;
    if (sourceWs == null || sourceWs.kind != WorkspaceTabKind.folder) {
      return null;
    }
    final sourceFolder = folderTabById(sourceWs.folderTabId);
    if (sourceFolder == null) return null;
    final cloned = openWorkspaceTab(
      WorkspaceTabKind.folder,
      folderUri: sourceFolder.currentUri,
      folderTitle: sourceFolder.title,
      folderDisplayPath: sourceFolder.displayPath,
      forceNewFolder: true,
    );
    final clonedFolder = folderTabById(cloned.folderTabId);
    if (clonedFolder != null) {
      clonedFolder.sortField = sourceFolder.sortField;
      clonedFolder.sortAscending = sourceFolder.sortAscending;
      clonedFolder.viewMode = sourceFolder.viewMode;
      clonedFolder.history.addAll(sourceFolder.history);
      notifyListeners();
      unawaited(_persistWorkspaceTabs());
    }
    return cloned;
  }

  void closeOtherWorkspaceTabs(String keepId) {
    _closeWorkspaceTabsWhere((_, t) => t.closable && t.id != keepId);
  }

  void closeLeftWorkspaceTabs(String anchorId) {
    final anchorIdx = workspaceTabs.indexWhere((t) => t.id == anchorId);
    if (anchorIdx <= 1) return;
    _closeWorkspaceTabsWhere((i, t) => t.closable && i < anchorIdx);
  }

  void closeRightWorkspaceTabs(String anchorId) {
    final anchorIdx = workspaceTabs.indexWhere((t) => t.id == anchorId);
    if (anchorIdx < 0 || anchorIdx >= workspaceTabs.length - 1) return;
    _closeWorkspaceTabsWhere((i, t) => t.closable && i > anchorIdx);
  }

  void _closeWorkspaceTabsWhere(
    bool Function(int index, WorkspaceTab tab) shouldClose,
  ) {
    final toRemoveIds = <String>{};
    final removedFolderIds = <String>{};
    for (var i = 0; i < workspaceTabs.length; i++) {
      final t = workspaceTabs[i];
      if (shouldClose(i, t)) {
        toRemoveIds.add(t.id);
        if (t.folderTabId != null) {
          removedFolderIds.add(t.folderTabId!);
        }
      }
    }
    if (toRemoveIds.isEmpty) return;
    workspaceTabs.removeWhere((t) => toRemoveIds.contains(t.id));
    if (removedFolderIds.isNotEmpty) {
      for (final fId in removedFolderIds) {
        if (folderTabs.length > 1) {
          folderTabs.removeWhere((f) => f.id == fId);
        }
      }
      if (activeTabIndex >= folderTabs.length) {
        activeTabIndex = (folderTabs.length - 1).clamp(0, folderTabs.length);
      }
    }
    if (!workspaceTabs.any((t) => t.id == activeWorkspaceTabId)) {
      activeWorkspaceTabId = workspaceTabs.last.id;
    }
    final activeWs = activeWorkspaceTab;
    if (activeWs.kind == WorkspaceTabKind.folder &&
        activeWs.folderTabId != null) {
      final fIdx = folderTabs.indexWhere((f) => f.id == activeWs.folderTabId);
      if (fIdx >= 0) activeTabIndex = fIdx;
    }
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
  }

  void _syncWorkspaceTitleForFolder(FolderTabState tab) {
    for (var i = 0; i < workspaceTabs.length; i++) {
      if (workspaceTabs[i].folderTabId == tab.id) {
        workspaceTabs[i] = workspaceTabs[i].copyWith(title: tab.title);
      }
    }
  }

  FolderTabState openNewFolderTab({
    required String uri,
    required String title,
    required String displayPath,
    bool switchTo = true,
    bool loadImmediately = true,
    bool persist = true,
  }) {
    final tab = FolderTabState(
      id: 'tab_${DateTime.now().microsecondsSinceEpoch}_${folderTabs.length}',
      title: title,
      currentUri: uri,
      displayPath: displayPath,
      sortField: settings.sortField,
      sortAscending: settings.sortAscending,
    );
    folderTabs.add(tab);
    if (switchTo) {
      activeTabIndex = folderTabs.length - 1;
    }
    notifyListeners();
    if (loadImmediately) {
      loadTabEntries(folderTabs.length - 1);
    }
    if (persist) {
      unawaited(_persistWorkspaceTabs());
    }
    return tab;
  }

  void selectTab(int index) {
    if (index < 0 || index >= folderTabs.length) return;
    activeTabIndex = index;
    notifyListeners();
  }

  /// Goes back to a folder tab, which then reads its folder again.
  void restoreTabById(String? tabId) {
    if (tabId == null) return;
    final idx = folderTabs.indexWhere((t) => t.id == tabId);
    if (idx >= 0) {
      activeTabIndex = idx;
      folderTabs[idx].needsReload = true;
      notifyListeners();
    }
  }

  void closeTab(int index) {
    if (folderTabs.length <= 1 || index < 0 || index >= folderTabs.length) {
      return;
    }
    folderTabs[index].metricsGeneration++;
    unawaited(_gateway.cancelFolderSizeMeasurement());
    final removed = folderTabs.removeAt(index);
    workspaceTabs.removeWhere((w) => w.folderTabId == removed.id);
    if (index < activeTabIndex) {
      activeTabIndex--;
    } else if (activeTabIndex >= folderTabs.length) {
      activeTabIndex = folderTabs.length - 1;
    }
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
  }

  Future<void> navigateTabInto(
    int tabIndex, {
    required String uri,
    required String title,
    required String displayPath,
  }) async {
    final tab = folderTabs[tabIndex];
    tab.metricsGeneration++;
    unawaited(_gateway.cancelFolderSizeMeasurement());
    tab.history.add((
      uri: tab.currentUri,
      title: tab.title,
      displayPath: tab.displayPath,
    ));
    tab.currentUri = uri;
    tab.title = title;
    tab.displayPath = displayPath;
    tab.scrollOffset = 0;
    tab.selectedUris.clear();
    _syncWorkspaceTitleForFolder(tab);
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
    await loadTabEntries(tabIndex);
  }

  Future<bool> navigateTabBack(int tabIndex) async {
    final tab = folderTabs[tabIndex];
    if (tab.history.isEmpty) return false;
    tab.metricsGeneration++;
    unawaited(_gateway.cancelFolderSizeMeasurement());
    final prev = tab.history.removeLast();
    tab.currentUri = prev.uri;
    tab.title = prev.title;
    tab.displayPath = prev.displayPath;
    tab.scrollOffset = 0;
    tab.selectedUris.clear();
    _syncWorkspaceTitleForFolder(tab);
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
    await loadTabEntries(tabIndex);
    return true;
  }

  /// Jumps directly to an ancestor breadcrumb entry at [historyIndex].
  Future<void> navigateTabToBreadcrumb(int tabIndex, int historyIndex) async {
    if (tabIndex < 0 || tabIndex >= folderTabs.length) return;
    final tab = folderTabs[tabIndex];
    if (historyIndex < 0 || historyIndex >= tab.history.length) return;
    tab.metricsGeneration++;
    unawaited(_gateway.cancelFolderSizeMeasurement());
    final target = tab.history[historyIndex];
    tab.history.removeRange(historyIndex, tab.history.length);
    tab.currentUri = target.uri;
    tab.title = target.title;
    tab.displayPath = target.displayPath;
    tab.scrollOffset = 0;
    tab.selectedUris.clear();
    _syncWorkspaceTitleForFolder(tab);
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
    await loadTabEntries(tabIndex);
  }

  final Map<
    String,
    ({int modifiedAtMs, DateTime cachedAt, FolderSummaryMetrics metrics})
  >
  _folderMetricsCache = {};
  static const int _maxFolderMetricsCacheEntries = 400;
  static const Duration folderMetricsTtl = Duration(seconds: 60);

  /// Returns cached recursive size/count/preview for [folder] when fresh
  /// (matching both direct mtime and TTL so deep subfolder edits expire).
  FolderSummaryMetrics? cachedFolderMetrics(FileEntry folder) {
    final entry = _folderMetricsCache[folder.uri];
    if (entry == null) return null;
    if (entry.modifiedAtMs != folder.modifiedAt.millisecondsSinceEpoch) {
      return null;
    }
    if (DateTime.now().difference(entry.cachedAt) > folderMetricsTtl) {
      return null;
    }
    return entry.metrics;
  }

  /// Clears cached folder metrics for [affectedPath] and its ancestors (or all
  /// entries when [affectedPath] is null).
  void invalidateFolderMetrics([String? affectedPath]) {
    if (affectedPath == null || affectedPath.isEmpty) {
      _folderMetricsCache.clear();
      return;
    }
    final norm = affectedPath.replaceAll('\\', '/').toLowerCase();
    _folderMetricsCache.removeWhere((uri, _) {
      final u = uri.replaceAll('\\', '/').toLowerCase();
      return norm == u || norm.startsWith('$u/') || u.startsWith('$norm/');
    });
  }

  void _putFolderMetrics(
    String uri,
    int modifiedAtMs,
    FolderSummaryMetrics metrics,
  ) {
    if (_folderMetricsCache.length >= _maxFolderMetricsCacheEntries &&
        !_folderMetricsCache.containsKey(uri)) {
      _folderMetricsCache.remove(_folderMetricsCache.keys.first);
    }
    _folderMetricsCache[uri] = (
      modifiedAtMs: modifiedAtMs,
      cachedAt: DateTime.now(),
      metrics: metrics,
    );
  }

  /// Two-tier background folder sizing for [tabIndex]:
  /// 1) Instant SQLite rollup from `library_files` (sizes + media preview).
  /// 2) Lazy, cancellable stat-only native walk for plain-path folders not yet
  ///    exact in cache. At Internal Storage root when the library index is ready
  ///    and [forceRefresh] is false, uses the SQLite rollup for indexed folders
  ///    so opening Detailed view at root never walks the entire phone.
  Future<void> loadFolderMetricsForTab(
    int tabIndex, {
    bool forceRefresh = false,
  }) async {
    if (tabIndex < 0 || tabIndex >= folderTabs.length) return;
    final tab = folderTabs[tabIndex];
    final folders = tab.entries.where((e) => e.isDirectory).toList();
    if (folders.isEmpty) return;

    final gen = ++tab.metricsGeneration;
    final currentUri = tab.currentUri;
    final isStorageRoot = WhittleDatabase.normalizeFolderRelPath(
      currentUri,
      _gateway.internalStorageRoot,
    ).isEmpty;

    // Tier 1: fast SQLite rollup (also populates representative media previews).
    final needRollup =
        forceRefresh || folders.any((f) => cachedFolderMetrics(f) == null);
    Map<String, FolderSummaryMetrics> rolled = const {};
    if (needRollup) {
      try {
        rolled = await db.loadChildFolderMetrics(
          parentPath: currentUri,
          storageRoot: _gateway.internalStorageRoot,
          childFolders: folders,
        );
        if (gen != tab.metricsGeneration || tab.currentUri != currentUri) {
          return;
        }
        for (final f in folders) {
          final m = rolled[f.uri];
          if (m == null) continue;
          final existing = forceRefresh ? null : cachedFolderMetrics(f);
          if (existing != null && existing.isExact) {
            if (existing.previewFile == null && m.previewFile != null) {
              _putFolderMetrics(
                f.uri,
                f.modifiedAt.millisecondsSinceEpoch,
                FolderSummaryMetrics(
                  totalBytes: existing.totalBytes,
                  recursiveItemCount: existing.recursiveItemCount,
                  previewFile: m.previewFile,
                  isExact: true,
                ),
              );
            }
          } else {
            _putFolderMetrics(f.uri, f.modifiedAt.millisecondsSinceEpoch, m);
          }
        }
        if (tab.sortField == SortField.size) {
          tab.entries = _sortEntries(
            tab.entries,
            tab.sortField,
            tab.sortAscending,
          );
        }
        notifyListeners();
      } catch (_) {}
    }

    // Tier 2: lazy stat-only native walk for plain-path folders not yet exact.
    // Avoid walking the whole phone at Internal Storage root when the library
    // index already supplied folder totals (explicit Refresh still measures).
    final skipIndexedRootWalk =
        isStorageRoot &&
        !forceRefresh &&
        libraryIndex.status == LibraryStatus.ready;
    final pathsToMeasure = <String>[];
    final folderByPath = <String, FileEntry>{};
    for (final f in folders) {
      final path = f.localPath ?? (f.uri.startsWith('/') ? f.uri : null);
      if (path == null || path.isEmpty) continue;
      final cached = forceRefresh ? null : cachedFolderMetrics(f);
      if (cached != null && cached.isExact) continue;
      if (skipIndexedRootWalk) {
        final rolledItemCount =
            rolled[f.uri]?.recursiveItemCount ??
            cached?.recursiveItemCount ??
            0;
        if (rolledItemCount > 0 || (f.childCount ?? 0) == 0) continue;
      }
      pathsToMeasure.add(path);
      folderByPath[path] = f;
    }
    if (pathsToMeasure.isEmpty) return;

    try {
      final measured = await _gateway.measureFolderSizes(pathsToMeasure);
      if (gen != tab.metricsGeneration || tab.currentUri != currentUri) return;
      if (measured.isEmpty) return;
      for (final entry in measured.entries) {
        final folder = folderByPath[entry.key];
        if (folder == null) continue;
        final prev = cachedFolderMetrics(folder);
        _putFolderMetrics(
          folder.uri,
          folder.modifiedAt.millisecondsSinceEpoch,
          FolderSummaryMetrics(
            totalBytes: entry.value.totalBytes,
            recursiveItemCount: entry.value.itemCount,
            previewFile: prev?.previewFile,
            isExact: true,
          ),
        );
      }
      if (tab.sortField == SortField.size) {
        tab.entries = _sortEntries(
          tab.entries,
          tab.sortField,
          tab.sortAscending,
        );
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> loadTabEntries(int tabIndex, {bool forceMetrics = false}) async {
    if (tabIndex < 0 || tabIndex >= folderTabs.length) return;
    final tab = folderTabs[tabIndex];
    final generation = ++tab.loadGeneration;
    final uri = tab.currentUri;
    tab.needsReload = false;
    if (forceMetrics) {
      invalidateFolderMetrics(uri);
    }
    tab.isLoading = true;
    tab.loadError = null;
    notifyListeners();
    try {
      final raw = await _gateway.listDirectory(
        uri,
        recursive: false,
        excludeProtected: true,
      );
      // A newer navigation started while this one was loading: drop it.
      if (generation != tab.loadGeneration) return;
      tab.entries = _sortEntries(raw, tab.sortField, tab.sortAscending);
    } catch (e) {
      if (generation != tab.loadGeneration) return;
      tab.entries = const [];
      tab.loadError =
          "Couldn't open this folder. Check that Whittle still has access.";
    } finally {
      if (generation == tab.loadGeneration) {
        tab.isLoading = false;
        notifyListeners();
        if (tab.viewMode == FolderViewMode.detailed ||
            tab.sortField == SortField.size) {
          unawaited(
            loadFolderMetricsForTab(tabIndex, forceRefresh: forceMetrics),
          );
        }
      }
    }
  }

  void updateTabSort(int tabIndex, SortField field, bool ascending) {
    final tab = folderTabs[tabIndex];
    tab.sortField = field;
    tab.sortAscending = ascending;
    tab.entries = _sortEntries(tab.entries, field, ascending);
    notifyListeners();
    if (field == SortField.size) {
      unawaited(loadFolderMetricsForTab(tabIndex));
    }
  }

  void setTabViewMode(int tabIndex, FolderViewMode mode) {
    if (tabIndex < 0 || tabIndex >= folderTabs.length) return;
    final tab = folderTabs[tabIndex];
    if (tab.viewMode == mode) return;
    tab.viewMode = mode;
    notifyListeners();
    unawaited(_persistWorkspaceTabs());
    if (mode == FolderViewMode.detailed) {
      unawaited(loadFolderMetricsForTab(tabIndex));
    } else if (tab.sortField != SortField.size) {
      tab.metricsGeneration++;
      unawaited(_gateway.cancelFolderSizeMeasurement());
    }
  }

  void toggleTabViewMode(int tabIndex) {
    final tab = folderTabs[tabIndex];
    setTabViewMode(
      tabIndex,
      tab.viewMode.isGridLike ? FolderViewMode.compact : FolderViewMode.grid,
    );
  }

  void setTabSearch(int tabIndex, String query) {
    folderTabs[tabIndex].searchQuery = query;
    notifyListeners();
  }

  void toggleTabSelection(int tabIndex, String uri) {
    final set = folderTabs[tabIndex].selectedUris;
    if (set.contains(uri)) {
      set.remove(uri);
    } else {
      set.add(uri);
    }
    notifyListeners();
  }

  /// Selects [uris] in a tab that still shows [folder].
  void selectInTab(String tabId, String folder, Iterable<String> uris) {
    final tab = folderTabs.where((t) => t.id == tabId).firstOrNull;
    if (tab == null || tab.currentUri != folder) return;
    tab.selectedUris.addAll(uris);
    notifyListeners();
  }

  void clearTabSelection(int tabIndex) {
    folderTabs[tabIndex].selectedUris.clear();
    notifyListeners();
  }

  List<FileEntry> _sortEntries(
    List<FileEntry> input,
    SortField field,
    bool ascending,
  ) {
    final list = List<FileEntry>.from(input);
    list.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      int cmp;
      switch (field) {
        case SortField.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case SortField.dateModified:
          cmp = a.modifiedAt.compareTo(b.modifiedAt);
        case SortField.size:
          final aBytes = a.isDirectory
              ? (cachedFolderMetrics(a)?.totalBytes ?? 0)
              : a.sizeBytes;
          final bBytes = b.isDirectory
              ? (cachedFolderMetrics(b)?.totalBytes ?? 0)
              : b.sizeBytes;
          cmp = aBytes.compareTo(bBytes);
        case SortField.type:
          cmp = a.category.label.compareTo(b.category.label);
      }
      if (cmp == 0) {
        cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }
      return ascending ? cmp : -cmp;
    });
    return list;
  }

  // ---------------- Sessions ----------------

  Future<CleanupSession> createSession({
    required String title,
    required String subtitle,
    required List<FileEntry> files,
    String? originTabId,
    bool recursive = false,
    CleanupSourceKind? sourceKind,
    String? sourceLabel,
    String? sourceKey,
    String? sourceFilter,
    String? filterKey,
    Map<String, List<FileEntry>> copies = const {},
  }) async {
    final id = 'sess_${DateTime.now().microsecondsSinceEpoch}';
    final session = await db.createSession(
      id: id,
      title: title,
      subtitle: subtitle,
      files: files,
      originTabId: originTabId,
      recursive: recursive,
      kind: 'real',
      sourceKind: sourceKind?.name,
      sourceLabel: sourceLabel ?? sourceKind?.defaultLabel,
      sourceKey: sourceKey,
      sourceFilter: sourceFilter,
      filterKey: filterKey,
      copies: copies,
    );
    await refreshSessions();
    return session;
  }

  LifetimeStatsSnapshot lifetimeStats = const LifetimeStatsSnapshot();
  int historyBatchCount = 0;
  int historyRevision = 0;

  Future<void> refreshHistorySummary() async {
    lifetimeStats = await db.loadLifetimeStats();
    historyBatchCount = await db.countHistoryBatches();
    historyRevision++;
    notifyListeners();
  }

  Future<void> clearHistory({bool resetLifetimeStats = false}) async {
    await db.clearHistory(resetLifetimeStats: resetLifetimeStats);
    await refreshHistorySummary();
  }

  /// After an apply: refresh session cards and history totals, end cleanups
  /// with nothing left to do, and drop removed files from the index, so
  /// nothing offers them again. The index follows a moved file.
  Future<void> afterApply(
    CleanupSession session, {
    List<ItemApplyOutcome> outcomes = const [],
  }) async {
    invalidateFolderMetrics();
    final deleted = [
      for (final i in session.items)
        if (i.applied && i.decision == DecisionType.discard) i.file,
    ];
    // Only the moves of this apply: another file can be in the old place of an
    // earlier one by now.
    final itemsById = {for (final i in session.items) i.itemId: i};
    final left = <FileEntry>[];
    final moved = <String, Map<FileEntry, ({String? uri, String? name})>>{};
    final labels = <String, String>{};
    for (final o in outcomes) {
      final item = itemsById[o.itemId];
      if (item == null ||
          o.decision != DecisionType.move ||
          o.status != ExecutionStatus.succeeded) {
        continue;
      }
      left.add(item.file);
      if (o.movedTo case final to? when item.destinationUri != null) {
        (moved[item.destinationUri!] ??= {})[item.file] = to;
        labels[item.destinationUri!] =
            item.destinationLabel ?? 'another folder';
      }
    }
    // The files are done in other cleanups too, which can leave those with
    // nothing to do. This one still shows its result.
    _leaveFolderTabs([...deleted, ...left]);
    final finished = await db.deleteFinishedSessions(except: {session.id});
    finished.forEach(closeWorkspaceTabsForSession);
    await refreshSessions();
    await refreshHistorySummary();

    final followed = <String>{
      for (final MapEntry(key: folder, value: files) in moved.entries)
        ...await followMoves(
          files,
          folder: folder,
          movedTo: labels[folder],
          reviewed: true,
        ),
    };
    unawaited(
      libraryIndex.removeFiles([
        for (final f in deleted.followedBy(left))
          if (!followed.contains(f.uri)) f,
      ]),
    );
  }

  /// Folder tabs stop listing [files], which are not there anymore. The rest
  /// of a folder, like its counts, is read again when the tab is shown.
  void _leaveFolderTabs(List<FileEntry> files) {
    if (files.isEmpty) return;
    final gone = {
      for (final f in files) ...{f.uri, ?f.pathKey},
    };
    for (final tab in folderTabs) {
      tab.entries = [
        for (final e in tab.entries)
          if (!gone.contains(e.uri) && !gone.contains(e.pathKey)) e,
      ];
      tab.selectedUris.removeAll(gone);
      tab.needsReload = true;
    }
    notifyListeners();
  }

  /// Whittle renamed or moved these files, and [folder] is where they are now.
  /// Cleanups, Keeps and the library index follow them. Returns the old uris
  /// of the files that were found there.
  ///
  /// [movedTo] is the name of that folder when the files were moved to it. A
  /// cleanup that marked one before then asks first. Null after a rename.
  /// They count as [reviewed] when a cleanup moved them.
  Future<Set<String>> followMoves(
    Map<FileEntry, ({String? uri, String? name})> files, {
    required String folder,
    String? movedTo,
    bool reviewed = false,
  }) async {
    if (files.isEmpty) return const {};
    try {
      final there = await _gateway.entriesIn(folder, files.values);
      final byUri = {for (final f in there) f.uri: f};
      final byName = {for (final f in there) f.name: f};
      final moves = <MovedFile>[];
      for (final MapEntry(key: from, value: result) in files.entries) {
        final to = byUri[result.uri] ?? byName[result.name];
        if (to == null || to.isDirectory != from.isDirectory) continue;
        if (from.isDirectory) {
          moves.addAll(await _filesInside(from, to));
        } else if (to.sizeBytes == from.sizeBytes) {
          moves.add((from: from, to: to));
        }
      }
      if (moves.isEmpty) return const {};
      await db.followFiles(moves, movedTo: movedTo, resolve: _nowAt);
      if (reviewed) {
        await db.markFilesAppliedReviewed([for (final m in moves) m.to]);
      }
      unawaited(libraryIndex.followFiles(moves));
      await refreshSessions();
      return {for (final m in moves) m.from.uri};
    } catch (e) {
      // The files did move. What still points at the old place says so later.
      debugPrint('followMoves: $e');
      return const {};
    }
  }

  static bool _sameDate(FileEntry a, FileEntry b) =>
      a.modifiedAt.difference(b.modifiedAt).abs() <= const Duration(seconds: 2);

  /// What a [saved] file is now. Android keeps its own record of most media
  /// through a rename, and Trash needs that one.
  Future<FileEntry> _nowAt(FileEntry saved, MovedFile move) async {
    final from = move.from;
    final renamed = from.parentPath == move.to.parentPath;
    // Edited since it was saved. With its old size and date, it still asks for
    // a look before anything happens to it.
    final edited =
        saved.sizeBytes != from.sizeBytes ||
        !_sameDate(saved, from) ||
        (renamed && !_sameDate(from, move.to));
    final to = edited
        ? move.to.copyWith(
            sizeBytes: saved.sizeBytes,
            modifiedAt: saved.modifiedAt,
          )
        : move.to;
    if (saved.uri == from.uri) return to;
    final check = await _gateway.verifyFileIdentity(saved);
    return switch (check.state) {
      IdentityState.relocated => check.refreshedFile ?? to,
      // Renamed, but not read again by Android yet.
      IdentityState.verified when renamed => saved.copyWith(
        name: to.name,
        extension: to.extension,
        physicalKey: to.physicalKey,
      ),
      _ => to,
    };
  }

  /// The files in a folder that was renamed from [from] to [to].
  Future<List<MovedFile>> _filesInside(FileEntry from, FileEntry to) async {
    // Folders the user added have ids that can't be compared.
    if (to.uri.startsWith('content://')) return const [];
    final files = await _gateway.listDirectory(
      to.uri,
      recursive: true,
      excludeProtected: false,
    );
    return [
      for (final file in files)
        if (!file.isDirectory && file.uri.startsWith(to.uri))
          (from: _beforeRename(file, from, to), to: file),
    ];
  }

  static FileEntry _beforeRename(FileEntry file, FileEntry from, FileEntry to) {
    final inside = file.uri.substring(to.uri.length);
    final key = file.physicalKey.toLowerCase();
    final folder = to.name.toLowerCase();
    final at = key.lastIndexOf('$folder${inside.toLowerCase()}');
    return file.copyWith(
      uri: '${from.uri}$inside',
      physicalKey: at < 0
          ? key
          : key.replaceRange(at, at + folder.length, from.name.toLowerCase()),
    );
  }

  Future<void> refreshSessions() async {
    sessions = await db.loadSessionSummaries();
    notifyListeners();
    unawaited(libraryIndex.reviewsChanged());
  }

  /// Unfinished cleanups of one suggestion or group, newest first.
  List<SessionSummary> sessionsFrom(String sourceKey) => [
    for (final s in sessions)
      if (s.sourceKey == sourceKey) s,
  ];

  /// Its screen was left. Removes the cleanup when there is nothing in it to
  /// come back to: every file is applied or gone or, when the review was left,
  /// not one was marked or skipped. Files picked by hand are only let go when
  /// the caller still has them, with [picked]. Returns whether it was untouched
  /// and is gone.
  Future<bool> leftCleanup(
    String sessionId, {
    required bool fromReview,
    bool picked = false,
  }) async {
    if (_sessionsInTabs.contains(sessionId)) return false;
    final only = {sessionId};
    // Marks set or cleared there can leave others with nothing to do too.
    final finished = await _endFinishedSessions();
    final untouched = fromReview
        ? await db.deleteUntouchedSessions(only: only, picked: picked)
        : const <String>[];
    if (finished.isNotEmpty || untouched.isNotEmpty) await refreshSessions();
    return untouched.isNotEmpty;
  }

  /// Ends a cleanup. Clearing its marks can leave others with nothing to do,
  /// which end too.
  Future<void> finishSession(String sessionId) async {
    await db.deleteSession(sessionId);
    closeWorkspaceTabsForSession(sessionId);
    await _endFinishedSessions();
    await refreshSessions();
  }

  /// Removes cleanups with nothing left to do, except those open in a tab.
  Future<List<String>> _endFinishedSessions() async {
    final finished = await db.deleteFinishedSessions(except: _sessionsInTabs);
    finished.forEach(closeWorkspaceTabsForSession);
    return finished;
  }

  // ---------------- Quick Move Presets & Settings ----------------

  Future<void> _loadAndVerifyPresets() async {
    final loaded = await db.loadQuickMovePresets();

    final checked = <QuickMovePreset>[];
    for (final preset in loaded) {
      final checkedFolders = <QuickMoveFolder>[];
      for (final folder in preset.folders) {
        var ok = false;
        try {
          ok = await _gateway.checkDestinationAvailable(folder.uri);
        } catch (_) {}
        checkedFolders.add(folder.copyWith(isAvailable: ok));
      }
      checked.add(preset.copyWith(folders: checkedFolders));
    }
    quickMovePresets = checked;
    if (activeQuickMovePresetId == null ||
        !quickMovePresets.any((p) => p.id == activeQuickMovePresetId)) {
      activeQuickMovePresetId = quickMovePresets.firstOrNull?.id;
    }
  }

  Future<void> selectQuickMovePreset(String presetId) async {
    if (!quickMovePresets.any((p) => p.id == presetId)) return;
    activeQuickMovePresetId = presetId;
    settings = settings.copyWith(activeQuickMovePresetId: presetId);
    await db.saveSetting('active_quick_move_preset_id', presetId);
    notifyListeners();
  }

  Future<QuickMovePreset> addQuickMovePreset(String name) async {
    final trimmed = name.trim().isEmpty ? 'Preset' : name.trim();
    final preset = QuickMovePreset(
      id: 'preset_group_${DateTime.now().microsecondsSinceEpoch}',
      name: trimmed,
      sortOrder: quickMovePresets.length,
    );
    await db.upsertQuickMovePreset(preset);
    await _loadAndVerifyPresets();
    await selectQuickMovePreset(preset.id);
    return quickMovePresets.firstWhere((p) => p.id == preset.id);
  }

  Future<void> renameQuickMovePreset(String presetId, String name) async {
    final existing = quickMovePresets
        .where((p) => p.id == presetId)
        .firstOrNull;
    if (existing == null || name.trim().isEmpty) return;
    await db.upsertQuickMovePreset(existing.copyWith(name: name.trim()));
    await _loadAndVerifyPresets();
    notifyListeners();
  }

  Future<void> deleteQuickMovePreset(String presetId) async {
    await db.deleteQuickMovePreset(presetId);
    await _loadAndVerifyPresets();
    notifyListeners();
  }

  Future<void> addMovePreset({
    required String label,
    required StorageLocation location,
    String? presetId,
  }) async {
    var targetPresetId = presetId ?? activeQuickMovePreset?.id;
    if (targetPresetId == null) {
      const general = QuickMovePreset(
        id: QuickMovePreset.defaultPresetId,
        name: 'General',
        sortOrder: 0,
      );
      await db.upsertQuickMovePreset(general);
      targetPresetId = general.id;
    }
    final existingCount =
        quickMovePresets
            .where((p) => p.id == targetPresetId)
            .firstOrNull
            ?.folders
            .length ??
        0;
    final folder = QuickMoveFolder(
      id: 'preset_${DateTime.now().microsecondsSinceEpoch}',
      presetId: targetPresetId,
      label: label.trim().isEmpty ? location.label : label.trim(),
      uri: location.uri,
      displayPath: location.displayPath,
      visibleInReview: true,
      isAvailable: true,
      sortOrder: existingCount,
    );
    await db.upsertQuickMoveFolder(folder);
    await _loadAndVerifyPresets();
    activeQuickMovePresetId ??= targetPresetId;
    notifyListeners();
  }

  Future<void> updateMovePreset(QuickMoveFolder folder) async {
    await db.upsertQuickMoveFolder(folder);
    await _loadAndVerifyPresets();
    notifyListeners();
  }

  Future<void> deleteMovePreset(String folderId) async {
    await db.deleteQuickMoveFolder(folderId);
    await _loadAndVerifyPresets();
    notifyListeners();
  }

  Future<void> completeOnboarding() async {
    settings = settings.copyWith(onboardingCompleted: true);
    await db.saveSetting('onboarding_completed', 'true');
    notifyListeners();
  }

  Future<void> resetOnboarding() async {
    settings = settings.copyWith(onboardingCompleted: false);
    await db.saveSetting('onboarding_completed', 'false');
    notifyListeners();
  }

  Future<void> updateSettings(WhittleSettingsData next) async {
    settings = next;
    await db.saveSetting('sort_field', next.sortField.name);
    await db.saveSetting('sort_ascending', next.sortAscending.toString());
    await db.saveSetting('gallery_density', next.galleryDensity.name);
    await db.saveSetting('deletion_preference', next.deletionPreference.name);
    await db.saveSetting('theme_mode', next.themeMode);
    await db.saveSetting('proceed_in_top_bar', next.proceedInTopBar.toString());
    await db.saveSetting(
      'swipe_animations_enabled',
      next.swipeAnimationsEnabled.toString(),
    );
    await db.saveSetting('app_wide_tabs', next.appWideTabs.toString());
    await db.saveSetting(
      'hide_tabs_in_individual_review',
      next.hideTabsInIndividualReview.toString(),
    );
    if (next.activeQuickMovePresetId != null) {
      await db.saveSetting(
        'active_quick_move_preset_id',
        next.activeQuickMovePresetId!,
      );
    }
    notifyListeners();
  }
}

class WhittleScope extends InheritedNotifier<WhittleAppState> {
  const WhittleScope({
    super.key,
    required WhittleAppState state,
    required super.child,
  }) : super(notifier: state);

  static WhittleAppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<WhittleScope>();
    assert(scope != null, 'WhittleScope not found in widget tree');
    return scope!.notifier!;
  }

  /// For callbacks: reads the state without rebuilding on its changes.
  static WhittleAppState read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<WhittleScope>();
    assert(scope != null, 'WhittleScope not found in widget tree');
    return scope!.notifier!;
  }
}
