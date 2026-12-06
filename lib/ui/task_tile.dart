// 할 일 한 줄(TaskTile)과 할 일 상세 시트(showTaskDetails). 홈과 학습계획 탭이 함께 쓴다.
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/models.dart';
import 'design.dart';
import 'subject_color_picker.dart';
import 'today_study_progress.dart';

enum _TaskAction { complete, move, details, color }

class TaskTile extends StatelessWidget {
  final StudyTask task;
  final VoidCallback? onTap, onDetails, onMove, onColor;

  /// [12-02] 배정 시간을 다 채우지 않았을 때만 준다: "학습 완료로 표시".
  final VoidCallback? onComplete;
  final SubjectColorChoice subjectColor;
  final Color? automaticColor;
  final TaskProgress? progress;
  final bool showProgress;
  final bool showExam;

  /// [12-02] 오늘이 아닌 날짜를 볼 때: 진행 시간을 서버가 센 기록(task.done)으로 보여 준다.
  final bool creditCompleted;

  /// [12-03] 이 분량이 과목·자격증 전체에서 차지하는 비중 (진행 막대 위에 작게 표시).
  final String? share;
  TaskTile(
    this.task, {
    super.key,
    this.onTap,
    this.onDetails,
    this.onMove,
    this.onColor,
    this.onComplete,
    this.subjectColor = SubjectColorChoice.standard,
    this.automaticColor,
    this.progress,
    this.showProgress = false,
    this.showExam = false,
    this.creditCompleted = false,
    this.share,
  });

  Widget? actions() {
    if (onMove != null || onColor != null || onComplete != null) {
      return PopupMenuButton<_TaskAction>(
        key: ValueKey('planned-task-actions-${task.id}'),
        tooltip: '${task.subject} 메뉴',
        icon: Icon(Icons.more_horiz_rounded, size: 20, color: muted),
        onSelected: (action) => switch (action) {
          _TaskAction.complete => onComplete?.call(),
          _TaskAction.move => onMove?.call(),
          _TaskAction.details => onDetails?.call(),
          _TaskAction.color => onColor?.call(),
        },
        itemBuilder: (_) => [
          if (onComplete != null)
            PopupMenuItem(
              value: _TaskAction.complete,
              child: Text('학습 완료로 표시'),
            ),
          if (onMove != null)
            PopupMenuItem(value: _TaskAction.move, child: Text('다른 날짜로 옮기기')),
          if (onDetails != null)
            PopupMenuItem(value: _TaskAction.details, child: Text('상세 보기')),
          if (onColor != null)
            PopupMenuItem(value: _TaskAction.color, child: Text('색상 변경')),
        ],
      );
    }
    if (onDetails == null) return null;
    return IconButton(
      tooltip: '${task.subject} 상세 보기',
      onPressed: onDetails,
      icon: Icon(Icons.info_outline_rounded, color: muted),
    );
  }

  @override
  Widget build(BuildContext context) {
    final menu = actions();
    final showBar = showProgress && task.minutes > 0;
    final color = subjectColor.color ?? automaticColor;
    final recorded = progress?.time.inMinutes ?? 0;
    // [12-03] 시안의 과목 줄: 자격증 이름(작게) · 메뉴 / 과목 이름 / 배정 시간 / 진행 막대 + 달성률
    return Material(
      color: Colors.transparent,
      child: Semantics(
        hint: onTap == null ? null : '타이머 열기',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          highlightColor: (color ?? blue).withValues(alpha: .09),
          splashColor: (color ?? blue).withValues(alpha: .14),
          child: Container(
            constraints: BoxConstraints(minHeight: 48),
            padding: EdgeInsets.symmetric(vertical: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (color != null) ...[
                                  SubjectColorDot(
                                    color,
                                    size: 8,
                                    label:
                                        '과목 색상 ${subjectColor.labelFor(color)}',
                                    markerKey: ValueKey(
                                      'today-task-color-${task.id}',
                                    ),
                                  ),
                                  SizedBox(width: 6),
                                ],
                                Expanded(
                                  child: Text(
                                    task.exam,
                                    style: TextStyle(
                                      color: blue,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 3),
                            Text(
                              task.subject,
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.4,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -.7,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              recorded > 0
                                  // [12-06] 같은 과목 앞 분량에서 넘친 시간이 섞여 있으면 알려 준다.
                                  ? '배정 ${durationLabel(task.minutes)} · ${studiedLabel(recorded, task.carriedIn)}'
                                  :'배정 ${durationLabel(task.minutes)}',
                              style: TextStyle(color: muted, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ?menu,
                  ],
                ),
                if (share != null) ...[
                  SizedBox(height: 7),
                  Text(
                    share!,
                    key: ValueKey('today-task-share-${task.id}'),
                    style: TextStyle(
                      color: muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (showBar) ...[
                  SizedBox(height: share == null ? 9 : 5),
                  StudyProgressBar(
                    barKey: progress != null || task.id != null
                        ? ValueKey(
                            'today-task-progress-${progress?.taskId ?? task.id}',
                          )
                        : ObjectKey(task),
                    compact: true,
                    trailingPercent: true,
                    label: '${task.subject} 진행률',
                    studied: progress?.time,
                    plannedMinutes: task.minutes,
                    // 조기 완료한 할 일은 남은 시간을 진행률에 쳐서 100%로 보인다 (공부 시간은 실제 값).
                    credit: task.completed && progress != null
                        ? Duration(
                            minutes: progress!.time.inMinutes >= task.minutes
                                ? 0
                                : task.minutes - progress!.time.inMinutes,
                          )
                        : Duration.zero,
                    detail: '',
                    trackColor: color == null ? rail : subjectColorTrack(color),
                    fillColor: color ?? purple,
                  ),
                ],
                SizedBox(height: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showTaskDetails(
  BuildContext context,
  StudyTask t, {
  required ValueChanged<String> onAsk,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (c) => SafeArea(
    child: SingleChildScrollView(
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 0, 24, 25),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: ExamIcon(t.exam, size: 50),
            ),
            SizedBox(height: 15),
            Text(t.exam, style: TextStyle(color: muted, fontSize: 13)),
            SizedBox(height: 5),
            Text(
              t.subject,
              style: TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                letterSpacing: -.8,
              ),
            ),
            SizedBox(height: 18),
            Pane(
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 16,
                runSpacing: 8,
                children: [
                  Text(shortDay(t.date)),
                  Text(
                    t.done > 0
                        ? '계획 ${durationLabel(t.minutes)} · 기록 ${durationLabel(t.done)}'
                        : '계획 ${durationLabel(t.minutes)}',
                    style: TextStyle(color: blue, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            SizedBox(height: 22),
            PrimaryAction('이 과목 공부 방법 상담', () {
              Navigator.pop(c);
              onAsk(
                '${t.exam}의 ${t.subject} 과목을 ${t.minutes}분 동안 어떻게 공부하면 좋을까요?',
              );
            }),
          ],
        ),
      ),
    ),
  ),
);
