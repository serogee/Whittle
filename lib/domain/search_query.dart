import 'package:flutter/foundation.dart';

import 'models/file_entry.dart';

/// Parsed query matcher supporting multi-word token search, glob wildcards
/// (`*`, `?`), optional regular expressions, and character-range highlighting.
@immutable
class SearchMatcher {
  const SearchMatcher._({
    required this.rawQuery,
    required this.useRegex,
    required this.tokens,
    required this.regex,
    required this.regexError,
  });

  static const SearchMatcher empty = SearchMatcher._(
    rawQuery: '',
    useRegex: false,
    tokens: [],
    regex: null,
    regexError: null,
  );

  factory SearchMatcher.parse(String query, {bool useRegex = false}) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return SearchMatcher._(
        rawQuery: '',
        useRegex: useRegex,
        tokens: const [],
        regex: null,
        regexError: null,
      );
    }

    if (useRegex) {
      final safetyError = _checkRegexSafety(trimmed);
      if (safetyError != null) {
        return SearchMatcher._(
          rawQuery: trimmed,
          useRegex: true,
          tokens: const [],
          regex: null,
          regexError: safetyError,
        );
      }
      try {
        final compiled = RegExp(trimmed, caseSensitive: false);
        return SearchMatcher._(
          rawQuery: trimmed,
          useRegex: true,
          tokens: const [],
          regex: compiled,
          regexError: null,
        );
      } on FormatException catch (e) {
        return SearchMatcher._(
          rawQuery: trimmed,
          useRegex: true,
          tokens: const [],
          regex: null,
          regexError: e.message,
        );
      }
    }

    final parts = trimmed
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .map((t) => t.toLowerCase())
        .toList();

    return SearchMatcher._(
      rawQuery: trimmed,
      useRegex: false,
      tokens: parts,
      regex: null,
      regexError: null,
    );
  }

  final String rawQuery;
  final bool useRegex;
  final List<String> tokens;
  final RegExp? regex;
  final String? regexError;

  bool get isEmpty => rawQuery.isEmpty;
  bool get hasError => regexError != null;

  /// Plain literal tokens suitable for SQLite `LOWER(name) LIKE ?` pushdown.
  /// Excludes wildcard tokens (`*`/`?`) and returns empty in regex mode.
  List<String> get sqlLiteralTokens {
    if (useRegex || isEmpty) return const [];
    return [
      for (final t in tokens)
        if (!t.contains('*') && !t.contains('?')) t,
    ];
  }

  /// Exact SQLite `LOWER(name) LIKE ? ESCAPE '\'` patterns for every token:
  /// plain literals become `%token%` and anchored globs translate `*` -> `%`
  /// and `?` -> `_` while escaping literal SQL wildcards. Empty in regex mode.
  List<String> get sqlLikePatterns {
    if (useRegex || isEmpty) return const [];
    final out = <String>[];
    for (final t in tokens) {
      if (t.contains('*') || t.contains('?')) {
        final buf = StringBuffer();
        for (var i = 0; i < t.length; i++) {
          final ch = t[i];
          if (ch == '*') {
            buf.write('%');
          } else if (ch == '?') {
            buf.write('_');
          } else if (ch == r'\' || ch == '%' || ch == '_') {
            buf.write(r'\');
            buf.write(ch);
          } else {
            buf.write(ch);
          }
        }
        out.add(buf.toString());
      } else {
        final escaped = t
            .replaceAll(r'\', r'\\')
            .replaceAll('%', r'\%')
            .replaceAll('_', r'\_');
        out.add('%$escaped%');
      }
    }
    return out;
  }

  /// Returns true if [text] satisfies every token (or the compiled regex).
  bool matches(String text) {
    if (isEmpty) return true;
    if (hasError) return false;
    if (regex != null) {
      return regex!.hasMatch(text);
    }
    final lower = text.toLowerCase();
    for (final token in tokens) {
      if (!_tokenMatches(lower, token)) return false;
    }
    return true;
  }

  /// Returns true if the combined fields satisfy every token (e.g. matching
  /// across title + filename).
  bool matchesAny(Iterable<String> texts) {
    if (isEmpty) return true;
    if (hasError) return false;
    if (regex != null) {
      return texts.any((t) => regex!.hasMatch(t));
    }
    final lowers = [for (final t in texts) t.toLowerCase()];
    for (final token in tokens) {
      if (!lowers.any((l) => _tokenMatches(l, token))) return false;
    }
    return true;
  }

  /// The words of the search that none of [texts] has, for texts that are
  /// searched together with many others, such as a group name with the names
  /// of its files. Null with a regular expression, which has no words.
  List<String>? tokensMissingFrom(Iterable<String> texts) {
    if (regex != null || hasError) return null;
    final lowers = [for (final t in texts) t.toLowerCase()];
    return [
      for (final token in tokens)
        if (!lowers.any((l) => _tokenMatches(l, token))) token,
    ];
  }

  /// [lower], already in lower case, has every one of [words].
  bool hasAll(String lower, List<String> words) {
    for (final word in words) {
      if (!_tokenMatches(lower, word)) return false;
    }
    return true;
  }

  /// Higher score = better match (exact > prefix > word boundary > substring).
  int relevanceScore(String name) {
    if (isEmpty || hasError) return 0;
    final lower = name.toLowerCase();
    final q = rawQuery.toLowerCase();
    if (lower == q) return 100;
    if (lower.startsWith(q)) return 80;
    if (tokens.isNotEmpty && lower.startsWith(tokens.first)) return 65;
    final idx = tokens.isEmpty ? 0 : lower.indexOf(tokens.first);
    if (idx > 0) {
      final prev = lower[idx - 1];
      final isWordBoundary =
          prev == '_' ||
          prev == '-' ||
          prev == ' ' ||
          prev == '.' ||
          prev == '/';
      if (isWordBoundary) {
        return (55 - idx).clamp(35, 55);
      }
      return (30 - idx).clamp(10, 30);
    }
    return 10;
  }

  /// Merged non-overlapping `[start, end)` highlight spans inside [text].
  List<({int start, int end})> highlightRanges(String text) {
    if (isEmpty || hasError || text.isEmpty) return const [];
    final raw = <({int start, int end})>[];

    if (regex != null) {
      for (final m in regex!.allMatches(text)) {
        if (m.end > m.start) raw.add((start: m.start, end: m.end));
      }
    } else {
      final lower = text.toLowerCase();
      for (final token in tokens) {
        if (token.contains('*') || token.contains('?')) {
          for (final part in token.split(RegExp(r'[*?]+'))) {
            if (part.isEmpty) continue;
            var pos = 0;
            while (pos < lower.length) {
              final idx = lower.indexOf(part, pos);
              if (idx < 0) break;
              raw.add((start: idx, end: idx + part.length));
              pos = idx + part.length;
            }
          }
        } else {
          var pos = 0;
          while (pos < lower.length) {
            final idx = lower.indexOf(token, pos);
            if (idx < 0) break;
            raw.add((start: idx, end: idx + token.length));
            pos = idx + token.length;
          }
        }
      }
    }

    if (raw.isEmpty) return const [];
    raw.sort((a, b) => a.start.compareTo(b.start));
    final merged = <({int start, int end})>[raw.first];
    for (var i = 1; i < raw.length; i++) {
      final cur = raw[i];
      final last = merged.last;
      if (cur.start <= last.end) {
        merged[merged.length - 1] = (
          start: last.start,
          end: cur.end > last.end ? cur.end : last.end,
        );
      } else {
        merged.add(cur);
      }
    }
    return merged;
  }

  static bool _tokenMatches(String lowerText, String token) {
    if (token.contains('*') || token.contains('?')) {
      return _globToRegExp(token).hasMatch(lowerText);
    }
    return lowerText.contains(token);
  }

  static RegExp _globToRegExp(String pattern) {
    final buf = StringBuffer('^');
    for (var i = 0; i < pattern.length; i++) {
      final ch = pattern[i];
      if (ch == '*') {
        buf.write('.*');
      } else if (ch == '?') {
        buf.write('.');
      } else {
        buf.write(RegExp.escape(ch));
      }
    }
    buf.write(r'$');
    return RegExp(buf.toString(), caseSensitive: false);
  }

  /// Rejects regex patterns prone to catastrophic backtracking (ReDoS) before
  /// they can freeze matching. Checks max length, nested quantifiers such as
  /// `(a+)+`, and overlapping alternations under a repeating quantifier such
  /// as `(a|aa)+`.
  static String? _checkRegexSafety(String pattern) {
    if (pattern.length > 200) {
      return 'Pattern is too long (max 200 characters).';
    }
    final frames = <_GroupFrame>[];
    var inCharClass = false;
    for (var i = 0; i < pattern.length; i++) {
      final ch = pattern[i];
      if (ch == r'\') {
        if (i + 1 < pattern.length) {
          final next = pattern[i + 1];
          // Backreferences under quantifiers can backtrack exponentially.
          if (!inCharClass &&
              next.codeUnitAt(0) >= 49 &&
              next.codeUnitAt(0) <= 57) {
            if (_hasRepeatingQuantifierAt(pattern, i + 2)) {
              return 'Pattern has a repeated backreference that could slow down search.';
            }
          }
          i++;
        }
        continue;
      }
      if (inCharClass) {
        if (ch == ']') inCharClass = false;
        continue;
      }
      if (ch == '[') {
        inCharClass = true;
        continue;
      }
      if (ch == '(') {
        frames.add(_GroupFrame(startIndex: i));
        continue;
      }
      if (ch == ')') {
        if (frames.isEmpty) continue;
        final frame = frames.removeLast();
        final repeated = _hasRepeatingQuantifierAt(pattern, i + 1);
        if (repeated) {
          if (frame.hasQuantifier) {
            return 'Pattern has nested quantifiers that could freeze search.';
          }
          final body = pattern.substring(frame.startIndex + 1, i);
          if (_hasOverlappingAlternation(body)) {
            return 'Pattern has overlapping alternatives under a quantifier.';
          }
        }
        if (frames.isNotEmpty && (frame.hasQuantifier || repeated)) {
          frames.last.hasQuantifier = true;
        }
        continue;
      }
      if ((ch == '+' || ch == '*' || ch == '{') && frames.isNotEmpty) {
        if (ch == '+' || ch == '*' || _isRepeatingBraceAt(pattern, i)) {
          frames.last.hasQuantifier = true;
        }
      }
    }
    return null;
  }

  static bool _hasRepeatingQuantifierAt(String pattern, int index) {
    if (index >= pattern.length) return false;
    final ch = pattern[index];
    if (ch == '+' || ch == '*') return true;
    if (ch == '{') return _isRepeatingBraceAt(pattern, index);
    return false;
  }

  static bool _isRepeatingBraceAt(String pattern, int index) {
    final close = pattern.indexOf('}', index + 1);
    if (close < 0) return false;
    final inner = pattern.substring(index + 1, close);
    final parts = inner.split(',');
    if (parts.length == 1) {
      final n = int.tryParse(parts[0]);
      return n != null && n > 1;
    }
    if (parts.length == 2) {
      final maxStr = parts[1].trim();
      if (maxStr.isEmpty) return true; // {m,} unbounded
      final maxVal = int.tryParse(maxStr);
      return maxVal != null && maxVal > 1;
    }
    return false;
  }

  static bool _hasOverlappingAlternation(String groupBody) {
    var body = groupBody;
    if (body.startsWith('?:') ||
        body.startsWith('?=') ||
        body.startsWith('?!')) {
      body = body.substring(2);
    }
    if (!body.contains('|')) return false;
    final branches = body.split('|');
    final starts = <String>{};
    for (final raw in branches) {
      final b = raw.trim();
      if (b.isEmpty) return true;
      final lead = b[0].toLowerCase();
      if (lead == '.' || !starts.add(lead)) return true;
    }
    return false;
  }
}

class _GroupFrame {
  _GroupFrame({required this.startIndex});
  final int startIndex;
  bool hasQuantifier = false;
}

/// View presentation modes for the Files browser.
enum FolderViewMode {
  compact('Compact', 'Dense rows with date and count'),
  detailed('Detailed', 'Folder sizes, recursive counts, and previews'),
  grid('Grid', '4-column compact tiles'),
  gallery('Gallery', '2-column large previews');

  const FolderViewMode(this.label, this.subtitle);
  final String label;
  final String subtitle;

  bool get isGridLike => this == grid || this == gallery;

  static FolderViewMode fromName(String? value) {
    if (value == null) return FolderViewMode.compact;
    return FolderViewMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => FolderViewMode.compact,
    );
  }
}

/// Scope for searching in the Files browser.
enum FilesSearchScope {
  thisFolder('This folder'),
  subfolders('Subfolders'),
  everywhere('Everywhere');

  const FilesSearchScope(this.label);
  final String label;
}

/// Recursive folder summary metrics shown in Detailed view and used for
/// sorting folders by Size.
@immutable
class FolderSummaryMetrics {
  const FolderSummaryMetrics({
    required this.totalBytes,
    required this.recursiveItemCount,
    this.previewFile,
    this.isExact = false,
  });

  final int totalBytes;
  final int recursiveItemCount;
  final FileEntry? previewFile;
  final bool isExact;
}
