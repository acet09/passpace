import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/study_models.dart';
import 'pace_colors.dart';
import 'view_switch.dart';

part 'pace_insights_trend.dart';
part 'pace_insights_subjects.dart';
part 'pace_insights_activity.dart';

typedef InsightsSubject = ({Object id, String name, int minutes, Color? color});
typedef InsightsSubjectRecords = ({
  InsightsSubject subject,
  List<StudyRecord> records,
  // [12-06 병합] 서버가 날짜별로 합친 값 (공부 시간, 그날 계획한 할 일에 쓴 시간). 있으면 records 대신 쓴다.
  Map<DateTime, ({int minutes, int onPlan})>? daily,
});
typedef InsightsRangeReader = Future<StudyStats> Function(
  DateTime start,
  DateTime end,
);
typedef _Range = (DateTime, DateTime);

class PaceInsights extends StatefulWidget {
  const PaceInsights({
    super.key,
    required this.stats,
    required this.today,
    required this.readRange,
    required this.plan,
    required this.planReady,
    required this.subjects,
    required this.loading,
    required this.onHistory,
    this.presetDays = 0,
    this.failure,
    this.subjectFailure,
    this.subjectRecords,
    this.onUnlinked,
    this.details,
  });

  final StudyStats? stats;
  final DateTime today;
  final InsightsRangeReader readRange;
  final SavedPlan? plan;
  final bool planReady, loading;
  final int presetDays;
  final List<InsightsSubject>? subjects;
  final List<InsightsSubjectRecords>? subjectRecords;
  final Widget? failure, subjectFailure, details;
  final VoidCallback onHistory;
  final VoidCallback? onUnlinked;

  @override
  State<PaceInsights> createState() => _PaceInsightsState();
}

class _PaceInsightsState extends State<PaceInsights> {
  final _ranges = <_Range, Future<StudyStats>>{};
  StudyStats? _latest;
  int _previousTotal = 0;
  bool _compare = false;
  bool _animateCharts = true;
  DateTime? _trendSelection;
  DateTime? _activitySelection;

  @override
  void initState() {
    super.initState();
    _latest = widget.stats;
  }

  @override
  void didUpdateWidget(covariant PaceInsights oldWidget) {
    super.didUpdateWidget(oldWidget);
    final stats = widget.stats;
    if (stats != null && !identical(stats, _latest)) {
      final previous = _latest;
      _previousTotal = previous?.totalMinutes ?? 0;
      _animateCharts =
          previous == null ||
          previous.start != stats.start ||
          previous.end != stats.end ||
          stats.days.indexed.any(
            (day) => previous.days[day.$1].minutes != day.$2.minutes,
          );
      if (previous?.start != stats.start || previous?.end != stats.end) {
        _trendSelection = null;
      }
      _latest = stats;
      _ranges.clear();
    }
  }

  Future<StudyStats> _read(DateTime start, DateTime end) {
    return _ranges.putIfAbsent((start, end), () async {
      final stats = await widget.readRange(start, end);
      if (stats.start != start || stats.end != end) {
        throw const FormatException('Unexpected study range');
      }
      return stats;
    });
  }

  void _retry(DateTime start, DateTime end) {
    setState(() => _ranges.remove((start, end)));
  }

  Map<DateTime, List<StudyTask>> _planned() {
    if (!widget.planReady || widget.plan == null) return const {};
    return {
      for (final tasks in widget.plan!.byDay.values)
        if (tasks.isNotEmpty)
          tasks.first.date: tasks.where((task) => task.minutes > 0).toList(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final stats = widget.stats;
    if (widget.loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: CircularProgressIndicator(semanticsLabel: '개인 통계 불러오는 중'),
        ),
      );
    }
    if (widget.failure case final failure?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          failure,
          if (widget.subjects?.isNotEmpty == true) ...[
            const SizedBox(height: 24),
            _InsightsSubjects(total: -1, subjects: widget.subjects),
          ],
        ],
      );
    }
    if (stats == null) return const SizedBox.shrink();
    final hasRecords = stats.totalMinutes > 0;
    final planned = _planned();
    final previousEnd = plusDays(stats.start, -1);
    final previousStart = plusDays(stats.start, -stats.days.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _InsightsSummary(
          stats: stats,
          today: widget.today,
          previousTotal: _previousTotal,
          presetDays: widget.presetDays,
          comparison: previousStart.year < 1000
              ? null
              : _read(previousStart, previousEnd),
        ),
        const SizedBox(height: 26),
        if (hasRecords ||
            planned.entries.any(
              (entry) =>
                  entry.value.isNotEmpty &&
                  !entry.key.isBefore(stats.start) &&
                  !entry.key.isAfter(stats.end),
            ))
          _InsightsTrend(
            stats: stats,
            today: widget.today,
            planned: planned,
            planReady: widget.planReady,
            subjectRecords: widget.subjectRecords,
            subjectRecordsFailed: widget.subjectFailure != null,
            initialComparison: _compare,
            onMode: (value) => _compare = value,
            initialDate: _trendSelection,
            onDate: (date) => _trendSelection = date,
            animateEntry: _animateCharts,
          )
        else
          _InsightsEmpty(onHistory: widget.onHistory),
        if (hasRecords) ...[
          const SizedBox(height: 28),
          _InsightsSubjects(
            total: stats.totalMinutes,
            subjects: widget.subjects,
            failure: widget.subjectFailure,
            animateEntry: _animateCharts,
          ),
        ],
        const SizedBox(height: 28),
        _InsightsActivity(
          stats: stats,
          today: widget.today,
          read: _read,
          retry: _retry,
          initialSelection: _activitySelection ?? widget.today,
          onSelection: (date) => _activitySelection = date,
        ),
        if (widget.details != null) ...[
          const SizedBox(height: 20),
          Divider(color: colors.divider, height: 1),
          ExpansionTile(
            key: const ValueKey('insights-details'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 12),
            title: const Text('일별 공부시간 자세히 보기'),
            children: [
              widget.details!,
              if (widget.onUnlinked case final open?)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: open,
                    icon: const Icon(Icons.link_outlined, size: 17),
                    label: const Text('미연결 기록 확인'),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

PaceColors _tones(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? PaceColors.dark
    : PaceColors.homeLight;

Duration _motion(BuildContext context, int milliseconds) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : Duration(milliseconds: milliseconds);

String _dated(DateTime date) =>
    '${shortDay(date)} ${weekdays[date.weekday - 1]}요일';

TextStyle _heading(PaceColors colors) =>
    TextStyle(color: colors.text, fontWeight: FontWeight.w800, fontSize: 19);

TextStyle _caption(PaceColors colors) => TextStyle(
  color: colors.textSecondary,
  fontSize: 12,
  fontWeight: FontWeight.w600,
);

class _InsightSurface extends StatelessWidget {
  const _InsightSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    color: _tones(context).surface,
    borderRadius: BorderRadius.circular(18),
    child: Padding(padding: const EdgeInsets.all(15), child: child),
  );
}

class _InsightTime extends StatelessWidget {
  const _InsightTime(
    this.minutes, {
    this.size = 27,
    this.textKey,
    this.center = false,
  });

  final int minutes;
  final double size;
  final Key? textKey;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final label = durationLabel(minutes);
    final style = TextStyle(
      color: _tones(context).text,
      fontWeight: FontWeight.w800,
      fontSize: size,
      height: 1.15,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Text.rich(
      key: textKey,
      textAlign: center ? TextAlign.center : TextAlign.start,
      TextSpan(
        style: style,
        children: [
          for (final part in RegExp(r'\d+|[^\d]+').allMatches(label))
            TextSpan(
              text: part[0],
              style: int.tryParse(part[0]!) == null
                  ? style.copyWith(
                      fontSize: size * .57,
                      fontWeight: FontWeight.w700,
                    )
                  : null,
            ),
        ],
      ),
    );
  }
}

class _InsightsSummary extends StatelessWidget {
  const _InsightsSummary({
    required this.stats,
    required this.today,
    required this.previousTotal,
    required this.comparison,
    required this.presetDays,
  });

  final StudyStats stats;
  final DateTime today;
  final int previousTotal;
  final int presetDays;
  final Future<StudyStats>? comparison;

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final elapsed = stats.days.where((day) => !day.date.isAfter(today));
    final studyDays = elapsed.where((day) => day.minutes > 0);
    final peak = elapsed.fold(0, (value, day) => math.max(value, day.minutes));
    final average = elapsed.isEmpty
        ? null
        : (stats.totalMinutes / elapsed.length).round();
    final includeYears =
        stats.start.year != stats.end.year || stats.end.year != today.year;
    String dateLabel(DateTime date) =>
        includeYears ? '${date.year}년 ${shortDay(date)}' : shortDay(date);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('총 공부 시간', style: _caption(colors).copyWith(fontSize: 14)),
        const SizedBox(height: 4),
        TweenAnimationBuilder<int>(
          tween: IntTween(begin: previousTotal, end: stats.totalMinutes),
          duration: _motion(context, 330),
          curve: Curves.easeOutCubic,
          builder: (_, value, _) => _InsightTime(
            value,
            size: 42,
            textKey: const ValueKey('study-total'),
          ),
        ),
        const SizedBox(height: 7),
        _PeriodComparison(
          stats: stats,
          previous: comparison,
          presetDays: presetDays,
        ),
        const SizedBox(height: 6),
        Text(
          stats.start == stats.end
              ? dateLabel(stats.start)
              : '${dateLabel(stats.start)} ~ ${dateLabel(stats.end)}',
          style: _caption(colors),
        ),
        if (stats.completionRate case final rate?) ...[
          const SizedBox(height: 6),
          Text(
            '계획 완료율 ${rate % 1 == 0 ? rate.toInt() : rate}%',
            key: const ValueKey('study-completion-rate'),
            semanticsLabel:
                '계획 완료율 ${rate % 1 == 0 ? rate.toInt() : rate}%, 조회 기간에 배정된 할 일 기준',
            style: _caption(colors),
          ),
        ],
        const SizedBox(height: 13),
        Divider(height: 1, color: colors.divider),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value) in [
              ('일평균', average == null ? '—' : durationLabel(average)),
              ('학습한 날', '${studyDays.length}일'),
              ('하루 최대', studyDays.isEmpty ? '—' : durationLabel(peak)),
            ])
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 7),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label, style: _caption(colors)),
                      const SizedBox(height: 4),
                      Text(
                        value,
                        style: TextStyle(
                          color: colors.text,
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _PeriodComparison extends StatelessWidget {
  const _PeriodComparison({
    required this.stats,
    required this.previous,
    required this.presetDays,
  });

  final StudyStats stats;
  final Future<StudyStats>? previous;
  final int presetDays;

  String _period(StudyStats previous) {
    if (presetDays == 7 && stats.days.length == 7) return '이전 7일 대비';
    if (presetDays == 30 && stats.days.length == 30) return '이전 30일 대비';
    final includeYear = previous.start.year != stats.end.year;
    String day(DateTime date) =>
        includeYear ? '${date.year}년 ${shortDay(date)}' : shortDay(date);
    final range = previous.start == previous.end
        ? day(previous.start)
        : '${day(previous.start)} ~ ${day(previous.end)}';
    return '$range 대비';
  }

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    return FutureBuilder<StudyStats>(
      future: previous,
      builder: (context, snapshot) {
        final prior = snapshot.connectionState == ConnectionState.done
            ? snapshot.data
            : null;
        final String? note;
        if (previous == null || snapshot.hasError) {
          note = '이전 기간을 확인할 수 없어요';
        } else if (prior == null) {
          note = '이전 기간 확인 중';
        } else if (prior.totalMinutes == 0) {
          note = '이전 기간 학습기록 없음';
        } else if (prior.totalMinutes == stats.totalMinutes) {
          note = '이전 기간과 같아요';
        } else {
          note = null;
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 30),
          child: AnimatedSwitcher(
            duration: _motion(context, 180),
            layoutBuilder: (current, outgoing) => Stack(
              alignment: AlignmentDirectional.centerStart,
              children: [
                for (final child in outgoing) ExcludeSemantics(child: child),
                ?current,
              ],
            ),
            child: note != null
                ? Text(note, key: ValueKey(note), style: _caption(colors))
                : _badge(context, prior!),
          ),
        );
      },
    );
  }

  Widget _badge(BuildContext context, StudyStats prior) {
    final colors = _tones(context);
    final delta = stats.totalMinutes - prior.totalMinutes;
    final increased = delta > 0;
    final percent = (delta.abs() * 100 / prior.totalMinutes).round();
    final amount = percent == 0 ? '1% 미만' : '${increased ? '+' : '−'}$percent%';
    final period = _period(prior);
    final ink = increased ? colors.onBrand : colors.text;
    return Wrap(
      key: ValueKey((delta, percent, prior.start, prior.end, period)),
      crossAxisAlignment: WrapCrossAlignment.center,
      runAlignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Semantics(
          label:
              '${percent == 0 ? '1% 미만' : '$percent%'} ${increased ? '증가' : '감소'}',
          child: ExcludeSemantics(
            child: DecoratedBox(
              key: const ValueKey('insights-comparison-badge'),
              decoration: BoxDecoration(
                color: increased ? colors.brand : colors.surfaceSecondary,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      increased ? Icons.trending_up : Icons.trending_down,
                      size: 16,
                      color: ink,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      amount,
                      style: TextStyle(
                        color: ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Text(period, style: _caption(colors)),
      ],
    );
  }
}

class _InsightsEmpty extends StatelessWidget {
  const _InsightsEmpty({required this.onHistory});

  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    return _InsightSurface(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Column(
          children: [
            Icon(
              Icons.history_edu_outlined,
              color: colors.textSecondary,
              size: 29,
            ),
            const SizedBox(height: 9),
            Text(
              '이 기간에 기록한 공부시간이 없어요',
              textAlign: TextAlign.center,
              style: _heading(colors).copyWith(fontSize: 16),
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: onHistory,
              style: TextButton.styleFrom(foregroundColor: colors.actionText),
              child: const Text('학습기록 열기'),
            ),
          ],
        ),
      ),
    );
  }
}
