import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// Colors with a meaning, the same ones as on the web page. Always pair them with a shape or words.
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.record,
    required this.photo,
    required this.caution,
    required this.cautionGround,
    required this.ground,
  });

  /// The project's recorded location.
  final Color record;

  /// A signed photo.
  final Color photo;
  final Color caution;
  final Color cautionGround;

  /// Quiet areas inside a page.
  final Color ground;

  static const light = AppColors(
    record: Color(0xFF1B57B5),
    photo: Color(0xFFC81E64),
    caution: Color(0xFF8A4B00),
    cautionGround: Color(0xFFFDF3E1),
    ground: Color(0xFFEDF2F1),
  );
  static const dark = AppColors(
    record: Color(0xFF86B4FF),
    photo: Color(0xFFFF86B1),
    caution: Color(0xFFF4BD6A),
    cautionGround: Color(0xFF35290F),
    ground: Color(0xFF1A333A),
  );

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
      record: mix(record, other.record),
      photo: mix(photo, other.photo),
      caution: mix(caution, other.caution),
      cautionGround: mix(cautionGround, other.cautionGround),
      ground: mix(ground, other.ground),
    );
  }
}

extension AppColorsOf on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  AppColors get colors => Theme.of(this).extension<AppColors>() ?? (isDark ? AppColors.dark : AppColors.light);
}

/// Road-sign lettering for titles and codes, from the fonts already on the phone.
const signStyle = TextStyle(
  fontFamily: 'sans-serif-condensed',
  fontFamilyFallback: ['RobotoCondensed', 'AvenirNextCondensed-DemiBold'],
  fontWeight: FontWeight.w700,
);

ThemeData appTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final colors = isDark ? AppColors.dark : AppColors.light;
  final ink = isDark ? const Color(0xFFE4EEEC) : const Color(0xFF12343B);
  final paper = isDark ? const Color(0xFF10242A) : Colors.white;
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF12343B),
    brightness: brightness,
    primary: isDark ? const Color(0xFFD3E6E3) : ink,
    onPrimary: isDark ? paper : Colors.white,
    secondaryContainer: isDark ? const Color(0xFF2B4B54) : const Color(0xFFD5E4E3),
    onSecondaryContainer: ink,
    error: colors.caution,
    onError: isDark ? paper : Colors.white,
    surface: paper,
    onSurface: ink,
    onSurfaceVariant: isDark ? const Color(0xFFA3B9BB) : const Color(0xFF4C666C),
    surfaceContainerLow: paper,
    surfaceContainer: isDark ? const Color(0xFF162D34) : const Color(0xFFF5F8F7),
    surfaceContainerHigh: isDark ? const Color(0xFF1A333A) : Colors.white,
    outline: isDark ? const Color(0xFF7D989C) : const Color(0xFF667F84),
    outlineVariant: isDark ? const Color(0xFF35525A) : const Color(0xFFBCCACA),
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
  const height = Size(64, 48);
  final base = ThemeData(colorScheme: scheme, extensions: [colors]);
  final text = base.textTheme;
  return base.copyWith(
    scaffoldBackgroundColor: paper,
    textTheme: text.copyWith(
      titleLarge: text.titleLarge?.merge(signStyle),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodySmall: text.bodySmall?.copyWith(fontSize: 13, color: scheme.onSurfaceVariant),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: paper,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: signStyle.copyWith(fontSize: 22, color: ink),
      shape: Border(bottom: BorderSide(color: scheme.outlineVariant)),
    ),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: paper, showDragHandle: true),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: paper, foregroundColor: ink),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: height, shape: shape)),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: height, shape: shape, side: BorderSide(color: scheme.outline)),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(minimumSize: height, shape: shape)),
    inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: shape),
  );
}

/// Light, dark, or the same as the phone. The choice is saved in private app storage.
class Appearance extends ValueNotifier<ThemeMode> {
  Appearance([this._file]) : super(ThemeMode.system);

  final File? _file;

  Future<void> load() async {
    try {
      value = ThemeMode.values.asNameMap()[await _file?.readAsString()] ?? ThemeMode.system;
    } on Exception {
      // Nothing saved, or damaged: the same as the phone.
    }
  }

  Future<void> choose(ThemeMode mode) async {
    value = mode;
    try {
      await _file?.writeAsString(mode.name, flush: true);
    } on FileSystemException {
      // Storage is full: lasts until the app closes.
    }
  }
}
