import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'design.dart';
import 'pace_colors.dart';
import 'plan_month_calendar.dart';

typedef _WeekRecord = ({DateTime week, Map<DateTime, int>? actual});
typedef _Point = ({DateTime day, int planned, int? actual, int? percent});

const _daySidePadding = 1.0;
const _plannedTimeStyle = TextStyle(fontSize: 10, fontWeight: FontWeight.w600);

enum _StudyState {
  complete('완료'),
  active('진행 중'),
  recorded('기록 있음'),
  scheduled('예정'),
  missed('미기록'),
  empty('일정 없음'),
  unknown('');

  const _StudyState(this.label);

  final String label;

  bool get hasProgress =>
      this == complete || this == active || this == recorded;

  static _StudyState forDay(_Point point, DateTime today) {
    if (point.planned > 0 && (point.percent ?? 0) >= 100) return complete;
    if ((point.actual ?? 0) > 0 || (point.percent ?? 0) > 0) {
      return point.planned > 0 ? active : recorded;
    }
    if (point.planned > 0 && !point.day.isBefore(today)) return scheduled;
    if (point.actual == null) return unknown;
    return point.planned > 0 ? missed : empty;
  }
}

class HomeWeekSchedule extends StatefulWidget {
  const HomeWeekSchedule({
    super.key,
    required this.api,
    required this.plan,
    required this.today,
    required this.selected,
    required this.onSelect,
    required this.onOpenSchedule,
    required this.refreshSignal,
    this.todayPercent,
    this.onRecordedWeek,
  });

  final PassApi api;
  final SavedPlan plan;
  final DateTime today, selected;
  final ValueChanged<DateTime> onSelect, onOpenSchedule;
  final Object refreshSignal;
  final int? todayPercent;
  final ValueChanged<Map<DateTime, int>?>? onRecordedWeek;

  @override
  State<HomeWeekSchedule> createState() => _HomeWeekScheduleState();
}

class _HomeWeekScheduleState extends State<HomeWeekSchedule> {
  late Future<_WeekRecord> _records = _readWeek();
  int _weekRequest = 0;
  double _direction = 1;

  static DateTime _monday(DateTime day) => plusDays(day, 1 - day.weekday);
  DateTime get _week => _monday(widget.selected);

  Future<_WeekRecord> _readWeek() async {
    final week = _week;
    final request = ++_weekRequest;
    Map<DateTime, int>? actual;
    try {
      final stats = await widget.api.studyStats(week, plusDays(week, 6));
      if (stats.start == week && stats.end == plusDays(week, 6)) {
        actual = {for (final day in stats.days) day.date: day.minutes};
      }
    } catch (_) {
      // Keep schedule dates usable when records are unavailable.
    }
    if (mounted && request == _weekRequest) widget.onRecordedWeek?.call(actual);
    return (week: week, actual: actual);
  }

  @override
  void didUpdateWidget(HomeWeekSchedule oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldWeek = _monday(oldWidget.selected);
    if (oldWeek != _week) _direction = _week.isAfter(oldWeek) ? 1 : -1;
    if (oldWeek != _week ||
        oldWidget.api != widget.api ||
        oldWidget.refreshSignal != widget.refreshSignal) {
      _records = _readWeek();
    }
    if (oldWidget.plan.id != widget.plan.id &&
        widget.selected != widget.today) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSelect(widget.today);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final week = _week;
    final colors = PaceColors.of(context);
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final start = Offset(.08 * _direction, 0);
    return Column(
      key: const PageStorageKey('home-week-schedule'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: const Text(
                  '이번 주 학습',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            TextButton(
              key: const ValueKey('home-open-schedule'),
              style: TextButton.styleFrom(foregroundColor: colors.actionText),
              onPressed: () => widget.onOpenSchedule(
                PlanMonthCalendar.dateInPlan(widget.plan, widget.selected),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('전체 일정', style: TextStyle(fontSize: 12)),
                  Icon(Icons.chevron_right_rounded, size: 17),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 1),
        Pane(
          padding: 9,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _weekHeader(week),
              const SizedBox(height: 2),
              FutureBuilder<_WeekRecord>(
                future: _records,
                builder: (context, snapshot) {
                  final data = snapshot.data;
                  final actual = data?.week == week ? data?.actual : null;
                  final points = [
                    for (var i = 0; i < 7; i++)
                      _point(plusDays(week, i), actual),
                  ];
                  final index = widget.selected.weekday - 1;
                  final point = points[index];
                  final waiting =
                      snapshot.connectionState == ConnectionState.waiting;
                  final summary = _DaySummary(
                    key: ValueKey(point.day),
                    point: point,
                    state: _StudyState.forDay(point, widget.today),
                    isToday: point.day == widget.today,
                    waiting: waiting,
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ClipRect(
                        child: AnimatedSwitcher(
                          duration: motion,
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeIn,
                          layoutBuilder: _incomingLayout,
                          transitionBuilder: (child, animation) =>
                              FadeTransition(
                                opacity: animation,
                                child: SlideTransition(
                                  position: Tween(
                                    begin: start,
                                    end: Offset.zero,
                                  ).animate(animation),
                                  child: child,
                                ),
                              ),
                          child: LayoutBuilder(
                            key: ValueKey(week),
                            builder: (context, constraints) {
                              final labelWidth =
                                  math.max(
                                    HorizontalChoices.minimumItemWidth,
                                    constraints.maxWidth / points.length,
                                  ) -
                                  2 * _daySidePadding;
                              final wrapTimes = points.any(
                                (day) =>
                                    day.day.isAfter(widget.today) &&
                                    _timeNeedsTwoLines(
                                      context,
                                      day.planned,
                                      labelWidth,
                                    ),
                              );
                              return HorizontalChoices(
                                selectedIndex: index,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final (i, day) in points.indexed)
                                    _DayCell(
                                      point: day,
                                      state: _StudyState.forDay(
                                        day,
                                        widget.today,
                                      ),
                                      isToday: day.day == widget.today,
                                      isFuture: day.day.isAfter(widget.today),
                                      selected: i == index,
                                      waiting: waiting,
                                      wrapTimes: wrapTimes,
                                      duration: motion,
                                      onTap: () => widget.onSelect(day.day),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (motion == Duration.zero)
                        summary
                      else
                        AnimatedSize(
                          alignment: Alignment.topCenter,
                          duration: motion,
                          curve: Curves.easeOutCubic,
                          child: AnimatedSwitcher(
                            duration: motion,
                            layoutBuilder: _incomingLayout,
                            child: summary,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _weekHeader(DateTime week) {
    final period = Text(
      '${shortDay(week)} ~ ${shortDay(plusDays(week, 6))}',
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
    );
    final controls = [
      if (week != _monday(widget.today))
        TextButton(
          onPressed: () => widget.onSelect(widget.today),
          child: const Text('오늘', style: TextStyle(fontSize: 12)),
        ),
      IconButton(
        tooltip: '이전 주',
        onPressed: () => widget.onSelect(plusDays(widget.selected, -7)),
        icon: const Icon(Icons.chevron_left_rounded, size: 20),
      ),
      IconButton(
        tooltip: '다음 주',
        onPressed: () => widget.onSelect(plusDays(widget.selected, 7)),
        icon: const Icon(Icons.chevron_right_rounded, size: 20),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 250;
          final largeText = MediaQuery.textScalerOf(context).scale(14) > 19;
          if (wide && !largeText) {
            return Row(
              children: [
                Expanded(child: period),
                ...controls,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              period,
              Row(mainAxisAlignment: MainAxisAlignment.end, children: controls),
            ],
          );
        },
      ),
    );
  }

  _Point _point(DateTime day, Map<DateTime, int>? actual) => (
    day: day,
    planned: widget.plan
        .assignedOn(day)
        .fold(0, (sum, item) => sum + item.minutes),
    actual: actual == null ? null : actual[day] ?? 0,
    percent: day == widget.today
        ? widget.todayPercent ?? widget.plan.assignedPercentOn(day)
        : widget.plan.assignedPercentOn(day),
  );
}

Widget _incomingLayout(Widget? current, List<Widget> previous) => Stack(
  alignment: Alignment.topCenter,
  clipBehavior: Clip.hardEdge,
  children: [
    for (final child in previous)
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: IgnorePointer(child: ExcludeSemantics(child: child)),
      ),
    ?current,
  ],
);

String _stateLabel(_StudyState state, bool waiting) =>
    state == _StudyState.unknown
    ? (waiting ? '기록 조회 중' : '기록 확인 불가')
    : state.label;

bool _timeNeedsTwoLines(BuildContext context, int minutes, double width) {
  final label = durationLabel(minutes);
  if (!label.contains(' ')) return false;
  final painter = TextPainter(
    text: TextSpan(
      text: label,
      style: DefaultTextStyle.of(context).style.merge(_plannedTimeStyle),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final needsWrap = painter.width > width;
  painter.dispose();
  return needsWrap;
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.point,
    required this.state,
    required this.isToday,
    required this.isFuture,
    required this.selected,
    required this.waiting,
    required this.wrapTimes,
    required this.duration,
    required this.onTap,
  });

  final _Point point;
  final _StudyState state;
  final bool isToday, isFuture, selected, waiting, wrapTimes;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final todayLabelColor = Theme.of(context).brightness == Brightness.dark
        ? colors.actionText
        : colors.text;
    final day = point.day;
    final showsMinutes = isFuture && point.planned > 0;
    final plannedLabel = showsMinutes ? durationLabel(point.planned) : null;
    final status = _stateLabel(state, waiting);
    final weekday = weekdays[day.weekday - 1];
    final badgeSize = MediaQuery.textScalerOf(context)
        .scale(36)
        .clamp(36.0, 44.0)
        .toDouble();
    final statusHeight = MediaQuery.textScalerOf(context).scale(15);
    final corner = BorderRadius.circular(12);
    final statusLines = plannedLabel == null
        ? <Widget>[
            if (isToday)
              Text(
                '오늘',
                style: TextStyle(
                  color: todayLabelColor,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              )
            else
              _DayMarker(state: state),
          ]
        : <Widget>[
            for (final line
                in wrapTimes ? plannedLabel.split(' ') : [plannedLabel])
              Text(
                line,
                style: _plannedTimeStyle.copyWith(color: colors.textSecondary),
              ),
          ];
    return Semantics(
      key: ValueKey('home-week-day-${isoDay(day)}'),
      button: true,
      selected: selected,
      onTap: onTap,
      label:
          '${shortDay(day)} ${weekday}요일${isToday ? ', 오늘' : ''}'
          ', $status'
          '${plannedLabel != null ? ', $plannedLabel' : ''}',
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _daySidePadding),
          child: InkWell(
            borderRadius: corner,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    weekday,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: isToday ? colors.actionText : colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 5),
                  AnimatedContainer(
                    duration: duration,
                    curve: Curves.easeOut,
                    width: badgeSize,
                    height: badgeSize,
                    decoration: BoxDecoration(
                      color: selected
                          ? colors.brand
                          : isToday
                          ? colors.surfaceSecondary
                          : Colors.transparent,
                      borderRadius: corner,
                      border: Border.all(
                        color: isToday && !selected
                            ? colors.actionText
                            : Colors.transparent,
                      ),
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.all(3),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${day.day}',
                        style: TextStyle(
                          color: selected
                              ? colors.onBrand
                              : isToday
                              ? colors.actionText
                              : colors.text,
                          fontSize: 17,
                          height: 1.1,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    height: statusHeight * (wrapTimes ? 2 : 1),
                    child: Column(
                      children: [
                        for (final line in statusLines)
                          SizedBox(
                            height: statusHeight,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: line,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DayMarker extends StatelessWidget {
  const _DayMarker({required this.state});

  final _StudyState state;

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    if (state == _StudyState.complete) {
      return Icon(Icons.check_rounded, size: 13, color: colors.goalRingFill);
    }
    if (!state.hasProgress) return const SizedBox.shrink();
    return SizedBox.square(
      dimension: 7,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: colors.goalRingFill,
        ),
      ),
    );
  }
}

class _DaySummary extends StatelessWidget {
  const _DaySummary({
    super.key,
    required this.point,
    required this.state,
    required this.isToday,
    required this.waiting,
  });

  final _Point point;
  final _StudyState state;
  final bool isToday, waiting;

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final weekday = weekdays[point.day.weekday - 1];
    final date = isToday
        ? '오늘 · ${shortDay(point.day)}'
        : '${shortDay(point.day)} · $weekday';
    final percent = point.percent ?? 0;
    final showPercent = point.planned > 0 && percent > 0;
    final stateLabel = _stateLabel(state, waiting);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? colors.canvas : colors.surfaceSecondary,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    date,
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: showPercent
                        ? Semantics(
                            label: '$stateLabel, 학습 달성률 $percent%',
                            excludeSemantics: true,
                            child: Text(
                              '$percent%',
                              key: ValueKey(
                                'home-week-percent-${isoDay(point.day)}',
                              ),
                              style: TextStyle(
                                color: colors.text,
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          )
                        : Text(
                            stateLabel,
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              color: colors.textSecondary,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _time(
                  '예정',
                  point.planned == 0 ? '없음' : durationLabel(point.planned),
                  colors,
                ),
                _time('실제', switch (point.actual) {
                  null => waiting ? '조회 중' : '확인 불가',
                  0 => '기록 없음',
                  final minutes => durationLabel(minutes),
                }, colors),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 4,
              child: showPercent
                  ? ExcludeSemantics(
                      child: LinearProgressIndicator(
                        key: ValueKey(
                          'home-week-progress-${isoDay(point.day)}',
                        ),
                        value: percent / 100,
                        color: colors.goalRingFill,
                        backgroundColor: colors.progressTrack,
                        borderRadius: BorderRadius.circular(4),
                        stopIndicatorColor: Colors.transparent,
                        trackGap: 0,
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _time(String label, String value, PaceColors colors) => Text.rich(
    TextSpan(
      text: '$label ',
      style: TextStyle(color: colors.textSecondary, fontSize: 12),
      children: [
        TextSpan(
          text: value,
          style: TextStyle(color: colors.text, fontWeight: FontWeight.w700),
        ),
      ],
    ),
  );
}
