import 'package:material_ui/material_ui.dart';

// OpenCode palette and type scale: https://getdesign.md/opencode.ai/design-md
const ink = Color(0xff201d1d);
const charcoal = Color(0xff302c2c);
const bodyInk = Color(0xff424245);
const mutedInk = Color(0xff646262);
const ash = Color(0xff9a9898);
const paper = Color(0xfffdfcfc);
const soft = Color(0xfff8f7f7);
const inactive = Color(0xfff1eeee);
const border = Color(0x1f0f0000);
const warning = Color(0xffff9f0a);
const danger = Color(0xffa50011);
const success = Color(0xff30d158);
const mono = 'JetBrains Mono';
const corners = BorderRadius.all(Radius.circular(4));
const rule = BorderSide(color: border);
const bodyStyle = TextStyle(
  fontFamily: mono,
  fontSize: 16,
  height: 1.5,
  letterSpacing: 0,
  color: bodyInk,
);
const heading = TextStyle(
  fontFamily: mono,
  fontSize: 16,
  height: 1.5,
  letterSpacing: 0,
  fontWeight: FontWeight.w700,
  color: ink,
);
const caption = TextStyle(
  fontFamily: mono,
  fontSize: 14,
  height: 1.5,
  letterSpacing: 0,
  color: mutedInk,
);

ThemeData monitorTheme() {
  const shape = RoundedRectangleBorder(borderRadius: corners);
  const field = OutlineInputBorder(borderRadius: corners, borderSide: rule);
  const button = ButtonStyle(
    shape: WidgetStatePropertyAll(shape),
    elevation: WidgetStatePropertyAll(0),
    minimumSize: WidgetStatePropertyAll(Size(48, 44)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 20, vertical: 4),
    ),
    textStyle: WidgetStatePropertyAll(
      TextStyle(
        fontFamily: mono,
        fontSize: 16,
        fontWeight: FontWeight.w500,
        height: 2,
        letterSpacing: 0,
      ),
    ),
  );
  return ThemeData(
    fontFamily: mono,
    visualDensity: VisualDensity.standard,
    colorScheme: const ColorScheme.light(
      primary: ink,
      onPrimary: paper,
      secondary: ink,
      surface: paper,
      onSurface: ink,
      onSurfaceVariant: mutedInk,
      outline: mutedInk,
      outlineVariant: border,
      error: danger,
      surfaceTint: Colors.transparent,
    ),
    scaffoldBackgroundColor: paper,
    dividerColor: border,
    splashFactory: NoSplash.splashFactory,
    textTheme: const TextTheme(
      bodyMedium: bodyStyle,
      bodyLarge: bodyStyle,
      bodySmall: caption,
      titleLarge: heading,
      titleMedium: heading,
      labelLarge: bodyStyle,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: button.copyWith(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return inactive;
          if (states.contains(WidgetState.pressed)) {
            return const Color(0xff0f0000);
          }
          return ink;
        }),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled) ? mutedInk : paper,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(style: button),
    textButtonTheme: TextButtonThemeData(
      style: button.copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: WidgetStateColor.resolveWith(
        (states) => states.contains(WidgetState.focused) ? paper : soft,
      ),
      hintStyle: caption,
      helperStyle: caption,
      labelStyle: bodyStyle,
      errorStyle: caption.copyWith(color: danger),
      errorMaxLines: 3,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: field,
      enabledBorder: field,
      disabledBorder: field,
      focusedBorder: field.copyWith(borderSide: const BorderSide(color: ink)),
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: paper,
      shape: shape,
      elevation: 0,
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: ink,
      elevation: 0,
      contentTextStyle: TextStyle(fontFamily: mono, fontSize: 14, color: paper),
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(border: Border.all(color: border)),
    child: child,
  );
}

class StatusLabel extends StatelessWidget {
  const StatusLabel({super.key, required this.label, this.warning = false});
  final String label;
  final bool warning;

  @override
  Widget build(BuildContext context) => Text(
    '${warning ? '[!]' : '[+]'} $label',
    style: caption.copyWith(
      color: warning ? danger : ink,
      fontWeight: FontWeight.w500,
    ),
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
        fontSize: MediaQuery.sizeOf(context).width < 640 ? 28 : 38,
      ),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 32, bottom: 12),
    child: Semantics(header: true, child: Text('[+] $title', style: heading)),
  );
}

class TabLink extends StatelessWidget {
  const TabLink(
    this.label, {
    super.key,
    this.compact = false,
    required this.selected,
    required this.onPressed,
  });
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: selected ? ink : Colors.transparent,
            width: 2,
          ),
        ),
      ),
      child: TextButton(
        style: compact
            ? TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 5),
              )
            : null,
        onPressed: onPressed,
        child: Text(
          label,
          style: (selected ? heading : bodyStyle.copyWith(color: mutedInk))
              .copyWith(
                fontSize: compact
                    ? (MediaQuery.sizeOf(context).width < 360 ? 12 : 14)
                    : 16,
              ),
        ),
      ),
    ),
  );
}

class ToggleRow extends StatelessWidget {
  const ToggleRow(
    this.label, {
    super.key,
    required this.value,
    this.onChanged,
    this.semanticLabel,
  });
  final String label;
  final String? semanticLabel;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final toggle = onChanged == null ? null : () => onChanged!(!value);
    return Semantics(
      checked: value,
      label: semanticLabel ?? label,
      enabled: toggle != null,
      excludeSemantics: true,
      onTap: toggle,
      child: TextButton(
        style: TextButton.styleFrom(
          backgroundColor: soft,
          disabledForegroundColor: mutedInk,
          alignment: Alignment.centerLeft,
          minimumSize: const Size(double.infinity, 44),
        ),
        onPressed: toggle,
        child: Text('${value ? '[x]' : '[ ]'} $label'),
      ),
    );
  }
}

class CardGrid extends StatelessWidget {
  const CardGrid({super.key, required this.children, this.minWidth = 320});
  final List<Widget> children;
  final double minWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 16.0;
      final capacity = ((constraints.maxWidth + gap) / (minWidth + gap))
          .floor()
          .clamp(1, children.length);
      final columns = children.length == 4 && capacity == 3 ? 2 : capacity;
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
