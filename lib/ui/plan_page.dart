// 학습계획 탭: 달력/목록 보기, 날짜별 할 일, 계획 메뉴. 데이터와 동작은 Dashboard 가 넘겨준다.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'design.dart';
import 'plan_month_calendar.dart';
import 'schedule_editor.dart';
import 'subject_color_picker.dart';
import 'task_tile.dart';
import 'today_study_progress.dart';

/// [12-02] 학습계획 목록의 날짜 줄에 붙이는 진도율 (" · 50%"). 지난 날·오늘은 항상, 앞날은 미리 한 기록이 있을 때만.
String _dayPercent(SavedPlan plan, DateTime day) {
  final percent = plan.percentOn(day);
  if (percent == null || day.isAfter(dayInSeoul()) && percent == 0) return '';
  return ' · $percent%';
}

class PlanPage extends StatefulWidget {
  final SavedPlan? plan;
  final bool loading;
  final Object? error;
  final Future<void> Function() refresh;
  final VoidCallback onCreate;
  final ValueChanged<String> onAsk;
  final void Function(SavedPlan, StudyTask) onEditTask;
  final Color? Function(StudyTask) colorForSubject;
  final Map<StudyTask, TaskProgress>? todayProgress;
  final Widget? progressStatus;

  /// [12-03] 맨 아래 "일정 재편성" (남은 날에 다시 나누기).
  final VoidCallback? onReplan;
  PlanPage({
    super.key,
    required this.plan,
    required this.loading,
    required this.error,
    required this.refresh,
    required this.onCreate,
    required this.onAsk,
    required this.onEditTask,
    required this.colorForSubject,
    required this.todayProgress,
    required this.progressStatus,
    this.onReplan,
  });
  @override
  State<PlanPage> createState() => PlanPageState();
}

class PlanPageState extends State<PlanPage> {
  bool calendarList = false;
  DateTime selected = dayInSeoul();
  final scroll = ScrollController();
  void showCalendarOn(DateTime day) {
    if (!calendarList && selected == day) return;
    setState(() {
      selected = day;
      calendarList = false;
    });
  }

  void showOverview() {
    if (!scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(0);
      return;
    }
    scroll.animateTo(
      0,
      duration: Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.plan;
    if (widget.error != null || p == null) {
      return ScrollBody(
        key: PageStorageKey('plan-scroll'),
        controller: scroll,
        refresh: widget.refresh,
        children: [
          if (widget.loading)
            Pane(
              child: Column(
                children: [
                  LinearProgressIndicator(semanticsLabel: '계획을 불러오는 중'),
                  SizedBox(height: 16),
                  HelpText('저장된 계획 불러오는 중'),
                ],
              ),
            )
          else if (widget.error != null)
            EmptyPanel(
              Icons.cloud_off_outlined,
              '계획 불러오기 실패',
              friendly(widget.error!),
              action: '다시 시도',
              onTap: widget.refresh,
            )
          else
            EmptyPanel(
              Icons.calendar_month_outlined,
              '저장한 계획 없음',
              '공부할 요일·시간 선택 후 미리보기에서 일정 확인',
              action: '학습계획 만들기',
              onTap: widget.onCreate,
            ),
        ],
      );
    }
    final today = dayInSeoul();
    final keys = p.byDay.keys.toList()..sort();
    final calendarDay = PlanMonthCalendar.dateInPlan(p, selected);
    final visible = calendarList
        ? keys
        : [if (p.on(calendarDay).isNotEmpty) isoDay(calendarDay)];
    final status = today.isBefore(p.start)
        ? '시작 예정'
        : today.isAfter(p.end)
        ? '학습 기간 종료'
        : '학습 기간 중';
    final dayLabel = p.start.year == today.year && p.end.year == today.year
        ? shortDay
        : isoDay;
    final statusColor = status == '학습 기간 중' ? green : muted;
    // 계획에 들어 있는 과목 (자격증·과목 이름이 같으면 한 번만)
    final seen = <(String, String)>{};
    final subjects = [
      for (final key in keys)
        for (final t in p.byDay[key]!)
          if (seen.add((t.exam.trim(), t.subject.trim()))) t,
    ];
    final replan = widget.onReplan != null && p.id != null && p.canEditSchedule;
    return WidthLimit(
      child: RefreshIndicator(
        onRefresh: widget.refresh,
        child: ListView.builder(
          key: PageStorageKey('plan-scroll'),
          controller: scroll,
          physics: AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(20, 12, 20, 28),
          itemCount: visible.length + 1 + (replan ? 1 : 0),
          itemBuilder: (context, i) {
            if (i > visible.length) {
              return Padding(
                padding: EdgeInsets.only(top: 6),
                child: InkWell(
                  key: ValueKey('plan-replan'),
                  onTap: widget.loading ? null : widget.onReplan,
                  borderRadius: BorderRadius.circular(12),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 3),
                      child: Row(
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 18,
                            color: blue,
                          ),
                          SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              '일정 재편성',
                              style: TextStyle(
                                color: blue,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: blue,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Pane(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            if (p.ai) ...[
                              Icon(Icons.auto_awesome, size: 14, color: blue),
                              SizedBox(width: 5),
                            ],
                            Expanded(
                              child: Text(
                                '저장된 학습계획',
                                style: TextStyle(
                                  color: muted,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            SizedBox(width: 4),
                            Text(
                              status,
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 5),
                        Semantics(
                          header: true,
                          child: Text(
                            p.name.trim().isNotEmpty ? p.name : '나의 학습계획',
                            style: TextStyle(
                              fontSize: 23,
                              height: 1.3,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1,
                            ),
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          '${dayLabel(p.start)} – ${dayLabel(p.end)}',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                        if (subjects.isNotEmpty) ...[
                          SizedBox(height: 13),
                          Divider(height: 1, color: line),
                          SizedBox(height: 11),
                          Wrap(
                            spacing: 12,
                            runSpacing: 6,
                            children: [
                              for (final t in subjects.take(6))
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 7,
                                      height: 7,
                                      decoration: BoxDecoration(
                                        color:
                                            widget.colorForSubject(t) ?? purple,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        t.subject,
                                        style: TextStyle(
                                          color: muted,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              if (subjects.length > 6)
                                Text(
                                  '외 ${subjects.length - 6}과목',
                                  style: TextStyle(color: muted, fontSize: 11),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!p.canEditSchedule && p.byDay.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: HelpText(scheduleServerMessage),
                    ),
                  SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            calendarList ? '날짜별 학습' : '월간 일정',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -.7,
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: calendarList ? '달력으로 보기' : '목록으로 보기',
                        child: TextButton.icon(
                          onPressed: () =>
                              setState(() => calendarList = !calendarList),
                          style: TextButton.styleFrom(
                            foregroundColor: muted,
                            textStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          icon: Icon(
                            calendarList
                                ? Icons.calendar_month_outlined
                                : Icons.view_list_outlined,
                            size: 18,
                          ),
                          label: Text(calendarList ? '달력으로' : '목록으로'),
                        ),
                      ),
                    ],
                  ),
                  if (!calendarList) ...[
                    Pane(
                      // 달력 한 칸은 48 이상이어야 한다 → 좁은 휴대폰에서도 7칸이 들어가게 옆 여백을 줄였다.
                      padding: 0,
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 3,
                          vertical: 8,
                        ),
                        child: KeyedSubtree(
                          key: PageStorageKey('plan-calendar-position'),
                          child: PlanMonthCalendar(
                            key: ValueKey('plan-month-calendar'),
                            plan: p,
                            selected: calendarDay,
                            today: today,
                            onSelect: (date) => setState(() => selected = date),
                            subjectColor: widget.colorForSubject,
                            showMonthSummary: false,
                          ),
                        ),
                      ),
                    ),
                    Heading('날짜별 학습'),
                  ],
                  if (visible.contains(isoDay(today)) &&
                      widget.progressStatus != null)
                    widget.progressStatus!,
                  if (visible.isEmpty)
                    EmptyPanel(
                      Icons.calendar_today_outlined,
                      '계획된 학습 없음',
                      calendarList
                          ? '계획에 배정된 학습 없음'
                          : '${shortDay(calendarDay)} 배정된 학습 없음',
                    ),
                ],
              );
            }
            final d = DateTime.parse(visible[i - 1]),
                tasks = p.byDay[visible[i - 1]]!,
                on = d == today;
            final minutes = tasks.fold<int>(
              0,
              (sum, task) => sum + task.minutes,
            );
            final dayText = calendarList
                ? '${d.day}일 ${weekdays[d.weekday - 1]}요일'
                : shortDay(d);
            final dayTile = ExpansionTile(
              tilePadding: EdgeInsets.zero,
              key: PageStorageKey(
                'day-${p.version}-$calendarList-${visible[i - 1]}',
              ),
              shape: const Border(),
              collapsedShape: const Border(),
              initiallyExpanded: on || !calendarList,
              title: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    on ? '오늘 · $dayText' : dayText,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: on ? blue : ink,
                    ),
                  ),
                  if (calendarList)
                    Text(
                      '${tasks.length}개 항목 · ${durationLabel(minutes)}'
                      '${_dayPercent(p, d)}',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                ],
              ),
              subtitle: calendarList
                  ? null
                  : Text(
                      '${tasks.length}개 항목 · ${durationLabel(minutes)}'
                      '${_dayPercent(p, d)}',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
              children: tasks.map((t) {
                final color = widget.colorForSubject(t);
                final progress = on ? (widget.todayProgress?[t]) : null;
                final allocated = durationLabel(t.minutes);
                return ListTile(
                  contentPadding: const EdgeInsetsDirectional.only(start: 10),
                  title: Row(
                    children: [
                      if (color != null) ...[
                        SubjectColorDot(
                          color,
                          markerKey: t.id == null
                              ? ObjectKey(t)
                              : ValueKey('plan-task-color-${t.id}'),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          t.subject,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 5, bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.exam,
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                        const SizedBox(height: 6),
                        // [12-05] 오늘이 아니어도 한 기록이나 넘어온 시간이 있으면 진행률을 보여 준다.
                        if (on || t.completed || t.done + t.carriedIn > 0)
                          StudyProgressBar(
                            barKey: progress != null || t.id != null
                                ? ValueKey(
                                    'plan-task-progress-${progress?.taskId ?? t.id}',
                                  )
                                : ObjectKey(t),
                            label: '${t.subject} 진행률',
                            // [12-02] 오늘이 아닌 날짜도 그 할 일에 기록한 시간(미리 한 분량)을 보여 준다
                            // [12-06] 같은 과목 앞 분량에서 넘친 시간이 있으면 알려 준다.
                            detail: progress != null
                                ? '${studiedLabel(progress.time.inMinutes, t.carriedIn)} · 배정 $allocated'
                                : t.done + t.carriedIn > 0
                                ? '${studiedLabel(t.done + t.carriedIn, t.carriedIn)} · 배정 $allocated'
                                : '계획 $allocated',
                            studied:
                                progress?.time ??
                                (t.done + t.carriedIn > 0
                                    ? Duration(minutes: t.done + t.carriedIn)
                                    : null),
                            // [12-05] 조기 완료한 분량은 남은 시간도 한 것으로 친다 (홈과 같은 100%).
                            credit: t.completed
                                ? Duration(
                                    minutes:
                                        (t.minutes -
                                                (progress?.time.inMinutes ??
                                                    t.done + t.carriedIn))
                                            .clamp(0, t.minutes),
                                  )
                                : Duration.zero,
                            plannedMinutes: t.minutes,
                            compact: true,
                            fillColor: color,
                            trackColor: color == null
                                ? line
                                : subjectColorTrack(color),
                          )
                        else
                          Text(
                            '계획 $allocated',
                            style: TextStyle(
                              color: blue,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  onTap: () => showTaskDetails(context, t, onAsk: widget.onAsk),
                  trailing: canEditTask(p, t)
                      ? Tooltip(
                          message: '${t.subject} 날짜·배정시간 수정',
                          child: TextButton(
                            onPressed: widget.loading
                                ? null
                                : () => widget.onEditTask(p, t),
                            child: const Text('수정'),
                          ),
                        )
                      : null,
                );
              }).toList(),
            );
            final dayCard = Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Pane(
                padding: 0,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 13),
                  child: dayTile,
                ),
              ),
            );
            if (!calendarList) return dayCard;
            final firstOfMonth =
                i == 1 ||
                visible[i - 2].substring(0, 7) !=
                    visible[i - 1].substring(0, 7);
            if (!firstOfMonth) return dayCard;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: i == 1 ? 8 : 20, bottom: 4),
                  child: Semantics(
                    header: true,
                    child: Text(
                      '${d.year}년 ${d.month}월',
                      style: TextStyle(
                        color: muted,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                dayCard,
              ],
            );
          },
        ),
      ),
    );
  }
}
