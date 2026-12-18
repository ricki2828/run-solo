/// Typed deep links (`deep_links_v1.md`). STUB for the red commit.
library;

enum RunWorkout { easy, tempo, long, free }

class RunStartLink {
  const RunStartLink({
    this.workout,
    this.hrCap,
    this.strainCap,
    this.fromHs = false,
  });
  final RunWorkout? workout;
  final int? hrCap;
  final double? strainCap;
  final bool fromHs;
}

RunStartLink? parseRunLink(String? raw) => null;

String? healthSessionLink(String id) => null;
String healthTodayLink() => '';
String healthTrajectoryLink({String? pillar}) => '';
