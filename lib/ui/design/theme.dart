// Design system: the app-wide Material theme (paceTheme) built from the palette.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'colors.dart';

ThemeData paceTheme() {
  final p = pal;
  final base = ThemeData(
    useMaterial3: true,
    brightness: p.dark ? Brightness.dark : Brightness.light,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: p.blue,
          brightness: p.dark ? Brightness.dark : Brightness.light,
        ).copyWith(
          primary: p.blue,
          onPrimary: p.onBlue,
          secondaryContainer: p.pale,
          onSecondaryContainer: p.ink,
          surface: p.surface,
          onSurface: p.ink,
          onSurfaceVariant: p.muted,
          surfaceContainerHighest: p.line,
          outline: p.outline,
          outlineVariant: p.line,
          error: p.dark ? Color(0xfff87171) : Color(0xffdc2626),
        ),
  );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
  return base.copyWith(
    scaffoldBackgroundColor: p.paper,
    visualDensity: VisualDensity.standard,
    textTheme: base.textTheme.apply(bodyColor: p.ink, displayColor: p.ink),
    appBarTheme: AppBarTheme(
      backgroundColor: p.paper,
      foregroundColor: p.ink,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      scrolledUnderElevation: 0,
      titleSpacing: 20,
      systemOverlayStyle: p.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      titleTextStyle: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w800,
        color: p.ink,
        letterSpacing: -1.3,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: Size(48, 48),
        foregroundColor: p.muted,
      ),
    ),
    dividerTheme: DividerThemeData(color: p.line, space: 1),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Color(0xff253047),
      contentTextStyle: TextStyle(color: Colors.white, fontSize: 13),
      shape: shape,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: Size(48, 48),
        shape: shape,
        elevation: 0,
        textStyle: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 14,
          letterSpacing: -.3,
        ),
        padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: Size(48, 48),
        foregroundColor: p.ink,
        backgroundColor: p.surface,
        side: BorderSide(color: p.line),
        shape: shape,
        textStyle: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: Size(48, 48),
        foregroundColor: p.blue,
        textStyle: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      side: BorderSide(color: p.line),
      backgroundColor: p.surface,
      selectedColor: p.pale,
      checkmarkColor: p.blue,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: p.ink,
      ),
      padding: EdgeInsets.symmetric(horizontal: 9, vertical: 9),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      errorMaxLines: 4,
      helperMaxLines: 4,
      labelStyle: TextStyle(color: p.muted, fontSize: 14),
      hintStyle: TextStyle(color: p.muted, fontSize: 15),
      contentPadding: EdgeInsets.symmetric(horizontal: 15, vertical: 15),
      border: field(p.line),
      enabledBorder: field(p.line),
      disabledBorder: field(p.line),
      focusedBorder: field(p.blue, 1.8),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.pale,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
      ),
      height: 66,
      labelPadding: EdgeInsets.only(top: 1),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 11,
          letterSpacing: -.3,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w800
              : FontWeight.w500,
          color: s.contains(WidgetState.selected) ? p.blue : p.muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? p.blue : p.muted,
          size: 22,
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titleTextStyle: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        color: p.ink,
        letterSpacing: -.5,
      ),
      contentTextStyle: TextStyle(fontSize: 15, height: 1.6, color: p.muted),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: p.rail,
      dragHandleSize: Size(33, 4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(23)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.line),
      ),
      textStyle: TextStyle(
        color: p.ink,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
    switchTheme: SwitchThemeData(
      trackOutlineColor: WidgetStatePropertyAll(Colors.transparent),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Color(0xff5145ee) : p.rail,
      ),
      thumbColor: WidgetStatePropertyAll(Colors.white),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.blue,
      linearTrackColor: p.rail,
      circularTrackColor: p.rail,
    ),
    listTileTheme: ListTileThemeData(
      textColor: p.ink,
      iconColor: p.muted,
      subtitleTextStyle: TextStyle(color: p.muted, fontSize: 13),
    ),
  );
}
