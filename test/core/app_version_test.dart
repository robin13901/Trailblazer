import 'package:auto_explore/core/app_version.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatCommitVersion', () {
    test('single digit → one segment', () {
      expect(formatCommitVersion(5), '5');
    });

    test('two digits → two segments', () {
      expect(formatCommitVersion(98), '9.8');
    });

    test('three digits → three segments', () {
      expect(formatCommitVersion(140), '1.4.0');
      expect(formatCommitVersion(595), '5.9.5');
    });

    test('four+ digits stay at three segments (major absorbs the rest)', () {
      expect(formatCommitVersion(1010), '10.1.0');
      expect(formatCommitVersion(12345), '123.4.5');
    });

    test('multiples of ten keep the zero segments', () {
      expect(formatCommitVersion(100), '1.0.0');
      expect(formatCommitVersion(10), '1.0');
    });

    test('zero or negative → null', () {
      expect(formatCommitVersion(0), isNull);
      expect(formatCommitVersion(-3), isNull);
    });
  });

  group('appVersionLabel', () {
    test('prefixes the formatted version', () {
      expect(appVersionLabel(commitCount: 595), 'Version 5.9.5');
    });

    test('falls back to a development label without a commit count', () {
      // Tests run without --dart-define=APP_COMMIT_COUNT → default 0.
      expect(appVersionLabel(), 'Entwicklungsversion');
    });
  });
}
