import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/models.dart';
import 'pace_colors.dart';

class PlanMonthCalendar extends StatefulWidget {
  const PlanMonthCalendar({
    super.key,
    required this.plan,
    required this.selected,
    required this.today,
    required this.onSelect,
    this.examDate,
    this.examLabel,
    this.showMonthSummary = true,
    this.showDates = true,
  });

  final SavedPlan plan;
  final DateTime selected, today;
  final ValueChanged<DateTime> onSelect;
  final DateTime? examDate;
  final String? examLabel;
  final bool showMonthSummary, showDates;

  static DateTime dateInPlan(SavedPlan plan, DateTime date) =>
      date.isBefore(plan.start)
      ? plan.start
      : date.isAfter(plan.end)
      ? plan.end
      : date;

  @override
  State<PlanMonthCalendar> createState() => _PlanMonthCalendarState();
}

class _PlanMonthCalendarState extends State<PlanMonthCalendar> {
  final horizontal = ScrollController();
  bool reveal = true;
  double previousWidth = -1;
  double previousCellWidth = -1;
  double direction = 1;

  @override
  void didUpdateWidget(PlanMonthCalendar old) {
    super.didUpdateWidget(old);
    final previous = PlanMonthCalendar.dateInPlan(old.plan, old.selected);
    final current = PlanMonthCalendar.dateInPlan(widget.plan, widget.selected);
    if (previous.year != current.year || previous.month != current.month) {
      direction = current.isAfter(previous) ? 1 : -1;
    }
    if (old.selected != widget.selected || old.plan != widget.plan) {
      reveal = true;
    }
  }

  @override
  void dispose() {
    horizontal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final colors = PaceColors.of(context);
    final selected = PlanMonthCalendar.dateInPlan(plan, widget.selected);
    final first = DateTime(selected.year, selected.month);
    final days = DateTime(first.year, first.month + 1, 0).day;
    final leading = first.weekday - 1;
    final cells = ((leading + days + 6) ~/ 7) * 7;
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    void move(int delta) {
      final month = DateTime(first.year, first.month + delta);
      final last = DateTime(month.year, month.month + 1, 0).day;
      widget.onSelect(
        PlanMonthCalendar.dateInPlan(
          plan,
          DateTime(month.year, month.month, math.min(selected.day, last)),
        ),
      );
    }

    final header = Row(
      children: [
        IconButton(
          tooltip: '이전 달',
          onPressed: DateTime(first.year, first.month, 0).isBefore(plan.start)
              ? null
              : () => move(-1),
          icon: const Icon(Icons.chevron_left_rounded, size: 21),
        ),
        Expanded(
          child: Tooltip(
            message: '다른 날짜로 이동',
            child: TextButton(
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: selected,
                  firstDate: plan.start,
                  lastDate: plan.end,
                  helpText: '학습 날짜로 이동',
                );
                if (mounted && picked != null) widget.onSelect(picked);
              },
              child: Text(
                '${first.year}년 ${first.month}월',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.text,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
        IconButton(
          tooltip: '다음 달',
          onPressed: DateTime(first.year, first.month + 1).isAfter(plan.end)
              ? null
              : () => move(1),
          icon: const Icon(Icons.chevron_right_rounded, size: 21),
        ),
      ],
    );
    if (!widget.showDates) return header;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (widget.showMonthSummary) _monthSummary(first, colors),
        LayoutBuilder(
          builder: (context, box) {
            final scaler = MediaQuery.textScalerOf(context);
            final width = math.max(
              box.maxWidth,
              7.0 * math.max(48.0, scaler.scale(14) * 2 + 8),
            );
            final cellWidth = width / 7;
            final badge = math.max(32.0, scaler.scale(14) * 1.35);
            final height = math.max(48.0, badge + 14);
            _revealSelection(box.maxWidth, cellWidth, selected);
            final grid = GridView.builder(
              key: ValueKey(first),
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              primary: false,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisExtent: height,
              ),
              itemCount: cells,
              itemBuilder: (context, index) {
                final date = DateTime(
                  first.year,
                  first.month,
                  index - leading + 1,
                );
                final key = isoDay(date);
                final inMonth = date.month == first.month;
                final enabled =
                    inMonth &&
                    !date.isBefore(plan.start) &&
                    !date.isAfter(plan.end);
                final tasks = enabled ? plan.on(date) : const <StudyTask>[];
                final exam =
                    inMonth &&
                    widget.examDate != null &&
                    isoDay(widget.examDate!) == key;
                return _MonthDay(
                  date: date,
                  enabled: enabled,
                  inMonth: inMonth,
                  selected: date == selected,
                  isToday: date == widget.today && inMonth,
                  exam: exam ? widget.examLabel ?? '목표 시험일' : null,
                  planned: tasks.fold(0, (sum, task) => sum + task.minutes),
                  hasSchedule: tasks.isNotEmpty,
                  badgeSize: badge,
                  motion: motion,
                  onTap: enabled ? () => widget.onSelect(date) : null,
                );
              },
            );
            final gridView = motion == Duration.zero
                ? grid
                : AnimatedSize(
                    alignment: Alignment.topCenter,
                    duration: motion,
                    curve: Curves.easeOutCubic,
                    child: ClipRect(
                      child: AnimatedSwitcher(
                        duration: motion,
                        switchInCurve: Curves.easeOutCubic,
                        layoutBuilder: (current, previous) => Stack(
                          children: [
                            for (final child in previous)
                              Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: IgnorePointer(
                                  child: ExcludeSemantics(child: child),
                                ),
                              ),
                            ?current,
                          ],
                        ),
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween(
                              begin: Offset(direction * .045, 0),
                              end: Offset.zero,
                            ).animate(animation),
                            child: child,
                          ),
                        ),
                        child: grid,
                      ),
                    ),
                  );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  key: const ValueKey('calendar-horizontal-scroll'),
                  controller: horizontal,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: width,
                    child: Column(
                      children: [
                        Row(
                          children: [
                            for (final name in weekdays)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 5,
                                  ),
                                  child: Text(
                                    name,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        gridView,
                      ],
                    ),
                  ),
                ),
                if (width > box.maxWidth)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 3, 8, 1),
                    child: Text(
                      '좌우로 밀어 모든 요일 확인',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _monthSummary(DateTime first, PaceColors colors) {
    final prefix = isoDay(first).substring(0, 7);
    final month = widget.plan.byDay.entries
        .where((entry) => entry.key.startsWith(prefix))
        .toList();
    final tasks = month.expand((entry) => entry.value);
    final minutes = tasks.fold(0, (sum, task) => sum + task.minutes);
    final credited = tasks.fold(0, (sum, task) => sum + task.credited);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Text(
        '${month.length}일 배정 · 계획 ${durationLabel(minutes)}'
        '${credited > 0 && minutes > 0 ? ' · 진행 ${credited * 100 ~/ minutes}%' : ''}',
        style: TextStyle(color: colors.textSecondary, fontSize: 13),
      ),
    );
  }

  void _revealSelection(double width, double cellWidth, DateTime selected) {
    if (width != previousWidth || previousCellWidth != cellWidth) {
      previousWidth = width;
      previousCellWidth = cellWidth;
      reveal = true;
    }
    if (!reveal) return;
    reveal = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !horizontal.hasClients) return;
      final pos = horizontal.position;
      final left = (selected.weekday - 1) * cellWidth;
      final right = left + cellWidth;
      final offset = left < pos.pixels
          ? left
          : right > pos.pixels + width
          ? right - width
          : pos.pixels;
      horizontal.jumpTo(offset.clamp(0.0, pos.maxScrollExtent));
    });
  }
}

class _MonthDay extends StatelessWidget {
  const _MonthDay({
    required this.date,
    required this.enabled,
    required this.inMonth,
    required this.selected,
    required this.isToday,
    required this.exam,
    required this.planned,
    required this.hasSchedule,
    required this.badgeSize,
    required this.motion,
    required this.onTap,
  });

  final DateTime date;
  final bool enabled, inMonth, selected, isToday, hasSchedule;
  final String? exam;
  final int planned;
  final double badgeSize;
  final Duration motion;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final duration = planned > 0 ? durationLabel(planned) : null;
    final faded = !inMonth || !enabled;
    final corner = BorderRadius.circular(10);
    return Semantics(
      key: inMonth ? ValueKey('calendar-day-${isoDay(date)}') : null,
      button: inMonth,
      enabled: enabled,
      selected: selected,
      onTap: onTap,
      label:
          '${isoDay(date)}, ${weekdays[date.weekday - 1]}요일'
          '${isToday ? ', 오늘' : ''}'
          '${!hasSchedule
              ? ', 계획된 학습 없음'
              : duration == null
              ? ', 학습 일정 있음'
              : ', 계획 $duration'}'
          '${exam == null ? '' : ', 시험일 · $exam'}'
          '${enabled ? '' : ', 계획 기간 밖'}',
      child: ExcludeSemantics(
        child: InkWell(
          borderRadius: corner,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedContainer(
                  duration: motion,
                  curve: Curves.easeOut,
                  width: badgeSize,
                  height: badgeSize,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? colors.brand : Colors.transparent,
                    borderRadius: corner,
                    border: isToday && !selected
                        ? Border.all(color: colors.actionText)
                        : null,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      '${date.day}',
                      style: TextStyle(
                        color: selected
                            ? colors.onBrand
                            : faded
                            ? colors.textSecondary
                            : colors.text,
                        fontSize: 14,
                        fontWeight: selected || isToday
                            ? FontWeight.w800
                            : FontWeight.w600,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                SizedBox(
                  width: 44,
                  height: 11,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (hasSchedule)
                        DecoratedBox(
                          key: const ValueKey('calendar-schedule-marker'),
                          decoration: BoxDecoration(
                            color: selected
                                ? colors.selectedScheduleMarker
                                : colors.scheduleMarker,
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: const SizedBox(width: 14, height: 4),
                        ),
                      if (exam != null)
                        Align(
                          alignment: hasSchedule
                              ? AlignmentDirectional.centerEnd
                              : Alignment.center,
                          child: Icon(
                            Icons.flag_outlined,
                            color: colors.text,
                            size: 11,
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
    );
  }
}
