import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/study_timer.dart';
import '../data/study_models.dart';
import 'design.dart';
import 'home_study_summary.dart';
import 'pace_colors.dart';
import 'pace_dial.dart';
import 'study_task_picker.dart';
import 'subject_color_picker.dart';
import 'study_timer_progress.dart';

/// 배정 시간을 다 채우기 전에 저장할 때의 선택.
enum _EarlyChoice { finish, stop, cancel }

/// Reuses the confirmed save's choice without changing explicit reset behavior.
Future<void> restoreSavedTimerSubject(
  StudyTimer clock,
  StudyTaskChoice? subject,
  Session session,
  PassApi? owner,
) async {
  if (subject != null &&
      owner != null &&
      identical(owner, session.account) &&
      clock.available &&
      clock.phase == StudyTimerPhase.idle &&
      clock.elapsed == Duration.zero &&
      clock.task == null) {
    await clock.choose(subject);
  }
}

class StudyTimerScreen extends StatefulWidget {
  final Session session;
  final StudyTimer timer;
  final VoidCallback onForbidden;
  final void Function(DateTime, int) onUncertain;
  final bool embedded;
  final VoidCallback? onHistory;
  final ValueChanged<StudyRecord>? onSaved;
  final String? notificationNotice;
  final VoidCallback? onNotificationSettings;
  final bool active;
  final bool Function()? canSave;
  final StudySubjectColor? colorForSubject;
  final TodayProgressSummary? dailySummary;

  /// [12-03] 배정 시간까지 남은 분·배정 분 (알림용), 측정을 시작했을 때(집중 잠금 안내용)
  final void Function(int? remainingMinutes, int allocatedMinutes)? onGoal;
  final VoidCallback? onMeasurementStarted;
  StudyTimerScreen(
    this.session,
    this.timer, {
    super.key,
    required this.onForbidden,
    required this.onUncertain,
    this.embedded = false,
    this.onHistory,
    this.onSaved,
    this.notificationNotice,
    this.onNotificationSettings,
    this.active = true,
    this.canSave,
    this.colorForSubject,
    this.dailySummary,
    this.onGoal,
    this.onMeasurementStarted,
  });
  @override
  State<StudyTimerScreen> createState() => _StudyTimerScreenState();
}

class _StudyTimerScreenState extends State<StudyTimerScreen> {
  late final PassApi account;
  bool blocked = false;
  String? error;
  StudyTaskChoice? confirmedSaveSubject;
  StudyTimer get timer => widget.timer;
  Color? get taskColor {
    final task = timer.task ?? confirmedSaveSubject;
    return task == null ? null : widget.colorForSubject?.call(task);
  }

  @override
  void initState() {
    super.initState();
    account = widget.session.account!;
    widget.session.addListener(accountChanged);
  }

  void accountChanged() {
    if (mounted && !identical(account, widget.session.account)) {
      unawaited(timer.pause());
      setState(() => blocked = true);
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(accountChanged);
    super.dispose();
  }

  bool get current =>
      mounted && !blocked && identical(account, widget.session.account);

  /// [12-03] 측정한 시간이 있으면 과목을 바꾸지 못한다 (A 과목으로 잰 시간이 B 과목 기록이 되지 않게).
  static const subjectLockedMessage =
      '측정한 시간이 있어 과목을 바꿀 수 없어요 · 기록 저장 또는 측정 초기화 후 선택';

  Future<void> choose() async {
    if (timer.phase == StudyTimerPhase.running ||
        timer.elapsed > Duration.zero) {
      setState(() => error = subjectLockedMessage);
      return;
    }
    if (!await timer.pause() ||
        !mounted ||
        !current ||
        !timer.available ||
        timer.locked) {
      return;
    }
    final result = await Navigator.push<StudyTaskSelection>(
      context,
      MaterialPageRoute(
        builder: (_) => Theme(
          data: athleticWhiteTheme(Theme.of(context)),
          child: StudyTaskPicker(
            widget.session,
            date: timer.date ?? dayInSeoul(),
            selectedId: timer.task?.id,
            assignedOnly: true,
            forTimer: true,
            colorForSubject: widget.colorForSubject,
            onForbidden: () {
              widget.onForbidden();
              if (mounted) setState(() => blocked = true);
            },
          ),
        ),
      ),
    );
    if (current && result != null) await timer.choose(result.task);
  }

  Future<void> save() async {
    final clock = timer,
        session = widget.session,
        owner = account,
        onSaved = widget.onSaved;
    if (widget.canSave?.call() == false) {
      setState(() => error = '열려 있는 기록 입력을 마친 뒤 저장 가능');
      return;
    }
    // [12-02] 배정 시간을 다 채우기 전에 저장하면 "조기 학습 종료 / 그만하기"를 고르게 한다.
    //  - 조기 학습 종료: 이 분량을 끝낸 것으로 표시한다 (진행률 100%).
    //    공부 시간은 잰 그대로 기록하고(통계도 실제 시간), 배정 시간도 바꾸지 않는다.
    //  - 그만하기: 잰 시간만 기록한다 (진행률은 그만큼만 오른다)
    final early = await _askEarlyFinish(clock.task, clock.minutes);
    if (early == _EarlyChoice.cancel) return;
    if (!current || !await clock.beginSave()) return;
    if (!current) {
      await clock.rejected();
      return;
    }
    final date = clock.date!, minutes = clock.minutes, task = clock.task;
    try {
      final record = await account.saveStudySession(date, minutes, task: task);
      if (record.date != date ||
          record.minutes != minutes ||
          record.taskId != task?.id) {
        throw StudySaveUncertain();
      }
      final returning =
          early == _EarlyChoice.stop && _pulled != null && _earlyRemaining < 0;
      if (!returning && task != null && date == dayInSeoul() && current) {
        setState(() => confirmedSaveSubject = task);
      }
      await clock.complete();
      if (returning) {
        // 타이머가 저장을 끝낸 뒤라야 계획을 바꿀 수 있다. 되돌린 과목은 오늘 할 일이 아니므로 선택을 남기지 않는다.
        final back = _pulled!;
        try {
          await account.changePlanTask(
            back.plan.id!,
            back.task.id!,
            back.plan.version,
            date: back.task.carriedFrom,
          );
        } catch (_) {
          // 기록은 이미 저장됐다. 되돌리기는 홈의 "원래 날짜로 되돌리기"로도 할 수 있다.
        }
      } else {
        if (early == _EarlyChoice.finish &&
            task != null &&
            _earlyRemaining > 0) {
          // 배정 시간과 공부 시간은 그대로 두고, 이 할 일을 끝낸 것으로만 표시한다.
          try {
            await account.completePlanTask(task.planId, task.id);
          } catch (_) {
            // 잰 시간은 이미 저장됐다. 완료 표시만 실패한 것이므로 알리고 넘어간다.
            if (mounted) {
              toast(context, '잰 시간은 저장, 완료 처리는 실패 · 홈에서 "학습 완료로 표시" 선택');
            }
          }
        }
        await restoreSavedTimerSubject(clock, task, session, owner);
      }
      if (identical(owner, session.account)) {
        if (onSaved != null) {
          onSaved(record);
        } else if (mounted && current) {
          Navigator.pop(context, record);
        }
      }
    } catch (e) {
      if (e is ApiError &&
          e.status != null &&
          e.status! >= 400 &&
          e.status! < 500) {
        await clock.rejected();
        if (current) {
          if (e.status == 401 || e.status == 403) {
            widget.onForbidden();
            setState(() => blocked = true);
          } else {
            setState(() => error = friendly(e));
          }
        }
      } else {
        await clock.uncertain();
        if (current) widget.onUncertain(date, minutes);
      }
    } finally {
      if (mounted && confirmedSaveSubject != null) {
        setState(() => confirmedSaveSubject = null);
      }
    }
  }

  /// [12-02] 연결한 과목의 오늘 분량을 이미 다 했는가 (100%). 그러면 새 측정을 시작하지 못한다.
  bool _subjectDone = false;

  /// 조기 종료를 골랐을 때 채울 남은 시간(분).
  int _earlyRemaining = 0;

  /// 미리 당겨 온 분량을 재는 중이면 그 계획과 할 일 ("그만하기"로 끝내면 원래 날짜로 되돌린다).
  ({SavedPlan plan, StudyTask task})? _pulled;

  /// 이 할 일의 배정 시간과 지금까지 기록을 읽어, 이번 기록을 더해도 모자라면 어떻게 끝낼지 묻는다.
  /// 읽지 못하거나 이미 다 채웠으면 묻지 않고 [_EarlyChoice.stop] (잰 시간만 저장).
  Future<_EarlyChoice> _askEarlyFinish(
    StudyTaskChoice? task,
    int minutes,
  ) async {
    _earlyRemaining = 0;
    if (task == null || minutes <= 0 || task.status != 'ACTIVE') {
      return _EarlyChoice.stop;
    }
    // 이 할 일의 배정 시간과, 지금까지 이 할 일에 기록한 시간(서버가 날짜와 상관없이 합한 값).
    // 타이머 화면의 "오늘 누적"(그 날짜에 이 과목으로 기록한 시간)이 더 크면 그 값을 쓴다.
    int planned = 0, done = 0;
    _pulled = null;
    try {
      final plan = await account.saved();
      if (plan == null || plan.id != task.planId) return _EarlyChoice.stop;
      final found = plan.byDay.values
          .expand((tasks) => tasks)
          .where((t) => t.id == task.id)
          .firstOrNull;
      // 이미 조기 완료한 분량이면 다시 묻지 않는다.
      if (found == null || found.minutes <= 0 || found.completed) {
        return _EarlyChoice.stop;
      }
      planned = found.minutes;
      // [12-05] 같은 과목의 다른 분량에서 넘어온 시간도 이미 한 것으로 친다.
      done = found.done + found.carriedIn;
      if (found.pulledAhead) _pulled = (plan: plan, task: found);
      final date = timer.date ?? dayInSeoul();
      final subject = task.subjectName?.trim() ?? '';
      var sameDay = 0;
      final page = await account.studySessions(date, date, pageSize: 100);
      for (final record in page.items) {
        if (record.planId == task.planId &&
            (record.taskId == task.id ||
                record.taskId == null &&
                    record.subjectName?.trim() == subject)) {
          sameDay += record.minutes;
        }
      }
      if (sameDay + found.carriedIn > done) done = sameDay + found.carriedIn;
    } catch (_) {
      return _EarlyChoice.stop;
    }
    final remaining = planned - done - minutes;
    if (!mounted || remaining <= 0) return _EarlyChoice.stop;
    final choice = await showDialog<_EarlyChoice>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('배정 시간 남음'),
        content: Text(
          '배정 ${durationLabel(planned)} 중 ${durationLabel(done + minutes)} 공부 '
          '(남은 시간 ${durationLabel(remaining)})\n\n'
          '· 조기 학습 종료: 끝낸 것으로 표시 (진행률 100%), '
          '공부 시간은 잰 만큼만 기록, 배정 시간 유지\n'
          '· 그만하기: 잰 시간만 기록, 남은 양 유지',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, _EarlyChoice.cancel),
            child: Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, _EarlyChoice.stop),
            child: Text('그만하기'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, _EarlyChoice.finish),
            child: Text('조기 학습 종료'),
          ),
        ],
      ),
    );
    if (choice == _EarlyChoice.finish) _earlyRemaining = remaining;
    // 음수 = "그만하기"로 끝냈고 배정 시간이 남았다는 표시.
    if (choice == _EarlyChoice.stop) _earlyRemaining = -remaining;
    return choice ?? _EarlyChoice.cancel;
  }

  Future<void> prepareNext() async {
    if (!current) return;
    final clock = timer,
        subject = timer.task,
        session = widget.session,
        owner = account;
    if (await clock.reset()) {
      await restoreSavedTimerSubject(clock, subject, session, owner);
    }
  }

  Future<void> reset() async {
    if (timer.elapsed > Duration.zero || timer.loadFailed) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('측정 초기화'),
          content: Text('저장하지 않은 측정 시간 삭제 · 저장한 학습기록은 유지'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text('초기화'),
            ),
          ],
        ),
      );
      if (ok != true || !current) return;
    }
    await timer.pause();
    if (current) await timer.reset();
  }

  Future<void> toggleMeasurement() async {
    setState(() => error = null);
    if (timer.phase == StudyTimerPhase.running) {
      await timer.pause();
    } else {
      await timer.start();
      if (mounted && timer.phase == StudyTimerPhase.running) {
        widget.onMeasurementStarted?.call();
      }
    }
  }

  List<Widget> measurementActions(BuildContext context, PaceColors colors) {
    final phase = timer.phase;
    final paused = phase == StudyTimerPhase.paused;
    final saving = phase == StudyTimerPhase.saving;
    final readyToSave = paused && timer.available && timer.minutes > 0;
    final showMeasurementAction = !saving && !timer.dayEnded;
    final remainingSeconds = timer.elapsed.inSeconds % 60;
    final doneToday =
        phase == StudyTimerPhase.idle && timer.task != null && _subjectDone;
    final main = FilledButton.icon(
      onPressed: timer.available && !doneToday ? toggleMeasurement : null,
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 52),
        backgroundColor: colors.brand,
        foregroundColor: colors.onBrand,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
      ),
      icon: Icon(
        phase == StudyTimerPhase.running
            ? Icons.pause_rounded
            : Icons.play_arrow_rounded,
        size: 22,
      ),
      label: Text(switch (phase) {
        StudyTimerPhase.running => '일시정지',
        StudyTimerPhase.idle => '측정 시작',
        _ => '계속 측정',
      }, textAlign: TextAlign.center),
    );
    final saveButton = OutlinedButton(
      onPressed: readyToSave ? save : null,
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.text,
        disabledForegroundColor: colors.textSecondary.withValues(alpha: .72),
        side: BorderSide(color: readyToSave ? colors.outline : colors.divider),
        minimumSize: const Size(48, 52),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      child: Text(saving ? '저장 중…' : '기록 저장', textAlign: TextAlign.center),
    );
    final split =
        paused &&
        showMeasurementAction &&
        MediaQuery.textScalerOf(context).scale(15) <= 21;
    return [
      if (split)
        Row(
          children: [
            Expanded(child: main),
            const SizedBox(width: 9),
            Expanded(child: saveButton),
          ],
        )
      else ...[
        if (showMeasurementAction) main,
        if ((paused || saving) && showMeasurementAction)
          const SizedBox(height: 8),
        if (paused || saving) saveButton,
      ],
      if (showMeasurementAction && doneToday)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '오늘 분량 완료 · 더 하려면 홈의 "다음 분량 미리 하기" 이용',
            key: const ValueKey('timer-subject-done'),
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
        ),
      if (paused && (timer.minutes == 0 || remainingSeconds != 0)) ...[
        const SizedBox(height: 6),
        HelpText(
          timer.minutes == 0
              ? '1분 이상 측정 시 기록 저장 가능'
              : '${durationLabel(timer.minutes)} 저장 · 남은 $remainingSeconds초 제외',
        ),
      ],
      if (!saving && phase != StudyTimerPhase.idle)
        Center(
          child: TextButton.icon(
            onPressed: timer.available ? reset : null,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: colors.textSecondary,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('측정 초기화'),
          ),
        ),
    ];
  }

  Widget _subjectSelector(BuildContext context, PaceColors colors) {
    final task = timer.task ?? confirmedSaveSubject;
    final accent = taskColor ?? colors.brand;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 400);
    final symbolSurface = Color.alphaBlend(
      accent.withValues(alpha: .16),
      colors.canvas,
    );
    return TextButton(
      onPressed: timer.available && !timer.locked ? choose : null,
      style: TextButton.styleFrom(
        alignment: AlignmentDirectional.centerStart,
        foregroundColor: colors.text,
        minimumSize: const Size(48, 54),
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: Row(
        children: [
          AnimatedContainer(
            duration: duration,
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: symbolSurface,
              shape: BoxShape.circle,
            ),
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: dialInk(accent, colors, symbolSurface)),
              duration: duration,
              builder: (context, color, _) => Icon(
                task == null
                    ? Icons.timer_outlined
                    : Icons.auto_stories_outlined,
                size: 19,
                color: color,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (task?.certificationName?.trim().isNotEmpty ?? false)
                  Text(
                    task!.certificationName!,
                    style: TextStyle(color: colors.textSecondary, fontSize: 11),
                  )
                else if (task == null)
                  Text(
                    '과목 연결 없음',
                    style: TextStyle(color: colors.textSecondary, fontSize: 11),
                  ),
                Text(
                  task?.name ?? '자유 학습',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: colors.text,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.textScalerOf(context).scale(12) * 4.5 + 19,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    '과목 선택',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: colors.textSecondary,
                  size: 19,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: athleticWhiteTheme(Theme.of(context)),
    child: Builder(builder: _timerView),
  );

  Widget _timerView(BuildContext context) => ListenableBuilder(
    listenable: timer,
    builder: (context, _) => PopScope(
      canPop:
          !widget.active ||
          timer.phase != StudyTimerPhase.saving && !timer.storing,
      child: Scaffold(
        backgroundColor: PaceColors.of(context).canvas,
        appBar: widget.embedded ? null : AppBar(title: Text('집중 타이머')),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => blocked
                ? ScrollBody(
                    children: [AlertText('로그인 상태 변경 · 이전 화면에서 다시 확인 필요')],
                  )
                : ScrollBody(
                    topPadding: 6,
                    children: [
                      _subjectSelector(context, PaceColors.of(context)),
                      const SizedBox(height: 8),
                      if (timer.phase == StudyTimerPhase.saved) ...[
                        HelpText('학습기록 저장 완료'),
                        SizedBox(height: 8),
                        PrimaryAction(
                          '새 측정 준비',
                          timer.storing ? null : prepareNext,
                        ),
                        SizedBox(height: 14),
                      ],
                      StudyTimerProgress(
                        api: account,
                        task: timer.task ?? confirmedSaveSubject,
                        subjectColor: taskColor,
                        dailySummary: widget.dailySummary,
                        date: timer.date ?? dayInSeoul(),
                        elapsed: timer.elapsed,
                        label: timer.label,
                        active: widget.active,
                        maxDiameter: math.min(
                          math.max(0.0, (constraints.maxWidth - 40) * .86),
                          (constraints.maxHeight - 225).clamp(176.0, 328.0),
                        ),
                        phase: timer.phase,
                        canRead: () =>
                            current &&
                            timer.phase != StudyTimerPhase.saving &&
                            timer.phase != StudyTimerPhase.uncertain,
                        onGoal: widget.onGoal,
                        onDone: (done) {
                          if (mounted && done != _subjectDone) {
                            setState(() => _subjectDone = done);
                          }
                        },
                        onForbidden: () {
                          if (!current) return;
                          widget.onForbidden();
                          setState(() => blocked = true);
                        },
                      ),
                      const SizedBox(height: 15),
                      if (timer.error != null) AlertText(timer.error!),
                      if (error != null) AlertText(error!),
                      if (timer.notice != null) AlertText(timer.notice!),
                      if (timer.dayEnded)
                        AlertText('날짜가 바뀌어 측정 중지 · 저장 또는 초기화 후 새로 시작'),
                      if (timer.restoring)
                        Center(
                          child: CircularProgressIndicator(
                            semanticsLabel: '타이머 불러오는 중',
                          ),
                        )
                      else if (timer.loadFailed) ...[
                        PrimaryAction('다시 불러오기', timer.restore),
                        TextButton(onPressed: reset, child: Text('타이머 초기화')),
                      ] else if (timer.phase == StudyTimerPhase.uncertain) ...[
                        AlertText(
                          '저장 결과 확인 실패 · 같은 기록이 있는지 목록에서 확인 필요 (확인 전 재저장 불가)',
                        ),
                        PrimaryAction(
                          '기록 목록에서 확인',
                          widget.onHistory ?? () => Navigator.pop(context),
                        ),
                      ] else if (timer.phase != StudyTimerPhase.saved)
                        ...measurementActions(context, PaceColors.of(context)),
                      if (widget.notificationNotice != null) ...[
                        AlertText(widget.notificationNotice!),
                        TextButton(
                          onPressed: widget.onNotificationSettings,
                          child: Text('알림 설정'),
                        ),
                      ],
                      if (timer.phase == StudyTimerPhase.idle &&
                          timer.available &&
                          !timer.locked)
                        Padding(
                          padding: EdgeInsets.only(top: 9, left: 3, right: 3),
                          child: Text(
                            '다른 앱에서도 측정이 이어지고 자정에 멈춰요.\n'
                            '일시정지 시간은 제외돼요. 1분부터 저장할 수 있어요.',
                            style: TextStyle(
                              color: PaceColors.of(context).textSecondary,
                              fontSize: 11,
                              height: 1.5,
                            ),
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
