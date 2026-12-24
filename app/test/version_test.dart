import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:home_expenses/version.dart';

void main() {
  test('lib/version.dart agrees with pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    final v = line.split(':')[1].trim();
    expect(v, '$kAppVersion+$kAppBuild', reason: 'run tool/bump_version.sh instead of editing either by hand');
  });
}
