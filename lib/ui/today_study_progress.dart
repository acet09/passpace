import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/study_history.dart';
import '../data/study_timer.dart';
import 'design.dart';

typedef TaskProgress = ({int taskId, Duration time});
typedef _RecordedStudy = ({
  int total,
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
  final Object refreshSignal;
  final StudyTimer? timer;
  final Widget Function(Map<StudyTask, TaskProgress>?, Widget?, Widget?)
  builder;

  TodayStudyProgress({
    super.key,
    required this.api,
    required this.plan,
    required this.day,
    required this.plannedMinutes,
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
    if (plan == null || plan.id == null) return null;
    bool current() => mounted && request == turn;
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
    var total = 0, unlinked = 0;
    for (final record in records) {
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
    return (total: total, byTask: byTask, links: links, unlinked: unlinked);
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

  @override
  Widget build(BuildContext context) => FutureBuilder<_RecordedStudy?>(
    future: savedMinutes,
    builder: (context, snapshot) {
      if (widget.plan == null) return widget.builder(null, null, null);
      if (pendingSave) {
        return compose(status: HelpText('저장 상태 확인 후 진행률 표시'));
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return compose(status: HelpText('오늘 공부시간 불러오는 중'));
      }
      final saved = snapshot.data;
      if (saved == null) {
        return compose(
          status: OutlinedButton(
            onPressed: () => setState(() => savedMinutes = read()),
            child: Text('오늘 진행률 다시 불러오기'),
          ),
        );
      }
      final live = liveTime(saved.links);
      // [12-05] 할 일마다 센 시간 = 그 할 일에 연결한 기록(날짜와 상관없이, 서버가 합한 값)
      //         + 같은 과목의 다른 분량에서 넘쳐 넘어온 시간 + 지금 재는 시간.
      //   - 밀린 분량을 오늘로 가져왔으면 예전에 한 기록도 들어간다 (오늘 기록만 세면 진행률이 멈춘다)
      //   - 방금 저장한 기록이 계획에 아직 반영되지 않았을 수 있어, 오늘 기록의 합과 비교해 큰 쪽을 쓴다
      int savedFor(StudyTask task, int id) {
        final today = saved.byTask[id] ?? 0;
        return (today > task.done ? today : task.done) + task.carriedIn;
      }

      final byTask = <StudyTask, TaskProgress>{
        for (final link in saved.links.entries)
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
      var counted = Duration.zero;
      if (today.every(byTask.containsKey)) {
        for (final task in today) {
          final time = byTask[task]!.time;
          final cap = Duration(minutes: task.minutes);
          counted += time > cap ? cap : time;
        }
      } else {
        counted = Duration(minutes: saved.total) + live;
        if (counted > planned) counted = planned;
      }
      return compose(
        studied: counted,
        includesLiveTime: live > Duration.zero,
        byTask: byTask,
        unlinked: saved.unlinked,
      );
    },
  );

  Widget compose({
    Duration? studied,
    bool includesLiveTime = false,
    Map<StudyTask, TaskProgress>? byTask,
    Widget? status,
    int unlinked = 0,
  }) => widget.builder(
    byTask,
    TodayProgressSummary(
      plannedMinutes: widget.plannedMinutes,
      studied: studied,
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

class TodayProgressSummary extends StatelessWidget {
  final int plannedMinutes;
  final Duration? studied;
  final bool includesLiveTime;

  /// [12-02] 다른 날짜를 볼 때의 제목 (없으면 "오늘 전체 진행률").
  final String? heading;

  /// [12-02] 조기 완료로 한 것으로 치는 시간 (진행률에만 반영).
  final Duration credit;

  /// [12-03] 과목 연결 없이 저장한 그날 기록(분). 진행률에 넣지 않았다는 안내를 붙인다.
  final int unlinkedMinutes;

  /// [12-06] 진행한 시간에 같은 과목 앞 분량에서 넘어온 시간이 들어 있는가 (안내 문구만 바뀐다).
  final bool includesCarried;

  TodayProgressSummary({
    super.key,
    required this.plannedMinutes,
    this.studied,
    this.includesLiveTime = false,
    this.heading,
    this.credit = Duration.zero,
    this.unlinkedMinutes = 0,
    this.includesCarried = false,
  });

  static final title = '오늘 전체 진행률';

  /// [12-03] 시안의 진행률 카드 내용: 공부한 시간(크게) / 배정 시간, 달성률, 12칸 막대, 남은 시간.
  /// 카드 테두리는 이 위젯을 담는 쪽(홈의 Pane)이 그린다.
  @override
  Widget build(BuildContext context) {
    final time = studied;
    final counted = time == null ? null : (time + credit).inMinutes;
    final left = counted == null ? null : plannedMinutes - counted;
    final note = [
      if (credit > Duration.zero) '조기 완료한 분량 포함',
      if (includesCarried) '넘어온 시간 포함',
      if (includesLiveTime) '측정 시간 포함',
    ].join(' · ');
    final caption = TextStyle(color: muted, fontSize: 11);
    return StudyProgressBar(
      barKey: ValueKey('today-study-progress'),
      label: heading ?? title,
      studied: studied,
      plannedMinutes: plannedMinutes,
      credit: credit,
      detail: '',
      compact: true,
      barHeight: 12,
      segments: 12,
      trackColor: rail,
      header: (percent) => Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: 12,
        runSpacing: 4,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                heading ?? '오늘 진행한 학습',
                style: TextStyle(
                  color: muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: 6,
                children: [
                  Text(
                    time == null ? '—' : durationLabel(time.inMinutes),
                    style: TextStyle(
                      fontSize: 34,
                      height: 1.25,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -2,
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: Text(
                      '/ ${durationLabel(plannedMinutes)}',
                      style: TextStyle(
                        color: muted,
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          Padding(
            padding: EdgeInsets.only(bottom: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  percent,
                  style: TextStyle(
                    color: blue,
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.2,
                  ),
                ),
                SizedBox(width: 5),
                Text(
                  '달성',
                  style: TextStyle(
                    color: blue,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.spaceBetween,
        spacing: 8,
        children: [
          Text('0분', style: caption),
          if (left != null)
            Text.rich(
              TextSpan(
                children: left > 0
                    ? [
                        TextSpan(text: '목표까지 '),
                        TextSpan(
                          text: durationLabel(left),
                          style: TextStyle(
                            color: blue,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ]
                    : [
                        TextSpan(
                          text: '목표 달성',
                          style: TextStyle(
                            color: blue,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
              ),
              style: caption,
            ),
          Text(
            note.isEmpty
                ? durationLabel(plannedMinutes)
                : '${durationLabel(plannedMinutes)} · $note',
            style: caption,
          ),
          if (unlinkedMinutes > 0)
            SizedBox(
              width: double.infinity,
              child: Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  '과목 연결 없는 기록 ${durationLabel(unlinkedMinutes)}은 진행률에서 제외 (통계에는 포함)',
                  key: ValueKey('today-unlinked-note'),
                  style: caption,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class StudyProgressBar extends StatelessWidget {
  final Key barKey;
  final String label, detail;
  final Duration? studied;
  final int plannedMinutes;

  /// [12-02] 조기 완료로 "한 것으로 치는" 시간. 진행률에만 더하고, 공부 시간 표시에는 넣지 않는다.
  final Duration credit;
  final bool compact;
  final Color? trackColor;
  final Color? fillColor;
  final Widget Function(String percent)? header;

  /// [12-03] 막대 아래에 놓는 것 (홈 진행률 카드의 "0분 · 목표까지 · 배정").
  final Widget? footer;

  /// [12-03] 막대 높이(없으면 compact 5 / 기본 8)와 막대를 나눠 보이는 칸 수.
  final double? barHeight;
  final int segments;

  /// [12-03] 달성률을 막대 오른쪽에 붙인다 (시안의 과목 진행률 줄). header 는 쓰지 않는다.
  final bool trailingPercent;

  StudyProgressBar({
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
    this.header,
    this.footer,
    this.barHeight,
    this.segments = 1,
    this.trailingPercent = false,
  });

  @override
  Widget build(BuildContext context) {
    final time = studied;
    final fraction = time == null || plannedMinutes <= 0
        ? null
        : ((time + credit).inMilliseconds /
                  Duration(minutes: plannedMinutes).inMilliseconds)
              .clamp(0.0, 1.0);
    final percent = fraction == null ? '—' : '${(fraction * 100).floor()}%';
    final height = barHeight ?? (compact ? 5.0 : 8.0);
    final radius = BorderRadius.all(Radius.circular(segments > 1 ? 3 : 8));
    Widget bar = fraction == null
        ? Semantics(
            label: '$label 확인 중',
            child: SizedBox(
              height: height,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: trackColor ?? rail,
                  borderRadius: radius,
                ),
              ),
            ),
          )
        : LinearProgressIndicator(
            key: barKey,
            value: fraction,
            minHeight: height,
            borderRadius: radius,
            backgroundColor: trackColor ?? rail,
            color: fillColor,
            semanticsLabel: label,
            semanticsValue: percent,
          );
    if (segments > 1) {
      // 한 막대 위에 카드 바탕색 틈을 얹어 칸으로 나뉘어 보이게 한다.
      bar = Stack(
        children: [
          bar,
          Positioned.fill(
            child: IgnorePointer(
              child: Row(
                children: [
                  for (var i = 0; i < segments; i++)
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: i == segments - 1
                            ? null
                            : SizedBox(
                                width: 4,
                                height: height,
                                child: ColoredBox(color: surface),
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (trailingPercent) {
      return Row(
        children: [
          Expanded(child: bar),
          SizedBox(width: 10),
          Text(
            percent,
            style: TextStyle(
              color: fillColor ?? blue,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header?.call(percent) ??
            Row(
              children: [
                Expanded(child: HelpText(detail)),
                const SizedBox(width: 6),
                Text(
                  percent,
                  style: TextStyle(color: muted, fontWeight: FontWeight.w600),
                ),
              ],
            ),
        SizedBox(height: segments > 1 ? 13 : (compact ? 5 : 8)),
        bar,
        if (footer != null) ...[const SizedBox(height: 6), footer!],
        if (!compact && detail.isNotEmpty) ...[
          const SizedBox(height: 6),
          HelpText(detail),
        ],
      ],
    );
  }
}
