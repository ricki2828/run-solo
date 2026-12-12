/// The seven code-drawn visuals the Supreme apps share (design review
/// 12-Dec, sections c and h): one hero visual per card, every number
/// against the runner's own usual. Pure Flutter, no image assets; colours
/// and text styles come from the host through [VisualLook]. Every visual
/// takes a progress `t` (goldens pin a frame) or plays once: calm (220 ms)
/// or a moment (600-800 ms); reduced motion shows the last frame.
library;

export 'src/delta_chip.dart';
export 'src/duel_bar.dart';
export 'src/effort_belt.dart';
export 'src/look.dart';
export 'src/motion.dart';
export 'src/pack_lane_strip.dart';
export 'src/play.dart';
export 'src/trace_stamp.dart';
export 'src/usual_band_range.dart';
export 'src/usual_line_columns.dart';
