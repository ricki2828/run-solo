/// Daily check-in, week strip and Health Age, shared by the Supreme apps.
///
/// The host app supplies the HTTP transport, the token, a data directory and
/// an [OverlayTheme]. Nothing in this package knows a URL, a secret or a host
/// app's classes.
library;

export 'src/api/overlay_client.dart';
export 'src/model/habits.dart';
export 'src/model/health_age.dart';
export 'src/model/overlay_snapshot.dart';
export 'src/model/progress_score.dart';
export 'src/model/week.dart';
export 'src/overlay_controller.dart';
export 'src/store/overlay_cache.dart';
export 'src/store/overlay_outbox.dart';
export 'src/store/overlay_state_file.dart';
export 'src/theme/overlay_theme.dart';
export 'src/util/days.dart';
export 'src/widgets/checkin_card.dart';
export 'src/widgets/health_age_tile.dart';
export 'src/widgets/week_strip.dart';
