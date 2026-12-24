// The icons below `volume` are from FlClash,
// https://github.com/chen08209/FlClash (lib/ui/icons/app_glyphs.dart),
// under the GNU General Public License v3.0.

import 'dart:math' as math;

import 'package:prism_ui/icons/icons.dart';

/// prism_ui ships only the icons its own components use, so an app brings the
/// rest on the same 24-point grid.
abstract final class AppGlyphs {
  static const appearance = Glyph([
    GlyphCircle(12, 12, 8.5),
    GlyphPath('M12 3.5 A8.5 8.5 0 0 1 12 20.5 Z', role: GlyphRole.detail),
  ]);

  static const panel = Glyph([
    GlyphBox(3.5, 7.5, 20.5, 16.5, 4.5),
    GlyphPath('M8 11 V13 M12 10 V14 M16 11 V13', role: GlyphRole.line),
  ]);

  static const mic = Glyph([
    GlyphBox(8.75, 3, 15.25, 14, 3.25),
    GlyphPath(
      'M5.5 11.5 A6.5 6.5 0 0 0 18.5 11.5 M12 18 V21',
      role: GlyphRole.line,
    ),
  ]);

  static const book = Glyph([
    GlyphBox(5, 3.5, 19, 20.5, 2.5),
    GlyphPath('M5 16.5 H19 M9 7.5 H15', role: GlyphRole.line),
  ]);

  static const chart = Glyph([
    GlyphPath(
      'M4 20 H20 M7 16 V11 M12 16 V5 M17 16 V8.5',
      role: GlyphRole.line,
    ),
  ]);

  static const volume = Glyph([
    GlyphPath('M4 9.5 H7.5 L12 5.5 V18.5 L7.5 14.5 H4 Z'),
    GlyphPath(
      'M15.5 9 A4.2 4.2 0 0 1 15.5 15 M18 6.5 A7.8 7.8 0 0 1 18 17.5',
      role: GlyphRole.line,
    ),
  ]);

  static const sun = Glyph([
    GlyphCircle(12, 12, 4),
    GlyphPolyline([
      GlyphVertex(12, 2.9),
      GlyphVertex(12, 4.4),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 19.6),
      GlyphVertex(12, 21.1),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(2.9, 12),
      GlyphVertex(4.4, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.6, 12),
      GlyphVertex(21.1, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5.57, 5.57),
      GlyphVertex(6.63, 6.63),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(18.43, 5.57),
      GlyphVertex(17.37, 6.63),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5.57, 18.43),
      GlyphVertex(6.63, 17.37),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(18.43, 18.43),
      GlyphVertex(17.37, 17.37),
    ], role: GlyphRole.line),
  ]);

  static const palette = Glyph([
    GlyphPath(
      'M20.59 13.9A8.8 8.8 0 1 0 13.9 20.59A1.2 1.2 0 0 0 14.83 19.28A4 4 0 0 1 19.28 14.83A1.2 1.2 0 0 0 20.59 13.9Z',
    ),
    GlyphCircle(7.54, 13.89, 1.4, role: GlyphRole.detail, solid: true),
    GlyphCircle(7.96, 9.32, 1.4, role: GlyphRole.detail, solid: true),
    GlyphCircle(12, 7.15, 1.4, role: GlyphRole.detail, solid: true),
    GlyphCircle(16.04, 9.32, 1.4, role: GlyphRole.detail, solid: true),
  ]);

  static const paintbrush = Glyph([
    GlyphPolyline([
      GlyphVertex(9.1, 10.51, 1.2),
      GlyphVertex(13.49, 14.9, 1.2),
      GlyphVertex(9.95, 18.43, 3.6),
      GlyphVertex(4.08, 20.2, 1),
      GlyphVertex(5.57, 14.05, 3.6),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(12.64, 8.96, 0.6),
      GlyphVertex(15.04, 11.36, 0.6),
      GlyphVertex(21.4, 5, 1.7),
      GlyphVertex(19, 2.6, 1.7),
    ], closed: true),
  ]);

  static const sparkle = Glyph([
    GlyphPolyline([
      GlyphVertex(10, 6.4, 0.9),
      GlyphVertex(11.48, 12.32, 3),
      GlyphVertex(17.4, 13.8, 0.9),
      GlyphVertex(11.48, 15.28, 3),
      GlyphVertex(10, 21.2, 0.9),
      GlyphVertex(8.52, 15.28, 3),
      GlyphVertex(2.6, 13.8, 0.9),
      GlyphVertex(8.52, 12.32, 3),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(17.8, 2.9, 0.6),
      GlyphVertex(18.58, 5.42, 1.2),
      GlyphVertex(21.1, 6.2, 0.6),
      GlyphVertex(18.58, 6.98, 1.2),
      GlyphVertex(17.8, 9.5, 0.6),
      GlyphVertex(17.02, 6.98, 1.2),
      GlyphVertex(14.5, 6.2, 0.6),
      GlyphVertex(17.02, 5.42, 1.2),
    ], closed: true),
  ]);

  static const language = Glyph([
    GlyphPolyline([
      GlyphVertex(3.2, 3.9, 3),
      GlyphVertex(20.8, 3.9, 3),
      GlyphVertex(20.8, 17.5, 3),
      GlyphVertex(10, 17.5, 0.8),
      GlyphVertex(6.2, 21, 0.6),
      GlyphVertex(6.2, 17.5, 0.6),
      GlyphVertex(3.2, 17.5, 3),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(8.6, 14.1),
      GlyphVertex(12, 7.3, 0.4),
      GlyphVertex(15.4, 14.1),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(9.85, 11.6),
      GlyphVertex(14.15, 11.6),
    ], role: GlyphRole.detail),
  ]);

  static const clock = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphPolyline([
      GlyphVertex(12, 7.2),
      GlyphVertex(12, 12, 0.6),
      GlyphVertex(15.2, 14),
    ], role: GlyphRole.detail),
  ]);

  static const textShort = Glyph([
    GlyphPolyline([
      GlyphVertex(4, 9),
      GlyphVertex(20, 9),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(4, 15),
      GlyphVertex(13, 15),
    ], role: GlyphRole.line),
  ], matchTextDirection: true);

  static const sliders = Glyph([
    GlyphPolyline([
      GlyphVertex(3.2, 5.5),
      GlyphVertex(10.4, 5.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(18.6, 5.5),
      GlyphVertex(20.8, 5.5),
    ], role: GlyphRole.line),
    GlyphCircle(14.5, 5.5, 2.5),
    GlyphPolyline([
      GlyphVertex(3.2, 12),
      GlyphVertex(4.4, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12.6, 12),
      GlyphVertex(20.8, 12),
    ], role: GlyphRole.line),
    GlyphCircle(8.5, 12, 2.5),
    GlyphPolyline([
      GlyphVertex(3.2, 18.5),
      GlyphVertex(11.4, 18.5),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(19.6, 18.5),
      GlyphVertex(20.8, 18.5),
    ], role: GlyphRole.line),
    GlyphCircle(15.5, 18.5, 2.5),
  ]);

  static const eyedropper = Glyph([
    GlyphPolyline([
      GlyphVertex(4.79, 19.21, 0.9),
      GlyphVertex(8.46, 18.08, 1.2),
      GlyphVertex(14.4, 12.14, 0.5),
      GlyphVertex(16.24, 13.98, 1),
      GlyphVertex(18.79, 11.43, 1),
      GlyphVertex(17.73, 10.37, 0.5),
      GlyphVertex(21.4, 6.7, 2.9),
      GlyphVertex(17.3, 2.6, 2.9),
      GlyphVertex(13.63, 6.27, 0.5),
      GlyphVertex(12.57, 5.21, 1),
      GlyphVertex(10.02, 7.76, 1),
      GlyphVertex(11.86, 9.6, 0.5),
      GlyphVertex(5.92, 15.54, 1.2),
    ], closed: true),
  ]);

  static const error = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphPolyline([
      GlyphVertex(12, 7.3),
      GlyphVertex(12, 12.2),
    ], role: GlyphRole.detail),
    GlyphCircle(12, 16.5, 1.4, role: GlyphRole.detail, solid: true),
  ]);

  static const block = Glyph([
    GlyphCircle(12, 12, 8.8, role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5.78, 5.78),
      GlyphVertex(18.22, 18.22),
    ], role: GlyphRole.line),
  ]);

  static const speed = Glyph([
    GlyphPath(
      'M6.759 19.057 Q5.259 19.057 4.396 17.83 A8.8 8.8 0 1 1 19.604 17.83 '
      'Q18.741 19.057 17.241 19.057 Z',
    ),
    GlyphCircle(12, 13.4, 1.4, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(12, 13.4),
      GlyphVertex(15.47, 9.26),
    ], role: GlyphRole.detail),
  ]);

  static const keyboard = Glyph([
    GlyphBox(3, 4.6, 21, 19.4, 2.8),
    GlyphCircle(6.75, 8.3, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(10.25, 8.3, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(13.75, 8.3, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(17.25, 8.3, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(6.75, 11.9, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(10.25, 11.9, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(13.75, 11.9, 1.1, role: GlyphRole.detail, solid: true),
    GlyphCircle(17.25, 11.9, 1.1, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(8.6, 15.6),
      GlyphVertex(15.4, 15.6),
    ], role: GlyphRole.detail),
  ]);

  static const settings = Glyph([
    GlyphPolyline([
      GlyphVertex(9.87, 5.44, 0.6),
      GlyphVertex(10.09, 3, 0.9),
      GlyphVertex(13.91, 3, 0.9),
      GlyphVertex(14.13, 5.44, 0.6),
      GlyphVertex(16.62, 6.87, 0.6),
      GlyphVertex(18.84, 5.84, 0.9),
      GlyphVertex(20.75, 9.16, 0.9),
      GlyphVertex(18.75, 10.57, 0.6),
      GlyphVertex(18.75, 13.43, 0.6),
      GlyphVertex(20.75, 14.84, 0.9),
      GlyphVertex(18.84, 18.16, 0.9),
      GlyphVertex(16.62, 17.13, 0.6),
      GlyphVertex(14.13, 18.56, 0.6),
      GlyphVertex(13.91, 21, 0.9),
      GlyphVertex(10.09, 21, 0.9),
      GlyphVertex(9.87, 18.56, 0.6),
      GlyphVertex(7.38, 17.13, 0.6),
      GlyphVertex(5.16, 18.16, 0.9),
      GlyphVertex(3.25, 14.84, 0.9),
      GlyphVertex(5.25, 13.43, 0.6),
      GlyphVertex(5.25, 10.57, 0.6),
      GlyphVertex(3.25, 9.16, 0.9),
      GlyphVertex(5.16, 5.84, 0.9),
      GlyphVertex(7.38, 6.87, 0.6),
    ], closed: true),
    GlyphCircle(12, 12, 3, role: GlyphRole.detail),
  ]);

  static const info = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphCircle(12, 7.5, 1.4, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(12, 11.8),
      GlyphVertex(12, 16.7),
    ], role: GlyphRole.detail),
  ]);

  static const target = Glyph([
    GlyphArc(
      12,
      12,
      8.8,
      math.pi * -0.93,
      math.pi * 0.86,
      role: GlyphRole.line,
    ),
    GlyphArc(12, 12, 8.8, math.pi * 0.07, math.pi * 0.86, role: GlyphRole.line),
    GlyphCircle(12, 12, 2),
  ]);

  static const paste = Glyphs.paste;

  static const backupRestore = Glyph([
    GlyphCircle(12, 12, 5.4),
    GlyphPolyline([
      GlyphVertex(12, 9.3),
      GlyphVertex(12, 12),
      GlyphVertex(14.2, 13.3),
    ], role: GlyphRole.detail),
    GlyphPath('M3.54 8.92A9 9 0 1 1 5.11 17.79', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(6.18, 7.11),
      GlyphVertex(3.54, 8.92),
      GlyphVertex(2.69, 5.84),
    ], role: GlyphRole.line),
  ]);

  static const account = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphCircle(12, 9.4, 2.8, role: GlyphRole.detail),
    GlyphArc(
      12,
      22.6,
      7,
      math.pi * -0.8087,
      math.pi * 0.6173,
      role: GlyphRole.detail,
    ),
  ]);

  static const key = Glyph([
    GlyphCircle(9.27, 7.99, 5),
    GlyphCircle(9.27, 7.99, 1.4, role: GlyphRole.detail, solid: true),
    GlyphPolyline([
      GlyphVertex(12.8, 11.53),
      GlyphVertex(19.73, 18.46, 0.8),
      GlyphVertex(17.19, 21.01),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.19, 15.91),
      GlyphVertex(15.07, 18.04),
    ], role: GlyphRole.line),
  ]);

  static const lock = Glyph([
    GlyphBox(5, 10.5, 19, 20.8, 2.5),
    GlyphPath('M8.5 10.5V7A3.5 3.5 0 0 1 15.5 7V10.5', role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(12, 14.4),
      GlyphVertex(12, 17),
    ], role: GlyphRole.detail),
  ]);

  static const power = Glyph([
    GlyphArc(
      12,
      12.8,
      7.7,
      -math.pi * 0.3,
      math.pi * 1.6,
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(12, 3.5),
      GlyphVertex(12, 11.5),
    ], role: GlyphRole.line),
  ]);

  static const logs = Glyph([
    GlyphBox(3, 4.5, 21, 19.5, 3.5),
    GlyphPolyline([
      GlyphVertex(7.3, 9.3),
      GlyphVertex(9.9, 11.9, 0.4),
      GlyphVertex(7.3, 14.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(12.2, 14.5),
      GlyphVertex(16.2, 14.5),
    ], role: GlyphRole.detail),
  ]);

  static const photos = Glyph([
    GlyphBox(3, 6.4, 17.6, 21, 2.6),
    GlyphPolyline([
      GlyphVertex(6.4, 3),
      GlyphVertex(21, 3, 2.6),
      GlyphVertex(21, 17.6),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(3, 17.2),
      GlyphVertex(7.8, 12.4, 0.8),
      GlyphVertex(12.2, 16.8, 0.8),
      GlyphVertex(14, 15, 0.8),
      GlyphVertex(17.6, 18.6),
    ], role: GlyphRole.detail),
    GlyphCircle(13.4, 10.6, 1.4, role: GlyphRole.detail, solid: true),
  ]);

  static const bolt = Glyph([
    GlyphPolyline([
      GlyphVertex(8.4, 2.8, 2),
      GlyphVertex(16.8, 2.8, 2),
      GlyphVertex(13.8, 9.4, 1.2),
      GlyphVertex(19.2, 9.4, 2.2),
      GlyphVertex(9.4, 21.2, 4.2),
      GlyphVertex(11, 13.6, 1.2),
      GlyphVertex(5.2, 13.6, 2.2),
    ], closed: true),
  ]);

  static const sync = Glyph([
    GlyphArc(
      12,
      12,
      7.78,
      math.pi * 1.144,
      math.pi * 0.889,
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(5, 5),
      GlyphVertex(5, 8.6, 0.4),
      GlyphVertex(8.6, 8.6),
    ], role: GlyphRole.line),
    GlyphArc(
      12,
      12,
      7.78,
      math.pi * 0.144,
      math.pi * 0.889,
      role: GlyphRole.line,
    ),
    GlyphPolyline([
      GlyphVertex(19, 19),
      GlyphVertex(19, 15.4, 0.4),
      GlyphVertex(15.4, 15.4),
    ], role: GlyphRole.line),
  ]);

  static const openExternal = Glyph([
    GlyphBox(3, 3, 21, 21, 3),
    GlyphPolyline([
      GlyphVertex(7.6, 16.4),
      GlyphVertex(16.4, 7.6),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(11, 7.6),
      GlyphVertex(16.4, 7.6, 0.4),
      GlyphVertex(16.4, 13),
    ], role: GlyphRole.detail),
  ]);

  static const dashboard = Glyph([
    GlyphBox(3.5, 3.5, 10.5, 11.5, 2),
    GlyphBox(13.5, 3.5, 20.5, 9.5, 2),
    GlyphBox(3.5, 14.5, 10.5, 20.5, 2),
    GlyphBox(13.5, 12.5, 20.5, 20.5, 2),
  ]);

  static const checkCircle = Glyph([
    GlyphCircle(12, 12, 8.8),
    GlyphPolyline([
      GlyphVertex(7.59, 12.3),
      GlyphVertex(10.49, 15.2),
      GlyphVertex(16.41, 8.79),
    ], role: GlyphRole.detail),
  ]);

  static const send = Glyph([
    GlyphPolyline([
      GlyphVertex(3.2, 10.8, 1),
      GlyphVertex(20.6, 3.4, 1),
      GlyphVertex(13.2, 20.8, 1),
      GlyphVertex(10.6, 13.4, 0.6),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(10.6, 13.4),
      GlyphVertex(15.2, 8.8),
    ], role: GlyphRole.detail),
  ]);

  static const swap = Glyph([
    GlyphPolyline([
      GlyphVertex(3.5, 8),
      GlyphVertex(20.5, 8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(17.5, 5),
      GlyphVertex(20.5, 8, 0.4),
      GlyphVertex(17.5, 11),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(20.5, 16),
      GlyphVertex(3.5, 16),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(6.5, 13),
      GlyphVertex(3.5, 16, 0.4),
      GlyphVertex(6.5, 19),
    ], role: GlyphRole.line),
  ]);

  static const edit = Glyph([
    GlyphPolyline([
      GlyphVertex(4, 20, 1),
      GlyphVertex(8.75, 18.75, 1),
      GlyphVertex(20.25, 7.25, 1.5),
      GlyphVertex(16.75, 3.75, 1.5),
      GlyphVertex(5.25, 15.25, 1),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(13.25, 7.25),
      GlyphVertex(16.75, 10.75),
    ], role: GlyphRole.detail),
  ]);

  static const delete = Glyph([
    GlyphPolyline([
      GlyphVertex(5.8, 6.8),
      GlyphVertex(18.2, 6.8),
      GlyphVertex(17.2, 21, 2.5),
      GlyphVertex(6.8, 21, 2.5),
    ], closed: true),
    GlyphPolyline([
      GlyphVertex(10, 10.5),
      GlyphVertex(10, 17.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(14, 10.5),
      GlyphVertex(14, 17.5),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(3.8, 6.8),
      GlyphVertex(20.2, 6.8),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(9, 6.8),
      GlyphVertex(9, 3.2, 1.4),
      GlyphVertex(15, 3.2, 1.4),
      GlyphVertex(15, 6.8),
    ], role: GlyphRole.line),
  ]);

  static const cloudDownload = Glyph([
    GlyphPath(
      'M7 19.4A4.2 4.2 0 0 1 5.06 11.47A6 6 0 1 1 16.95 9.83A4.8 4.8 0 0 1 16.4 19.4Z',
    ),
    GlyphPolyline([
      GlyphVertex(12, 8.4),
      GlyphVertex(12, 16),
    ], role: GlyphRole.detail),
    GlyphPolyline([
      GlyphVertex(9, 13),
      GlyphVertex(12, 16, 0.4),
      GlyphVertex(15, 13),
    ], role: GlyphRole.detail),
  ]);

  // From here on these are Offhand's own again.

  static const folder = Glyph([
    GlyphPath(
      'M3 7.4 A2.4 2.4 0 0 1 5.4 5 H9.3 L11.6 7.3 H18.6 A2.4 2.4 0 0 1 21 9.7 '
      'V16.6 A2.4 2.4 0 0 1 18.6 19 H5.4 A2.4 2.4 0 0 1 3 16.6 Z',
    ),
    GlyphPath('M3.5 11 H20.5', role: GlyphRole.detail),
  ]);

  static const play = Glyph([
    GlyphPolyline([
      GlyphVertex(8.3, 5.6, 1.2),
      GlyphVertex(18.8, 12, 1.2),
      GlyphVertex(8.3, 18.4, 1.2),
    ], closed: true),
  ]);

  static const pause = Glyph([
    GlyphBox(6.5, 5.5, 10, 18.5, 1.2),
    GlyphBox(14, 5.5, 17.5, 18.5, 1.2),
  ]);

  static const add = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 5),
      GlyphVertex(12, 19),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(5, 12),
      GlyphVertex(19, 12),
    ], role: GlyphRole.line),
  ]);

  static const star = Glyph([
    GlyphPolyline([
      GlyphVertex(12.0, 3.4, 1.2),
      GlyphVertex(14.65, 9.16, 0.8),
      GlyphVertex(20.94, 9.9, 1.2),
      GlyphVertex(16.28, 14.19, 0.8),
      GlyphVertex(17.53, 20.4, 1.2),
      GlyphVertex(12.0, 17.3, 0.8),
      GlyphVertex(6.47, 20.4, 1.2),
      GlyphVertex(7.72, 14.19, 0.8),
      GlyphVertex(3.06, 9.9, 1.2),
      GlyphVertex(9.35, 9.16, 0.8),
    ], closed: true),
  ]);

  static const download = Glyph([
    GlyphPath(
      'M12 4 V15 M7.4 10.6 L12 15.2 L16.6 10.6 M4.5 19.8 H19.5',
      role: GlyphRole.line,
    ),
  ]);

  static const importFile = Glyph([
    GlyphPath(
      'M12 3.5 V15 M7.5 10.5 L12 15 L16.5 10.5 M4 15.5 V20 H20 V15.5',
      role: GlyphRole.line,
    ),
  ]);

  static const exportFile = Glyph([
    GlyphPath(
      'M12 15 V3.5 M7.5 8 L12 3.5 L16.5 8 M4 15.5 V20 H20 V15.5',
      role: GlyphRole.line,
    ),
  ]);
}
