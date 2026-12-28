import 'package:material_ui/material_ui.dart';

/// The same six roles are used by Android's WidgetPalette and the live preview.
class PaletteColors {
  const PaletteColors(
    this._paper,
    this._header,
    this._ink,
    this._muted,
    this._accent,
    this._error,
  );

  final int _paper, _header, _ink, _muted, _accent, _error;
  Color get paper => Color(_paper);
  Color get header => Color(_header);
  Color get ink => Color(_ink);
  Color get muted => Color(_muted);
  Color get accent => Color(_accent);
  Color get error => Color(_error);

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + .05) / (lo + .05);
  }

  static Color _readable(
    Color color,
    Color background, {
    required bool lighten,
  }) {
    var hsl = HSLColor.fromColor(color.withAlpha(0xFF));
    for (var i = 0; i < 80; i++) {
      if (_contrast(hsl.toColor(), background) >= 4.5) break;
      final next = (hsl.lightness + (lighten ? .02 : -.02))
          .clamp(0.0, 1.0)
          .toDouble();
      if (next == hsl.lightness) break;
      hsl = hsl.withLightness(next);
    }
    return hsl.toColor();
  }

  /// Derives paper, containers and readable foregrounds from one custom color.
  static PaletteColors fromAccent(Color accent, Brightness brightness) {
    final opaque = accent.withAlpha(0xFF);
    if (brightness == Brightness.dark) {
      final paper = Color.lerp(const Color(0xFF15161B), opaque, .10)!;
      final header = Color.lerp(const Color(0xFF24252D), opaque, .24)!;
      final ink = Color.lerp(const Color(0xFFF7F7FC), opaque, .025)!;
      final muted = Color.lerp(const Color(0xFFD2D2DA), opaque, .08)!;
      final accentColor = _readable(opaque, header, lighten: true);
      return PaletteColors(
        paper.toARGB32(),
        header.toARGB32(),
        ink.toARGB32(),
        muted.toARGB32(),
        accentColor.toARGB32(),
        0xFFFFB4AB,
      );
    }
    final paper = Color.lerp(const Color(0xFFFFFFFF), opaque, .04)!;
    final header = Color.lerp(const Color(0xFFFFFBF6), opaque, .16)!;
    final ink = Color.lerp(const Color(0xFF17171C), opaque, .04)!;
    final muted = Color.lerp(const Color(0xFF51515C), opaque, .06)!;
    final accentColor = _readable(opaque, header, lighten: false);
    return PaletteColors(
      paper.toARGB32(),
      header.toARGB32(),
      ink.toARGB32(),
      muted.toARGB32(),
      accentColor.toARGB32(),
      0xFFB3261E,
    );
  }
}

enum AppPalette {
  // Keep the persisted names stable across application and widget upgrades.
  // dart format off
  cream('奶油橘猫', '奶油',
    PaletteColors(0xFFFFFCF3, 0xFFFFE6B4, 0xFF412C20, 0xFF745C47, 0xFF994617, 0xFFAC3028),
    PaletteColors(0xFF31291F, 0xFF503923, 0xFFFFF3DF, 0xFFD0BCA6, 0xFFFFA958, 0xFFFFA59F)),
  mint('薄荷森林', '薄荷',
    PaletteColors(0xFFF1FBF6, 0xFFC8F0DD, 0xFF143B32, 0xFF44685C, 0xFF07694F, 0xFFA92E37),
    PaletteColors(0xFF152C25, 0xFF20483B, 0xFFE1FFF1, 0xFFB0D3C4, 0xFF7FE0B5, 0xFFFFB4AA)),
  sakura('樱花校园', '樱花',
    PaletteColors(0xFFFFF6F8, 0xFFFFD9E3, 0xFF492432, 0xFF795463, 0xFF9C305C, 0xFFAA2E27),
    PaletteColors(0xFF321F28, 0xFF552D40, 0xFFFFEAF1, 0xFFE1BACC, 0xFFFFA6C6, 0xFFFFB4A7)),
  sky('晴空蓝', '晴空',
    PaletteColors(0xFFF3F9FF, 0xFFD0E8FF, 0xFF163451, 0xFF425F7B, 0xFF185D99, 0xFFA73231),
    PaletteColors(0xFF172838, 0xFF223F5B, 0xFFE1F1FF, 0xFFB5CDE3, 0xFF91CCFF, 0xFFFFB4AB)),
  lavender('香芋紫', '香芋',
    PaletteColors(0xFFFAF7FF, 0xFFE8DEFF, 0xFF35274E, 0xFF645578, 0xFF66409A, 0xFFA82C3B),
    PaletteColors(0xFF272137, 0xFF42335E, 0xFFF1EAFF, 0xFFCEC0E5, 0xFFD2AEFF, 0xFFFFB3BA)),
  mono('极简黑白', '黑白',
    PaletteColors(0xFFFFFFFF, 0xFFE6E6E6, 0xFF101010, 0xFF565656, 0xFF202020, 0xFFA52E2A),
    PaletteColors(0xFF191919, 0xFF343434, 0xFFFFFFFF, 0xFFCCCCCC, 0xFFF5F5F5, 0xFFFFB4AB)),
  peach('蜜桃乌龙', '蜜桃',
    PaletteColors(0xFFFFF8F4, 0xFFFFE0D0, 0xFF432B22, 0xFF76584B, 0xFFA8432A, 0xFFB3261E),
    PaletteColors(0xFF30201B, 0xFF513128, 0xFFFFF0EA, 0xFFDFBFB3, 0xFFFFB199, 0xFFFFB4AB)),
  lemon('柠檬苏打', '柠檬',
    PaletteColors(0xFFFFFDF2, 0xFFFFF3BF, 0xFF373218, 0xFF6B633A, 0xFF6D5B00, 0xFFB3261E),
    PaletteColors(0xFF2B2818, 0xFF474122, 0xFFFFFBE6, 0xFFD6CEA4, 0xFFEBCB5D, 0xFFFFB4AB)),
  matcha('抹茶拿铁', '抹茶',
    PaletteColors(0xFFF8FBF0, 0xFFDDEBC4, 0xFF25311A, 0xFF536247, 0xFF48631C, 0xFFB3261E),
    PaletteColors(0xFF1F2819, 0xFF34452A, 0xFFEFFFE0, 0xFFC1D3AE, 0xFFB1D57C, 0xFFFFB4AB)),
  ocean('海盐青蓝', '海盐',
    PaletteColors(0xFFF3FBFC, 0xFFC8EEF2, 0xFF12343A, 0xFF426369, 0xFF006874, 0xFFB3261E),
    PaletteColors(0xFF12272C, 0xFF1E4249, 0xFFE0FAFF, 0xFFAECBD1, 0xFF63D5E4, 0xFFFFB4AB)),
  indigo('星河靛蓝', '靛蓝',
    PaletteColors(0xFFF6F7FF, 0xFFD9DEFF, 0xFF1B2349, 0xFF515B85, 0xFF3F51B5, 0xFFB3261E),
    PaletteColors(0xFF171B30, 0xFF293055, 0xFFE8ECFF, 0xFFBEC5E8, 0xFFAEC0FF, 0xFFFFB4AB)),
  rose('莓果玫瑰', '莓果',
    PaletteColors(0xFFFFF7F9, 0xFFFFD9E0, 0xFF421F2B, 0xFF78515E, 0xFF9F3455, 0xFFB3261E),
    PaletteColors(0xFF2C1A20, 0xFF4D2A35, 0xFFFFE9EF, 0xFFE1BBC6, 0xFFFFA8C0, 0xFFFFB4AB)),
  cocoa('焦糖可可', '可可',
    PaletteColors(0xFFFCF8F3, 0xFFEBDCCB, 0xFF33261B, 0xFF6A5747, 0xFF734A24, 0xFFB3261E),
    PaletteColors(0xFF2A2019, 0xFF44352A, 0xFFFAEEE2, 0xFFD5C2AF, 0xFFD9AC7C, 0xFFFFB4AB)),
  graphite('雾霾灰蓝', '雾灰',
    PaletteColors(0xFFF7F9FB, 0xFFDCE3EA, 0xFF202B35, 0xFF53616D, 0xFF3E5C72, 0xFFB3261E),
    PaletteColors(0xFF1C2229, 0xFF303C47, 0xFFEDF4FA, 0xFFB8C6D2, 0xFFA9C6DB, 0xFFFFB4AB));
  // dart format on

  static const standard = AppPalette.sky;

  const AppPalette(this.label, this.shortLabel, this.light, this.dark);
  final String label;
  final String shortLabel;
  final PaletteColors light;
  final PaletteColors dark;

  PaletteColors colors(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static AppPalette? lookup(String? key) =>
      values.where((palette) => palette.name == key).firstOrNull;

  static AppPalette nearestTo(Color color) {
    final rgb = color.withAlpha(0xFF).toARGB32();
    final r = (rgb >> 16) & 0xFF, g = (rgb >> 8) & 0xFF, b = rgb & 0xFF;
    var nearest = standard;
    var distance = 1 << 62;
    for (final palette in values) {
      final candidate = palette.light.accent.toARGB32();
      final dr = ((candidate >> 16) & 0xFF) - r;
      final dg = ((candidate >> 8) & 0xFF) - g;
      final db = (candidate & 0xFF) - b;
      final d = dr * dr + dg * dg + db * db;
      if (d < distance) {
        distance = d;
        nearest = palette;
      }
    }
    return nearest;
  }
}

final _customThemePattern = RegExp(r'^custom:ff[0-9a-f]{6}$');

/// Custom colors persist in the same preference as named widget palettes.
String customThemeKey(Color color) {
  final value = color.withAlpha(0xFF).toARGB32();
  return 'custom:${value.toRadixString(16).padLeft(8, '0')}';
}

Color? customThemeColor(String? key) {
  if (key == null || !_customThemePattern.hasMatch(key)) return null;
  final value = int.tryParse(key.substring(7), radix: 16);
  return value == null ? null : Color(value);
}

String normalizeAppPaletteKey(String? key) {
  if (AppPalette.lookup(key) != null || customThemeColor(key) != null) {
    return key!;
  }
  return AppPalette.standard.name;
}
