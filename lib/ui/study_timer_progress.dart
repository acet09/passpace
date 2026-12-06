import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/study_models.dart';
import '../data/study_timer.dart';
import 'home_study_summary.dart';
import 'pace_colors.dart';
import 'pace_dial.dart';
import 'study_subject_history.dart';

/// Displays existing plan minutes; it never changes a plan or timer measurement.
class StudyTimerProgress extends StatefulWidget {
  final PassApi api;
  final StudyTaskChoice? task;
  final Color? subjectColor;
  final TodayProgressSummary? dailySummary;
  final DateTime date;
  final Duration elapsed;
  final String label;
  final bool active;
  final StudyTimerPhase phase;
  final double maxDiameter;
  final bool Function() canRead;
  final VoidCallback onForbidden;

  /// [12-02] 이 과목의 그날 분량을 다 했는지(배정 시간 도달 또는 조기 완료) 알린다.
  final ValueChanged<bool>? onDone;

  /// [12-03] 배정 시간까지 남은 분(이미 저장한 기록을 뺀 값, 없으면 null)과 배정 분. 배정 시간 도달 알림에 쓴다.
  final void Function(int? remainingMinutes, int allocatedMinutes)? onGoal;
  const StudyTimerProgress({
    super.key,
    required this.api,
    required this.task,
    this.subjectColor,
    this.dailySummary,
    required this.date,
    required this.elapsed,
    required this.label,
    required this.canRead,
    required this.onForbidden,
    this.onDone,
    this.onGoal,
    this.active = true,
    this.phase = StudyTimerPhase.paused,
    this.maxDiameter = 320,
  });

  Object get selection => (
    task?.id,
    task?.planId,
    task?.planVersion,
    task?.subjectId,
    task?.subjectName,
    task?.certificationName,
    task?.status,
    isoDay(date),
  );

  @override
  State<StudyTimerProgress> createState() => _StudyTimerProgressState();
}

class _StudyTimerProgressState extends State<StudyTimerProgress>
    with WidgetsBindingObserver {
  int epoch = 0;
  int? allocated, savedMinutes;
  Duration? confirmedSaveCarry;
  (Color, PaceColors)? inkInput;
  Color? subjectInk;
  bool loading = false, failed = false, refreshNeeded = false;

  /// [12-02] 이 과목의 그날 분량을 조기 학습 종료로 끝냈는가 (홈과 같이 100%로 보여 준다).
  bool finishedEarly = false;
  String? message;
  bool get pendingSave =>
      widget.phase == StudyTimerPhase.saving ||
      widget.phase == StudyTimerPhase.uncertain;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(load());
  }

  @override
  void didUpdateWidget(covariant StudyTimerProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        !identical(oldWidget.api, widget.api) ||
        oldWidget.selection != widget.selection;
    if (changed) {
      allocated = null;
      savedMinutes = null;
      confirmedSaveCarry = null;
      finishedEarly = false;
      message = null;
      failed = false;
      refreshNeeded = false;
    } else if (savedMinutes != null &&
        (widget.phase == StudyTimerPhase.saved &&
                oldWidget.phase != StudyTimerPhase.saved ||
            widget.phase == StudyTimerPhase.idle &&
                widget.elapsed < oldWidget.elapsed)) {
      // Hold the accepted, minute-rounded portion until the authoritative
      // history includes it. This value is solely for the in-flight display.
      confirmedSaveCarry ??= Duration(minutes: oldWidget.elapsed.inMinutes);
    }
    if (!widget.active || pendingSave) {
      epoch++;
    } else if (changed ||
        refreshNeeded ||
        widget.elapsed < oldWidget.elapsed ||
        !oldWidget.active ||
        oldWidget.phase != widget.phase &&
            ({
                  StudyTimerPhase.saving,
                  StudyTimerPhase.uncertain,
                  StudyTimerPhase.saved,
                }.contains(oldWidget.phase) ||
                widget.phase == StudyTimerPhase.saved)) {
      unawaited(load());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.active) {
      unawaited(load());
    }
  }

  @override
  void dispose() {
    epoch++;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool current(int turn, PassApi api) {
    if (!mounted ||
        epoch != turn ||
        !widget.active ||
        !identical(api, widget.api)) {
      return false;
    }
    if (pendingSave || !widget.canRead()) {
      refreshNeeded = true;
      return false;
    }
    return true;
  }

  void finish(String text, {int? minutes, int? saved, bool early = false}) {
    setState(() {
      finishedEarly = early;
      message = text;
      allocated = minutes;
      savedMinutes = saved;
      confirmedSaveCarry = null;
      loading = false;
    });
    widget.onDone?.call(
      early || (minutes ?? 0) > 0 && (saved ?? 0) >= (minutes ?? 0),
    );
    final left = (minutes ?? 0) - (saved ?? 0);
    widget.onGoal?.call(!early && left > 0 ? left : null, minutes ?? 0);
  }

  Future<void> load() async {
    if (!widget.active) return;
    if (pendingSave || !widget.canRead()) {
      refreshNeeded = true;
      return;
    }
    final api = widget.api, task = widget.task, date = widget.date;
    final turn = ++epoch;
    setState(() {
      failed = false;
      loading = true;
      refreshNeeded = false;
      message = null;
    });
    if (task == null) {
      finish('과목 선택 시 배정 시간 표시');
      return;
    }
    const chooseAgain = '현재 계획에서 과목 다시 선택 필요';
    if (task.status != 'ACTIVE') {
      finish(chooseAgain);
      return;
    }
    try {
      final plan = await api.saved();
      if (!current(turn, api)) return;
      if (plan == null) {
        finish('현재 학습계획 없음');
        return;
      }
      if (plan.id != task.planId || plan.version != task.planVersion) {
        finish(chooseAgain);
        return;
      }
      final choices = <StudyTaskChoice>[];
      for (var page = 0; page <= 10000; page++) {
        final result = await api.studyPlanTasks(page: page);
        if (!current(turn, api)) return;
        if (result.page != page ||
            result.items.any((t) => t.status != 'ACTIVE')) {
          throw const FormatException('Unexpected current plan tasks');
        }
        choices.addAll(result.items);
        if (!result.hasNext) break;
        if (page == 10000 || result.items.isEmpty) {
          throw const FormatException('Incomplete current plan tasks');
        }
      }
      final linked = choices.where((t) => t.id == task.id).firstOrNull;
      if (linked == null ||
          linked.planId != task.planId ||
          linked.planVersion != task.planVersion ||
          linked.subjectId != task.subjectId ||
          linked.subjectName?.trim() != task.subjectName?.trim() ||
          linked.certificationName?.trim() != task.certificationName?.trim()) {
        finish(chooseAgain);
        return;
      }
      final subject = linked.subjectName?.trim() ?? '',
          exam = linked.certificationName?.trim() ?? '';
      final ids = choices
          .where(
            (t) =>
                t.planId == linked.planId &&
                t.subjectName?.trim() == subject &&
                t.certificationName?.trim() == exam,
          )
          .map((t) => t.subjectId)
          .toSet();
      if (subject.isEmpty || exam.isEmpty || ids.length != 1) {
        finish('이 과목의 배정 시간 확인 불가');
        return;
      }
      final tasks = plan
          .on(date)
          .where((t) => t.subject.trim() == subject && t.exam.trim() == exam);
      if (tasks.any((t) => t.minutes < 0)) {
        throw const FormatException('Invalid allocated minutes');
      }
      final minutes = tasks.fold(0, (n, t) => n + t.minutes);
      final saved = await savedSubjectMinutes(
        api,
        date,
        linked,
        choices,
        isCurrent: () => current(turn, api),
      );
      if (!current(turn, api) || saved == null) return;
      // [12-02] 같은 과목 분량이 그날 여러 개면(미리 당겨 온 분량 등) 연결한 분량 하나만 본다.
      //         합쳐서 보면 끝낸 분량과 새 분량이 섞여 진행률이 틀어진다.
      final own = tasks.where((t) => t.id == linked.id).firstOrNull;
      if (tasks.length > 1 && own != null) {
        finish(
          '',
          minutes: own.minutes,
          saved: own.done + own.carriedIn,
          early: own.completed,
        );
        return;
      }
      // [12-05] 같은 과목의 다른 분량에서 넘어온 시간도 이미 한 것으로 친다 (남은 시간·알림 시각이 맞도록).
      //         밀린 분량을 오늘로 가져왔으면 예전에 한 기록(서버가 합한 값)이 오늘 기록보다 클 수 있다.
      final recorded = tasks.fold(0, (n, t) => n + t.done);
      finish(
        minutes == 0 ? '이 날짜에 계획된 학습 없음' : '',
        minutes: minutes,
        saved:
            (saved > recorded ? saved : recorded) +
            tasks.fold(0, (n, t) => n + t.carriedIn),
        early: tasks.isNotEmpty && tasks.every((t) => t.completed),
      );
    } catch (e) {
      if (!current(turn, api)) return;
      if (e is ApiError && (e.status == 401 || e.status == 403)) {
        widget.onForbidden();
        return;
      }
      setState(() {
        loading = false;
        failed = true;
        allocated = null;
        savedMinutes = null;
        confirmedSaveCarry = null;
        finishedEarly = false;
        message = e is StudyHistoryLinkError
            ? '기록의 과목 연결 확인 필요'
            : '학습 시간 정보 불러오기 실패';
      });
      // [12-05] 읽지 못했으면 앞 과목의 목표·완료 표시가 남지 않게 지운다 (엉뚱한 시각에 알림이 울리지 않도록).
      widget.onDone?.call(false);
      widget.onGoal?.call(null, 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final minutes = allocated ?? 0;
    final elapsed = widget.phase == StudyTimerPhase.saved
        ? Duration.zero
        : widget.elapsed;
    final total =
        Duration(minutes: savedMinutes ?? 0) + (confirmedSaveCarry ?? elapsed);
    final actualRatio = minutes > 0
        ? total.inMilliseconds / (minutes * 60000)
        : null;
    final value = actualRatio == null
        ? 0.0
        : finishedEarly
        ? 1.0
        : actualRatio.clamp(0.0, 1.0);
    final measuredPercent = minutes > 0
        ? (total.inMilliseconds * 100) ~/ (minutes * 60000)
        : 0;
    final percent = finishedEarly
        ? math.max(100, measuredPercent)
        : measuredPercent;
    final colors =
        PaceColors.maybeOf(context) ??
        (Theme.of(context).brightness == Brightness.dark
            ? PaceColors.dark
            : PaceColors.homeLight);
    final accent = widget.subjectColor ?? colors.brand;
    final tintKey = (accent, colors);
    if (inkInput != tintKey) {
      inkInput = tintKey;
      subjectInk = dialInk(accent, colors, colors.progressTrack);
    }
    final caption = TextStyle(color: colors.textSecondary, fontSize: 13);
    final countStyle = TextStyle(
      color: colors.text,
      fontSize: 23,
      fontWeight: FontWeight.w800,
      height: 1.12,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final headline = TextStyle(
      color: colors.text,
      fontSize: 16,
      fontWeight: FontWeight.w800,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final daily = widget.date == dayInSeoul() ? widget.dailySummary : null;
    final dailyGoal = daily?.plannedMinutes ?? 0;
    final credited = daily?.studied;
    final dailyFraction = dailyGoal > 0 && credited != null
        ? ((credited + daily!.credit).inMilliseconds / (dailyGoal * 60000))
              .clamp(0.0, 1.0)
        : null;
    final subjectGoal = minutes > 0;
    final canShowTotals =
        !pendingSave && !failed && (!loading || savedMinutes != null);
    final isFree = widget.task == null;
    final freeSaved = isFree && dailyGoal > 0 && daily?.recorded != null
        ? daily?.unlinkedMinutes
        : null;
    final dayLabel = widget.date == dayInSeoul() ? '오늘' : shortDay(widget.date);
    final subStatus = pendingSave
        ? widget.phase == StudyTimerPhase.uncertain
              ? '저장 결과 확인 후 누적 시간 갱신'
              : '기록 저장 중…'
        : loading && savedMinutes == null
        ? '학습 시간 불러오는 중…'
        : message;
    final remaining = Duration(minutes: minutes) - total;
    final separatedMinutes = savedMinutes ?? freeSaved;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => PaceDial(
            diameter: math.min(constraints.maxWidth, widget.maxDiameter),
            selection: widget.selection,
            phase: widget.phase,
            elapsed: widget.elapsed,
            label: widget.label,
            accent: accent,
            fraction: subjectGoal ? value : null,
            actualRatio: actualRatio,
            active: widget.active,
            allocation: subjectGoal
                ? '배정 ${durationLabel(minutes)}'
                : isFree || allocated == 0
                ? '배정 목표 없음'
                : null,
          ),
        ),
        const SizedBox(height: 15),
        if (canShowTotals && (savedMinutes != null || freeSaved != null)) ...[
          if (subjectGoal) ...[
            Text(
              dayLabel == '오늘' ? '선택 과목 · 오늘 누적' : '선택 과목 · $dayLabel 누적',
              style: caption.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 3),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 9,
              runSpacing: 4,
              children: [
                Text.rich(
                  TextSpan(
                    text: timeLabel(total),
                    style: countStyle,
                    children: [
                      TextSpan(
                        text: ' / ${durationLabel(minutes)}',
                        style: caption,
                      ),
                    ],
                  ),
                ),
                Text(
                  '$percent%',
                  style: countStyle.copyWith(fontSize: 19, color: subjectInk),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _metricBar(
              colors,
              fill: subjectInk!,
              fraction: value,
              label: '선택 과목 달성률',
              key: const ValueKey('focus-subject-progress'),
            ),
            if (finishedEarly && measuredPercent < 100) ...[
              const SizedBox(height: 4),
              Text('조기 완료 (100%)', style: caption),
            ],
          ] else
            Text(
              isFree
                  ? '$dayLabel 자유 학습 누적 ${timeLabel(Duration(minutes: freeSaved!) + elapsed)}'
                  : '$dayLabel 선택 과목 누적 ${timeLabel(total)}',
              style: headline,
            ),
          if (separatedMinutes != null &&
              widget.phase != StudyTimerPhase.saved &&
              confirmedSaveCarry == null) ...[
            const SizedBox(height: 6),
            Text(
              '저장 ${durationLabel(separatedMinutes)} + 이번 측정 ${timeLabel(elapsed)}',
              style: caption,
            ),
          ],
        ] else if (canShowTotals &&
            isFree &&
            dailyGoal == 0 &&
            daily?.recorded != null)
          Text('오늘 전체 저장 ${timeLabel(daily!.recorded!)}', style: headline),
        if (subStatus != null &&
            subStatus.isNotEmpty &&
            !(isFree && freeSaved != null))
          Text(subStatus, style: caption, textAlign: TextAlign.center),
        if (subjectGoal &&
            canShowTotals &&
            value < 1 &&
            dailyFraction == null) ...[
          const SizedBox(height: 3),
          Text('이 과목 목표까지 ${timeLabel(remaining)}', style: caption),
        ],
        if (!isFree && dailyFraction != null && canShowTotals) ...[
          const SizedBox(height: 9),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            children: [
              Text('오늘 전체 목표', style: caption),
              Text(
                '${(dailyFraction * 100).floor()}%',
                style: countStyle.copyWith(fontSize: 17),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _metricBar(
            colors,
            fill: colors.goalRingFill,
            fraction: dailyFraction,
            label: '오늘 전체 학습 목표 달성률',
          ),
        ],
        if (failed)
          TextButton(onPressed: load, child: const Text('학습 시간 다시 불러오기')),
      ],
    );
  }

  Widget _metricBar(
    PaceColors colors, {
    required double fraction,
    required Color fill,
    required String label,
    Key? key,
  }) => LinearProgressIndicator(
    key: key,
    value: fraction,
    minHeight: 6,
    borderRadius: BorderRadius.circular(3),
    color: fill,
    backgroundColor: colors.progressTrack,
    semanticsLabel: label,
    semanticsValue: '${(fraction * 100).floor()}%',
  );

  String timeLabel(Duration time) {
    final seconds = time.inSeconds % 60;
    if (time.inMinutes == 0) return '$seconds초';
    return '${durationLabel(time.inMinutes)}${seconds == 0 ? '' : ' $seconds초'}';
  }
}
