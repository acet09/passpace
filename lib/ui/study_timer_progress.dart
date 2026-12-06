import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/study_models.dart';
import '../data/study_timer.dart';
import 'design.dart';
import 'study_subject_history.dart';
import 'subject_color_picker.dart';

/// Displays existing plan minutes; it never changes a plan or timer measurement.
class StudyTimerProgress extends StatefulWidget {
  final PassApi api;
  final StudyTaskChoice? task;
  final Color? subjectColor;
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
      message = null;
      failed = false;
      refreshNeeded = false;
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
      allocated = null;
      savedMinutes = null;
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
    final total = Duration(minutes: savedMinutes ?? 0) + elapsed;
    final value = minutes > 0
        ? finishedEarly
              ? 1.0
              : (total.inMilliseconds / (minutes * 60000)).clamp(0.0, 1.0)
        : 0.0;
    final percent = (value * 100).floor();
    final subjectColor = widget.subjectColor;
    final ringColor = subjectColor ?? blue;
    final trackColor = subjectColor == null
        ? rail
        : subjectColorTrack(subjectColor);
    final faceColor = subjectColor == null
        ? pale
        : Color.alphaBlend(subjectColor.withValues(alpha: .06), surface);
    final labelsInside = MediaQuery.textScalerOf(context).scale(14) <= 18;
    final measurementLabel = Text(
      '이번 측정',
      textAlign: TextAlign.center,
      style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w600),
    );
    final allocationLabel = Text(
      '배정 ${durationLabel(minutes)}',
      textAlign: TextAlign.center,
      style: TextStyle(color: muted, fontSize: 12),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!labelsInside) measurementLabel,
        LayoutBuilder(
          builder: (context, constraints) {
            final size = math.min(constraints.maxWidth, widget.maxDiameter);
            return Center(
              child: SizedBox.square(
                dimension: size,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(21),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: minutes > 0 ? faceColor : surface,
                          ),
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: value),
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 200),
                          builder: (_, progress, _) => Semantics(
                            excludeSemantics: minutes == 0,
                            label: minutes == 0 ? '배정 시간 없음' : null,
                            child: CircularProgressIndicator(
                              key: const ValueKey('study-timer-progress'),
                              value: progress,
                              strokeWidth: 10,
                              strokeCap: StrokeCap.round,
                              color: ringColor,
                              backgroundColor: trackColor,
                              semanticsLabel:
                                  '선택 과목 배정 시간 대비 저장 기록과 이번 측정의 누적 시간',
                              semanticsValue: '$percent%',
                            ),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (labelsInside) ...[
                            measurementLabel,
                            const SizedBox(height: 4),
                          ],
                          Flexible(
                            child: Semantics(
                              label:
                                  '측정한 시간 ${widget.elapsed.inHours}시간 ${widget.elapsed.inMinutes % 60}분 ${widget.elapsed.inSeconds % 60}초',
                              child: ExcludeSemantics(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    widget.label,
                                    key: const ValueKey('study-timer-clock'),
                                    style: const TextStyle(
                                      fontSize: 44,
                                      letterSpacing: -2,
                                      fontWeight: FontWeight.w800,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (labelsInside && minutes > 0) ...[
                            const SizedBox(height: 6),
                            allocationLabel,
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        if (!labelsInside && minutes > 0) allocationLabel,
        const SizedBox(height: 10),
        Text(
          pendingSave
              ? widget.phase == StudyTimerPhase.uncertain
                    ? '저장 결과 확인 후 누적 시간 갱신'
                    : '기록 저장 중…'
              : loading
              ? '학습 시간 불러오는 중…'
              : minutes > 0
              ? finishedEarly
                    ? '오늘 누적 ${timeLabel(total)} · 조기 완료 (100%)'
                    : value >= 1
                    ? '오늘 누적 ${timeLabel(total)} · 배정 시간 도달'
                    : '오늘 누적 ${timeLabel(total)} · $percent%'
              : message ?? '배정 시간 없음',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: minutes > 0 ? blue : muted,
            fontWeight: minutes > 0 ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
        if (savedMinutes != null &&
            !pendingSave &&
            widget.phase != StudyTimerPhase.saved &&
            (minutes > 0 || savedMinutes! > 0)) ...[
          const SizedBox(height: 6),
          Text(
            '저장 ${durationLabel(savedMinutes!)} + 이번 측정 ${timeLabel(elapsed)}',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted, fontSize: 11),
          ),
        ],
        if (failed)
          TextButton(onPressed: load, child: const Text('학습 시간 다시 불러오기')),
      ],
    );
  }

  String timeLabel(Duration time) {
    final seconds = time.inSeconds % 60;
    if (time.inMinutes == 0) return '$seconds초';
    return '${durationLabel(time.inMinutes)}${seconds == 0 ? '' : ' $seconds초'}';
  }
}
