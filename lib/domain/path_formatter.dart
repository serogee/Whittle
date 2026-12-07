/// Formats a file's folder path and filename for the Individual Review info
/// strip with a strict priority order:
/// 1. Return the full `path/filename` if it fits within [maxChars].
/// 2. Trim the start of the path first (prefixing `…/`), keeping as many
///    trailing folders as fit alongside the full filename.
/// 3. If it still does not fit, keep the main (latest) parent folder intact
///    and trim the filename while preserving its extension.
/// 4. Trim the main (latest) folder only as a last resort when nothing else
///    fits.
String formatReviewStripPath(
  String folderPath,
  String fileName, {
  int maxChars = 28,
}) {
  final normalized = folderPath.replaceAll('\\', '/');
  final segments = normalized
      .split('/')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();

  final full = segments.isEmpty ? fileName : '${segments.join('/')}/$fileName';
  if (full.length <= maxChars) return full;

  final mainFolder = segments.isEmpty ? '' : segments.last;

  // Step 1: Trim leading segments first while preserving the full filename.
  if (segments.isNotEmpty) {
    var tail = '$mainFolder/$fileName';
    if (segments.length == 1) {
      if (tail.length <= maxChars) return tail;
    } else {
      var best = '…/$tail';
      for (var i = segments.length - 2; i >= 0; i--) {
        final candidate = '${segments[i]}/$tail';
        final formatted = i == 0 ? candidate : '…/$candidate';
        if (formatted.length <= maxChars) {
          tail = candidate;
          best = formatted;
        } else {
          break;
        }
      }
      if (best.length <= maxChars) return best;
    }
  }

  // Step 2: Keep main (latest) folder intact and trim the filename while
  // preserving its extension when possible.
  final hasLeading = segments.length > 1;
  final prefix =
      '${hasLeading ? '…/' : ''}${mainFolder.isEmpty ? '' : '$mainFolder/'}';
  final fileBudget = maxChars - prefix.length;

  final dot = fileName.lastIndexOf('.');
  final ext = (dot > 0 && dot < fileName.length - 1)
      ? fileName.substring(dot)
      : '';
  final minFileLen = ext.length + 3; // e.g. "Ab….png"

  if (fileBudget >= minFileLen) {
    final stemBudget = (fileBudget - ext.length - 1).clamp(1, fileName.length);
    return '$prefix${fileName.substring(0, stemBudget)}…$ext';
  }

  if (mainFolder.isEmpty) {
    if (maxChars <= 1) return '…';
    if (ext.isNotEmpty && maxChars > ext.length + 2) {
      final stemBudget = maxChars - ext.length - 1;
      return '${fileName.substring(0, stemBudget)}…$ext';
    }
    return '${fileName.substring(0, (maxChars - 1).clamp(1, fileName.length))}…';
  }

  // Step 3 (last resort): trim the main folder only after shrinking filename.
  final stemPreview = fileName.length >= 2
      ? fileName.substring(0, 2)
      : fileName.substring(0, 1);
  final shortFile = '$stemPreview…$ext';
  final leadPrefix = hasLeading ? '…/' : '';
  final folderBudget = maxChars - leadPrefix.length - shortFile.length - 2;
  if (folderBudget >= 2 && folderBudget < mainFolder.length) {
    return '$leadPrefix${mainFolder.substring(0, folderBudget)}…/$shortFile';
  }
  return '$leadPrefix${mainFolder.substring(0, mainFolder.length.clamp(1, 4))}…/$shortFile';
}
