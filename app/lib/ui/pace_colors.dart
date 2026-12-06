import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Athletic White의 역할별 색상. 라이트와 다크의 표면과 대비를 독립적으로 정의한다.
@immutable
class PaceColors extends ThemeExtension<PaceColors> {
  const PaceColors({
    required this.canvas,
    required this.surface,
    required this.surfaceSecondary,
    required this.text,
    required this.textSecondary,
    required this.brand,
    required this.onBrand,
    required this.actionText,
    required this.progressFill,
    required this.goalRingFill,
    required this.divider,
    required this.outline,
    required this.scheduleMarker,
    required this.selectedScheduleMarker,
    required this.success,
    required this.warning,
    required this.warningSurface,
    required this.error,
  });

  final Color canvas, surface, surfaceSecondary;
  final Color text, textSecondary, brand, onBrand, actionText;
  // The per-subject fallback and the timer's overtime ring keep their palette.
  final Color progressFill;
  final Color goalRingFill, divider, outline;
  final Color scheduleMarker, selectedScheduleMarker;
  final Color success, warning, warningSurface, error;

  Color get progressTrack => divider;

  static const light = PaceColors(
    canvas: Color(0xfff7f8fa),
    surface: Color(0xffffffff),
    surfaceSecondary: Color(0xfff3f5f7),
    text: Color(0xff202937),
    textSecondary: Color(0xff657183),
    brand: Color(0xffd0ef76),
    onBrand: Color(0xff202937),
    actionText: Color(0xff20334e),
    progressFill: Color(0xffa3c83e),
    goalRingFill: Color(0xffb5d952),
    divider: Color(0xffe8ebef),
    outline: Color(0xff798491),
    scheduleMarker: Color(0xff8296b0),
    selectedScheduleMarker: Color(0xff20334e),
    success: Color(0xff246653),
    warning: Color(0xff8c430a),
    warningSurface: Color(0xfffff4e5),
    error: Color(0xffa32427),
  );

  static const dark = PaceColors(
    canvas: Color(0xff101722),
    surface: Color(0xff1c2635),
    surfaceSecondary: Color(0xff30435d),
    text: Color(0xfff3f5f8),
    textSecondary: Color(0xffa5b4c6),
    brand: Color(0xffc8e881),
    onBrand: Color(0xff202937),
    actionText: Color(0xffc8e881),
    progressFill: Color(0xffc8e881),
    goalRingFill: Color(0xffc8e881),
    divider: Color(0xff2b384a),
    outline: Color(0xff8596ab),
    scheduleMarker: Color(0xff8fa6c2),
    selectedScheduleMarker: Color(0xffc8e881),
    success: Color(0xff8ad5ba),
    warning: Color(0xffffd184),
    warningSurface: Color(0xff33291d),
    error: Color(0xffffabb1),
  );

  static final homeLight = light.copyWith(
    surfaceSecondary: const Color(0xfff0f3f8),
    textSecondary: const Color(0xff526680),
  );

  static PaceColors forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static PaceColors? maybeOf(BuildContext context) =>
      Theme.of(context).extension<PaceColors>();

  static PaceColors of(BuildContext context) =>
      maybeOf(context) ?? forBrightness(Theme.of(context).brightness);

  /// 채움색을 유지하고, 트랙 및 카드에서 구분이 필요한 경우에만 윤곽을 더한다.
  Color? graphicOutline(Color fill, Color track, {double minimum = 3}) {
    if (_contrast(fill, track) >= minimum &&
        _contrast(fill, surface) >= minimum) {
      return null;
    }
    var low = 0.0;
    var high = 1.0;
    for (var step = 0; step < 10; step++) {
      final mix = (low + high) / 2;
      final candidate = Color.lerp(fill, text, mix)!;
      if (_contrast(candidate, track) >= minimum &&
          _contrast(candidate, surface) >= minimum) {
        high = mix;
      } else {
        low = mix;
      }
    }
    return Color.lerp(fill, text, high)!;
  }

  static double _contrast(Color a, Color b) {
    final first = a.computeLuminance(), second = b.computeLuminance();
    return (math.max(first, second) + .05) / (math.min(first, second) + .05);
  }

  @override
  PaceColors copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceSecondary,
    Color? text,
    Color? textSecondary,
    Color? brand,
    Color? onBrand,
    Color? actionText,
    Color? progressFill,
    Color? goalRingFill,
    Color? divider,
    Color? outline,
    Color? scheduleMarker,
    Color? selectedScheduleMarker,
    Color? success,
    Color? warning,
    Color? warningSurface,
    Color? error,
  }) => PaceColors(
    canvas: canvas ?? this.canvas,
    surface: surface ?? this.surface,
    surfaceSecondary: surfaceSecondary ?? this.surfaceSecondary,
    text: text ?? this.text,
    textSecondary: textSecondary ?? this.textSecondary,
    brand: brand ?? this.brand,
    onBrand: onBrand ?? this.onBrand,
    actionText: actionText ?? this.actionText,
    progressFill: progressFill ?? this.progressFill,
    goalRingFill: goalRingFill ?? this.goalRingFill,
    divider: divider ?? this.divider,
    outline: outline ?? this.outline,
    scheduleMarker: scheduleMarker ?? this.scheduleMarker,
    selectedScheduleMarker:
        selectedScheduleMarker ?? this.selectedScheduleMarker,
    success: success ?? this.success,
    warning: warning ?? this.warning,
    warningSurface: warningSurface ?? this.warningSurface,
    error: error ?? this.error,
  );

  @override
  PaceColors lerp(covariant PaceColors? other, double t) =>
      other == null || t < .5 ? this : other;
}
