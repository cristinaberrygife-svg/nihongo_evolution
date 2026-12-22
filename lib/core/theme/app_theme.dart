import 'package:material_ui/material_ui.dart';

import 'kumo_transitions.dart';

class AppTheme {
  static const Color _seedColor = Color(0xFF3F51B5); // 日式靛蓝

  static ThemeData get lightTheme {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: Brightness.light,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: const Color(0xFFF7F8FA),
      appBarTheme: AppBarTheme(
        centerTitle: true,
        elevation: 0,
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
      ),
      pageTransitionsTheme: kumoPageTransitionsTheme,
      splashFactory: InkSparkle.splashFactory,
    );
  }
}
