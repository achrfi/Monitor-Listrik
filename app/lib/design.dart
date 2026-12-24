import 'package:material_ui/material_ui.dart';

// Smart Home App · https://getdesign.md/mobile-app-templates/smart-home-app
const night = Color(0xff121418);
const surface = Color(0xff1d2026);
const raised = Color(0xff292e36);
const border = Color(0xff353941);
const ink = Color(0xfff6f6f4);
const mutedInk = Color(0xffb1b6c0);
const amber = Color(0xffffb74b);
const cool = Color(0xff80d6f5);
const success = Color(0xff90d59e);
const danger = Color(0xffff9086);
const mono = 'JetBrains Mono';
const corners = BorderRadius.all(Radius.circular(18));
const rule = BorderSide(color: border);
const bodyStyle = TextStyle(
  fontFamily: 'Manrope',
  fontSize: 15,
  height: 1.45,
  color: ink,
  fontWeight: FontWeight.w500,
  letterSpacing: 0,
);
const heading = TextStyle(
  fontFamily: 'Manrope',
  fontSize: 17,
  height: 1.3,
  color: ink,
  letterSpacing: -.35,
  fontWeight: FontWeight.w700,
);
const caption = TextStyle(
  fontFamily: 'Manrope',
  fontSize: 13,
  height: 1.45,
  color: mutedInk,
  fontWeight: FontWeight.w500,
  letterSpacing: 0,
);
const numberStyle = TextStyle(
  fontFamily: 'Manrope',
  fontSize: 23,
  height: 1.25,
  color: ink,
  fontWeight: FontWeight.w600,
  letterSpacing: -.7,
  fontFeatures: [FontFeature.tabularFigures()],
);

ThemeData monitorTheme() {
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(13)),
  );
  const field = OutlineInputBorder(
    borderRadius: BorderRadius.all(Radius.circular(12)),
    borderSide: BorderSide(color: Color(0xff464b55)),
  );
  const colors = ColorScheme.dark(
    primary: amber,
    onPrimary: night,
    secondary: cool,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: mutedInk,
    outline: mutedInk,
    outlineVariant: border,
    error: danger,
    surfaceTint: Colors.transparent,
  );
  const button = ButtonStyle(
    shape: WidgetStatePropertyAll(shape),
    elevation: WidgetStatePropertyAll(0),
    minimumSize: WidgetStatePropertyAll(Size(48, 48)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 17, vertical: 6),
    ),
    textStyle: WidgetStatePropertyAll(
      TextStyle(
        fontFamily: 'Manrope',
        fontSize: 15,
        fontWeight: FontWeight.w700,
        letterSpacing: -.1,
        height: 1.3,
      ),
    ),
  );
  return ThemeData(
    brightness: Brightness.dark,
    fontFamily: 'Manrope',
    colorScheme: colors,
    visualDensity: VisualDensity.standard,
    scaffoldBackgroundColor: night,
    dividerColor: border,
    canvasColor: surface,
    textTheme: const TextTheme(
      bodyMedium: bodyStyle,
      bodyLarge: bodyStyle,
      bodySmall: caption,
      titleLarge: heading,
      titleMedium: heading,
      labelLarge: bodyStyle,
    ),
    filledButtonTheme: const FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button.copyWith(
        side: const WidgetStatePropertyAll(rule),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? mutedInk : ink,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button.copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: night,
      hintStyle: caption.copyWith(fontSize: 15),
      labelStyle: bodyStyle.copyWith(color: mutedInk),
      helperStyle: caption,
      errorStyle: caption.copyWith(color: danger),
      errorMaxLines: 3,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: field,
      enabledBorder: field,
      disabledBorder: field,
      focusedBorder: field.copyWith(
        borderSide: const BorderSide(color: amber, width: 1.5),
      ),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: surface,
      shape: RoundedRectangleBorder(borderRadius: corners),
      elevation: 0,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: raised,
      contentTextStyle: bodyStyle,
      behavior: SnackBarBehavior.floating,
    ),
  );
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 34});
  final double size;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * .32),
    child: Image.asset(
      'assets/bolt.png',
      width: size,
      height: size,
      excludeFromSemantics: true,
    ),
  );
}

class IconLabel extends StatelessWidget {
  const IconLabel({
    super.key,
    required this.icon,
    required this.label,
    this.color = amber,
  });
  final IconData icon;
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, color: color, size: 18),
      const SizedBox(width: 7),
      Flexible(
        child: Text(
          label,
          style: caption.copyWith(color: color, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: const BoxDecoration(color: surface, borderRadius: corners),
    child: child,
  );
}

class StatusLabel extends StatelessWidget {
  const StatusLabel({super.key, required this.label, this.warning = false});
  final String label;
  final bool warning;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: warning ? danger : success,
        ),
      ),
      const SizedBox(width: 7),
      Flexible(
        child: Text(
          label,
          style: caption.copyWith(color: warning ? danger : mutedInk),
        ),
      ),
    ],
  );
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {super.key});
  final String title;
  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Text(
      title,
      style: heading.copyWith(
        fontSize: MediaQuery.sizeOf(context).width < 640 ? 28 : 34,
        fontWeight: FontWeight.w600,
        letterSpacing: -1.1,
      ),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.trailing, this.icon});
  final String title;
  final Widget? trailing;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      top: trailing == null ? 24 : 12,
      bottom: trailing == null ? 12 : 3,
    ),
    child: Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 20, color: amber),
          const SizedBox(width: 9),
        ],
        Expanded(
          child: Semantics(header: true, child: Text(title, style: heading)),
        ),
        ?trailing,
      ],
    ),
  );
}

class TabLink extends StatelessWidget {
  const TabLink(
    this.label, {
    super.key,
    required this.selected,
    required this.onPressed,
  });
  final String label;
  final bool selected;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: TextButton(
      style: TextButton.styleFrom(
        backgroundColor: selected ? raised : Colors.transparent,
        foregroundColor: selected ? amber : mutedInk,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        minimumSize: const Size(48, 48),
      ),
      onPressed: onPressed,
      child: Text(label),
    ),
  );
}

class ToggleRow extends StatelessWidget {
  const ToggleRow(this.label, {super.key, required this.value, this.onChanged});
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) {
    final toggle = onChanged == null ? null : () => onChanged!(!value);
    return Semantics(
      checked: value,
      label: label,
      enabled: toggle != null,
      excludeSemantics: true,
      onTap: toggle,
      child: InkWell(
        onTap: toggle,
        borderRadius: corners,
        child: Row(
          children: [
            Expanded(child: Text(label, style: bodyStyle)),
            ExcludeFocus(
              child: IgnorePointer(
                child: Switch(
                  value: value,
                  onChanged: onChanged,
                  activeTrackColor: amber,
                  activeThumbColor: night,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CardGrid extends StatelessWidget {
  const CardGrid({
    super.key,
    required this.children,
    this.minWidth = 320,
    this.gap = 16,
  });
  final List<Widget> children;
  final double minWidth, gap;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final capacity = ((constraints.maxWidth + gap) / (minWidth + gap))
          .floor()
          .clamp(1, children.length);
      // Keep full rows when switching from phone to tablet or desktop.
      var columns = capacity;
      while (children.length % columns != 0) {
        columns--;
      }
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}
