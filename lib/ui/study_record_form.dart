import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/study_models.dart';
import 'design.dart';
import 'pace_colors.dart';
import 'study_task_picker.dart';
import 'subject_color_picker.dart';

class StudyRecordForm extends StatefulWidget {
  final Session session;
  final void Function(DateTime date, int minutes) onUncertain;
  final VoidCallback onForbidden;
  final StudyRecord? record;
  final String? originalCertification;
  final Color? originalSubjectColor;
  final StudySubjectColor? colorForSubject;
  StudyRecordForm(
    this.session, {
    super.key,
    required this.onUncertain,
    required this.onForbidden,
    this.record,
    this.originalCertification,
    this.originalSubjectColor,
    this.colorForSubject,
  });

  @override
  State<StudyRecordForm> createState() => _StudyRecordFormState();
}

class _StudyRecordFormState extends State<StudyRecordForm> {
  final form = GlobalKey<FormState>();
  final minutes = TextEditingController();
  late final PassApi account;
  DateTime date = dayInSeoul();
  bool busy = false, uncertain = false, blocked = false;
  String? error;
  StudyTaskChoice? selectedTask;
  bool taskChanged = false;
  bool get editing => widget.record != null;

  @override
  void initState() {
    super.initState();
    account = widget.session.account!;
    final record = widget.record;
    if (record != null) {
      date = record.date;
      minutes.text = '${record.minutes}';
    }
    widget.session.addListener(_accountChanged);
  }

  void _accountChanged() {
    if (!identical(account, widget.session.account) && mounted) {
      setState(() {
        blocked = true;
        minutes.clear();
      });
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_accountChanged);
    minutes.dispose();
    super.dispose();
  }

  Future<void> chooseDate() async {
    final next = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(1000),
      lastDate: dayInSeoul(),
      helpText: '공부한 날짜',
    );
    if (!mounted || next == null || blocked || next == date) return;
    setState(() {
      date = next;
      // 날짜에 따라 연결되는 분량이 달라진다 → 날짜를 바꾸면 이번에 고른 과목은 다시 고르게 한다.
      if (selectedTask != null) {
        selectedTask = null;
        taskChanged = widget.record?.taskId != null;
      }
    });
  }

  void forbidden() {
    widget.onForbidden();
    if (mounted) setState(() => blocked = true);
  }

  Future<void> chooseTask() async {
    if (busy || blocked || uncertain) return;
    FocusScope.of(context).unfocus();
    final result = await Navigator.push<StudyTaskSelection>(
      context,
      MaterialPageRoute(
        builder: (_) => StudyTaskPicker(
          widget.session,
          date: date,
          selectedId: taskChanged ? selectedTask?.id : widget.record?.taskId,
          // [12-05] 과목 없이 기록했다가 나중에 연결할 수 있게 계획의 모든 과목을 고를 수 있다
          //         (그 날짜에 배정된 과목이 먼저 나온다).
          onForbidden: forbidden,
          colorForSubject: widget.colorForSubject,
        ),
      ),
    );
    if (mounted &&
        !blocked &&
        identical(account, widget.session.account) &&
        result != null) {
      setState(() {
        selectedTask = result.task;
        taskChanged = widget.record?.taskId != selectedTask?.id;
      });
    }
  }

  String get taskLabel {
    if (selectedTask != null || taskChanged || widget.record == null) {
      return selectedTask?.name ?? '과목 연결 없음';
    }
    final original = widget.record!;
    return original.taskId == null
        ? '과목 연결 없음'
        : original.subjectName?.trim().isNotEmpty == true
        ? original.subjectName!
        : '연결된 과목 이름 없음';
  }

  Future<void> save() async {
    if (busy || uncertain || blocked || !form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final value = int.parse(minutes.text);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final original = widget.record;
      final record = original == null
          ? await account.saveStudySession(date, value, task: selectedTask)
          : await account.updateStudySession(
              original,
              date,
              value,
              changeTask: taskChanged,
              task: selectedTask,
            );
      if (mounted && identical(account, widget.session.account) && !blocked) {
        Navigator.pop(context, record);
      }
    } on StudySaveUncertain catch (e) {
      if (mounted && identical(account, widget.session.account)) {
        widget.onUncertain(date, value);
        setState(() {
          uncertain = true;
          error = e.message;
        });
      }
    } catch (e) {
      if (mounted && identical(account, widget.session.account)) {
        if (e is ApiError && (e.status == 401 || e.status == 403)) {
          widget.onForbidden();
          setState(() => blocked = true);
        } else {
          setState(() => error = friendly(e));
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final subject = taskLabel;
    final exam =
        selectedTask?.certificationName ??
        (taskChanged ? null : widget.originalCertification);
    final subjectColor = switch (selectedTask) {
      final task? => widget.colorForSubject?.call(task),
      null => taskChanged ? null : widget.originalSubjectColor,
    };
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: Text(editing ? '공부시간 수정' : '공부시간 추가')),
        body: SafeArea(
          child: blocked
              ? ScrollBody(
                  children: [
                    AlertText('로그인 상태가 바뀌었거나 기록을 저장할 권한이 없어요. 다시 로그인해 주세요.'),
                    PrimaryAction('기록으로 돌아가기', () => Navigator.pop(context)),
                  ],
                )
              : Column(
                  children: [
                    Expanded(
                      child: ScrollBody(
                        children: [
                          Text(
                            editing ? '공부한 날짜와 시간을 수정해요' : '실제로 공부한 시간을 남겨요',
                            style: TextStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (widget.record case final original?) ...[
                            SizedBox(height: 10),
                            Pane(
                              color: colors.surfaceSecondary,
                              padding: 12,
                              child: HelpText(
                                [
                                  '수정 전 · ${isoDay(original.date)} · ${durationLabel(original.minutes)}',
                                  if (original.subjectName
                                      case final String name)
                                    name,
                                ].join('\n'),
                              ),
                            ),
                          ],
                          SizedBox(height: 24),
                          Form(
                            key: form,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                OutlinedButton(
                                  onPressed: busy || uncertain
                                      ? null
                                      : chooseDate,
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.calendar_today_outlined,
                                        size: 20,
                                      ),
                                      SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '공부한 날짜',
                                              style: TextStyle(
                                                color: colors.textSecondary,
                                                fontSize: 12,
                                              ),
                                            ),
                                            Text(
                                              '${date.year}년 ${shortDay(date)} (${weekdays[date.weekday - 1]})',
                                              style: TextStyle(
                                                color: colors.text,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 18),
                                TextFormField(
                                  key: ValueKey('study-minutes'),
                                  controller: minutes,
                                  enabled: !busy && !uncertain,
                                  keyboardType: TextInputType.number,
                                  textInputAction: TextInputAction.done,
                                  style: TextStyle(
                                    color: colors.text,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  decoration: athleticInputDecoration(context)
                                      .copyWith(
                                        labelText: '실제 공부시간',
                                        suffixText: '분',
                                        helperText:
                                            '1~1,440분 입력 · 하루 총 기록 최대 24시간',
                                      ),
                                  validator: (raw) {
                                    final value = int.tryParse(raw ?? '');
                                    return !RegExp(r'^[0-9]{1,4}$')
                                                .hasMatch(raw ?? '') ||
                                            value == null ||
                                            value < 1 ||
                                            value > 1440
                                        ? '공부한 시간을 1~1,440분 사이로 입력해 주세요.'
                                        : null;
                                  },
                                  onFieldSubmitted: (_) => save(),
                                ),
                                const SizedBox(height: 8),
                                ValueListenableBuilder<TextEditingValue>(
                                  valueListenable: minutes,
                                  builder: (context, value, _) {
                                    final chosen =
                                        RegExp(r'^[0-9]{1,4}$')
                                            .hasMatch(value.text)
                                        ? int.tryParse(value.text)
                                        : null;
                                    return Wrap(
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        for (final n in [10, 30, 60, 90])
                                          ChoiceChip(
                                            label: Text(
                                              durationLabel(n),
                                              style: athleticChipText(
                                                context,
                                                selected: chosen == n,
                                                disabled: busy || uncertain,
                                              ),
                                            ),
                                            selected: chosen == n,
                                            selectedColor: colors.brand,
                                            backgroundColor: colors.surface,
                                            checkmarkColor: colors.onBrand,
                                            onSelected: busy || uncertain
                                                ? null
                                                : (_) => minutes.text = '$n',
                                          ),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 18),
                                OutlinedButton(
                                  key: const ValueKey('study-task-picker'),
                                  onPressed: busy || uncertain
                                      ? null
                                      : chooseTask,
                                  child: Row(
                                    children: [
                                      Icon(
                                        subjectColor == null
                                            ? Icons.link_outlined
                                            : Icons.auto_stories_outlined,
                                        size: 20,
                                        color: colors.actionText,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '학습 과목 (선택 사항)',
                                              style: TextStyle(
                                                color: colors.textSecondary,
                                                fontSize: 12,
                                              ),
                                            ),
                                            Row(
                                              children: [
                                                if (subjectColor
                                                    case final color?) ...[
                                                  SubjectColorDot(color),
                                                  const SizedBox(width: 6),
                                                ],
                                                Flexible(
                                                  child: Text(
                                                    subject,
                                                    style: TextStyle(
                                                      color: colors.text,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (exam != null &&
                                                exam.trim().isNotEmpty)
                                              Text(
                                                exam,
                                                style: TextStyle(
                                                  color: colors.textSecondary,
                                                  fontSize: 12,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right,
                                        color: colors.textSecondary,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 8),
                                HelpText(
                                  subject == '과목 연결 없음'
                                      ? '과목을 연결하지 않으면 달성률에 반영되지 않아요. 나중에 연결할 수 있어요.'
                                      : '이 기록은 연결한 과목의 달성률에 반영돼요. 배정 시간을 넘긴 분량은 같은 과목의 다음 일정에 반영돼요.',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    StickyActions(
                      uncertain
                          ? '기록 목록 확인'
                          : editing
                          ? '수정 내용 저장'
                          : '공부시간 저장',
                      uncertain ? () => Navigator.pop(context) : save,
                      busy: busy,
                      error: error,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
