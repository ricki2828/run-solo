/// Typed deep links (`deep_links_v1.md`, HS 2030 Wave 2A slice 1).
///
/// A link opens a screen pre-filled. It never starts a recording, never writes
/// data and never trusts a parameter without clamping. Anything unknown is
/// ignored: the app opens normally.
library;

/// `runsupreme://start?workout=`.
enum RunWorkout { easy, tempo, long, free }

/// A valid `runsupreme://start` link. Every field is optional and already
/// clamped; an invalid parameter is simply absent.
class RunStartLink {
  const RunStartLink({
    this.workout,
    this.hrCap,
    this.strainCap,
    this.fromHs = false,
  });
  final RunWorkout? workout;

  /// 90..220 bpm.
  final int? hrCap;

  /// 0..21.
  final double? strainCap;

  /// `source=hs`.
  final bool fromHs;
}

const int _maxLinkLength = 512;
final RegExp _intParam = RegExp(r'^\d{1,3}$');
final RegExp _decimalParam = RegExp(r'^\d{1,2}(\.\d{1,2})?$');

/// A `%` not followed by two hex digits: broken percent-encoding.
final RegExp _badPercent = RegExp(r'%(?![0-9A-Fa-f]{2})');
final RegExp _idPattern = RegExp(r'^[A-Za-z0-9_-]{8,64}$');

/// The start link in [raw], or null to ignore it (wrong scheme or host, extra
/// path, userinfo, port, fragment, or too long). The link may only describe a
/// pre-filled Start screen; there is no way to ask for a recording.
RunStartLink? parseRunLink(String? raw) {
  if (raw == null || raw.isEmpty || raw.length > _maxLinkLength) return null;
  if (_badPercent.hasMatch(raw)) return null;
  final Uri u;
  // Reading the query decodes it lazily: bad percent-encoding throws then,
  // not in Uri.parse.
  final Map<String, List<String>> params;
  try {
    u = Uri.parse(raw);
    params = u.queryParametersAll;
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  if (u.scheme != 'runsupreme' || u.host != 'start') return null;
  if (u.userInfo.isNotEmpty || u.hasPort || u.hasFragment) return null;
  if (u.path.isNotEmpty && u.path != '/') return null;
  // Repeated parameters are ambiguous: that parameter is ignored.
  String? one(String k) {
    final all = params[k];
    return all != null && all.length == 1 ? all.single : null;
  }

  final w = one('workout');
  final workout = w == null
      ? null
      : RunWorkout.values.where((e) => e.name == w).firstOrNull;
  final h = one('hr_cap');
  int? hrCap;
  if (h != null && _intParam.hasMatch(h)) {
    final n = int.parse(h);
    if (n >= 90 && n <= 220) hrCap = n;
  }
  final s = one('strain_cap');
  double? strainCap;
  if (s != null && _decimalParam.hasMatch(s)) {
    final d = double.parse(s);
    if (d >= 0 && d <= 21) strainCap = d;
  }
  return RunStartLink(
    workout: workout,
    hrCap: hrCap,
    strainCap: strainCap,
    fromHs: one('source') == 'hs',
  );
}

const List<String> _pillars = ['fitter', 'faster', 'healthier'];

/// `healthsupreme://session/{id}`, or null when [id] is not a session id.
String? healthSessionLink(String id) =>
    _idPattern.hasMatch(id) ? 'healthsupreme://session/$id' : null;

/// `healthsupreme://today`.
String healthTodayLink() => 'healthsupreme://today';

/// `healthsupreme://trajectory`, with `?pillar=` only for a known pillar.
String healthTrajectoryLink({String? pillar}) => _pillars.contains(pillar)
    ? 'healthsupreme://trajectory?pillar=$pillar'
    : 'healthsupreme://trajectory';

/// The plain note Start shows for an opened link, or null when it carries
/// nothing to show. The caps are a reminder only: nothing here limits a run.
String? runLinkNote(RunStartLink l) {
  final parts = <String>[
    if (l.workout != null) '${l.workout!.name} run',
    if (l.hrCap != null) 'keep HR under ${l.hrCap}',
    if (l.strainCap != null)
      'strain under ${l.strainCap!.toStringAsFixed(l.strainCap! % 1 == 0 ? 0 : 1)}',
  ];
  if (parts.isEmpty) return null;
  // `source=hs` is an unauthenticated label, so it is never shown as a claim.
  return 'Link: ${parts.join(', ')}.';
}
