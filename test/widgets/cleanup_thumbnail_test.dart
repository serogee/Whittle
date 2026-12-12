import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/widgets/cleanup_thumbnail.dart';
import 'package:whittle/widgets/file_thumbnail.dart';

import '../design/support/kit_harness.dart';
import '../support/local_storage_gateway.dart';
import '../support/paged_scan_gateway.dart';

/// Only files named in [withPreview] have a thumbnail.
class _Gateway extends LocalTestStorageGateway {
  _Gateway(this.withPreview);

  final Set<String> withPreview;
  final List<String> asked = [];

  @override
  Future<Uint8List?> getThumbnail(
    FileEntry file, {
    int maxWidth = 360,
    int maxHeight = 360,
  }) async {
    asked.add(file.name);
    return withPreview.contains(file.name) ? kTransparentImage : null;
  }
}

/// A 1x1 PNG.
final Uint8List kTransparentImage = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  setUp(FileThumbnail.clearCacheForTests);

  final pdf = photo('report').copyWith(category: FileCategory.documents);

  Future<FileEntry?> shown(
    WidgetTester tester,
    List<FileEntry> files,
    _Gateway gateway,
  ) async {
    await tester.pumpWidget(
      kitApp(
        CleanupThumbnail(
          files: CleanupThumbnail.pick(files),
          gateway: gateway,
          size: 64,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final thumb = find.byType(FileThumbnail);
    return thumb.evaluate().isEmpty
        ? null
        : tester.widget<FileThumbnail>(thumb).entry;
  }

  testWidgets('a newer document does not hide the photos', (tester) async {
    final gateway = _Gateway({'a.jpg'});
    expect((await shown(tester, [pdf, photo('a')], gateway))!.name, 'a.jpg');
  });

  testWidgets('photos without a preview are passed over', (tester) async {
    final gateway = _Gateway({'c.jpg'});
    final files = [for (final n in 'abcd'.split('')) photo(n)];
    expect((await shown(tester, files, gateway))!.name, 'c.jpg');
    expect(gateway.asked, isNot(contains('d.jpg')));
  });

  testWidgets('it tries five files, then shows a file type icon', (
    tester,
  ) async {
    final gateway = _Gateway({});
    final files = [for (final n in 'abcdefgh'.split('')) photo(n)];
    expect((await shown(tester, files, gateway))!.name, 'a.jpg');
    expect(gateway.asked.toSet(), hasLength(5));
    expect(find.byType(WFileTypeIcon), findsOneWidget);

    expect((await shown(tester, [pdf], gateway))!.name, 'report.jpg');
    expect(await shown(tester, const [], gateway), isNull);
  });

  testWidgets('the outline keeps its size and says the percentage', (
    tester,
  ) async {
    Future<void> show(double value) => tester.pumpWidget(
      kitApp(
        WProgressOutline(
          value: value,
          size: 48,
          child: const ColoredBox(color: Color(0xFF000000)),
        ),
      ),
    );
    await show(0.558);
    final outline = find.byType(WProgressOutline);
    expect(tester.getSize(outline), const Size.square(48));
    expect(
      tester.getSize(
        find.descendant(of: outline, matching: find.byType(ClipRRect)),
      ),
      const Size.square(38),
    );
    expect(tester.getSemantics(outline).value, '55%');

    final paint = find.descendant(
      of: outline,
      matching: find.byType(CustomPaint),
    );
    final c = WColors.light;
    expect(
      paint,
      paints
        ..rrect(color: c.border)
        ..path(color: c.ink)
        ..path(color: c.ink),
      reason: 'two halves of the same length',
    );

    await show(1);
    expect(paint, paints..rrect(color: c.keep));
    expect(paint, isNot(paints..path()));
    await show(0);
    expect(paint, isNot(paints..path()));
  });
}
