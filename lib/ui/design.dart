import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'pace_colors.dart';

/// [12-02] 화면 색. 밝은 화면과 어두운 화면의 색을 따로 정해 두고, 설정에 따라 골라 쓴다.
/// (예전에는 색이 상수 하나씩이라 다크 모드를 만들 수 없었다.)
class Palette {
  final bool dark;

  /// 글자, 흐린 글자, 링크·아이콘, 포인트의 옅은 배경
  final Color ink, muted, blue, pale;

  /// 화면 바탕, 카드 바탕, 구분선, 입력칸·버튼 테두리
  final Color paper, surface, line, outline;

  /// 강조 배경, 긍정, 주의
  final Color acid, green, amber;

  /// 주의 상자 바탕, 포인트 버튼 위의 글자
  final Color warm, onBlue;

  /// [12-03] 진행 막대·선택 바의 바탕, 과목 진행 색, 카드 테두리, 카드 그림자
  final Color rail, purple, cardBorder, shadow;
  Palette({
    required this.dark,
    required this.ink,
    required this.muted,
    required this.blue,
    required this.pale,
    required this.paper,
    required this.surface,
    required this.line,
    required this.outline,
    required this.acid,
    required this.green,
    required this.amber,
    required this.warm,
    required this.onBlue,
    required this.rail,
    required this.purple,
    required this.cardBorder,
    required this.shadow,
  });
}

// 기존 화면의 표면과 상태색을 유지하면서 강조색은 공통 토큰을 사용한다.
final lightPalette = Palette(
  dark: false,
  ink: Color(0xff182134),
  muted: Color(0xff69768a),
  blue: PaceColors.light.actionText,
  pale: Color.alphaBlend(
    PaceColors.light.brand.withValues(alpha: .27),
    PaceColors.light.surface,
  ),
  paper: Color(0xfff3f5f9),
  surface: Color(0xffffffff),
  line: Color(0xffe7eaf1),
  outline: Color(0xffcfd5e2),
  acid: PaceColors.light.brand,
  green: Color(0xff258d78),
  amber: Color(0xffb45309),
  warm: Color(0xfffff4e5),
  onBlue: PaceColors.light.onBrand,
  rail: Color(0xffececf4),
  purple: Color(0xff8965d6),
  cardBorder: Color(0x70dbe1eb),
  shadow: Color(0x0c22304e),
);

final darkPalette = Palette(
  dark: true,
  ink: Color(0xfff2f3fa),
  muted: Color(0xffa6afc2),
  blue: PaceColors.dark.actionText,
  pale: PaceColors.dark.surfaceSecondary,
  paper: Color(0xff151923),
  surface: Color(0xff202632),
  line: Color(0xff343b4b),
  outline: Color(0xff4a5266),
  acid: PaceColors.dark.brand,
  green: Color(0xff69cbb1),
  amber: Color(0xfffbbf24),
  warm: Color(0xff2a2114),
  onBlue: PaceColors.dark.onBrand,
  rail: Color(0xff363d4d),
  purple: Color(0xffb69aee),
  cardBorder: Color(0xff343b4b),
  shadow: Color(0x22000000),
);

/// 다크 모드 설정 (기기에 저장한다 → main.dart 의 setDarkMode).
final darkMode = ValueNotifier<bool>(false);

Palette get pal => darkMode.value ? darkPalette : lightPalette;
Color get ink => pal.ink;
Color get muted => pal.muted;
Color get blue => pal.blue;
Color get pale => pal.pale;
Color get paper => pal.paper;
Color get surface => pal.surface;
Color get line => pal.line;
Color get acid => pal.acid;
Color get green => pal.green;
Color get amber => pal.amber;
Color get rail => pal.rail;
Color get purple => pal.purple;

ThemeData paceTheme() {
  final p = pal;
  final c = p.dark ? PaceColors.dark : PaceColors.light;
  final base = ThemeData(
    useMaterial3: true,
    brightness: p.dark ? Brightness.dark : Brightness.light,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: c.brand,
          brightness: p.dark ? Brightness.dark : Brightness.light,
        ).copyWith(
          primary: c.brand,
          onPrimary: c.onBrand,
          primaryContainer: p.pale,
          onPrimaryContainer: p.ink,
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
        disabledForegroundColor: p.dark ? c.textSecondary : null,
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
        disabledForegroundColor: p.dark ? c.textSecondary : null,
        textStyle: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      side: BorderSide(color: p.line),
      backgroundColor: p.surface,
      selectedColor: c.brand,
      secondarySelectedColor: c.brand,
      checkmarkColor: c.onBrand,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: WidgetStateColor.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return p.muted;
          return states.contains(WidgetState.selected) ? c.onBrand : p.ink;
        }),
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
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: c.actionText,
      selectionColor: c.brand.withValues(alpha: .35),
      selectionHandleColor: c.actionText,
    ),
    datePickerTheme: DatePickerThemeData(
      todayForegroundColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? c.onBrand : c.actionText,
      ),
      todayBorder: BorderSide(color: c.actionText),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: c.brand,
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
          color: s.contains(WidgetState.selected) ? p.ink : p.muted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? c.onBrand : p.muted,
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
        (s) => s.contains(WidgetState.selected) ? c.brand : p.rail,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? c.onBrand : Colors.white,
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.goalRingFill,
      linearTrackColor: p.rail,
      circularTrackColor: p.rail,
    ),
    expansionTileTheme: ExpansionTileThemeData(
      iconColor: p.dark ? null : c.actionText,
    ),
    listTileTheme: ListTileThemeData(
      textColor: p.ink,
      iconColor: p.muted,
      subtitleTextStyle: TextStyle(color: p.muted, fontSize: 13),
    ),
  );
}

InputDecoration athleticInputDecoration(BuildContext context) {
  final theme = Theme.of(context);
  final colors = theme.brightness == Brightness.dark
      ? PaceColors.dark
      : PaceColors.homeLight;
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(
      color: Color.lerp(colors.divider, colors.outline, .28)!,
    ),
  );
  return InputDecoration(
    filled: true,
    fillColor: colors.surface,
    border: border,
    enabledBorder: border,
    focusedBorder: border.copyWith(
      borderSide: BorderSide(color: colors.actionText, width: 2),
    ),
    prefixIconColor: colors.textSecondary,
    suffixIconColor: colors.textSecondary,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
    helperMaxLines: 3,
    errorMaxLines: 3,
  );
}

TextStyle athleticChipText(
  BuildContext context, {
  bool selected = false,
  bool disabled = false,
}) {
  final colors = PaceColors.of(context);
  return TextStyle(
    color: disabled
        ? colors.textSecondary
        : selected
        ? colors.onBrand
        : colors.text,
    fontWeight: FontWeight.w700,
  );
}

ThemeData athleticWhiteTheme(ThemeData base) {
  final c = base.brightness == Brightness.dark
      ? PaceColors.dark
      : PaceColors.homeLight;
  return base.copyWith(
    extensions: [...base.extensions.values, c],
    scaffoldBackgroundColor: c.canvas,
    canvasColor: c.canvas,
    colorScheme: base.colorScheme.copyWith(
      primary: c.brand,
      onPrimary: c.onBrand,
      primaryContainer: c.surfaceSecondary,
      onPrimaryContainer: c.text,
      secondary: c.actionText,
      onSecondary: base.brightness == Brightness.dark ? c.onBrand : c.surface,
      secondaryContainer: c.surfaceSecondary,
      onSecondaryContainer: c.text,
      surface: c.surface,
      onSurface: c.text,
      onSurfaceVariant: c.textSecondary,
      surfaceContainerLow: c.surface,
      surfaceContainer: c.surface,
      surfaceContainerHigh: c.surfaceSecondary,
      surfaceContainerHighest: c.divider,
      surfaceTint: Colors.transparent,
      outline: c.outline,
      outlineVariant: c.divider,
      error: c.error,
    ),
    textTheme: base.textTheme.apply(bodyColor: c.text, displayColor: c.text),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: c.canvas,
      foregroundColor: c.text,
      titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(color: c.text),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: base.iconButtonTheme.style?.copyWith(
        foregroundColor: WidgetStatePropertyAll(c.textSecondary),
      ),
    ),
    dividerTheme: base.dividerTheme.copyWith(color: c.divider),
    textButtonTheme: TextButtonThemeData(
      style: base.textButtonTheme.style?.copyWith(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? c.textSecondary
              : c.actionText,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: base.outlinedButtonTheme.style?.copyWith(
        foregroundColor: WidgetStatePropertyAll(c.text),
        backgroundColor: WidgetStatePropertyAll(c.surface),
        side: WidgetStatePropertyAll(BorderSide(color: c.outline)),
      ),
    ),
    navigationBarTheme: athleticNavigationTheme(base.navigationBarTheme, c),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: c.surface,
      dragHandleColor: c.outline,
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: c.surface,
      titleTextStyle: base.dialogTheme.titleTextStyle?.copyWith(color: c.text),
      contentTextStyle: base.dialogTheme.contentTextStyle?.copyWith(
        color: c.textSecondary,
      ),
    ),
    popupMenuTheme: base.popupMenuTheme.copyWith(
      color: c.surface,
      surfaceTintColor: Colors.transparent,
    ),
    progressIndicatorTheme: base.progressIndicatorTheme.copyWith(
      color: c.goalRingFill,
      linearTrackColor: c.progressTrack,
      circularTrackColor: c.progressTrack,
    ),
  );
}

NavigationBarThemeData athleticNavigationTheme(
  NavigationBarThemeData base,
  PaceColors colors,
) => base.copyWith(
  backgroundColor: colors.surface,
  indicatorColor: colors.brand,
  iconTheme: WidgetStateProperty.resolveWith(
    (states) => IconThemeData(
      color: states.contains(WidgetState.selected)
          ? colors.onBrand
          : colors.textSecondary,
      size: 22,
    ),
  ),
  labelTextStyle: WidgetStateProperty.resolveWith((states) {
    final selected = states.contains(WidgetState.selected);
    return TextStyle(
      color: selected ? colors.text : colors.textSecondary,
      fontSize: 11,
      letterSpacing: -.3,
      fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
    );
  }),
);

class PaceMark extends StatelessWidget {
  const PaceMark({super.key, required this.size});

  static const asset = 'assets/passpace_launcher.png';
  final double size;

  @override
  Widget build(BuildContext context) =>
      Image.asset(asset, width: size, height: size, excludeFromSemantics: true);
}

class Brand extends StatelessWidget {
  const Brand({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    label: '패스페이스',
    child: ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const PaceMark(size: 28),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'PASS PACE',
                style: TextStyle(
                  color: PaceColors.maybeOf(context)?.text ?? ink,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -.9,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Tracks extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final center = Offset(s.width + 8, s.height * .38);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = Colors.white.withValues(alpha: .13);
    for (int i = 0; i < 5; i++) {
      final r = 50 + i * 15.0;
      c.drawCircle(center, r, p);
      if (i == 2) {
        c.drawArc(
          Rect.fromCircle(center: center, radius: r),
          math.pi * .85,
          math.pi * .25,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round
            ..color = acid,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Tracks old) => false;
}

class PaceBanner extends StatelessWidget {
  final String label, headline, detail;
  PaceBanner({
    super.key,
    required this.label,
    required this.headline,
    required this.detail,
  });
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(24),
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            PaceColors.of(context).brand,
            PaceColors.of(context).goalRingFill,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: _Tracks())),
          ),
          Padding(
            padding: EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: PaceColors.of(context).onBrand,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 10),
                Text(
                  headline,
                  style: TextStyle(
                    color: PaceColors.of(context).onBrand,
                    fontSize: 29,
                    height: 1.3,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                  ),
                ),
                if (detail.isNotEmpty) ...[
                  SizedBox(height: 10),
                  Text(
                    detail,
                    style: TextStyle(
                      color: PaceColors.of(context).onBrand,
                      height: 1.5,
                      fontSize: 13,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class Pane extends StatelessWidget {
  final Widget child;
  final double padding;

  /// 지정하지 않으면 카드 바탕색. 바탕색 카드는 밝은 화면에서 옅은 그림자, 어두운 화면에서 테두리로 구분한다.
  final Color? color;
  Pane({super.key, required this.child, this.padding = 16, this.color});
  @override
  Widget build(BuildContext context) {
    final p = pal;
    final colors = PaceColors.maybeOf(context);
    final plain = color == null;
    final radius = BorderRadius.circular(18);
    return SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: plain && colors == null
              ? [
                  BoxShadow(
                    color: p.shadow,
                    blurRadius: 16,
                    offset: Offset(0, 5),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: color ?? colors?.surface ?? p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(
              color: plain
                  ? colors?.divider ?? p.cardBorder
                  : Colors.transparent,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: EdgeInsets.all(padding), child: child),
        ),
      ),
    );
  }
}

class WidthLimit extends StatelessWidget {
  final Widget child;
  WidthLimit({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 640),
      child: child,
    ),
  );
}

class ScrollBody extends StatelessWidget {
  final List<Widget> children;
  final Future<void> Function()? refresh;
  final ScrollController? controller;
  final double topPadding;
  ScrollBody({
    super.key,
    required this.children,
    this.refresh,
    this.controller,
    this.topPadding = 12,
  });
  @override
  Widget build(BuildContext context) {
    final body = SingleChildScrollView(
      controller: controller,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(20, topPadding, 20, 28),
      physics: AlwaysScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return WidthLimit(
      child: refresh == null
          ? body
          : RefreshIndicator(onRefresh: refresh!, child: body),
    );
  }
}

class HorizontalChoices extends StatefulWidget {
  static const minimumItemWidth = 52.0;

  final int selectedIndex;
  final List<Widget> children;
  final CrossAxisAlignment crossAxisAlignment;
  HorizontalChoices({
    super.key,
    required this.selectedIndex,
    required this.children,
    this.crossAxisAlignment = CrossAxisAlignment.center,
  });
  @override
  State<HorizontalChoices> createState() => _HorizontalChoicesState();
}

class _HorizontalChoicesState extends State<HorizontalChoices> {
  final controller = ScrollController();
  double previousWidth = -1;
  bool reveal = true;
  @override
  void didUpdateWidget(HorizontalChoices old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex) reveal = true;
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = math.max(
        HorizontalChoices.minimumItemWidth,
        box.maxWidth / widget.children.length,
      );
      if (previousWidth != box.maxWidth) {
        previousWidth = box.maxWidth;
        reveal = true;
      }
      if (reveal) {
        reveal = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !controller.hasClients) return;
          final left = width * widget.selectedIndex;
          final right = left + width;
          final position = controller.position;
          final offset = left < position.pixels
              ? left
              : right > position.pixels + box.maxWidth
              ? right - box.maxWidth
              : position.pixels;
          controller.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
        });
      }
      return SingleChildScrollView(
        controller: controller,
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: widget.crossAxisAlignment,
          children: [
            for (final child in widget.children)
              SizedBox(width: width, child: child),
          ],
        ),
      );
    },
  );
}

class Heading extends StatelessWidget {
  final String text;
  Heading(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 20, bottom: 10),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          letterSpacing: -.7,
        ),
      ),
    ),
  );
}

class PageTitle extends StatelessWidget {
  final String title;
  final String? eyebrow, description;

  /// [12-02] 머리말 앞에 붙는 작은 아이콘 (AI 가 짠 계획 표시 등).
  final IconData? eyebrowIcon;

  PageTitle(
    this.title, {
    super.key,
    this.eyebrow,
    this.description,
    this.eyebrowIcon,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (eyebrow != null) ...[
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (eyebrowIcon != null) ...[
              Icon(eyebrowIcon, size: 15, color: blue),
              SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                eyebrow!,
                style: TextStyle(
                  color: blue,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: 6),
      ],
      Semantics(
        header: true,
        child: Text(
          title,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            height: 1.3,
            letterSpacing: -1.3,
          ),
        ),
      ),
      if (description != null) ...[SizedBox(height: 8), HelpText(description!)],
    ],
  );
}

class SectionRow extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onTap;
  SectionRow(this.title, {super.key, this.action, this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 16, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -.7,
            ),
          ),
        ),
        if (action != null && onTap == null)
          Text(action!, style: TextStyle(fontSize: 12, color: muted)),
        if (action != null && onTap != null)
          TextButton(
            onPressed: onTap,
            child: Text(action!, style: TextStyle(fontSize: 13)),
          ),
      ],
    ),
  );
}

class FieldGap extends SizedBox {
  FieldGap({super.key}) : super(height: 12);
}

class HelpText extends StatelessWidget {
  final String text;
  HelpText(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      color: PaceColors.maybeOf(context)?.textSecondary ?? muted,
      fontSize: 13,
      height: 1.5,
    ),
  );
}

class StatusTag extends StatelessWidget {
  final String label;
  final Color? color, background;
  StatusTag(this.label, {super.key, this.color, this.background});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: background ?? pale,
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: color ?? blue,
        fontWeight: FontWeight.w700,
        fontSize: 12,
      ),
    ),
  );
}

class ExamIcon extends StatelessWidget {
  final String name;
  final double size;
  const ExamIcon(this.name, {super.key, this.size = 42});
  @override
  Widget build(BuildContext context) {
    final sql = name.toUpperCase().contains('SQL');
    final colors = PaceColors.maybeOf(context);
    final color = colors?.text ?? (sql ? blue : const Color(0xff526780));
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors?.surfaceSecondary ?? color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(size * .29),
      ),
      child: Icon(
        sql ? Icons.storage_rounded : Icons.menu_book_rounded,
        color: color,
        size: size * .47,
      ),
    );
  }
}

class AlertText extends StatelessWidget {
  final String text;
  const AlertText(this.text, {super.key});
  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.maybeOf(context);
    final foreground = colors?.warning ?? amber;
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: colors?.warningSurface ?? pal.warm,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline_rounded, color: foreground, size: 18),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: foreground, fontSize: 13, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EmptyPanel extends StatelessWidget {
  final IconData icon;
  final String title, body;
  final String? action;
  final VoidCallback? onTap;
  const EmptyPanel(
    this.icon,
    this.title,
    this.body, {
    super.key,
    this.action,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.maybeOf(context);
    return Pane(
      padding: 24,
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: colors?.surfaceSecondary ?? pale,
              borderRadius: BorderRadius.circular(17),
            ),
            child: Icon(icon, color: colors?.text ?? blue, size: 25),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 7),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors?.textSecondary ?? muted,
              fontSize: 13,
              height: 1.6,
            ),
          ),
          if (action != null) ...[
            const SizedBox(height: 18),
            PrimaryAction(action!, onTap),
          ],
        ],
      ),
    );
  }
}

class PrimaryAction extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool busy;
  const PrimaryAction(this.label, this.onTap, {super.key, this.busy = false});
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: busy ? null : onTap,
      child: busy
          ? SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: '처리 중',
                color: PaceColors.maybeOf(context)?.actionText ?? blue,
              ),
            )
          : Text(label, textAlign: TextAlign.center),
    ),
  );
}

class StickyActions extends StatelessWidget {
  final String label;
  final VoidCallback? onTap, onBack;
  final bool busy;
  final String? error, summary;
  const StickyActions(
    this.label,
    this.onTap, {
    super.key,
    this.onBack,
    this.busy = false,
    this.error,
    this.summary,
  });
  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final available =
        (media.size.height -
                media.viewInsets.bottom -
                media.padding.vertical -
                kToolbarHeight)
            .clamp(160.0, double.infinity);
    Widget message(Widget child, double height) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height),
      child: SingleChildScrollView(primary: false, child: child),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surface,
        border: Border(top: BorderSide(color: line)),
      ),
      child: SafeArea(
        top: false,
        child: WidthLimit(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null)
                  message(
                    AlertText(error!),
                    (available * .22).clamp(48.0, 128.0),
                  ),
                if (summary != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: message(
                      HelpText(summary!),
                      (available * .15).clamp(28.0, 80.0),
                    ),
                  ),
                LayoutBuilder(
                  builder: (context, b) {
                    final back = onBack == null
                        ? null
                        : OutlinedButton(
                            onPressed: busy ? null : onBack,
                            child: const Text('이전'),
                          );
                    final primary = PrimaryAction(label, onTap, busy: busy);
                    if (back != null &&
                        (b.maxWidth < 260 || media.textScaler.scale(16) > 21)) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [back, const SizedBox(height: 8), primary],
                      );
                    }
                    return Row(
                      children: [
                        if (back != null) ...[back, const SizedBox(width: 10)],
                        Expanded(child: primary),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class StepHeader extends StatelessWidget {
  final int current;
  final List<String> labels;
  final Widget? status;
  const StepHeader({
    super.key,
    required this.current,
    required this.labels,
    this.status,
  });
  @override
  Widget build(BuildContext context) {
    final label = Text(
      '${current + 1} / ${labels.length}  ·  ${labels[current]}',
      style: TextStyle(color: blue, fontWeight: FontWeight.w700, fontSize: 13),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: List.generate(
            labels.length,
            (i) => Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: i == labels.length - 1 ? 0 : 6),
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: i <= current
                        ? PaceColors.of(context).goalRingFill
                        : line,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (status == null)
          label
        else
          Row(
            children: [
              Expanded(child: label),
              const SizedBox(width: 8),
              Flexible(child: status!),
            ],
          ),
      ],
    );
  }
}

class Entrance extends StatelessWidget {
  final Widget child;
  const Entrance({super.key, required this.child});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180),
    curve: Curves.easeOutCubic,
    builder: (_, v, child) => Opacity(
      opacity: v,
      child: Transform.translate(offset: Offset(0, 10 * (1 - v)), child: child),
    ),
    child: child,
  );
}

class LoadingPanel extends StatelessWidget {
  const LoadingPanel({super.key});
  @override
  Widget build(BuildContext context) => ScrollBody(
    children: [
      const SizedBox(height: 8),
      const LinearProgressIndicator(
        minHeight: 2,
        semanticsLabel: '학습 정보를 불러오는 중',
      ),
      const SizedBox(height: 20),
      for (final h in [130.0, 84.0, 84.0])
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Container(
            height: h,
            decoration: BoxDecoration(
              color: line.withValues(alpha: .6),
              borderRadius: BorderRadius.circular(18),
            ),
          ),
        ),
    ],
  );
}

class LoadBox<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Widget Function(T) content;
  const LoadBox({super.key, required this.load, required this.content});
  @override
  State<LoadBox<T>> createState() => _LoadBoxState<T>();
}

class _LoadBoxState<T> extends State<LoadBox<T>> {
  late Future<T> value = widget.load();
  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: value,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) {
        return const LoadingPanel();
      }
      if (snap.hasError) {
        return ScrollBody(
          children: [
            EmptyPanel(
              Icons.cloud_off_outlined,
              '불러오지 못했어요',
              friendly(snap.error!),
              action: '다시 시도',
              onTap: () {
                final next = widget.load();
                setState(() {
                  value = next;
                });
              },
            ),
          ],
        );
      }
      return widget.content(snap.data as T);
    },
  );
}

Future<DateTime?> selectDate(
  BuildContext context, {
  required DateTime first,
  required DateTime last,
  DateTime? current,
}) {
  final d = current ?? first;
  return showDatePicker(
    context: context,
    firstDate: first,
    lastDate: last,
    initialDate: d.isBefore(first)
        ? first
        : d.isAfter(last)
        ? last
        : d,
    helpText: '목표에 맞는 날짜를 선택하세요',
  );
}

class DateField extends StatelessWidget {
  final String label;
  final DateTime? value;
  final VoidCallback onTap;
  const DateField(this.label, this.value, this.onTap, {super.key});
  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(Icons.calendar_today_outlined, size: 18, color: blue),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(color: muted, fontSize: 12)),
                const SizedBox(height: 3),
                Text(
                  value == null ? '날짜 선택' : isoDay(value!),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.keyboard_arrow_down_rounded, color: muted),
        ],
      ),
    ),
  );
}

void toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));
