import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/domain/path_formatter.dart';

void main() {
  test('returns full path and filename when it fits', () {
    expect(
      formatReviewStripPath('DCIM/Camera', 'Cat.jpg', maxChars: 28),
      'DCIM/Camera/Cat.jpg',
    );
  });

  test('trims the start of the path first before touching filename', () {
    final out = formatReviewStripPath(
      'Internal Storage/DCIM/Vacations/2026/Trips/Beach',
      'Sunset.jpg',
      maxChars: 26,
    );
    expect(out, startsWith('…/'));
    expect(out, endsWith('Beach/Sunset.jpg'));
    expect(out.length, lessThanOrEqualTo(26));
  });

  test('trims filename after path start while keeping main folder intact', () {
    final out = formatReviewStripPath(
      'Internal Storage/Pictures/School/Screenshots',
      'Class_Schedule_Fall_Semester_Final_Copy.png',
      maxChars: 28,
    );
    expect(out, startsWith('…/Screenshots/'));
    expect(out, endsWith('….png'));
    expect(out.length, lessThanOrEqualTo(28));
  });

  test('trims main folder only as a last resort when folder name is huge', () {
    final out = formatReviewStripPath(
      'Internal Storage/Documents/ExtremelyLongDepartmentArchiveFolderName',
      'Notes.md',
      maxChars: 24,
    );
    expect(out, startsWith('…/Extremely'));
    expect(out, endsWith('….md'));
    expect(out.length, lessThanOrEqualTo(24));
  });

  test('handles empty folder path gracefully', () {
    expect(formatReviewStripPath('', 'short.txt', maxChars: 20), 'short.txt');
    final trimmed = formatReviewStripPath(
      '',
      'very_long_file_name_without_parent.json',
      maxChars: 18,
    );
    expect(trimmed, endsWith('….json'));
    expect(trimmed.length, lessThanOrEqualTo(18));
  });
}
