import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/suggestion_rules.dart';
import 'package:whittle/state/library_index.dart';

import '../support/paged_scan_gateway.dart';

/// Suggestions count only files that still need a choice.
void main() {
  late WhittleDatabase db;
  late LibraryIndex index;
  final shots = [
    for (final name in ['a', 'b', 'c', 'd'])
      photo(name, folder: 'Pictures/Screenshots'),
  ];

  setUp(() async {
    db = WhittleDatabase(inMemory: true);
    index = LibraryIndex(db: db, gateway: PagedScanGateway.new);
    await db.replaceLibrary(shots, DateTime.now());
    await index.reviewsChanged();
  });
  tearDown(() => db.close());

  Suggestion? screenshots() => index.suggestions
      .where((s) => s.rule.id == SuggestionRules.screenshots.id)
      .firstOrNull;

  Future<CleanupSession> mark(
    List<FileEntry> files,
    String id, {
    bool onlyHere = false,
  }) async {
    final s = await db.createSession(
      id: id,
      title: id,
      subtitle: '',
      files: files,
    );
    for (final item in s.items) {
      await db.recordDecisionAtomic(
        sessionId: id,
        itemId: item.itemId,
        newDecision: DecisionType.discard,
        previousPosition: 0,
        newPosition: 0,
        onlyHere: onlyHere,
      );
    }
    return s;
  }

  test('kept files leave the suggestion, and nothing else changes', () async {
    expect(screenshots()!.count, 4);
    expect(screenshots()!.bytes, 400);

    await db.markFilesAppliedReviewed([shots[0]]);
    await index.reviewsChanged();
    expect(screenshots()!.count, 3);
    expect(screenshots()!.bytes, 300);
    expect(index.totalCount, 4, reason: 'the file is still on the phone');
    expect(await index.filesFor(SuggestionRules.screenshots), hasLength(4));
  });

  test('files marked in an unfinished cleanup count as taken', () async {
    final s = await mark([shots[0], shots[1]], 's1');
    await index.reviewsChanged();
    expect(screenshots()!.count, 2);

    // Kept and marked again is one file, not two.
    await db.markFilesAppliedReviewed([shots[0]]);
    await index.reviewsChanged();
    expect(screenshots()!.count, 2);

    await db.deleteSession(s.id);
    await index.reviewsChanged();
    expect(screenshots()!.count, 3, reason: 'only the kept file stays out');
  });

  test('a suggestion with nothing left is gone', () async {
    await db.markFilesAppliedReviewed(shots);
    await index.reviewsChanged();
    expect(screenshots(), isNull);
  });

  test('a kept file that changed needs a look again', () async {
    await db.markFilesAppliedReviewed([shots[0]]);
    final changed = shots[0].copyWith(
      modifiedAt: DateTime.now().add(const Duration(hours: 1)),
    );
    await db.replaceLibrary([changed, ...shots.skip(1)], DateTime.now());
    await index.reviewsChanged();
    expect(screenshots()!.count, 4);
    expect((await db.loadLibraryReviews()).isKept(changed), isFalse);
  });

  test('a file kept by path is kept in the media library too', () async {
    final byPath = shots[0].copyWith(
      id: '/storage/emulated/0/Pictures/Screenshots/a.jpg',
      uri: '/storage/emulated/0/Pictures/Screenshots/a.jpg',
      physicalKey: shots[0].physicalKey.toUpperCase(),
      sourceType: FileSourceType.directFile,
    );
    await db.markFilesAppliedReviewed([byPath]);
    expect((await db.loadLibraryReviews()).isKept(shots[0]), isTrue);
  });

  test('files that are gone leave other cleanups unless marked', () async {
    Future<void> undecided(String id, List<FileEntry> files) =>
        db.createSession(id: id, title: id, subtitle: '', files: files);
    await undecided('only', [shots[0]]);
    await undecided('some', [shots[0], shots[1]]);
    // From before cleanups shared their marks.
    await mark([shots[0]], 'applied', onlyHere: true);
    await mark([shots[0]], 'marked', onlyHere: true);

    final emptied = await db.removeUndecidedCopies([
      shots[0],
    ], sessionId: 'applied');
    expect(emptied, ['only']);
    expect(await db.loadSession('only'), isNull);
    expect((await db.loadSession('some'))!.items.single.file.name, 'b.jpg');
    expect((await db.loadSession('marked'))!.items, hasLength(1));
    expect((await db.loadSession('applied'))!.items, hasLength(1));
  });

  test('files added to a session go last, and never twice', () async {
    await mark([shots[0], shots[1]], 's');
    await db.addFilesToSession('s', [shots[1], shots[3], shots[2]]);
    await db.addFilesToSession('s', [shots[2]]);
    final items = (await db.loadSession('s'))!.items;
    expect(
      [for (final i in items) i.file.name],
      ['a.jpg', 'b.jpg', 'd.jpg', 'c.jpg'],
    );
    expect([for (final i in items) i.isDecided], [true, true, false, false]);
    expect(
      [for (final i in items) i.addedAt == null],
      [true, true, false, false],
    );
  });

  test('a session from before filters were saved exactly', () async {
    var n = 0;
    Future<SessionSummary> old(String? filter) async {
      await db.createSession(
        id: 'old ${++n}',
        title: '',
        subtitle: '',
        files: [shots[0]],
        sourceFilter: filter,
      );
      return (await db.loadSessionSummaries()).firstWhere(
        (s) => s.id == 'old $n',
      );
    }

    expect((await old(null)).hasFilter(null), isTrue);
    expect((await old(null)).hasFilter('size=mb50'), isFalse);
    expect((await old('Videos')).hasFilter(null), isFalse);
  });

  test('a session remembers where it came from', () async {
    await db.createSession(
      id: 's',
      title: 'Camera',
      subtitle: '',
      files: [shots[0]],
      sourceKey: 'folder:DCIM/Camera',
      sourceFilter: 'Videos',
    );
    final s = (await db.loadSessionSummaries()).single;
    expect(s.sourceKey, 'folder:DCIM/Camera');
    expect(s.sourceFilter, 'Videos');
    expect(s.statusLabel, 'In progress, 0%');
    expect(SessionSummary.statusOf([s]), 'In progress, 0 of 1');
    expect(SessionSummary.statusOf([s, s]), '2 in progress');
    expect(SessionSummary.statusOf(const []), isNull);
  });
}
