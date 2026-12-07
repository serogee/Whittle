import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/domain/file_classifier.dart';
import 'package:whittle/domain/models/file_entry.dart';

void main() {
  group('FileClassifier', () {
    test('classifies core categories and preview capabilities', () {
      final jpg = FileClassifier.classify(
        filename: 'photo.jpg',
        sizeBytes: 1024,
      );
      expect(jpg.category, FileCategory.images);
      expect(jpg.previewCapability, PreviewCapability.image);

      final rawDng = FileClassifier.classify(
        filename: 'shot.dng',
        sizeBytes: 4096,
      );
      expect(rawDng.category, FileCategory.images);
      expect(rawDng.previewCapability, PreviewCapability.metadataCard);

      final gif = FileClassifier.classify(
        filename: 'loop.gif',
        sizeBytes: 2048,
      );
      expect(gif.category, FileCategory.animatedImages);
      expect(gif.previewCapability, PreviewCapability.animatedImage);

      final mp4 = FileClassifier.classify(
        filename: 'clip.mp4',
        sizeBytes: 5000,
      );
      expect(mp4.category, FileCategory.videos);
      expect(mp4.previewCapability, PreviewCapability.video);

      final csv = FileClassifier.classify(
        filename: 'budget.csv',
        sizeBytes: 300,
      );
      expect(csv.category, FileCategory.spreadsheets);
      expect(csv.previewCapability, PreviewCapability.textExcerpt);

      final xlsx = FileClassifier.classify(
        filename: 'budget.xlsx',
        sizeBytes: 300,
      );
      expect(xlsx.category, FileCategory.spreadsheets);
      expect(xlsx.previewCapability, PreviewCapability.metadataCard);

      final srt = FileClassifier.classify(filename: 'subs.srt', sizeBytes: 200);
      expect(srt.category, FileCategory.subtitles);
      expect(srt.previewCapability, PreviewCapability.textExcerpt);
    });

    test('disambiguates .ts as MPEG-TS video vs TypeScript source text', () {
      final mpegHeader = Uint8List(400);
      mpegHeader[0] = 0x47;
      mpegHeader[188] = 0x47;
      mpegHeader[376] = 0x47;

      final videoTs = FileClassifier.classify(
        filename: 'broadcast.ts',
        sizeBytes: 400,
        headerBytes: mpegHeader,
      );
      expect(videoTs.category, FileCategory.videos);
      expect(videoTs.previewCapability, PreviewCapability.video);

      final codeHeader = Uint8List.fromList(
        'export const x: number = 42;\n'.codeUnits,
      );
      final codeTs = FileClassifier.classify(
        filename: 'curve.ts',
        sizeBytes: codeHeader.length,
        headerBytes: codeHeader,
      );
      expect(codeTs.category, FileCategory.codeAndText);
      expect(codeTs.previewCapability, PreviewCapability.textExcerpt);
    });

    test('flags safety warnings for databases, backups, app packages, and zero-byte files', () {
      final db = FileClassifier.classify(
        filename: 'app.sqlite3',
        sizeBytes: 2048,
      );
      expect(db.category, FileCategory.databases);
      expect(db.safetyWarning, SafetyWarningLevel.database);
      expect(db.safetyWarning.requiresExtraWarning, isTrue);

      final bak = FileClassifier.classify(
        filename: 'contacts.bak',
        sizeBytes: 512,
      );
      expect(bak.category, FileCategory.backups);
      expect(bak.safetyWarning, SafetyWarningLevel.backup);
      expect(bak.safetyWarning.requiresExtraWarning, isTrue);

      final apk = FileClassifier.classify(
        filename: 'release.apk',
        sizeBytes: 8000,
      );
      expect(apk.category, FileCategory.appPackages);
      expect(apk.safetyWarning, SafetyWarningLevel.appRelated);

      final empty = FileClassifier.classify(filename: 'mystery', sizeBytes: 0);
      expect(empty.category, FileCategory.temporary);
      expect(empty.safetyWarning, SafetyWarningLevel.temporaryNotice);
    });

    test('gates AVIF in-app preview to Android 12+ (supportsAvif)', () {
      final avifPre12 = FileClassifier.classify(
        filename: 'photo.avif',
        sizeBytes: 2048,
        supportsAvif: false,
      );
      expect(avifPre12.category, FileCategory.images);
      expect(avifPre12.previewCapability, PreviewCapability.metadataCard);

      final avifAndroid12Plus = FileClassifier.classify(
        filename: 'photo.avif',
        sizeBytes: 2048,
        supportsAvif: true,
      );
      expect(avifAndroid12Plus.category, FileCategory.images);
      expect(avifAndroid12Plus.previewCapability, PreviewCapability.image);
    });

    test('isProtectedOrHighRiskPath matches exact Android/data and Android/obb segments without hiding sibling folders', () {
      expect(
        FileClassifier.isProtectedOrHighRiskPath(
          '/storage/emulated/0/Android/data/com.example/files/a.db',
        ),
        isTrue,
      );
      expect(
        FileClassifier.isProtectedOrHighRiskPath(
          '/storage/emulated/0/Android/obb/com.example/main.obb',
        ),
        isTrue,
      );
      expect(
        FileClassifier.isProtectedOrHighRiskPath('/system/bin/sh'),
        isTrue,
      );
      expect(
        FileClassifier.isProtectedOrHighRiskPath(
          '/storage/emulated/0/Android/data_backup/notes.txt',
        ),
        isFalse,
      );
      expect(
        FileClassifier.isProtectedOrHighRiskPath(
          'Internal Storage/Android/data_backup/notes.txt',
        ),
        isFalse,
      );
    });
  });
}
