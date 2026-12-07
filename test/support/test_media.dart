import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Draws the sample photos and screenshots that sample mode cleans.
///
/// Everything is generated on the device, so sample mode works offline and
/// ships no third-party media. Images are stored as uncompressed PNGs, which
/// gives them the size of a real phone photo or screenshot (a few MB each),
/// so "You freed 1.2 GB" in the demo means something.
class SampleMedia {
  SampleMedia._();

  /// A landscape photo: sky, sun, mountain ridges, optional lake, grain.
  static Uint8List landscape(LandscapeSpec s) {
    final c = _Canvas(s.width, s.height, s.seed);
    final horizon = (s.height * s.horizon).round();

    // Sky.
    for (var y = 0; y < s.height; y++) {
      final t = (y / horizon).clamp(0.0, 1.0);
      c.hline(
        y,
        0,
        s.width,
        _mix(s.skyTop, s.skyBottom, math.pow(t, 0.8).toDouble()),
      );
    }

    // Sun with a soft glow.
    final sx = s.width * s.sunX;
    final sy = horizon * s.sunY;
    final sr = s.width * 0.06;
    for (var y = 0; y < horizon; y++) {
      for (var x = 0; x < s.width; x++) {
        final d = math.sqrt((x - sx) * (x - sx) + (y - sy) * (y - sy));
        if (d < sr) {
          c.blend(x, y, s.sun, 1);
        } else if (d < sr * 5) {
          final a = math.pow(1 - (d - sr) / (sr * 4), 2.2) * 0.55;
          c.blend(x, y, s.sun, a.toDouble());
        }
      }
    }

    // Ridges, far to near; far ones fade into the sky.
    final rnd = math.Random(s.seed);
    for (var k = 0; k < s.ridges.length; k++) {
      final base = horizon - s.height * (0.22 - k * 0.07);
      final amp = s.height * (0.05 + k * 0.015);
      final f1 = 0.004 + rnd.nextDouble() * 0.004;
      final f2 = 0.011 + rnd.nextDouble() * 0.01;
      final p1 = rnd.nextDouble() * 6;
      final p2 = rnd.nextDouble() * 6;
      final haze = 0.55 - k * (0.55 / s.ridges.length);
      final colour = _mix(s.ridges[k], s.skyBottom, haze);
      for (var x = 0; x < s.width; x++) {
        final top =
            base -
            amp *
                (math.sin(x * f1 + p1) * 0.7 + math.sin(x * f2 + p2) * 0.3)
                    .abs() -
            amp * 0.4 * math.sin(x * f2 * 3.1 + p1).abs();
        for (var y = top.round().clamp(0, s.height); y < horizon; y++) {
          // Slightly lighter towards the ridge line.
          final shade = ((y - top) / (horizon - top + 1)).clamp(0.0, 1.0);
          c.set(x, y, _mix(colour, _darken(colour, 0.25), shade));
        }
      }
    }

    // Ground or lake.
    for (var y = horizon; y < s.height; y++) {
      final t = (y - horizon) / (s.height - horizon);
      if (s.lake) {
        final mirror = (horizon - (y - horizon) * 1.2).round().clamp(
          0,
          s.height - 1,
        );
        for (var x = 0; x < s.width; x++) {
          final ripple = (math.sin(y * 0.9 + x * 0.02) * 6).round();
          final src = c.get((x + ripple).clamp(0, s.width - 1), mirror);
          c.set(x, y, _mix(_darken(src, 0.3), s.ground, 0.2 + t * 0.3));
        }
      } else {
        c.hline(y, 0, s.width, _mix(s.ground, _darken(s.ground, 0.4), t));
      }
    }

    // Foreground trees.
    if (s.trees) {
      for (var i = 0; i < 18; i++) {
        final tx = rnd.nextDouble() * s.width;
        final th = s.height * (0.12 + rnd.nextDouble() * 0.18);
        final tw = th * 0.35;
        final ty =
            horizon + (s.height - horizon) * (0.2 + rnd.nextDouble() * 0.6);
        c.triangle(
          tx,
          ty - th,
          tx - tw / 2,
          ty,
          tx + tw / 2,
          ty,
          _darken(s.ground, 0.55),
        );
      }
    }

    c.grain(7);
    return c.png();
  }

  /// A phone screenshot of a believable screen, drawn as UI blocks.
  static Uint8List screenshot(ScreenSpec s) {
    final c = _Canvas(s.width, s.height, s.seed);
    final w = s.width.toDouble();
    final bg = s.dark ? 0xFF121214 : 0xFFF7F7F8;
    final card = s.dark ? 0xFF1F1F23 : 0xFFFFFFFF;
    final ink = s.dark ? 0xFFE8E8EA : 0xFF1C1C1E;
    final muted = s.dark ? 0xFF55555C : 0xFFC9C9CE;
    c.fill(bg);

    // Status bar and app bar.
    c.rrect(32, 22, 70, 18, 9, ink);
    c.rrect(w - 140, 22, 108, 18, 9, ink);
    c.rrect(32, 96, w * 0.45, 38, 12, ink);
    final rnd = math.Random(s.seed);

    switch (s.kind) {
      case ScreenKind.chat:
        var y = 190.0;
        while (y < s.height - 220) {
          final mine = rnd.nextBool();
          final bw = w * (0.35 + rnd.nextDouble() * 0.35);
          final bh = 64.0 + rnd.nextInt(3) * 40;
          final x = mine ? w - bw - 32 : 32.0;
          c.rrect(x, y, bw, bh, 26, mine ? s.accent : card);
          for (var l = 0; l < (bh - 30) ~/ 40 + 1; l++) {
            c.rrect(
              x + 24,
              y + 24 + l * 40,
              bw * (0.5 + rnd.nextDouble() * 0.4) - 24,
              14,
              7,
              mine ? _mix(s.accent, 0xFFFFFFFF, 0.6) : muted,
            );
          }
          y += bh + 22;
        }
        c.rrect(24, s.height - 150, w - 48, 88, 44, card);
      case ScreenKind.schedule:
        const days = 5;
        final colW = (w - 120) / days;
        for (var r = 0; r < 12; r++) {
          final y = 200.0 + r * 110;
          c.rrect(32, y, 44, 12, 6, muted);
          c.hline(y.round(), 100, s.width - 16, _mix(bg, ink, 0.08));
        }
        for (var d = 0; d < days; d++) {
          var y = 200.0 + rnd.nextInt(3) * 110;
          while (y < s.height - 200) {
            final h = 110.0 * (1 + rnd.nextInt(2)) - 10;
            final colour = s.palette[rnd.nextInt(s.palette.length)];
            c.rrect(
              100 + d * colW + 4,
              y + 4,
              colW - 8,
              h,
              14,
              _mix(colour, bg, 0.25),
            );
            c.rrect(
              100 + d * colW + 18,
              y + 22,
              colW * 0.6,
              12,
              6,
              _darken(colour, 0.35),
            );
            y += h + 110.0 * (1 + rnd.nextInt(3));
          }
        }
      case ScreenKind.receipt:
        c.fill(0xFF2B2B2E);
        final px = w * 0.12;
        final pw = w * 0.76;
        c.rrect(px, 120, pw, s.height - 260, 8, 0xFFFDFCF8);
        c.rrect(px + pw * 0.3, 190, pw * 0.4, 28, 14, 0xFF2B2B2E);
        var y = 290.0;
        for (var i = 0; i < 14; i++) {
          c.rrect(
            px + 40,
            y,
            pw * (0.3 + rnd.nextDouble() * 0.25),
            14,
            7,
            0xFFB5B2AA,
          );
          c.rrect(px + pw - 140, y, 100, 14, 7, 0xFFB5B2AA);
          y += 52;
        }
        c.hline(
          y.round() + 10,
          (px + 40).round(),
          (px + pw - 40).round(),
          0xFF2B2B2E,
        );
        c.rrect(px + 40, y + 40, pw * 0.3, 22, 11, 0xFF2B2B2E);
        c.rrect(px + pw - 180, y + 40, 140, 22, 11, 0xFF2B2B2E);
      case ScreenKind.settings:
        var y = 190.0;
        for (var g = 0; g < 3; g++) {
          final rows = 3 + rnd.nextInt(3);
          c.rrect(24, y, w - 48, rows * 104.0, 24, card);
          for (var r = 0; r < rows; r++) {
            final ry = y + r * 104 + 30;
            c.circle(
              80,
              ry + 22,
              24,
              s.palette[(g * 3 + r) % s.palette.length],
            );
            c.rrect(
              130,
              ry + 4,
              w * (0.3 + rnd.nextDouble() * 0.25),
              16,
              8,
              ink,
            );
            c.rrect(130, ry + 30, w * 0.25, 12, 6, muted);
          }
          y += rows * 104.0 + 48;
        }
      case ScreenKind.map:
        c.fill(s.dark ? 0xFF1E2227 : 0xFFEDE9E0);
        for (var i = 0; i < 9; i++) {
          final y0 = rnd.nextDouble() * s.height;
          final y1 = rnd.nextDouble() * s.height;
          c.line(0, y0, w, y1, 14, s.dark ? 0xFF30363D : 0xFFFFFFFF);
        }
        for (var i = 0; i < 6; i++) {
          final x0 = rnd.nextDouble() * w;
          c.line(
            x0,
            0,
            x0 + (rnd.nextDouble() - 0.5) * 400,
            s.height.toDouble(),
            10,
            s.dark ? 0xFF30363D : 0xFFFFFFFF,
          );
        }
        c.rrect(
          w * 0.1,
          s.height * 0.3,
          w * 0.3,
          s.height * 0.12,
          30,
          _mix(0xFF9FD3A0, bg, 0.2),
        );
        c.line(w * 0.2, s.height * 0.8, w * 0.7, s.height * 0.35, 12, s.accent);
        c.circle(w * 0.7, s.height * 0.35, 30, s.accent);
        c.circle(w * 0.7, s.height * 0.35, 12, 0xFFFFFFFF);
        c.rrect(24, s.height - 360, w - 48, 300, 32, card);
        c.rrect(60, s.height - 310, w * 0.5, 28, 14, ink);
        c.rrect(60, s.height - 260, w * 0.35, 16, 8, muted);
        c.rrect(60, s.height - 170, w - 120, 72, 36, s.accent);
    }

    c.grain(2);
    return c.png();
  }

  /// Extends [file] to [bytes] without writing them: the sample installers,
  /// archives and recordings report a real size but take almost no space.
  static Future<void> padTo(File file, int bytes) async {
    final raf = await file.open(mode: FileMode.append);
    try {
      final len = await raf.length();
      if (len < bytes) await raf.truncate(bytes);
    } finally {
      await raf.close();
    }
  }
}

enum ScreenKind { chat, schedule, receipt, settings, map }

class ScreenSpec {
  const ScreenSpec({
    required this.kind,
    required this.seed,
    this.accent = 0xFF2F6FDE,
    this.dark = false,
    this.width = 720,
    this.height = 1600,
    this.palette = const [
      0xFF2F6FDE,
      0xFFE0703A,
      0xFF3BA55C,
      0xFFB259D9,
      0xFFE0B03A,
    ],
  });

  final ScreenKind kind;
  final int seed;
  final int accent;
  final bool dark;
  final int width;
  final int height;
  final List<int> palette;
}

class LandscapeSpec {
  const LandscapeSpec({
    required this.seed,
    required this.skyTop,
    required this.skyBottom,
    required this.sun,
    required this.ridges,
    required this.ground,
    this.sunX = 0.7,
    this.sunY = 0.75,
    this.horizon = 0.62,
    this.lake = false,
    this.trees = false,
    this.width = 1200,
    this.height = 900,
  });

  final int seed;
  final int skyTop;
  final int skyBottom;
  final int sun;
  final List<int> ridges;
  final int ground;
  final double sunX;
  final double sunY;
  final double horizon;
  final bool lake;
  final bool trees;
  final int width;
  final int height;
}

// ------------------------------------------------------------ raster

int _mix(int a, int b, double t) {
  final u = t.clamp(0.0, 1.0);
  int ch(int s) =>
      (((a >> s) & 0xFF) + ((((b >> s) & 0xFF) - ((a >> s) & 0xFF)) * u))
          .round();
  return 0xFF000000 | (ch(16) << 16) | (ch(8) << 8) | ch(0);
}

int _darken(int c, double t) => _mix(c, 0xFF000000, t);

class _Canvas {
  _Canvas(this.w, this.h, int seed)
    : px = Uint8List(w * h * 3),
      _rnd = math.Random(seed);

  final int w;
  final int h;
  final Uint8List px;
  final math.Random _rnd;

  void set(int x, int y, int c) {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    final i = (y * w + x) * 3;
    px[i] = (c >> 16) & 0xFF;
    px[i + 1] = (c >> 8) & 0xFF;
    px[i + 2] = c & 0xFF;
  }

  int get(int x, int y) {
    final i = (y * w + x) * 3;
    return 0xFF000000 | (px[i] << 16) | (px[i + 1] << 8) | px[i + 2];
  }

  void blend(int x, int y, int c, double a) {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    set(x, y, _mix(get(x, y), c, a));
  }

  void fill(int c) {
    for (var y = 0; y < h; y++) {
      hline(y, 0, w, c);
    }
  }

  void hline(int y, int x0, int x1, int c) {
    if (y < 0 || y >= h) return;
    for (var x = math.max(0, x0); x < math.min(w, x1); x++) {
      set(x, y, c);
    }
  }

  void rrect(double x, double y, double rw, double rh, double r, int c) {
    final x0 = x.round();
    final y0 = y.round();
    final x1 = (x + rw).round();
    final y1 = (y + rh).round();
    final rr = math.min(r, math.min(rw, rh) / 2);
    for (var yy = y0; yy < y1; yy++) {
      for (var xx = x0; xx < x1; xx++) {
        final dx = xx < x0 + rr
            ? x0 + rr - xx
            : (xx > x1 - rr ? xx - (x1 - rr) : 0.0);
        final dy = yy < y0 + rr
            ? y0 + rr - yy
            : (yy > y1 - rr ? yy - (y1 - rr) : 0.0);
        final d = math.sqrt(dx * dx + dy * dy);
        if (d <= rr - 1) {
          set(xx, yy, c);
        } else if (d < rr) {
          blend(xx, yy, c, rr - d);
        }
      }
    }
  }

  void circle(double cx, double cy, double r, int c) =>
      rrect(cx - r, cy - r, r * 2, r * 2, r, c);

  void line(double x0, double y0, double x1, double y1, double thick, int c) {
    final len = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
    final steps = (len / 2).ceil();
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = x0 + (x1 - x0) * t;
      final y = y0 + (y1 - y0) * t;
      for (
        var yy = (y - thick / 2).round();
        yy < (y + thick / 2).round();
        yy++
      ) {
        for (
          var xx = (x - thick / 2).round();
          xx < (x + thick / 2).round();
          xx++
        ) {
          set(xx, yy, c);
        }
      }
    }
  }

  void triangle(
    double ax,
    double ay,
    double bx,
    double by,
    double cx,
    double cy,
    int c,
  ) {
    final minY = math.min(ay, math.min(by, cy)).floor();
    final maxY = math.max(ay, math.max(by, cy)).ceil();
    for (var y = minY; y <= maxY; y++) {
      final t = (y - ay) / (by - ay);
      if (t < 0 || t > 1) continue;
      final left = ax + (bx - ax) * t;
      final right = ax + (cx - ax) * t;
      hline(y, left.round(), right.round(), c);
    }
  }

  void grain(int amount) {
    for (var i = 0; i < px.length; i += 3) {
      final n = _rnd.nextInt(amount * 2 + 1) - amount;
      px[i] = (px[i] + n).clamp(0, 255);
      px[i + 1] = (px[i + 1] + n).clamp(0, 255);
      px[i + 2] = (px[i + 2] + n).clamp(0, 255);
    }
  }

  /// RGB PNG with an uncompressed (stored) zlib stream: real-photo sizes.
  Uint8List png() {
    final raw = BytesBuilder(copy: false);
    final row = w * 3;
    for (var y = 0; y < h; y++) {
      raw.addByte(0);
      raw.add(Uint8List.sublistView(px, y * row, (y + 1) * row));
    }
    final idat = ZLibEncoder(level: 0).convert(raw.takeBytes());
    final out = BytesBuilder(copy: false)
      ..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
    void chunk(String type, List<int> data) {
      final typeBytes = type.codeUnits;
      out.add(_u32(data.length));
      out.add(typeBytes);
      out.add(data);
      out.add(_u32(_crc([...typeBytes, ...data])));
    }

    chunk('IHDR', [..._u32(w), ..._u32(h), 8, 2, 0, 0, 0]);
    chunk('IDAT', idat);
    chunk('IEND', const []);
    return out.takeBytes();
  }
}

List<int> _u32(int v) => [
  (v >> 24) & 0xFF,
  (v >> 16) & 0xFF,
  (v >> 8) & 0xFF,
  v & 0xFF,
];

final List<int> _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}
