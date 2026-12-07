import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../data/android_storage_gateway.dart';
import '../data/demo_storage_gateway.dart';
import '../data/storage_gateway.dart';
import '../data/whittle_database.dart';
import '../domain/models/cleanup_session.dart';
import '../domain/models/file_entry.dart';
import '../domain/session_engine.dart';
import 'library_index.dart';

class FolderTabState {
  FolderTabState({
    required this.id,
    required this.title,
    required this.currentUri,
    required this.displayPath,
    required this.sortField,
    required this.sortAscending,
    this.isGridView = false,
    List<({String uri, String title, String displayPath})>? history,
    this.scrollOffset = 0,
  }) : history = history ?? [];

  final String id;
  String title;
  String currentUri;
  String displayPath;
  SortField sortField;
  bool sortAscending;
  bool isGridView;
  final List<({String uri, String title, String displayPath})> history;
  double scrollOffset;
  List<FileEntry> entries = const [];
  bool isLoading = false;
  int loadGeneration = 0;
  String? loadError;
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
  bool get isDemoMode => _gateway.isDemoMode;

  /// Sample and real sessions are listed apart.
  String get _sessionKind => isDemoMode ? 'sample' : 'real';
  SessionEngine get sessionEngine => _sessionEngine;

  bool isInitialized = false;
  AccessStatus accessStatus = const AccessStatus(
    hasMediaAccess: false,
    locations: [],
    isDemoMode: false,
  );
  WhittleSettingsData settings = const WhittleSettingsData();
  List<SessionSummary> sessions = const [];
  List<QuickMovePreset> quickMovePresets = const [];
  String? activeQuickMovePresetId;
  final List<FolderTabState> folderTabs = [];
  int activeTabIndex = 0;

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

  @override
  void dispose() {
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

  Future<void> initialize() async {
    settings = await db.loadSettings();
    final useDemo = _injectedGateway != null
        ? _injectedGateway.isDemoMode
        : (settings.demoModeEnabled ?? !Platform.isAndroid);

    _gateway =
        _injectedGateway ??
        (useDemo ? DemoStorageGateway() : AndroidStorageGateway());
    await _gateway.initialize();
    _sessionEngine = SessionEngine(db: db, gateway: _gateway);
    await _dropStaleSampleSessions();

    await refreshAccessAndData();
    isInitialized = true;
    notifyListeners();
    unawaited(libraryIndex.load());
  }

  Future<void> refreshAccessAndData() async {
    accessStatus = await _gateway.getAccessStatus();
    final signature = [
      accessStatus.hasMediaAccess,
      for (final l in accessStatus.locations) '${l.uri}:${l.isConnected}',
    ].join('|');
    // New or lost access changes what can be cleaned: rescan in the
    // background. The first load is handled by initialize().
    if (_accessSignature != null && signature != _accessSignature) {
      unawaited(libraryIndex.refresh());
    }
    _accessSignature = signature;
    sessions = await db.loadSessionSummaries(kind: _sessionKind);
    activeQuickMovePresetId = settings.activeQuickMovePresetId;
    await _loadAndVerifyPresets();

    if (folderTabs.isEmpty && accessStatus.locations.isNotEmpty) {
      final first = accessStatus.locations.first;
      openNewFolderTab(
        uri: first.uri,
        title: first.label,
        displayPath: first.displayPath,
        switchTo: true,
        loadImmediately: false,
      );
      await loadTabEntries(0);
    } else if (folderTabs.isNotEmpty) {
      await loadTabEntries(activeTabIndex);
    }

    notifyListeners();
  }

  // ---------------- Storage Access & Mode ----------------

  Future<void> setDemoMode(bool enabled) async {
    await db.saveSetting('demo_mode', enabled.toString());
    settings = settings.copyWith(demoModeEnabled: enabled);
    _gateway = enabled ? DemoStorageGateway() : AndroidStorageGateway();
    await _gateway.initialize();
    _sessionEngine = SessionEngine(db: db, gateway: _gateway);
    await _dropStaleSampleSessions();
    folderTabs.clear();
    activeTabIndex = 0;
    // Sample and real files never share an index.
    _accessSignature = null;
    await libraryIndex.reset();
    await refreshAccessAndData();
    unawaited(libraryIndex.refresh());
  }

  /// New sample files replace the old ones, so sessions that point at the
  /// old ones (and the cached index of them) go too.
  Future<void> _dropStaleSampleSessions() async {
    final g = _gateway;
    if (g is! DemoStorageGateway || !g.reseeded) return;
    g.reseeded = false;
    for (final s in await db.loadSessionSummaries(kind: 'sample')) {
      await db.deleteSession(s.id);
    }
    await libraryIndex.reset();
  }

  Future<bool> requestMediaPermissions() async {
    final granted = await _gateway.requestMediaPermissions();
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

  // ---------------- Folder Tabs (MiXplorer-inspired) ----------------

  FolderTabState? get activeTab =>
      folderTabs.isEmpty ? null : folderTabs[activeTabIndex];

  void openNewFolderTab({
    required String uri,
    required String title,
    required String displayPath,
    bool switchTo = true,
    bool loadImmediately = true,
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
  }

  void selectTab(int index) {
    if (index < 0 || index >= folderTabs.length) return;
    activeTabIndex = index;
    notifyListeners();
  }

  void restoreTabById(String? tabId) {
    if (tabId == null) return;
    final idx = folderTabs.indexWhere((t) => t.id == tabId);
    if (idx >= 0) {
      activeTabIndex = idx;
      loadTabEntries(idx);
      notifyListeners();
    }
  }

  void closeTab(int index) {
    if (folderTabs.length <= 1 || index < 0 || index >= folderTabs.length) {
      return;
    }
    folderTabs.removeAt(index);
    if (index < activeTabIndex) {
      activeTabIndex--;
    } else if (activeTabIndex >= folderTabs.length) {
      activeTabIndex = folderTabs.length - 1;
    }
    notifyListeners();
  }

  Future<void> navigateTabInto(
    int tabIndex, {
    required String uri,
    required String title,
    required String displayPath,
  }) async {
    final tab = folderTabs[tabIndex];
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
    notifyListeners();
    await loadTabEntries(tabIndex);
  }

  Future<bool> navigateTabBack(int tabIndex) async {
    final tab = folderTabs[tabIndex];
    if (tab.history.isEmpty) return false;
    final prev = tab.history.removeLast();
    tab.currentUri = prev.uri;
    tab.title = prev.title;
    tab.displayPath = prev.displayPath;
    tab.scrollOffset = 0;
    tab.selectedUris.clear();
    notifyListeners();
    await loadTabEntries(tabIndex);
    return true;
  }

  Future<void> loadTabEntries(int tabIndex) async {
    if (tabIndex < 0 || tabIndex >= folderTabs.length) return;
    final tab = folderTabs[tabIndex];
    final generation = ++tab.loadGeneration;
    final uri = tab.currentUri;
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
      }
    }
  }

  void updateTabSort(int tabIndex, SortField field, bool ascending) {
    final tab = folderTabs[tabIndex];
    tab.sortField = field;
    tab.sortAscending = ascending;
    tab.entries = _sortEntries(tab.entries, field, ascending);
    notifyListeners();
  }

  void toggleTabViewMode(int tabIndex) {
    final tab = folderTabs[tabIndex];
    tab.isGridView = !tab.isGridView;
    notifyListeners();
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
          cmp = a.sizeBytes.compareTo(b.sizeBytes);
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
  }) async {
    final id = 'sess_${DateTime.now().microsecondsSinceEpoch}';
    final session = await db.createSession(
      id: id,
      title: title,
      subtitle: subtitle,
      files: files,
      originTabId: originTabId,
      recursive: recursive,
      kind: _sessionKind,
    );
    await refreshSessions();
    return session;
  }

  /// After an apply: refresh session cards and drop removed or moved files
  /// from the index so Home stops suggesting them.
  Future<void> afterApply(CleanupSession session) async {
    await refreshSessions();
    unawaited(
      libraryIndex.removeUris([
        for (final i in session.items)
          if (i.applied && i.decision != DecisionType.keep) i.file.uri,
      ]),
    );
  }

  Future<void> refreshSessions() async {
    sessions = await db.loadSessionSummaries(kind: _sessionKind);
    notifyListeners();
  }

  Future<void> finishSession(String sessionId) async {
    await db.deleteSession(sessionId);
    await refreshSessions();
  }

  // ---------------- Quick Move Presets & Settings ----------------

  Future<void> _loadAndVerifyPresets() async {
    var loaded = await db.loadQuickMovePresets();

    if (loaded.isEmpty && _gateway.isDemoMode) {
      final defaults = await _gateway.defaultPresetCandidates();
      if (defaults.isNotEmpty) {
        const general = QuickMovePreset(
          id: QuickMovePreset.defaultPresetId,
          name: 'General',
          sortOrder: 0,
        );
        await db.upsertQuickMovePreset(general);
        for (int i = 0; i < defaults.length; i++) {
          final d = defaults[i];
          await db.upsertQuickMoveFolder(
            QuickMoveFolder(
              id: 'preset_demo_$i',
              presetId: general.id,
              label: d.label,
              uri: d.uri,
              displayPath: d.displayPath,
              visibleInReview: true,
              sortOrder: i,
            ),
          );
        }

        const study = QuickMovePreset(
          id: 'preset_group_study',
          name: 'Study',
          sortOrder: 1,
        );
        await db.upsertQuickMovePreset(study);
        final studyOrder = defaults.reversed.take(5).toList();
        for (int i = 0; i < studyOrder.length; i++) {
          final d = studyOrder[i];
          await db.upsertQuickMoveFolder(
            QuickMoveFolder(
              id: 'preset_demo_study_$i',
              presetId: study.id,
              label: d.label,
              uri: d.uri,
              displayPath: d.displayPath,
              visibleInReview: true,
              sortOrder: i,
            ),
          );
        }
        loaded = await db.loadQuickMovePresets();
      }
    }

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
