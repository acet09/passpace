import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/study_history.dart';
import '../data/study_timer.dart';
import 'design.dart';
import 'home_study_summary.dart';
import 'pace_colors.dart';

export 'home_study_summary.dart' show TodayProgressSummary;

typedef TaskProgress = ({int taskId, Duration time});
typedef _RecordedStudy = ({
  PassApi api,
  SavedPlan? plan,
  DateTime day,
  int total,
  int dayTotal,
  Map<int, int> byTask,
  Map<StudyTask, int> links,

  /// [12-03] 그날 과목 연결 없이 저장한 기록(분). 어느 과목의 진행인지 알 수 없어 진행률에는 넣지 않는다.
  int unlinked,
});

class TodayStudyProgress extends StatefulWidget {
  final PassApi api;
  final SavedPlan? plan;
  final DateTime day;
  final int plannedMinutes;
  final bool showUnplanned;
  final Object refreshSignal;
  final StudyTimer? timer;
  final Widget Function(
    Map<StudyTask, TaskProgress>?,
    TodayProgressSummary?,
    Widget?,
  )
  builder;

  TodayStudyProgress({
    super.key,
    required this.api,
    required this.plan,
    required this.day,
    required this.plannedMinutes,
    required this.showUnplanned,
    required this.refreshSignal,
    required this.timer,
    required this.builder,
  });

  @override
  State<TodayStudyProgress> createState() => _TodayStudyProgressState();
}

class _TodayStudyProgressState extends State<TodayStudyProgress> {
  late Future<_RecordedStudy?> savedMinutes;
  int request = 0;
  late bool pending = pendingSave;

  bool get pendingSave =>
      widget.timer?.phase == StudyTimerPhase.saving ||
      widget.timer?.phase == StudyTimerPhase.uncertain;

  @override
  void initState() {
    super.initState();
    widget.timer?.addListener(timerChanged);
    savedMinutes = read();
  }

  @override
  void didUpdateWidget(TodayStudyProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.timer != widget.timer) {
      oldWidget.timer?.removeListener(timerChanged);
      widget.timer?.addListener(timerChanged);
      pending = pendingSave;
    }
    if (oldWidget.api != widget.api ||
        oldWidget.day != widget.day ||
        oldWidget.showUnplanned != widget.showUnplanned ||
        oldWidget.plan?.id != widget.plan?.id ||
        oldWidget.plan?.version != widget.plan?.version ||
        oldWidget.refreshSignal != widget.refreshSignal) {
      savedMinutes = read();
    }
  }

  @override
  void dispose() {
    widget.timer?.removeListener(timerChanged);
    super.dispose();
  }

  Future<_RecordedStudy?> read() async {
    final turn = ++request;
    final api = widget.api, day = widget.day, plan = widget.plan;
    bool current() => mounted && request == turn;
    if (plan == null || plan.id == null) {
      if (!widget.showUnplanned) return null;
      try {
        final stats = await api.studyStats(day, day);
        if (!current() || stats.start != day || stats.end != day) return null;
        return (
          api: api,
          plan: plan,
          day: day,
          total: stats.totalMinutes,
          dayTotal: stats.totalMinutes,
          byTask: const <int, int>{},
          links: const <StudyTask, int>{},
          unlinked: 0,
        );
      } catch (_) {
        return null;
      }
    }
    final tasks = plan.on(day);
    final records = await readStudyHistory(api, day, day, isCurrent: current);
    if (records == null) return null;
    final links = {for (final task in tasks) task: ?task.id};
    if (links.length < tasks.length) {
      try {
        final choices = await readStudyTaskChoices(
          api,
          date: day,
          isCurrent: current,
        );
        if (choices == null) return null;
        for (final task in tasks.where((task) => task.id == null)) {
          if (tasks
                  .where(
                    (other) =>
                        other.exam.trim() == task.exam.trim() &&
                        other.subject.trim() == task.subject.trim(),
                  )
                  .length !=
              1) {
            continue;
          }
          final matches = choices
              .where(
                (choice) =>
                    choice.status == 'ACTIVE' &&
                    choice.planId == plan.id &&
                    choice.planVersion == plan.version &&
                    choice.scheduledDate == day &&
                    (choice.certificationName?.trim() ?? '') ==
                        task.exam.trim() &&
                    choice.subjectName?.trim() == task.subject.trim(),
              )
              .toList();
          if (matches.length == 1) links[task] = matches.single.id;
        }
      } on ApiError catch (error) {
        if (error.status == 401 || error.status == 403) rethrow;
        // Older servers can still supply the plan's total when task lookup fails.
      } on FormatException {
        // Leave unresolved rows without a numeric value.
      }
    }
    if (!current()) return null;
    final ids = links.length == tasks.length ? links.values.toSet() : null;
    final byTask = <int, int>{};
    var total = 0, dayTotal = 0, unlinked = 0;
    for (final record in records) {
      dayTotal += record.minutes;
      if (record.taskId == null) unlinked += record.minutes;
      if (record.planId != plan.id) continue;
      final id = record.taskId;
      if (ids != null && !ids.contains(id)) continue;
      total += record.minutes;
      if (id != null) {
        byTask.update(
          id,
          (n) => n + record.minutes,
          ifAbsent: () => record.minutes,
        );
      }
    }
    return (
      api: api,
      plan: plan,
      day: day,
      total: total,
      dayTotal: dayTotal,
      byTask: byTask,
      links: links,
      unlinked: unlinked,
    );
  }

  void timerChanged() {
    if (!mounted) return;
    final saving = pendingSave;
    setState(() {
      if (pending && !saving) savedMinutes = read();
      pending = saving;
    });
  }

  Duration liveTime(Map<StudyTask, int> links) {
    final clock = widget.timer;
    final plan = widget.plan!;
    if (clock == null ||
        clock.date != widget.day ||
        clock.task?.planId != plan.id ||
        clock.task?.planVersion != plan.version ||
        (clock.phase != StudyTimerPhase.running &&
            clock.phase != StudyTimerPhase.paused)) {
      return Duration.zero;
    }
    if (links.length == plan.on(widget.day).length &&
        !links.containsValue(clock.task?.id)) {
      return Duration.zero;
    }
    return clock.elapsed;
  }

  Map<StudyTask, int>? _matchingLinks(_RecordedStudy saved, bool refreshing) {
    final plan = widget.plan;
    final previousPlan = saved.plan;
    if (identical(previousPlan, plan)) return saved.links;
    if (!refreshing ||
        previousPlan == null ||
        plan == null ||
        plan.id == null ||
        plan.id != previousPlan.id ||
        plan.version != previousPlan.version) {
      return null;
    }
    // Rebind the last confirmed records to the freshly decoded copies of the tasks.
    final tasks = plan.on(widget.day);
    final taskIds = {for (final task in tasks) task.id};
    final previousIds = saved.links.values.toSet();
    if (previousPlan.on(widget.day).length != previousIds.length ||
        tasks.length != previousIds.length ||
        taskIds.length != tasks.length ||
        !previousIds.containsAll(taskIds)) {
      return null;
    }
    return {for (final task in tasks) task: task.id!};
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_RecordedStudy?>(
    future: savedMinutes,
    builder: (context, snapshot) {
      final saved = snapshot.data;
      final refreshing = snapshot.connectionState == ConnectionState.waiting;
      final links =
          saved != null && saved.api == widget.api && saved.day == widget.day
          ? _matchingLinks(saved, refreshing)
          : null;
      if (widget.plan == null) {
        return widget.builder(
          null,
          !widget.showUnplanned || saved == null || links == null
              ? null
              : TodayProgressSummary(
                  plannedMinutes: 0,
                  recorded: Duration(minutes: saved.total),
                ),
          null,
        );
      }
      if (pendingSave) {
        return compose(status: HelpText('저장 상태 확인 후 진행률 표시'));
      }
      if (refreshing && links == null) {
        return compose(status: HelpText('오늘 공부시간 불러오는 중'));
      }
      if (saved == null || links == null) {
        return compose(
          status: OutlinedButton(
            onPressed: () {
              final next = read();
              setState(() {
                savedMinutes = next;
              });
            },
            child: Text('오늘 진행률 다시 불러오기'),
          ),
        );
      }
      final live = liveTime(links);
      // [12-05] 할 일마다 센 시간 = 그 할 일에 연결한 기록(날짜와 상관없이, 서버가 합한 값)
      //         + 같은 과목의 다른 분량에서 넘쳐 넘어온 시간 + 지금 재는 시간.
      //   - 밀린 분량을 오늘로 가져왔으면 예전에 한 기록도 들어간다 (오늘 기록만 세면 진행률이 멈춘다)
      //   - 방금 저장한 기록이 계획에 아직 반영되지 않았을 수 있어, 오늘 기록의 합과 비교해 큰 쪽을 쓴다
      int savedFor(StudyTask task, int id) {
        final today = saved.byTask[id] ?? 0;
        return (today > task.done ? today : task.done) + task.carriedIn;
      }

      final byTask = <StudyTask, TaskProgress>{
        for (final link in links.entries)
          link.key: (
            taskId: link.value,
            time:
                Duration(minutes: savedFor(link.key, link.value)) +
                (widget.timer?.task?.id == link.value ? live : Duration.zero),
          ),
      };
      // [12-03] 진행률 규칙을 하나로 맞춘다: 과목마다 배정 시간까지만 인정한다.
      //   - 배정 60분에 120분을 해도 60분 (한 과목을 몰아서 해도 다른 과목 분량까지 채워지지 않는다)
      //   - 미리 당겨 온 분량은 오늘 진행률에 넣지 않는다 (배정 합계에도 없다)
      //   - 과목 연결을 다 확인하지 못했으면 예전처럼 합계를 쓰되 배정 합계를 넘기지 않는다
      final today = widget.plan!
          .on(widget.day)
          .where((t) => !t.pulledAhead)
          .toList();
      final planned = Duration(minutes: widget.plannedMinutes);
      final completeAttribution = today.every(byTask.containsKey);
      final liveIncluded =
          !completeAttribution ||
          today.any((task) => byTask[task]?.taskId == widget.timer?.task?.id);
      var counted = Duration.zero;
      var recorded = Duration.zero;
      if (completeAttribution) {
        for (final task in today) {
          final time = byTask[task]!.time;
          // [12-06 동건] 넘어온 시간은 진행률에만 친다 (실제 기록은 앞 분량에 이미 들어 있다).
          recorded += time - Duration(minutes: task.carriedIn);
          final cap = Duration(minutes: task.minutes);
          counted += time > cap ? cap : time;
        }
      } else {
        recorded = Duration(minutes: saved.total) + live;
        counted = recorded;
        if (counted > planned) counted = planned;
      }
      return compose(
        studied: counted,
        recorded: recorded,
        totalStudied:
            Duration(minutes: saved.dayTotal) +
            (liveIncluded ? live : Duration.zero),
        includesLiveTime: liveIncluded && live > Duration.zero,
        byTask: byTask,
        unlinked: saved.unlinked,
      );
    },
  );

  Widget compose({
    Duration? studied,
    Duration? recorded,
    Duration? totalStudied,
    bool includesLiveTime = false,
    Map<StudyTask, TaskProgress>? byTask,
    Widget? status,
    int unlinked = 0,
  }) => widget.builder(
    byTask,
    TodayProgressSummary(
      plannedMinutes: widget.plannedMinutes,
      studied: studied,
      recorded: recorded,
      totalStudied: totalStudied,
      includesLiveTime: includesLiveTime,
      unlinkedMinutes: unlinked,
      includesCarried: (widget.plan?.on(widget.day) ?? const <StudyTask>[]).any(
        (t) => !t.pulledAhead && t.carriedIn > 0,
      ),
      // 조기 완료한 오늘 할 일(미리 당겨 온 분량 제외)의 남은 시간을 진행률에 친다.
      credit: Duration(
        minutes: (widget.plan?.on(widget.day) ?? const <StudyTask>[])
            .where((t) => t.completed && !t.pulledAhead)
            .fold(0, (sum, t) {
              final time = byTask?[t]?.time.inMinutes ?? t.done;
              return sum + (time >= t.minutes ? 0 : t.minutes - time);
            }),
      ),
    ),
    status ??
        (byTask != null && byTask.length < widget.plan!.on(widget.day).length
            ? TextButton(
                onPressed: () => setState(() => savedMinutes = read()),
                child: Text('과목 연결 다시 확인'),
              )
            : null),
  );
}

class StudyProgressBar extends StatelessWidget {
  const StudyProgressBar({
    super.key,
    required this.barKey,
    required this.label,
    required this.detail,
    required this.studied,
    required this.plannedMinutes,
    this.credit = Duration.zero,
    this.compact = false,
    this.trackColor,
    this.fillColor,
    this.trailingPercent = false,
    this.animate = false,
    this.trackOnlyAtZero = false,
  });

  final Key barKey;
  final String label, detail;
  final Duration? studied;

  /// 조기 완료로 인정되는 시간은 달성률에만 더한다.
  final Duration credit;
  final int plannedMinutes;
  final bool compact, trailingPercent, animate, trackOnlyAtZero;
  final Color? trackColor, fillColor;

  @override
  Widget build(BuildContext context) {
    final time = studied;
    if (time == null || plannedMinutes <= 0) return _progress(context, null);
    final fraction =
        ((time + credit).inMilliseconds /
                Duration(minutes: plannedMinutes).inMilliseconds)
            .clamp(0.0, 1.0);
    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      return _progress(context, fraction);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: fraction, end: fraction),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) =>
          _progress(context, trackOnlyAtZero && fraction == 0 ? 0 : value),
    );
  }

  Widget _progress(BuildContext context, double? fraction) {
    final colors = PaceColors.maybeOf(context);
    final percent = fraction == null ? '—' : '${(fraction * 100).floor()}%';
    final height = compact ? (animate ? 7.0 : 5.0) : 8.0;
    final radius = BorderRadius.circular(height / 2);
    final track = trackColor ?? colors?.progressTrack ?? rail;
    final fill = fillColor ?? colors?.progressFill;
    final emptyTrack = trackOnlyAtZero && fraction == 0;
    final outline = fill == null || fraction == null || fraction == 0
        ? null
        : colors?.graphicOutline(fill, track);
    Widget bar = fraction == null
        ? Semantics(
            label: '$label 확인 중',
            child: SizedBox(
              height: height,
              child: DecoratedBox(
                decoration: BoxDecoration(color: track, borderRadius: radius),
              ),
            ),
          )
        : LinearProgressIndicator(
            key: barKey,
            value: fraction,
            minHeight: height,
            borderRadius: radius,
            backgroundColor: track,
            color: fill,
            valueColor: emptyTrack
                ? const AlwaysStoppedAnimation(Colors.transparent)
                : null,
            stopIndicatorColor: emptyTrack ? Colors.transparent : null,
            semanticsLabel: label,
            semanticsValue: percent,
          );
    if (outline != null) {
      bar = Stack(
        children: [
          bar,
          Positioned.fill(
            child: IgnorePointer(
              child: FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: fraction,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: outline),
                    borderRadius: radius,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    final amount = Text(
      percent,
      textAlign: trailingPercent ? TextAlign.end : null,
      style: TextStyle(
        color: trailingPercent
            ? colors?.text ?? fillColor ?? blue
            : colors?.textSecondary ?? muted,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    if (trailingPercent) {
      return Row(
        children: [
          Expanded(child: bar),
          const SizedBox(width: 8),
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(38),
            child: amount,
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: HelpText(detail)),
            const SizedBox(width: 6),
            amount,
          ],
        ),
        SizedBox(height: compact ? 5 : 8),
        bar,
        if (!compact && detail.isNotEmpty) ...[
          const SizedBox(height: 6),
          HelpText(detail),
        ],
      ],
    );
  }
}
