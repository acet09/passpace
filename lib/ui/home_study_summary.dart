import 'package:flutter/material.dart';

import '../data/models.dart';
import 'pace_colors.dart';

class TodayProgressSummary extends StatelessWidget {
  const TodayProgressSummary({
    super.key,
    required this.plannedMinutes,
    this.studied,
    this.recorded,
    this.totalStudied,
    this.includesLiveTime = false,
    this.heading,
    this.credit = Duration.zero,
    this.unlinkedMinutes = 0,
    this.includesCarried = false,
  });

  final int plannedMinutes, unlinkedMinutes;

  /// 목표 달성에 인정되는 시간과 과목에 연결된 실제 학습 시간.
  final Duration? studied, recorded;
  final Duration? totalStudied;
  final Duration credit;
  final bool includesLiveTime;

  /// [12-06 동건] 진행한 시간에 같은 과목 앞 분량에서 넘어온 시간이 들어 있는가 (안내 문구만 바뀐다).
  final bool includesCarried;
  final String? heading;

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final planActual = recorded ?? studied;
    final actual = totalStudied ?? planActual;
    final goal = Duration(minutes: plannedMinutes);
    final counted = studied == null ? null : studied! + credit;
    final fraction = goal <= Duration.zero || counted == null
        ? null
        : (counted.inMilliseconds / goal.inMilliseconds).clamp(0.0, 1.0);
    final remaining = counted == null
        ? null
        : plannedMinutes - counted.inMinutes;
    final showGoalStatus =
        plannedMinutes > 0 && counted != null && counted > Duration.zero;
    final excluded = totalStudied != null && planActual != null
        ? (totalStudied! - planActual).inMinutes
        : unlinkedMinutes;
    final excludedNote = plannedMinutes <= 0 || excluded <= 0
        ? null
        : excluded == unlinkedMinutes
        ? '과목 연결 없는 기록 ${durationLabel(excluded)} · 달성률 제외'
        : '계획에 반영되지 않은 기록 ${durationLabel(excluded)} · 달성률 제외';
    final timeNotes = [
      if (credit > Duration.zero) '조기 완료한 분량 포함',
      if (includesCarried) '넘어온 시간 포함',
      if (includesLiveTime) '측정 시간 포함',
    ];
    final goalLabel = plannedMinutes > 0
        ? '목표 ${durationLabel(plannedMinutes)}'
        : '학습 목표 없음';
    final caption = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: colors.textSecondary,
    );
    final headline = TextStyle(
      color: colors.text,
      fontSize: 44,
      fontWeight: FontWeight.w800,
      height: 1.02,
      letterSpacing: -1.8,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final time = actual == null ? '—' : durationLabel(actual.inMinutes);
    final metrics = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading ?? '오늘 공부한 시간', style: caption),
        const SizedBox(height: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text.rich(
            TextSpan(
              style: headline,
              children: [
                for (final part in RegExp(r'\d+|[^\d]+').allMatches(time))
                  TextSpan(
                    text: part[0],
                    style: RegExp(r'^\d').hasMatch(part[0]!) || actual == null
                        ? null
                        : TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -.4,
                          ),
                  ),
              ],
            ),
            key: const ValueKey('today-study-time'),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          goalLabel,
          style: caption.copyWith(
            color: colors.text,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (showGoalStatus && remaining != null) ...[
          const SizedBox(height: 4),
          if (remaining > 0)
            Row(
              children: [
                Icon(
                  Icons.schedule_rounded,
                  size: 14,
                  color: colors.textSecondary,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    '목표까지 ${durationLabel(remaining)}',
                    style: caption.copyWith(fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            )
          else
            Text(
              planActual != null && planActual.inMinutes > plannedMinutes
                  ? '목표보다 ${durationLabel(planActual.inMinutes - plannedMinutes)} 더 공부'
                  : '목표 달성',
              style: caption.copyWith(
                color: colors.success,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final largeText = MediaQuery.textScalerOf(context).scale(20) > 32;
            final compact = constraints.maxWidth < 300;
            final ring = _GoalRing(
              fraction: fraction,
              caption: plannedMinutes > 0
                  ? (fraction == null ? '집계 중' : '달성')
                  : '목표 없음',
              diameter: compact ? 90 : 106,
            );
            if (constraints.maxWidth < 250 && largeText) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  metrics,
                  const SizedBox(height: 12),
                  Align(alignment: AlignmentDirectional.centerEnd, child: ring),
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: metrics),
                const SizedBox(width: 12),
                ring,
              ],
            );
          },
        ),
        if (timeNotes.isNotEmpty || excludedNote != null) ...[
          const SizedBox(height: 12),
          if (timeNotes.isNotEmpty) Text(timeNotes.join(' · '), style: caption),
          if (excludedNote != null)
            Text(
              excludedNote,
              key: const ValueKey('today-unlinked-note'),
              style: caption,
            ),
        ],
      ],
    );
  }
}

class _GoalRing extends StatelessWidget {
  const _GoalRing({
    required this.fraction,
    required this.caption,
    required this.diameter,
  });

  final double? fraction;
  final String caption;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final target = fraction ?? 0;
    return Semantics(
      label: '학습 달성률',
      value: fraction == null ? caption : '${(target * 100).floor()}%',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: diameter,
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: target),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 460),
          curve: Curves.easeOutCubic,
          builder: (context, value, _) {
            final visible = target == 0 ? 0.0 : value;
            return Stack(
              fit: StackFit.expand,
              children: [
                CircularProgressIndicator(
                  key: const ValueKey('today-study-progress'),
                  value: visible,
                  color: visible > 0 ? colors.goalRingFill : Colors.transparent,
                  backgroundColor: colors.progressTrack,
                  strokeWidth: 8.5,
                  strokeCap: StrokeCap.round,
                  trackGap: 0,
                ),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: const Alignment(0, -.04),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          fraction == null
                              ? '—'
                              : '${(visible * 100).floor()}%',
                          style: TextStyle(
                            color: fraction == null
                                ? colors.textSecondary
                                : colors.text,
                            fontSize: diameter < 100 ? 22 : 26,
                            fontWeight: FontWeight.w800,
                            height: 1.10,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          caption,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
