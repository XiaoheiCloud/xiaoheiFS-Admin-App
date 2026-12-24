import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const blue = Color(0xff0052d9);
const ink = Color(0xff151c2b);
const muted = Color(0xff5b677b);
const rule = Color(0xffe3e8f0);
const canvas = Color(0xfff3f5f9);
const tint = Color(0xffedf4ff);
const bar = Color(0xff202124);
const success = Color(0xff00875a);
const danger = Color(0xffc13430);
const amber = Color(0xffb95400);
const corners = BorderRadius.all(Radius.circular(3));
const square = RoundedRectangleBorder(borderRadius: corners);
const titleStyle = TextStyle(
  fontSize: 16,
  fontWeight: FontWeight.w600,
  color: ink,
);
const secondary = TextStyle(
  fontFamily: 'Roboto',
  color: muted,
  fontSize: 13,
  height: 1.45,
);
const caption = TextStyle(color: muted, fontSize: 12);

ThemeData consoleTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: blue,
    primary: blue,
    surface: Colors.white,
    onSurface: ink,
    onSurfaceVariant: muted,
    primaryContainer: tint,
    onPrimaryContainer: blue,
    surfaceContainerHighest: canvas,
    outlineVariant: rule,
    error: danger,
  );
  const border = OutlineInputBorder(
    borderRadius: corners,
    borderSide: BorderSide(color: Color(0xffcdd4df)),
  );
  final buttons = FilledButton.styleFrom(
    shape: square,
    padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
    minimumSize: const Size(48, 38),
    elevation: 0,
  );
  return ThemeData(
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    fontFamily: 'Roboto',
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: canvas,
    dividerColor: rule,
    appBarTheme: const AppBarTheme(
      backgroundColor: bar,
      foregroundColor: Colors.white,
      titleSpacing: 14,
      systemOverlayStyle: SystemUiOverlayStyle.light,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: false,
      toolbarHeight: 54,
      titleTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 17,
        color: Colors.white,
        fontWeight: FontWeight.w600,
      ),
    ),
    dividerTheme: const DividerThemeData(color: rule, thickness: 1, space: 1),
    cardTheme: const CardThemeData(
      shape: square,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.symmetric(vertical: 5),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: blue,
      unselectedLabelColor: muted,
      indicatorSize: TabBarIndicatorSize.tab,
      indicatorColor: blue,
      dividerColor: rule,
      labelStyle: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      unselectedLabelStyle: TextStyle(fontSize: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(style: buttons),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: buttons.copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? rule : blue,
        ),
        foregroundColor: const WidgetStatePropertyAll(Colors.white),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: square,
        side: const BorderSide(color: Color(0xffbecbe0)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        minimumSize: const Size(42, 38),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: square,
        minimumSize: const Size(32, 38),
        padding: const EdgeInsets.symmetric(horizontal: 9),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: square, iconSize: 21),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      border: border,
      enabledBorder: border,
      focusedBorder: OutlineInputBorder(
        borderRadius: corners,
        borderSide: BorderSide(color: blue, width: 1.4),
      ),
      hintStyle: TextStyle(fontSize: 14, color: Color(0xff8590a4)),
      labelStyle: TextStyle(fontSize: 14, color: muted),
      prefixIconColor: muted,
    ),
    popupMenuTheme: const PopupMenuThemeData(
      shape: square,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 5,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: square,
      insetPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      titleTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      contentTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 14,
        color: muted,
        height: 1.5,
      ),
      actionsPadding: EdgeInsets.fromLTRB(16, 8, 16, 16),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
      ),
      clipBehavior: Clip.antiAlias,
    ),
    chipTheme: const ChipThemeData(
      shape: square,
      side: BorderSide.none,
      backgroundColor: canvas,
      selectedColor: tint,
      labelStyle: TextStyle(fontSize: 13, fontFamily: 'Roboto', color: ink),
      showCheckmark: false,
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: muted,
      titleTextStyle: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 15,
        color: ink,
        fontWeight: FontWeight.w500,
      ),
      subtitleTextStyle: secondary,
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 2),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      shape: square,
      elevation: 2,
      backgroundColor: blue,
      foregroundColor: Colors.white,
    ),
    snackBarTheme: const SnackBarThemeData(
      shape: square,
      behavior: SnackBarBehavior.floating,
      backgroundColor: bar,
    ),
    switchTheme: SwitchThemeData(
      trackOutlineWidth: const WidgetStatePropertyAll(0),
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) ? blue : const Color(0xffb8c1cf),
      ),
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel({
    super.key,
    this.title,
    this.action,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });
  final String? title;
  final Widget? action;
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: corners,
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 38),
              child: Row(
                children: [
                  Expanded(child: Text(title!, style: titleStyle)),
                  ?action,
                ],
              ),
            ),
          ),
          const Divider(),
        ],
        Padding(padding: padding, child: child),
      ],
    ),
  );
}

class Tag extends StatelessWidget {
  const Tag(this.label, {this.color = blue, super.key});
  final String label;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      borderRadius: corners,
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w500),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class InfoLine extends StatelessWidget {
  const InfoLine(this.label, this.value, {super.key, this.copy = false});
  final String label, value;
  final bool copy;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 78, child: Text(label, style: secondary)),
        Expanded(
          child: Text(
            value.isEmpty ? '—' : value,
            style: const TextStyle(fontSize: 14, color: ink),
          ),
        ),
        if (copy && value.isNotEmpty)
          InkWell(
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: value));
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(SnackBar(content: Text('已复制$label')));
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Icon(
                Icons.copy_rounded,
                size: 17,
                color: blue,
                semanticLabel: '复制$label',
              ),
            ),
          ),
      ],
    ),
  );
}

class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.warning = false});
  final String text;
  final bool warning;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: warning ? const Color(0xfffff4e5) : tint,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warning ? Icons.warning_amber : Icons.info_outline,
            size: 18,
            color: warning ? amber : blue,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, color: ink, height: 1.45),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String message, {
  String confirm = '确认',
  bool destructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(backgroundColor: danger)
                : null,
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirm),
          ),
        ],
      ),
    ) ??
    false;
