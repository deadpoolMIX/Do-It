import 'package:material_ui/material_ui.dart';

typedef TodoAppearance = ({TodoAccent accent, ThemeMode mode});

ThemeMode todoThemeMode(String? name) =>
    ThemeMode.values.asNameMap()[name] ?? ThemeMode.system;

enum TodoAccent {
  grass('草绿', Color(0xff65c600), Color(0xff397000)),
  blue('亮蓝', Color(0xff468cff), Color(0xff145bc3)),
  red('珊瑚红', Color(0xffff626b), Color(0xffb02238)),
  amber('琥珀黄', Color(0xffffb000), Color(0xff875000)),
  violet('亮紫', Color(0xffa57aff), Color(0xff6534b0));

  const TodoAccent(this.label, this.swatch, this.ink);

  final String label;
  final Color swatch;
  final Color ink;

  static TodoAccent fromName(String? name) => values.asNameMap()[name] ?? grass;

  ThemeData theme([Brightness brightness = Brightness.light]) {
    final base = ColorScheme.fromSeed(
      seedColor: swatch,
      brightness: brightness,
    );
    final colors = brightness == Brightness.dark
        ? base.copyWith(
            surface: const Color(0xff17191c),
            surfaceTint: Colors.transparent,
            surfaceContainerLowest: const Color(0xff111315),
            surfaceContainerLow: const Color(0xff1d2024),
            surfaceContainer: const Color(0xff23262b),
            surfaceContainerHigh: const Color(0xff2b2f35),
            surfaceContainerHighest: const Color(0xff33383f),
            onSurface: const Color(0xffe8eaed),
            onSurfaceVariant: const Color(0xffbbc0c7),
            outline: const Color(0xff898e97),
            outlineVariant: const Color(0xff42474f),
          )
        : base.copyWith(
            primary: ink,
            primaryContainer: Color.lerp(Colors.white, swatch, .18),
            onPrimaryContainer: ink,
            secondaryContainer: Color.lerp(Colors.white, swatch, .15),
            onSecondaryContainer: ink,
            surface: Colors.white,
            surfaceTint: Colors.transparent,
            surfaceContainerLowest: Colors.white,
            surfaceContainerLow: const Color(0xfff7f8fa),
            surfaceContainer: const Color(0xfff4f5f7),
            surfaceContainerHigh: const Color(0xffeff1f3),
            surfaceContainerHighest: const Color(0xffe8ebee),
            onSurface: const Color(0xff1c2025),
            onSurfaceVariant: const Color(0xff50565f),
            outline: const Color(0xff767d86),
            outlineVariant: const Color(0xffdadde2),
          );
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: colors.outlineVariant),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surface,
      appBarTheme: AppBarThemeData(backgroundColor: colors.surface),
      dividerTheme: DividerThemeData(
        color: colors.outlineVariant,
        thickness: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerLow,
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: colors.primary),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: colors.onSurfaceVariant),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: swatch,
          foregroundColor: const Color(0xff141414),
        ),
      ),
    );
  }
}

class CompactDialog extends StatelessWidget {
  const CompactDialog({
    super.key,
    required this.title,
    required this.content,
    this.actions = const [],
    this.width = 350,
  });

  final String title;
  final Widget content;
  final List<Widget> actions;
  final double width;

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    constraints: BoxConstraints(maxWidth: width, maxHeight: 480),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 7),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Flexible(child: SingleChildScrollView(child: content)),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 3),
            OverflowBar(
              spacing: 4,
              alignment: MainAxisAlignment.end,
              children: actions,
            ),
          ],
        ],
      ),
    ),
  );
}

InputDecoration compactField(String hint, {Widget? action}) => InputDecoration(
  hintText: hint,
  counterText: '',
  suffixIcon: action,
  suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 38),
  isDense: true,
  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
);
