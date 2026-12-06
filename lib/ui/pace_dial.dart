import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/study_timer.dart';
import 'focus_fluid.dart';
import 'pace_colors.dart';

/// Draws the timer using confirmed progress supplied by the measurement screen.
class PaceDial extends StatefulWidget {
  const PaceDial({
    super.key,
    required this.diameter,
    required this.selection,
    required this.phase,
    required this.elapsed,
    required this.label,
    required this.accent,
    required this.fraction,
    required this.active,
    this.actualRatio,
    this.allocation,
  });

  final double diameter;
  final Object selection;
  final StudyTimerPhase phase;
  final Duration elapsed;
  final String label;
  final Color accent;
  final double? fraction;
  final double? actualRatio;
  final bool active;
  final String? allocation;

  @override
  State<PaceDial> createState() => _PaceDialState();
}

class _PaceDialState extends State<PaceDial>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const ringInset = 13.0;
  static const strokeWidth = 9.0;
  static const pulseImpact = 180.0;
  static const pulseSettle = 900.0;
  static const pulseDuration = 1200;
  double get pulseTime => pulse.value * pulseDuration;
  late final pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: pulseDuration),
  );
  late final level = AnimationController(
    vsync: this,
    value: widget.fraction ?? 0,
  );
  late final wave = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 60),
  );
  late final ringMotion = Listenable.merge([level, pulse]);
  FocusFluidColors? cachedPalette;
  (Color, Color, Color, bool, double)? paletteInput;
  FocusFluidPainter? fluidPainter;
  (Color, PaceColors)? ringInput;
  Color? cachedRing;
  bool reduced = false;
  bool tickerEnabled = true;
  Duration tintDuration = const Duration(milliseconds: 400);

  bool get motionAllowed =>
      !reduced && tickerEnabled && widget.active && foreground;

  void syncWave() {
    final target = widget.fraction ?? 0;
    if (motionAllowed &&
        widget.phase == StudyTimerPhase.running &&
        target > 0 &&
        target < 1) {
      if (!wave.isAnimating) wave.repeat();
    } else if (wave.isAnimating) {
      wave.stop();
    }
  }

  void finishMotionIfHidden() {
    if (motionAllowed) return;
    final target = widget.fraction ?? 0;
    if (level.value != target || level.isAnimating) level.value = target;
    if (pulse.isAnimating) pulse.reset();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    reduced = MediaQuery.disableAnimationsOf(context);
    tickerEnabled = TickerMode.valuesOf(context).enabled;
    finishMotionIfHidden();
    syncWave();
  }

  bool celebrated = false;
  bool foreground = true;
  bool skipNextProgress = false;

  // On Android a heads-up notification can take focus while the dial is visible.
  bool _isVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    foreground = _isVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _isVisible(state);
    if (visible != foreground) skipNextProgress = true;
    foreground = visible;
    finishMotionIfHidden();
    syncWave();
  }

  @override
  void didUpdateWidget(covariant PaceDial oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameSelection = widget.selection == oldWidget.selection;
    final previous = oldWidget.fraction;
    final current = widget.fraction;
    final previousRatio = oldWidget.actualRatio ?? previous;
    final actualRatio = widget.actualRatio ?? current;
    if (!sameSelection || oldWidget.accent != widget.accent) {
      tintDuration = const Duration(milliseconds: 420);
    } else if (oldWidget.phase != widget.phase) {
      tintDuration = Duration(
        milliseconds: widget.phase == StudyTimerPhase.running
            ? oldWidget.phase == StudyTimerPhase.paused
                  ? 260
                  : 360
            : 240,
      );
    }
    if (current != previous) {
      if (!motionAllowed || current == null) {
        level.value = current ?? 0;
      } else {
        level.animateTo(
          current,
          duration: Duration(milliseconds: current == 1 ? 180 : 200),
          curve: Curves.easeOutCubic,
        );
      }
    }
    finishMotionIfHidden();
    syncWave();
    if (!sameSelection || widget.elapsed < oldWidget.elapsed) {
      celebrated = false;
      pulse.reset();
    }
    if (!widget.active || !oldWidget.active) {
      skipNextProgress = true;
      if (!widget.active) pulse.reset();
    }
    if (widget.elapsed != oldWidget.elapsed || current != previous) {
      if (!skipNextProgress &&
          !celebrated &&
          sameSelection &&
          previousRatio != null &&
          previousRatio < 1 &&
          actualRatio != null &&
          actualRatio >= 1 &&
          current == 1 &&
          oldWidget.allocation == widget.allocation &&
          widget.elapsed > oldWidget.elapsed &&
          widget.phase == StudyTimerPhase.running &&
          oldWidget.phase == StudyTimerPhase.running &&
          widget.active &&
          foreground) {
        celebrated = true;
        if (motionAllowed) pulse.forward(from: 0);
      }
      skipNextProgress = !widget.active;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pulse.dispose();
    level.dispose();
    wave.dispose();
    super.dispose();
  }

  FocusFluidPainter paintFluid(FocusFluidColors palette) {
    final painter = fluidPainter;
    if (painter != null && painter.palette == palette) return painter;
    return fluidPainter = FocusFluidPainter(
      palette: palette,
      level: level,
      phase: wave,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors =
        PaceColors.maybeOf(context) ??
        (Theme.of(context).brightness == Brightness.dark
            ? PaceColors.dark
            : PaceColors.homeLight);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) || !widget.active;
    final running = widget.phase == StudyTimerPhase.running;
    final achieved = widget.fraction == 1;
    final actualRatio = widget.actualRatio ?? 0;
    final overtime = (actualRatio - 1).clamp(0.0, 1.0);
    final spacious = MediaQuery.textScalerOf(context).scale(14) <= 18;
    final phaseLabel = switch (widget.phase) {
      StudyTimerPhase.idle => '측정 준비',
      StudyTimerPhase.running => '집중하는 중',
      StudyTimerPhase.paused => '일시정지',
      StudyTimerPhase.saving => '저장 중',
      StudyTimerPhase.uncertain => '확인 필요',
      StudyTimerPhase.saved => '저장 완료',
    };
    final energy = switch (widget.phase) {
      StudyTimerPhase.running => 1.0,
      StudyTimerPhase.paused => .22,
      _ => .45,
    };
    final duration = reduceMotion ? Duration.zero : tintDuration;
    final paletteCaption = dark ? colors.textSecondary : colors.actionText;
    final captionInk = dark
        ? Color.lerp(paletteCaption, colors.text, .48)!
        : paletteCaption;
    final paletteKey = (
      widget.accent,
      colors.surface,
      paletteCaption,
      dark,
      energy,
    );
    if (paletteInput != paletteKey) {
      paletteInput = paletteKey;
      cachedPalette = focusFluidColors(
        accent: widget.accent,
        surface: colors.surface,
        caption: paletteCaption,
        dark: dark,
        energy: energy,
      );
    }
    final palette = cachedPalette!;
    final ringKey = (widget.accent, colors);
    if (ringInput != ringKey) {
      ringInput = ringKey;
      cachedRing = dialInk(widget.accent, colors, colors.progressTrack);
    }
    final ring = cachedRing!;
    final pulseInk = Color.lerp(ring, colors.text, dark ? .16 : .18)!;
    final rimLight = Color.lerp(
      ring,
      dark ? colors.text : colors.surface,
      .42,
    )!;
    final fluidLight = dark
        ? _readableDarkTint(rimLight, colors.surface, captionInk)
        : Color.lerp(ring, colors.surface, .48)!;
    final statusStyle = TextStyle(
      color: colors.text,
      fontWeight: FontWeight.w700,
      fontSize: 12,
    );
    final measurement = Text(
      '이번 측정',
      textAlign: TextAlign.center,
      style: TextStyle(color: captionInk, fontSize: 12),
    );
    final target = widget.allocation == null
        ? null
        : Text(
            widget.allocation!,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: captionInk,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          );
    final phaseStatus = AnimatedSwitcher(
      duration: reduceMotion
          ? Duration.zero
          : Duration(milliseconds: running ? 320 : 240),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.center,
        children: [
          for (final old in previous)
            Positioned.fill(child: ExcludeSemantics(child: old)),
          ?current,
        ],
      ),
      child: Row(
        key: ValueKey(phaseLabel),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!achieved) ...[
            TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: ring),
              duration: duration,
              builder: (context, color, _) =>
                  Icon(Icons.circle, size: 7, color: color),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              phaseLabel,
              textAlign: TextAlign.center,
              style: statusStyle,
            ),
          ),
        ],
      ),
    );
    final status = AnimatedBuilder(
      animation: pulse,
      child: phaseStatus,
      builder: (context, child) {
        final time = running && pulse.isAnimating ? pulseTime : 0.0;
        const goalEnters = pulseImpact + 40;
        const phaseReturns = pulseSettle + 70;
        final phaseOpacity = Curves.easeInOut.transform(
          math
              .max((goalEnters - time) / 40, (time - phaseReturns) / 100)
              .clamp(0.0, 1.0),
        );
        final goalOpacity = Curves.easeInOut.transform(
          math
              .min((time - goalEnters) / 75, (phaseReturns - time) / 70)
              .clamp(0.0, 1.0),
        );
        return Stack(
          alignment: Alignment.center,
          children: [
            Opacity(opacity: phaseOpacity, child: child),
            if (goalOpacity > 0)
              Positioned.fill(
                child: Align(
                  alignment: Alignment.center,
                  child: Opacity(
                    opacity: goalOpacity,
                    child: Text(
                      '목표 달성',
                      textAlign: TextAlign.center,
                      style: statusStyle,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
    return Column(
      children: [
        if (!spacious) status,
        Center(
          child: RepaintBoundary(
            child: SizedBox.square(
              dimension: widget.diameter,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.all(26),
                      child: RepaintBoundary(
                        child: TweenAnimationBuilder<FocusFluidColors>(
                          key: ValueKey(dark),
                          tween: FocusFluidTween(end: palette),
                          duration: duration,
                          curve: Curves.easeOutCubic,
                          builder: (context, tint, _) => ClipOval(
                            child: DecoratedBox(
                              key: const ValueKey('pace-dial-face'),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [tint.faceTop, tint.faceBottom],
                                ),
                              ),
                              child: CustomPaint(
                                key: const ValueKey('focus-fluid-surface'),
                                painter: paintFluid(tint),
                                isComplex: true,
                                willChange:
                                    motionAllowed &&
                                    running &&
                                    (widget.fraction ?? 0) > 0 &&
                                    !achieved,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!reduceMotion)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(26),
                        child: IgnorePointer(
                          child: AnimatedBuilder(
                            animation: pulse,
                            builder: (context, _) {
                              final time = pulseTime;
                              if (!pulse.isAnimating || time >= 760) {
                                return const SizedBox.shrink();
                              }
                              return ClipOval(
                                child: CustomPaint(
                                  key: const ValueKey('pace-dial-fluid-pulse'),
                                  painter: _FluidPulse(time, fluidLight, dark),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.all(ringInset),
                      child: TweenAnimationBuilder<Color?>(
                        tween: ColorTween(end: ring),
                        duration: duration,
                        builder: (context, color, _) => AnimatedBuilder(
                          animation: ringMotion,
                          builder: (context, _) {
                            final emphasis = _pulseEnvelope(
                              pulseTime,
                              0,
                              170,
                              690,
                            );
                            return Semantics(
                              excludeSemantics: widget.fraction == null,
                              label: widget.fraction == null
                                  ? '배정 진척도 없음'
                                  : null,
                              child: CircularProgressIndicator(
                                key: const ValueKey('study-timer-progress'),
                                value: level.value,
                                padding: EdgeInsets.zero,
                                strokeAlign:
                                    CircularProgressIndicator.strokeAlignInside,
                                trackGap: 0,
                                strokeWidth: strokeWidth * (1 + .3 * emphasis),
                                strokeCap: StrokeCap.round,
                                color: Color.lerp(color, pulseInk, emphasis),
                                backgroundColor: colors.progressTrack,
                                semanticsLabel: overtime > 0
                                    ? '선택 과목 배정 시간 대비 누적 시간, 목표 초과 ${(actualRatio * 100).toStringAsFixed(1)}%'
                                    : '선택 과목 배정 시간 대비 누적 시간',
                                semanticsValue:
                                    '${((widget.fraction ?? 0) * 100).floor()}%',
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  if (overtime > 0)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: pulse,
                          builder: (context, child) {
                            if (!pulse.isAnimating) return child!;
                            if (pulseTime <= pulseSettle) {
                              return const SizedBox.shrink();
                            }
                            return Opacity(
                              opacity:
                                  ((pulseTime - pulseSettle) /
                                          (pulseDuration - pulseSettle))
                                      .clamp(0.0, 1.0),
                              child: child,
                            );
                          },
                          child: TweenAnimationBuilder<double>(
                            key: const ValueKey('pace-dial-overtime-ring'),
                            tween: Tween(end: overtime),
                            duration: motionAllowed
                                ? const Duration(milliseconds: 200)
                                : Duration.zero,
                            curve: Curves.easeOutCubic,
                            builder: (context, fraction, _) => CustomPaint(
                              painter: _OvertimeRing(
                                fraction,
                                colors.progressFill,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (!reduceMotion)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: AnimatedBuilder(
                          animation: pulse,
                          builder: (context, _) {
                            final time = pulseTime;
                            if (!pulse.isAnimating ||
                                time < pulseImpact ||
                                time >= pulseSettle) {
                              return const SizedBox.shrink();
                            }
                            return CustomPaint(
                              key: const ValueKey('pace-dial-goal-wave'),
                              painter: _GoalPulse(
                                time,
                                dark
                                    ? Color.lerp(ring, colors.text, .48)!
                                    : pulseInk,
                                dark
                                    ? Color.lerp(ring, colors.text, .24)!
                                    : ring,
                                rimLight,
                                dark,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.diameter * .123,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (spacious) ...[status, const SizedBox(height: 11)],
                        Semantics(
                          label:
                              '측정한 시간 ${widget.elapsed.inHours}시간 '
                              '${widget.elapsed.inMinutes % 60}분 ${widget.elapsed.inSeconds % 60}초',
                          excludeSemantics: true,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              widget.label,
                              key: const ValueKey('study-timer-clock'),
                              maxLines: 1,
                              style: TextStyle(
                                color: colors.text,
                                fontSize: widget.diameter * .19,
                                height: 1.02,
                                letterSpacing: -1.7,
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (spacious) ...[
                          const SizedBox(height: 9),
                          measurement,
                          if (target != null) ...[
                            const SizedBox(height: 4),
                            target,
                          ],
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (!spacious) ...[measurement, ?target],
      ],
    );
  }
}

double _pulseEnvelope(double time, double start, double peak, double end) {
  if (time <= start || time >= end) return 0;
  if (time < peak) {
    return Curves.easeOutQuad.transform((time - start) / (peak - start));
  }
  return 1 - Curves.easeOutQuad.transform((time - peak) / (end - peak));
}

Color _readableDarkTint(Color tint, Color surface, Color caption) {
  final maxLuminance = (caption.computeLuminance() + .05) / 4.5 - .05;
  if (tint.computeLuminance() <= maxLuminance) return tint;
  var low = 0.0;
  var high = 1.0;
  for (var step = 0; step < 10; step++) {
    final mix = (low + high) / 2;
    if (Color.lerp(surface, tint, mix)!.computeLuminance() <= maxLuminance) {
      low = mix;
    } else {
      high = mix;
    }
  }
  return Color.lerp(surface, tint, low)!;
}

class _OvertimeRing extends CustomPainter {
  const _OvertimeRing(this.fraction, this.color);

  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const width = 2.5;
    const gap = 4.5;
    final center = size.center(Offset.zero);
    final radius =
        size.shortestSide / 2 - _PaceDialState.ringInset + gap + width / 2;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = width;
    if (fraction >= 1) {
      canvas.drawCircle(center, radius, paint);
    } else if (fraction > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        fraction * 2 * math.pi,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_OvertimeRing oldDelegate) =>
      fraction != oldDelegate.fraction || color != oldDelegate.color;
}

class _FluidPulse extends CustomPainter {
  const _FluidPulse(this.time, this.color, this.dark);

  final double time;
  final Color color;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final discRadius = size.shortestSide / 2;
    final expansion = Curves.easeOutCubic.transform(
      (time / 580).clamp(0.0, 1.0),
    );
    final radius = discRadius * (.2 + expansion * .75);
    final alpha = _pulseEnvelope(time, 0, 215, 760) * (dark ? .28 : .22);
    final paint = Paint()..style = PaintingStyle.stroke;
    for (final (width, opacity) in [(1.0, .22), (.66, .32), (.32, .42)]) {
      paint
        ..strokeWidth = discRadius * .32 * width
        ..color = color.withValues(alpha: alpha * opacity);
      canvas.drawCircle(center, radius, paint);
    }
  }

  @override
  bool shouldRepaint(_FluidPulse oldDelegate) =>
      time != oldDelegate.time ||
      color != oldDelegate.color ||
      dark != oldDelegate.dark;
}

class _GoalPulse extends CustomPainter {
  const _GoalPulse(
    this.time,
    this.leading,
    this.trailing,
    this.highlight,
    this.dark,
  );

  final double time;
  final Color leading, trailing, highlight;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final ringEdge = size.shortestSide / 2 - _PaceDialState.ringInset;
    final initialRadius = ringEdge - (dark ? 7.3 : 3.5);
    // Dark waves start inside the thicker rim so the longer sweep still
    // stays in the same 8 dp gutter at maximum dial size.
    final reach = math.min((ringEdge - 3.5) * .17, 22.0) * (dark ? 1.2 : 1);
    const impact = _PaceDialState.pulseImpact;
    final paint = Paint()..style = PaintingStyle.stroke;
    for (final (start, end, width, opacity, distance, color) in [
      (
        impact,
        dark ? 795.0 : 715.0,
        dark ? 5.2 : 5.0,
        dark ? .89 : .93,
        1.0,
        leading,
      ),
      (
        impact + 115,
        dark ? 885.0 : 865.0,
        dark ? 2.8 : 3.1,
        dark ? .54 : .65,
        .95,
        trailing,
      ),
    ]) {
      if (time < start || time >= end) continue;
      final travel = (dark ? Curves.easeOutQuart : Curves.easeOutCubic)
          .transform((time - start) / (end - start));
      final peak = start + 70;
      final strength = dark && time > peak
          ? 1 - Curves.easeInOutCubic.transform((time - peak) / (end - peak))
          : _pulseEnvelope(time, start, peak, end);
      paint
        ..strokeWidth = width * (1 - (dark ? .46 : .36) * travel)
        ..color = color.withValues(alpha: opacity * strength);
      canvas.drawCircle(
        center,
        initialRadius + reach * travel * distance,
        paint,
      );
    }
    final sheen = _pulseEnvelope(time, impact, 300, 560);
    if (sheen > 0) {
      final sweep = ((time - impact) / 380).clamp(0.0, 1.0);
      final arc = Rect.fromCircle(center: center, radius: ringEdge - 2);
      final angle = -math.pi / 2 + (sweep - .18) * 2 * math.pi;
      final span = math.pi * (.42 + .15 * sheen);
      paint
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..color = highlight.withValues(alpha: .46 * sheen);
      canvas.drawArc(arc, angle, span, false, paint);
      paint
        ..strokeWidth = 1.4
        ..color = highlight.withValues(alpha: .68 * sheen);
      canvas.drawArc(arc, angle + span * .32, span * .42, false, paint);
    }
  }

  @override
  bool shouldRepaint(_GoalPulse oldDelegate) =>
      time != oldDelegate.time ||
      leading != oldDelegate.leading ||
      trailing != oldDelegate.trailing ||
      highlight != oldDelegate.highlight ||
      dark != oldDelegate.dark;
}

/// Uses the original hue when readable, with a display-only contrast fallback.
Color dialInk(Color color, PaceColors colors, Color surface) =>
    colors.graphicOutline(color, surface) ?? color;
