// Plan preview screen shown before saving a new plan, its weekly load chart (WeekLoad) and the save result type.

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/plan_comparison.dart';
import '../data/subject_colors.dart';
import 'design.dart';
import 'pace_colors.dart';
import 'subject_color_picker.dart';
import 'plan_comparison.dart';
import 'plan_list.dart';

class PlanSaveResult {
  final bool draftCleared;
  final bool activated;
  PlanSaveResult(this.draftCleared, {required this.activated});
}

class PreviewScreen extends StatefulWidget {
  final PassApi api;
  final Json form;
  final Preview result;
  final SavedPlan? previous;
  final Future<bool> Function() onCommitted;
  final SubjectColorPreferences? subjectColors;
  PreviewScreen(
    this.api,
    this.form,
    this.result,
    this.previous,
    this.onCommitted, {
    super.key,
    this.subjectColors,
  });
  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  int week = 0;
  bool busy = false;
  String? error;
  late SavedPlan? previous = widget.previous;

  // [12-02] "며칠만 30분 더 하기"를 고르면 같은 입력에 stretch 를 붙여 다시 계산한 결과로 바뀐다.
  late Json form = widget.form;
  late Preview result = widget.result;
  late PlanComparison? comparison = result.comparison;
  late final Future<Map<String, String>> colorPreferences =
      widget.subjectColors?.read().onError((_, _) => {}) ??
      Future.value(const {});

  Map<String, Color> chartColors(Map<String, String> preferences) {
    final automatic = automaticSubjectColors(
      result.days.expand((day) => rows(day['allocations']).map(allocationKey)),
      widget.subjectColors?.key ?? 'plan-preview',
    );
    return {
      for (final entry in automatic.entries)
        entry.key:
            SubjectColorChoice.fromName(preferences[entry.key]).color ??
            entry.value,
    };
  }

  /// 올림 때문에 못 넣은 분량을 며칠만 30분씩 더 배정해 넣는다 ([on] = false 면 원래대로).
  Future<void> stretch(bool on) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final next = {...widget.form, if (on) 'stretch': true};
      final recalculated = await widget.api.preview(next);
      if (!mounted) return;
      setState(() {
        form = next;
        result = recalculated;
        comparison = recalculated.comparison;
        week = 0;
      });
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    if (busy) return;
    final choice = await askPlanSaveNamed(
      context,
      widget.api,
      suggested: suggestedPlanName(form),
      currentName: previous?.name,
    );
    if (!mounted || choice == null) return;
    final activate = choice.activate;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      // 바로 사용할 때는 비교해 보여 준 "쓰던 계획"이 그사이 바뀌지 않았는지 서버가 확인한다.
      try {
        await widget.api.save(
          form,
          activate: activate,
          manual: true,
          name: choice.name,
          compared: activate ? comparison?.token : null,
        );
      } on ApiError catch (e) {
        if (e.status != 409 || !activate || comparison == null) rethrow;
        // 쓰던 계획이 바뀌었다 → 최신 계획과의 차이를 다시 받아 보여 준다.
        final latest = await widget.api.saved();
        final recalculated = await widget.api.preview(form);
        if (!mounted) return;
        setState(() {
          previous = latest;
          result = recalculated;
          comparison = recalculated.comparison;
          error = e.message;
        });
        return;
      }
      final cleared = await widget.onCommitted();
      if (mounted) {
        Navigator.pop(context, PlanSaveResult(cleared, activated: activate));
      }
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = result, slice = r.weekAt(week);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: Text('계획 미리보기')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ScrollBody(
                  children: [
                    StatusTag(
                      r.feasible ? '목표일까지 배정 가능' : '시간 조정이 필요해요',
                      color: r.feasible ? green : amber,
                      background: r.feasible
                          ? (pal.dark ? Color(0xff13261f) : Color(0xffe6f5ed))
                          : pal.warm,
                    ),
                    SizedBox(height: 15),
                    Text(
                      r.feasible ? '배정 시간을 확인해 보세요' : '목표에 맞게 시간을 조정해 보세요',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.8,
                      ),
                    ),
                    SizedBox(height: 8),
                    HelpText(
                      r.feasible
                          ? '과목별 이해도와 가용 시간으로 계산한 일정이에요.'
                          : r.shortageAdvice ??
                                '목표일까지 ${durationLabel(r.missingMinutes)}이 부족해요. 입력을 수정해 다시 계산할 수 있어요.',
                    ),
                    // [12-02] 올림 때문에 모자란 경우: 며칠만 30분 더 하는 방법을 먼저 권하고, 싫으면 하루 시간을 직접 고친다.
                    if (r.shortByRounding)
                      Padding(
                        padding: EdgeInsets.only(top: 10),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            FilledButton(
                              key: ValueKey('preview-stretch'),
                              onPressed: busy ? null : () => stretch(true),
                              child: Text('${r.stretchDaysNeeded}일만 30분 더 하기'),
                            ),
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () => Navigator.pop(context),
                              child: Text('하루 시간 직접 조정'),
                            ),
                          ],
                        ),
                      ),
                    if (r.stretchMinutes > 0)
                      Padding(
                        padding: EdgeInsets.only(top: 10),
                        child: Pane(
                          color: pal.warm,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '${r.stretchedDates.length}일은 하루 30분 더 배정',
                                style: TextStyle(fontWeight: FontWeight.w800),
                              ),
                              SizedBox(height: 4),
                              HelpText(
                                '과목별 30분 올림으로 늘어난 ${durationLabel(r.stretchMinutes)} · '
                                '${r.stretchedDates.map(shortDay).join(', ')}',
                              ),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton(
                                  onPressed: busy ? null : () => stretch(false),
                                  child: Text('원래대로'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    SizedBox(height: 17),
                    Pane(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          HelpText('예상 필요 학습시간'),
                          SizedBox(height: 7),
                          Text(
                            durationLabel(r.requiredMinutes),
                            style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1,
                            ),
                          ),
                          if (!r.feasible && r.minimumDailyMinutes != null) ...[
                            SizedBox(height: 10),
                            HelpText(
                              '하루 최소 필요 학습시간 · ${durationLabel(r.minimumDailyMinutes!)}',
                            ),
                          ],
                        ],
                      ),
                    ),
                    SizedBox(height: 12),
                    if (comparison case final current?)
                      PlanComparisonSummary(current, feasible: r.feasible),
                    for (final goal in r.goals)
                      Padding(
                        padding: EdgeInsets.only(top: 10),
                        child: Pane(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                goal['certificationName'] as String,
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                              SizedBox(height: 6),
                              HelpText(
                                '${goal['startDate']} – ${goal['examDate']}',
                              ),
                              SizedBox(height: 6),
                              Text(
                                '배정 ${durationLabel(goal['scheduledMinutes'] as int)}',
                                style: TextStyle(
                                  color: blue,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Heading('주간 배정'),
                    if (slice.isEmpty)
                      HelpText('배정된 날짜가 없어요.')
                    else ...[
                      Row(
                        children: [
                          IconButton(
                            tooltip: '이전 7일',
                            onPressed: week > 0
                                ? () => setState(() => week--)
                                : null,
                            icon: Icon(Icons.chevron_left_rounded),
                          ),
                          Expanded(
                            child: Text(
                              '${shortDay(DateTime.parse(slice.first['date']))} – ${shortDay(DateTime.parse(slice.last['date']))}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '다음 7일',
                            onPressed: week + 1 < r.calendarWeeks
                                ? () => setState(() => week++)
                                : null,
                            icon: Icon(Icons.chevron_right_rounded),
                          ),
                        ],
                      ),
                      FutureBuilder<Map<String, String>>(
                        future: colorPreferences,
                        builder: (context, snapshot) {
                          final colors = chartColors(snapshot.data ?? const {});
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              WeekLoad(slice, subjectColors: colors),
                              Heading('날짜별 일정'),
                              for (final (index, day) in slice.indexed) ...[
                                if (index > 0) const Divider(height: 20),
                                _PreviewDaySchedule(day, subjectColors: colors),
                              ],
                            ],
                          );
                        },
                      ),
                    ],
                    TextButton.icon(
                      onPressed: busy ? null : () => Navigator.pop(context),
                      icon: Icon(Icons.tune_rounded, size: 18),
                      label: Text('입력 수정'),
                    ),
                  ],
                ),
              ),
              StickyActions('이 계획 저장', save, busy: busy, error: error),
            ],
          ),
        ),
      ),
    );
  }
}

String allocationKey(Json allocation) => SubjectColorPreferences.keyForNames(
  allocation['certificationName'] as String? ?? '',
  allocation['subjectName'] as String? ?? '',
);

class _PreviewDaySchedule extends StatelessWidget {
  const _PreviewDaySchedule(this.day, {required this.subjectColors});

  final Json day;
  final Map<String, Color> subjectColors;

  @override
  Widget build(BuildContext context) {
    final date = DateTime.parse(day['date'] as String);
    final allocations = rows(day['allocations']);
    final theme = PaceColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${shortDay(date)} (${weekdays[date.weekday - 1]})',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                durationLabel(day['allocatedMinutes'] as int),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          if (allocations.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: HelpText('배정된 학습 없음'),
            ),
          for (final allocation in allocations)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (subjectColors[allocationKey(allocation)]
                      case final color?)
                    Padding(
                      padding: const EdgeInsets.only(top: 5, right: 8),
                      child: SubjectColorDot(color, size: 8),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          allocation['subjectName'] as String,
                          style: TextStyle(
                            color: theme.text,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (allocation['certificationName']
                            case final String exam when exam.trim().isNotEmpty)
                          Text(
                            exam,
                            style: TextStyle(
                              color: theme.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    durationLabel(allocation['minutes'] as int),
                    style: TextStyle(
                      color: theme.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class WeekLoad extends StatelessWidget {
  final List<Json> days;
  final Map<String, Color> subjectColors;
  WeekLoad(this.days, {super.key, this.subjectColors = const {}});
  @override
  Widget build(BuildContext context) {
    if (days.isEmpty) return Pane(child: HelpText('계획된 학습 없음'));
    final max = days
        .map((d) => d['allocatedMinutes'] as int)
        .fold(1, (n, v) => v > n ? v : n);
    return Pane(
      padding: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HelpText('일별 배정시간'),
          SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, b) {
              final minWidth =
                  (MediaQuery.textScalerOf(context).scale(12) * 1.8 + 12).clamp(
                    34.0,
                    84.0,
                  );
              final width = (b.maxWidth / days.length).clamp(
                minWidth,
                double.infinity,
              );
              final scrolls = width * days.length > b.maxWidth + 1;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: days.map((d) {
                        final n = d['allocatedMinutes'] as int,
                            date = DateTime.parse(d['date']);
                        final allocations = rows(d['allocations'])
                            .where((row) => (row['minutes'] as int? ?? 0) > 0)
                            .toList();
                        final stacked =
                            allocations.isNotEmpty &&
                            allocations.every(
                              (row) =>
                                  subjectColors.containsKey(allocationKey(row)),
                            );
                        return SizedBox(
                          width: width,
                          child: Semantics(
                            label:
                                '${shortDay(date)} 계획 $n분'
                                '${stacked ? ', ${allocations.map((row) => "${row['subjectName']} ${row['minutes']}분").join(', ')}' : ''}',
                            child: ExcludeSemantics(
                              child: Column(
                                children: [
                                  Text(
                                    '$n',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: muted,
                                    ),
                                  ),
                                  SizedBox(height: 7),
                                  SizedBox(
                                    height: 76,
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: n <= 0
                                          ? null
                                          : FractionallySizedBox(
                                              heightFactor: n / max,
                                              widthFactor: .42,
                                              child: ClipRRect(
                                                borderRadius:
                                                    const BorderRadius.vertical(
                                                      top: Radius.circular(5),
                                                    ),
                                                child: stacked
                                                    ? Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .stretch,
                                                        children: [
                                                          for (final row
                                                              in allocations)
                                                            Expanded(
                                                              flex:
                                                                  row['minutes']
                                                                      as int,
                                                              child: ColoredBox(
                                                                color:
                                                                    subjectColors[allocationKey(
                                                                      row,
                                                                    )]!,
                                                              ),
                                                            ),
                                                        ],
                                                      )
                                                    : ColoredBox(
                                                        color: PaceColors.of(
                                                          context,
                                                        ).goalRingFill,
                                                      ),
                                              ),
                                            ),
                                    ),
                                  ),
                                  SizedBox(height: 9),
                                  Text(
                                    '${date.day}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  SizedBox(height: 3),
                                  Text(
                                    weekdays[date.weekday - 1],
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  if (scrolls) ...[
                    SizedBox(height: 12),
                    HelpText('좌우로 밀어 7일의 배정을 확인하세요.'),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
