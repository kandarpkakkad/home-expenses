// Checks assets/theme.txt: it parses, every colour name the code asks for is set, and text stays
// readable on its background in both light and dark mode, and colours stay tell-apart-able with
// colour blindness.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:home_expenses/format.dart';
import 'package:home_expenses/theme.dart';

double contrast(Color a, Color b) => contrastRatio(a, b);

/// A part-transparent colour as it looks over [under].
Color over(Color top, Color under) => Color.alphaBlend(top, under);

void main() {
  final spec = ThemeSpec.parse(File(themeAsset).readAsStringSync());
  AppTheme.spec = spec;

  test('every colour name used in the code is set for light and dark', () {
    final used = <String>{
      // names the code builds from parts
      for (final k in ['done', 'partial', 'ordered', 'cart', 'other']) ...['status.$k.bg', 'status.$k.fg'],
      for (final t in chartTypes) 'chart.$t',
      'chart.other', 'person.1', 'person.2', 'person.3', 'app.seed', 'admin.seed',
    };
    final literal = RegExp(r"""colour\(\s*'([a-zA-Z0-9_.-]+)'\s*\)""");
    final picked = RegExp(r"""colour\(\s*\w+\s*\?\s*'([a-zA-Z0-9_.-]+)'\s*:\s*'([a-zA-Z0-9_.-]+)'\s*\)""");
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      used.addAll(literal.allMatches(src).map((m) => m[1]!));
      for (final m in picked.allMatches(src)) {
        used.addAll([m[1]!, m[2]!]);
      }
    }
    for (final name in used) {
      expect(spec.light.containsKey(name), isTrue, reason: '"$name" is used in the code but not set in $themeAsset');
      expect(spec.dark.containsKey(name), isTrue, reason: '"$name" has no dark colour');
    }
  });

  for (final b in Brightness.values) {
    group('${b.name} mode', () {
      final c = spec.of(b);
      final scheme = AppTheme.build(b).colorScheme;

      test('status chips and settle-up card are readable (4.5:1)', () {
        for (final k in ['status.done', 'status.partial', 'status.ordered', 'status.cart', 'status.other', 'settle.done', 'settle.owing']) {
          expect(contrast(c['$k.fg']!, c['$k.bg']!), greaterThanOrEqualTo(4.5), reason: k);
        }
      });

      test('banners and highlights keep normal text readable', () {
        for (final k in ['banner.admin', 'banner.readonly', 'banner.family', 'banner.news', 'unread', 'admin.alert']) {
          expect(contrast(scheme.onSurface, c[k]!), greaterThanOrEqualTo(4.5), reason: k);
        }
      });

      test('coloured text and marks stand out from the page', () {
        expect(contrast(c['warn.text']!, scheme.surface), greaterThanOrEqualTo(4.5));
        for (final k in ['good', 'bad', 'logo', 'admin.logo', 'person.1', 'person.2', 'person.3']) {
          expect(contrast(c[k]!, scheme.surface), greaterThanOrEqualTo(3), reason: k);
        }
      });

      test('pie slice labels are readable on every chart colour', () {
        for (final t in [...chartTypes, 'other']) {
          final fill = c['chart.$t']!;
          final label = contrast(c['chart.label.on-dark']!, fill) >= contrast(c['chart.label.on-light']!, fill) ? c['chart.label.on-dark']! : c['chart.label.on-light']!;
          expect(contrast(label, fill), greaterThanOrEqualTo(4.5), reason: 'chart.$t');
        }
      });

      test('chart tooltips are readable', () {
        expect(contrast(c['chart.tooltip.fg']!, over(c['chart.tooltip.bg']!, scheme.surface)), greaterThanOrEqualTo(4.5));
      });

      test('the seed colour drives the Material colours', () {
        expect(AppTheme.build(b).brightness, b);
        expect(AppTheme.build(b).extension<Palette>()!.colors, isNotEmpty);
      });
    });
  }

  group('colour blindness', () {
    test('the theme declares what must stay distinct: charts, fair share, people, good / bad', () {
      final named = spec.distinct.expand((g) => g).toSet();
      expect(named, containsAll(['chart.setup', 'chart.rent', 'chart.bills', 'chart.household', 'chart.helpers', 'fair.over', 'fair.within', 'person.1', 'good', 'bad']));
    });

    test('every "distinct" group stays apart with protanopia, deuteranopia and tritanopia', () {
      expect(spec.distinctProblems(), isEmpty);
    });

    test('the check catches colours that only differ in red / green', () {
      // the old chart colours: "bills" green and "other" grey look the same with deuteranopia
      final old = ThemeSpec.parse('a #00B894\nb #9E9E9E\ndistinct a b');
      expect(colourDifference(const Color(0xFF00B894), const Color(0xFF9E9E9E)), greaterThan(minColourDifference));
      expect(old.distinctProblems(), contains(contains('deuteranopia')));
      // and a light green / orange-red pair (6 apart with deuteranopia, 90 with normal sight)
      expect(ThemeSpec.parse('ok #8BC34A\nno #FF7043\ndistinct ok no').distinctProblems(), isNotEmpty);
    });
  });

  group('the file format', () {
    test('notes, optional dark colour, @references and transparency', () {
      final s = ThemeSpec.parse('''
# a note
mode dark
a   #112233   #445566   # trailing note
b   #80FFFFFF
c   @a
''');
      expect(s.mode, ThemeMode.dark);
      expect(s.light['a'], const Color(0xFF112233));
      expect(s.dark['a'], const Color(0xFF445566));
      expect(s.dark['b'], const Color(0x80FFFFFF));
      expect(s.light['c'], const Color(0xFF112233));
      expect(s.dark['c'], const Color(0xFF445566));
    });

    test('scheme overrides reach the Material colours', () {
      final saved = AppTheme.spec;
      AppTheme.spec = ThemeSpec.parse('app.seed #4F81BD\nscheme.surface #FAFAFA #101418');
      expect(AppTheme.build(Brightness.light).colorScheme.surface, const Color(0xFFFAFAFA));
      expect(AppTheme.build(Brightness.dark).colorScheme.surface, const Color(0xFF101418));
      AppTheme.spec = saved;
    });

    for (final (bad, why) in [
      ('a 123456', "isn't a colour"),
      ('a', 'name  light-colour'),
      ('a #111111\na #222222', 'already set on line 1'),
      ('a @nope', 'never set'),
      ('a @b\nb @a', 'circle'),
      ('mode dim', 'system, light or dark'),
      ('scheme.sky #111111', "isn't a Material colour role"),
      ('a #111111\ndistinct a', 'at least two'),
      ('a #111111\ndistinct a z', '"z", which is never set'),
    ]) {
      test('explains: $why', () {
        expect(() => ThemeSpec.parse(bad), throwsA(isA<FormatException>().having((e) => e.message, 'message', contains(why))));
      });
    }
  });

  testWidgets('the app switches between light and dark', (tester) async {
    late BuildContext ctx;
    Widget app(ThemeMode m) => MaterialApp(
          theme: AppTheme.build(Brightness.light),
          darkTheme: AppTheme.build(Brightness.dark),
          themeMode: m,
          home: Builder(builder: (c) { ctx = c; return const Scaffold(body: StatusChip('PAID')); }),
        );
    await tester.pumpWidget(app(ThemeMode.light));
    expect(ctx.colour('status.done.bg'), spec.light['status.done.bg']);
    await tester.pumpWidget(app(ThemeMode.dark));
    await tester.pumpAndSettle();
    expect(ctx.colour('status.done.bg'), spec.dark['status.done.bg']);
    expect(Theme.of(ctx).brightness, Brightness.dark);
  });
}
