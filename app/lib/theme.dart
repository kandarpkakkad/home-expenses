import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

/// Light and dark colours come from one file, assets/theme.txt (see the notes at its top).
/// Widgets ask for a colour by name: `context.colour('status.done.bg')`.
const themeAsset = 'assets/theme.txt';

/// The parsed theme file: the starting mode and a colour per name for each brightness.
class ThemeSpec {
  ThemeSpec._(this.mode, this.light, this.dark, [this.distinct = const []]);
  final ThemeMode mode;
  final Map<String, Color> light;
  final Map<String, Color> dark;
  /// Groups of colours that must stay easy to tell apart, also with colour blindness
  /// (`distinct a b c` lines; checked by [distinctProblems]).
  final List<List<String>> distinct;

  static final empty = ThemeSpec._(ThemeMode.system, const {}, const {});

  Map<String, Color> of(Brightness b) => b == Brightness.dark ? dark : light;

  /// Material colour roles a `scheme.<role>` line may override.
  static const schemeRoles = {
    'primary', 'onPrimary', 'primaryContainer', 'onPrimaryContainer', 'secondary', 'onSecondary',
    'secondaryContainer', 'onSecondaryContainer', 'tertiary', 'onTertiary', 'error', 'onError',
    'surface', 'onSurface', 'onSurfaceVariant', 'outline', 'outlineVariant', 'surfaceContainerLowest',
    'surfaceContainerLow', 'surfaceContainer', 'surfaceContainerHigh', 'surfaceContainerHighest',
    'inverseSurface', 'onInverseSurface',
  };

  static final _hex = RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');
  static final _name = RegExp(r'^[a-zA-Z][a-zA-Z0-9_.-]*$');

  /// Reads the theme file. Throws a [FormatException] naming the line for anything it can't read.
  static ThemeSpec parse(String text) {
    var mode = ThemeMode.system;
    final raw = <String, (String, String, int)>{}; // name → (light, dark, line)
    final groups = <(List<String>, int)>[];
    final lines = text.split('\n');
    for (var n = 0; n < lines.length; n++) {
      final words = <String>[];
      for (final w in lines[n].trim().split(RegExp(r'\s+'))) {
        if (w.isEmpty) continue;
        if (w.startsWith('#') && !_hex.hasMatch(w)) break; // a note: the rest of the line
        words.add(w);
      }
      if (words.isEmpty) continue;
      Never fail(String why) => throw FormatException('$themeAsset line ${n + 1}: $why\n  ${lines[n].trim()}');
      final name = words.first;
      if (name == 'distinct') {
        if (words.length < 3) fail('list at least two colour names: distinct a b');
        groups.add((words.sublist(1), n + 1));
        continue;
      }
      if (name == 'mode') {
        if (words.length != 2) fail('write "mode system", "mode light" or "mode dark"');
        mode = switch (words[1]) {
          'system' => ThemeMode.system,
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => fail('the mode is system, light or dark'),
        };
        continue;
      }
      if (!_name.hasMatch(name)) fail('"$name" isn\'t a usable name (letters, digits, . - _)');
      if (words.length < 2 || words.length > 3) fail('write: name  light-colour  dark-colour');
      if (raw.containsKey(name)) fail('"$name" is already set on line ${raw[name]!.$3}');
      if (name.startsWith('scheme.') && !schemeRoles.contains(name.substring(7))) {
        fail('"${name.substring(7)}" isn\'t a Material colour role (see the list at the top of the file)');
      }
      for (final v in words.skip(1)) {
        if (!v.startsWith('@') && !_hex.hasMatch(v)) fail('"$v" isn\'t a colour: use #RRGGBB, #AARRGGBB or @another.name');
      }
      raw[name] = (words[1], words.length == 3 ? words[2] : words[1], n + 1);
    }

    Map<String, Color> resolve(bool dark) {
      final out = <String, Color>{};
      Color value(String name, List<String> path) {
        if (out[name] case final c?) return c;
        final entry = raw[name];
        if (entry == null) {
          throw FormatException('$themeAsset: "@$name" is used by "${path.last}" but never set');
        }
        if (path.contains(name)) throw FormatException('$themeAsset: "${[...path, name].join(' → ')}" goes round in a circle');
        final v = dark ? entry.$2 : entry.$1;
        final c = v.startsWith('@')
            ? value(v.substring(1), [...path, name])
            : Color(int.parse(v.length == 7 ? 'FF${v.substring(1)}' : v.substring(1), radix: 16));
        return out[name] = c;
      }
      for (final name in raw.keys) {
        value(name, const []);
      }
      return out;
    }

    for (final (names, line) in groups) {
      for (final g in names) {
        if (!raw.containsKey(g)) throw FormatException('$themeAsset line $line: "distinct" names "$g", which is never set');
      }
    }
    return ThemeSpec._(mode, resolve(false), resolve(true), [for (final (names, _) in groups) names]);
  }

  /// Every pair in a `distinct` group that looks too alike – with normal sight or simulated
  /// protanopia, deuteranopia or tritanopia – in light or dark mode. Empty = all good.
  List<String> distinctProblems({double minDifference = minColourDifference}) => [
        for (final b in Brightness.values)
          for (final group in distinct)
            for (var i = 0; i < group.length; i++)
              for (var j = i + 1; j < group.length; j++)
                for (final v in ColourVision.values)
                  if (colourDifference(of(b)[group[i]]!, of(b)[group[j]]!, v) case final d when d < minDifference)
                    '${b.name}: ${group[i]} and ${group[j]} look alike with ${v.name} (difference ${d.toStringAsFixed(1)}, need $minDifference)',
      ];
}

/// WCAG contrast ratio between two colours (1 = same … 21 = black on white). 4.5 is the bar for text.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Kinds of colour vision a `distinct` group is checked against.
enum ColourVision { normal, protanopia, deuteranopia, tritanopia }

/// How far apart two colours look (CIE76 ΔE in Lab) to someone with [vision].
/// About 2 is barely noticeable; [minColourDifference] keeps chart colours clearly separate.
const minColourDifference = 12.0;
double colourDifference(Color a, Color b, [ColourVision vision = ColourVision.normal]) {
  final la = _lab(_see(a, vision)), lb = _lab(_see(b, vision));
  return math.sqrt([for (var i = 0; i < 3; i++) math.pow(la[i] - lb[i], 2)].reduce((x, y) => x + y));
}

// Machado, Oliveira & Fernandes (2009) full-severity simulation matrices, applied in linear RGB.
const _cvd = {
  ColourVision.protanopia: [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]],
  ColourVision.deuteranopia: [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]],
  ColourVision.tritanopia: [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]],
};
double _linear(double c) => c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
List<double> _see(Color c, ColourVision v) {
  final rgb = [_linear(c.r), _linear(c.g), _linear(c.b)];
  final m = _cvd[v];
  if (m == null) return rgb;
  return [for (final row in m) (row[0] * rgb[0] + row[1] * rgb[1] + row[2] * rgb[2]).clamp(0.0, 1.0)];
}
List<double> _lab(List<double> rgb) {
  final x = (0.4124 * rgb[0] + 0.3576 * rgb[1] + 0.1805 * rgb[2]) / 0.95047;
  final y = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
  final z = (0.0193 * rgb[0] + 0.1192 * rgb[1] + 0.9505 * rgb[2]) / 1.08883;
  double f(double t) => t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
  return [116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z))];
}

/// The named colours, carried by the theme so they switch (and animate) with light / dark.
class Palette extends ThemeExtension<Palette> {
  const Palette(this.colors);
  final Map<String, Color> colors;

  Color operator [](String name) {
    final c = colors[name];
    if (c != null) return c;
    assert(false, 'No colour "$name" in $themeAsset');
    return const Color(0xFF9E9E9E);
  }

  @override
  Palette copyWith({Map<String, Color>? colors}) => Palette(colors ?? this.colors);

  @override
  Palette lerp(Palette? other, double t) {
    if (other == null) return this;
    return Palette({for (final k in {...colors.keys, ...other.colors.keys}) k: Color.lerp(colors[k] ?? other.colors[k], other.colors[k] ?? colors[k], t)!});
  }
}

extension PaletteOf on BuildContext {
  /// A colour from assets/theme.txt for the current light / dark mode.
  Color colour(String name) {
    final theme = Theme.of(this);
    return (theme.extension<Palette>() ?? Palette(AppTheme.spec.of(theme.brightness)))[name];
  }
}

class AppTheme {
  static ThemeSpec spec = ThemeSpec.empty;

  /// Light, dark or follow the device. Saved on the device (it survives a refresh, like the sign-in).
  static final mode = ValueNotifier<ThemeMode>(ThemeMode.system);
  static const _key = 'themeMode';

  static Future<void> load() async {
    try {
      spec = ThemeSpec.parse(await rootBundle.loadString(themeAsset));
    } catch (e) {
      debugPrint('Theme file not loaded: $e'); // the app still starts with Material's own colours
    }
    final saved = (await SharedPreferences.getInstance()).getString(_key);
    mode.value = ThemeMode.values.where((m) => m.name == saved).firstOrNull ?? spec.mode;
  }

  static Future<void> setMode(ThemeMode m) async {
    mode.value = m;
    await (await SharedPreferences.getInstance()).setString(_key, m.name);
  }

  /// The whole Material theme for one brightness: built from [seed] in the theme file, with any
  /// `scheme.<role>` overrides, plus the named colours.
  static ThemeData build(Brightness b, {String seed = 'app.seed'}) {
    final colors = spec.of(b);
    var scheme = ColorScheme.fromSeed(seedColor: colors[seed] ?? const Color(0xFF4F81BD), brightness: b);
    for (final e in colors.entries) {
      if (e.key.startsWith('scheme.')) scheme = _override(scheme, e.key.substring(7), e.value);
    }
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
      extensions: [Palette(colors)],
    );
  }

  static ColorScheme _override(ColorScheme s, String role, Color c) => switch (role) {
        'primary' => s.copyWith(primary: c),
        'onPrimary' => s.copyWith(onPrimary: c),
        'primaryContainer' => s.copyWith(primaryContainer: c),
        'onPrimaryContainer' => s.copyWith(onPrimaryContainer: c),
        'secondary' => s.copyWith(secondary: c),
        'onSecondary' => s.copyWith(onSecondary: c),
        'secondaryContainer' => s.copyWith(secondaryContainer: c),
        'onSecondaryContainer' => s.copyWith(onSecondaryContainer: c),
        'tertiary' => s.copyWith(tertiary: c),
        'onTertiary' => s.copyWith(onTertiary: c),
        'error' => s.copyWith(error: c),
        'onError' => s.copyWith(onError: c),
        'surface' => s.copyWith(surface: c),
        'onSurface' => s.copyWith(onSurface: c),
        'onSurfaceVariant' => s.copyWith(onSurfaceVariant: c),
        'outline' => s.copyWith(outline: c),
        'outlineVariant' => s.copyWith(outlineVariant: c),
        'surfaceContainerLowest' => s.copyWith(surfaceContainerLowest: c),
        'surfaceContainerLow' => s.copyWith(surfaceContainerLow: c),
        'surfaceContainer' => s.copyWith(surfaceContainer: c),
        'surfaceContainerHigh' => s.copyWith(surfaceContainerHigh: c),
        'surfaceContainerHighest' => s.copyWith(surfaceContainerHighest: c),
        'inverseSurface' => s.copyWith(inverseSurface: c),
        'onInverseSurface' => s.copyWith(onInverseSurface: c),
        _ => s,
      };
}

/// Light / dark / system picker (Settings → Appearance; the admin site's app bar).
class ThemeModePicker extends StatelessWidget {
  const ThemeModePicker({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: AppTheme.mode,
        builder: (context, m, _) => SegmentedButton<ThemeMode>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: ThemeMode.system, icon: Icon(Icons.brightness_auto_outlined), label: Text('System')),
            ButtonSegment(value: ThemeMode.light, icon: Icon(Icons.light_mode_outlined), label: Text('Light')),
            ButtonSegment(value: ThemeMode.dark, icon: Icon(Icons.dark_mode_outlined), label: Text('Dark')),
          ],
          selected: {m},
          onSelectionChanged: (s) => AppTheme.setMode(s.first),
        ),
      );
}

/// One-tap version for tight app bars: cycles system → light → dark.
class ThemeModeButton extends StatelessWidget {
  const ThemeModeButton({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: AppTheme.mode,
        builder: (context, m, _) => IconButton(
          tooltip: 'Theme: ${m.name} (tap to change)',
          icon: Icon(switch (m) { ThemeMode.light => Icons.light_mode_outlined, ThemeMode.dark => Icons.dark_mode_outlined, _ => Icons.brightness_auto_outlined }),
          onPressed: () => AppTheme.setMode(switch (m) { ThemeMode.system => ThemeMode.light, ThemeMode.light => ThemeMode.dark, _ => ThemeMode.system }),
        ),
      );
}
