/// App version derived from the git commit count.
///
/// The iOS build workflow passes
/// `--dart-define=APP_COMMIT_COUNT=$(git rev-list --count HEAD)` (and the same
/// value as `--build-number`). Local builds without the define get `0`, which
/// [appVersionLabel] renders as a development build.
const int kAppCommitCount = int.fromEnvironment('APP_COMMIT_COUNT');

/// Formats a commit count as a dotted version with at most three segments.
///
/// The last two digits become minor and patch, everything above becomes the
/// major segment; leading zero segments are dropped:
///
///   5 → `5`, 98 → `9.8`, 140 → `1.4.0`, 595 → `5.9.5`, 1010 → `10.1.0`.
///
/// Returns `null` for counts `<= 0` (no commit count available).
String? formatCommitVersion(int commitCount) {
  if (commitCount <= 0) return null;
  final major = commitCount ~/ 100;
  final minor = (commitCount ~/ 10) % 10;
  final patch = commitCount % 10;
  if (major > 0) return '$major.$minor.$patch';
  if (minor > 0) return '$minor.$patch';
  return '$patch';
}

/// User-facing version label for Settings › Über.
String appVersionLabel({int commitCount = kAppCommitCount}) {
  final version = formatCommitVersion(commitCount);
  return version == null ? 'Entwicklungsversion' : 'Version $version';
}
