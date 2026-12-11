// Publish-archive guard (issue #38).
//
// `dart pub publish` prefers `.pubignore` over `.gitignore`, so the two files
// must not drift: every gitignored path has to be repeated in `.pubignore` or
// build artifacts ship to consumers. Repo-only content that IS tracked
// (spec-kit state, the zread wiki, dev tooling, agent docs) is not gitignored,
// so it needs an explicit `.pubignore` entry or it lands in the archive too.
//
// Runs from `verification/`, the sibling harness: `../` is the facade root.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

List<String> _patterns(String path) => File(path)
    .readAsLinesSync()
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty && !line.startsWith('#'))
    .toList();

void main() {
  test('.pubignore repeats every .gitignore pattern', () {
    final gitignore = _patterns('../.gitignore');
    final pubignore = _patterns('../.pubignore');

    expect(gitignore, isNotEmpty);
    for (final pattern in gitignore) {
      expect(
        pubignore,
        contains(pattern),
        reason: '$pattern is gitignored but has no .pubignore twin',
      );
    }
  });

  test('.pubignore excludes repo-only content', () {
    final pubignore = _patterns('../.pubignore');

    for (final path in const [
      '/.specify/',
      '/.zread/',
      '/tools/',
      '/AGENTS.md',
    ]) {
      expect(
        pubignore,
        contains(path),
        reason: '$path is repo-only and must not ship in the package',
      );
    }
  });
}
