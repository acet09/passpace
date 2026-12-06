// 홈 화면의 주간 영역: 위쪽 7일 띠(WeekStrip)와 "이번 주 학습" 카드(HomeWeekSchedule).

import 'package:flutter/material.dart';

import '../data/models.dart';
import 'design.dart';
import 'plan_month_calendar.dart';

class WeekStrip extends StatelessWidget {
  final DateTime selected, today;
  final SavedPlan? plan;
  final ValueChanged<DateTime> change;
  WeekStrip({
    super.key,
    required this.selected,
    required this.today,
    required this.plan,
    required this.change,
  });
  @override
  Widget build(BuildContext context) {
    final mon = plusDays(selected, 1 - selected.weekday);
    final period = mon.month == plusDays(mon, 6).month
        ? '${mon.year}년 ${mon.month}월'
        : '${shortDay(mon)} – ${shortDay(plusDays(mon, 6))}';
    final previous = IconButton(
      tooltip: '이전 주',
      onPressed: () => change(plusDays(selected, -7)),
      icon: Icon(Icons.chevron_left_rounded, size: 21),
    );
    final next = IconButton(
      tooltip: '다음 주',
      onPressed: () => change(plusDays(selected, 7)),
      icon: Icon(Icons.chevron_right_rounded, size: 21),
    );
    final now = TextButton(
      onPressed: () => change(today),
      child: Text('오늘', style: TextStyle(fontSize: 13)),
    );
    final title = Text(
      period,
      textAlign: TextAlign.center,
      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    );
    return Column(
      children: [
        if (MediaQuery.textScalerOf(context).scale(14) > 20)
          Column(
            children: [
              title,
              Row(children: [previous, Spacer(), now, Spacer(), next]),
            ],
          )
        else
          Row(
            children: [
              previous,
              Expanded(child: title),
              now,
              next,
            ],
          ),
        SizedBox(height: 8),
        HorizontalChoices(
          key: ValueKey(isoDay(mon)),
          selectedIndex: selected.weekday - 1,
          children: List.generate(7, (i) {
            final d = plusDays(mon, i),
                on = d == selected,
                has = plan?.on(d).isNotEmpty ?? false,
                isToday = d == today;
            return Semantics(
              key: ValueKey('week-day-${isoDay(d)}'),
              button: true,
              selected: on,
              onTap: () => change(d),
              label:
                  '${shortDay(d)} ${weekdays[i]}요일${isToday ? ', 오늘' : ''}${has ? ', 계획 있음' : ''}',
              child: ExcludeSemantics(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 2),
                  child: Material(
                    color: on ? blue : Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => change(d),
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          children: [
                            Text(
                              weekdays[i],
                              style: TextStyle(
                                fontSize: 12,
                                color: on ? Colors.white : muted,
                              ),
                            ),
                            SizedBox(height: 6),
                            Text(
                              '${d.day}',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: on
                                    ? Colors.white
                                    : isToday
                                    ? blue
                                    : ink,
                              ),
                            ),
                            SizedBox(height: 6),
                            Container(
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: has
                                    ? (on ? Colors.white : blue)
                                    : Colors.transparent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
        SizedBox(height: 4),
      ],
    );
  }
}

/// [11-29] 홈 주간 일정: 월~일 7칸에 날짜와 그날 계획 시간. 날짜를 누르면 그날 학습을 아래에 보여 준다
class HomeWeekSchedule extends StatefulWidget {
  final SavedPlan plan;
  final DateTime today;
  final Color? Function(StudyTask) subjectColor;
  final ValueChanged<DateTime> onOpenSchedule;

  /// 보고 있는 날짜와, 날짜를 바꿨을 때 알릴 곳 (홈 화면이 위쪽 진행률·학습 목록을 그 날짜로 바꾼다).
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;

  /// [12-03] 오늘의 달성률 (위쪽 진행률 카드와 같은 값). null 이면 서버가 센 값을 쓴다.
  final int? todayPercent;

  HomeWeekSchedule({
    super.key,
    required this.plan,
    required this.today,
    required this.selected,
    required this.onSelect,
    required this.subjectColor,
    required this.onOpenSchedule,
    this.todayPercent,
  });

  @override
  State<HomeWeekSchedule> createState() => _HomeWeekScheduleState();
}

class _HomeWeekScheduleState extends State<HomeWeekSchedule> {
  DateTime get selected => widget.selected;

  @override
  void didUpdateWidget(HomeWeekSchedule oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 계획이 바뀌면 오늘로 돌아간다.
    if (oldWidget.plan.id != widget.plan.id && selected != widget.today) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSelect(widget.today);
      });
    }
  }

  static DateTime _monday(DateTime d) => plusDays(d, 1 - d.weekday);

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final today = widget.today;
    final mon = _monday(selected);
    final thisWeek = mon == _monday(today);
    final scheduleKey = ValueKey('home-open-schedule');
    final selectedMinutes = plan
        .assignedOn(selected)
        .fold<int>(0, (sum, task) => sum + task.minutes);
    int? percentOn(DateTime d) => d == today && widget.todayPercent != null
        ? widget.todayPercent
        : plan.assignedPercentOn(d);
    final selectedPercent = percentOn(selected);
    // [12-03] 시안: 머리말(이번 주 학습 · 전체 일정) 아래에 주간 카드 — 기간·이전/다음, 7칸, 고른 날 요약.
    return Column(
      key: PageStorageKey('home-week-schedule'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  thisWeek ? '이번 주 학습' : '주간 학습',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.7,
                  ),
                ),
              ),
            ),
            TextButton(
              key: scheduleKey,
              onPressed: () => widget.onOpenSchedule(
                PlanMonthCalendar.dateInPlan(plan, selected),
              ),
              style: TextButton.styleFrom(
                foregroundColor: muted,
                textStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('전체 일정'),
                  Icon(Icons.chevron_right_rounded, size: 17),
                ],
              ),
            ),
          ],
        ),
        Pane(
          padding: 9,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '${shortDay(mon)} – ${shortDay(plusDays(mon, 6))}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (!thisWeek)
                    TextButton(
                      onPressed: () => widget.onSelect(today),
                      child: Text('오늘', style: TextStyle(fontSize: 12)),
                    ),
                  IconButton(
                    tooltip: '이전 주',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.onSelect(plusDays(selected, -7)),
                    icon: Icon(Icons.chevron_left_rounded, size: 20),
                  ),
                  IconButton(
                    tooltip: '다음 주',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.onSelect(plusDays(selected, 7)),
                    icon: Icon(Icons.chevron_right_rounded, size: 20),
                  ),
                ],
              ),
              Row(
                children: List.generate(7, (i) {
                  final d = plusDays(mon, i);
                  final minutes = plan
                      .assignedOn(d)
                      .fold<int>(0, (sum, task) => sum + task.minutes);
                  final isToday = d == today, isSelected = d == selected;
                  final tint = isSelected ? blue : muted;
                  return Expanded(
                    child: Semantics(
                      key: ValueKey('home-week-day-${isoDay(d)}'),
                      button: true,
                      selected: isSelected,
                      label:
                          '${shortDay(d)} ${weekdays[i]}요일${isToday ? ', 오늘' : ''}'
                          '${minutes > 0 ? ', ${durationLabel(minutes)}' : ', 계획 없음'}',
                      child: ExcludeSemantics(
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: 1),
                          child: Material(
                            color: isSelected ? pale : Colors.transparent,
                            borderRadius: BorderRadius.circular(11),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(11),
                              onTap: () => widget.onSelect(d),
                              child: Padding(
                                padding: EdgeInsets.symmetric(vertical: 6),
                                child: Column(
                                  children: [
                                    Text(
                                      weekdays[i],
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                        color: tint,
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      '${d.day}',
                                      style: TextStyle(
                                        fontSize: 15,
                                        height: 1.5,
                                        fontWeight: FontWeight.w700,
                                        color: isSelected || isToday
                                            ? blue
                                            : ink,
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    Container(
                                      width: 5,
                                      height: 5,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: minutes == 0
                                            ? Colors.transparent
                                            : isSelected
                                            ? blue
                                            : pal.outline,
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        minutes > 0
                                            ? durationLabel(minutes)
                                            : '·',
                                        style: TextStyle(
                                          fontSize: 10,
                                          letterSpacing: -.4,
                                          fontWeight: isSelected
                                              ? FontWeight.w700
                                              : FontWeight.w400,
                                          color: tint,
                                        ),
                                      ),
                                    ),
                                    // [12-02] 그날의 진도율. 지난 날·오늘은 항상, 앞날은 미리 한 기록이 있을 때만 보인다.
                                    SizedBox(
                                      height: 16,
                                      child: () {
                                        final percent = percentOn(d);
                                        if (percent == null ||
                                            d.isAfter(today) && percent == 0) {
                                          return null;
                                        }
                                        return Text(
                                          '$percent%',
                                          key: ValueKey(
                                            'home-week-percent-${isoDay(d)}',
                                          ),
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: percent >= 100
                                                ? green
                                                : percent == 0
                                                ? amber
                                                : blue,
                                          ),
                                        );
                                      }(),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
              Divider(height: 9, color: line),
              Padding(
                padding: EdgeInsets.fromLTRB(5, 6, 5, 6),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    Text(
                      selected == today
                          ? selectedPercent == null
                                ? '오늘'
                                : '오늘 · $selectedPercent% 완료'
                          : '${shortDay(selected)} · ${weekdays[selected.weekday - 1]}',
                      style: TextStyle(color: muted, fontSize: 11),
                    ),
                    Text(
                      selectedMinutes > 0
                          ? '배정 ${durationLabel(selectedMinutes)}'
                          : '배정된 학습 없음',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
