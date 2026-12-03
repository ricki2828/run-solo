/// The running app version, kept equal to `pubspec.yaml` `version:` by
/// `test/app_version_test.dart` (no package_info dependency). The Track Bend
/// intro plays in full once per version (plan §4, D8).
const String kAppVersion = '0.1.0+4';

/// "0.1.0+4 (abcdef0)": what About shows, so a report names its build.
String versionLabel(String version, String sha) =>
    '$version (${sha.length > 7 ? sha.substring(0, 7) : sha})';

