import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart' show isoDay;
import '../data/session.dart';
import '../data/study_models.dart';
import 'design.dart';
import 'pace_colors.dart';
import 'pace_dial.dart';
import 'subject_color_picker.dart';

class StudyTaskSelection {
  final StudyTaskChoice? task;
  StudyTaskSelection(this.task);
}

class StudyTaskPicker extends StatefulWidget {
  final Session session;
  final DateTime date;
  final int? selectedId;
  final VoidCallback onForbidden;
  final StudySubjectColor? colorForSubject;

  /// [12-02] true = 그 날짜에 배정된 과목만 고를 수 있다 (타이머: 계획이 정한 순서대로 공부하도록).
  /// false = 계획의 모든 과목 (지난 날짜의 기록을 직접 입력·수정할 때).
  final bool assignedOnly;
  final bool forTimer;
  StudyTaskPicker(
    this.session, {
    super.key,
    required this.date,
    required this.selectedId,
    required this.onForbidden,
    this.colorForSubject,
    this.assignedOnly = false,
    this.forTimer = false,
  });
  @override
  State<StudyTaskPicker> createState() => _StudyTaskPickerState();
}

class _StudyTaskPickerState extends State<StudyTaskPicker> {
  late final PassApi? account;
  List<StudyTaskChoice> items = [];
  bool loading = false, blocked = false;
  int epoch = 0;
  String? error;
  @override
  void initState() {
    super.initState();
    account = widget.session.account;
    blocked = account == null;
    widget.session.addListener(accountChanged);
    load();
  }

  void accountChanged() {
    if (mounted && !identical(account, widget.session.account)) {
      setState(() {
        epoch++;
        blocked = true;
        loading = false;
        items = [];
      });
    }
  }

  @override
  void dispose() {
    epoch++;
    widget.session.removeListener(accountChanged);
    super.dispose();
  }

  bool current(int turn) =>
      mounted &&
      !blocked &&
      turn == epoch &&
      identical(account, widget.session.account);
  Future<void> load() async {
    final api = account;
    if (api == null || blocked) {
      return;
    }
    final turn = ++epoch;
    setState(() {
      loading = true;
      error = null;
      items = [];
    });
    try {
      final all = <StudyTaskChoice>[];
      for (var next = 0; next <= 10000; next++) {
        final result = await api.studyPlanTasks(page: next);
        if (!current(turn)) return;
        if (result.page != next ||
            result.items.any((t) => t.status != 'ACTIVE')) {
          throw FormatException('Unexpected plan choices');
        }
        all.addAll(result.items);
        if (!result.hasNext) break;
        if (next == 10000 || result.items.isEmpty) {
          throw FormatException('Incomplete plan choices');
        }
      }
      setState(() {
        // [12-02] 오늘 배정된 과목만 연결할 수 있다 (계획이 정한 순서대로 공부하도록).
        //         다른 분량을 미리 하려면 홈의 "다음 분량 미리 하기"로 오늘로 당겨 온다.
        final today = isoDay(widget.date);
        items = distinctStudySubjects(
          all.where(
            (t) =>
                !widget.assignedOnly ||
                t.scheduledDate != null && isoDay(t.scheduledDate!) == today,
          ),
          widget.date,
          selectedId: widget.selectedId,
        );
        loading = false;
      });
    } catch (e) {
      if (!current(turn)) return;
      if (e is ApiError && (e.status == 401 || e.status == 403)) {
        widget.onForbidden();
        setState(() {
          blocked = true;
          items = [];
          loading = false;
        });
      } else {
        setState(() {
          error = friendly(e);
          loading = false;
        });
      }
    }
  }

  void select(StudyTaskChoice? task) {
    if (!blocked && identical(account, widget.session.account)) {
      Navigator.pop(context, StudyTaskSelection(task));
    }
  }

  Widget timerChoice(
    BuildContext context, {
    required String title,
    required String subtitle,
    required IconData icon,
    required bool selected,
    Color? color,
    StudyTaskChoice? task,
  }) {
    final colors = PaceColors.of(context);
    final accent = color ?? colors.brand;
    final tint = Color.alphaBlend(accent.withValues(alpha: .15), colors.canvas);
    return ListTile(
      key: ValueKey(task == null ? 'study-task-free' : 'study-task-${task.id}'),
      selected: selected,
      minTileHeight: 56,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      selectedTileColor: colors.surfaceSecondary,
      onTap: () => select(task),
      leading: SizedBox.square(
        dimension: 35,
        child: DecoratedBox(
          key: task == null ? null : ValueKey('study-task-color-${task.id}'),
          decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
          child: Icon(icon, size: 18, color: dialInk(accent, colors, tint)),
        ),
      ),
      title: Text(
        title,
        style: TextStyle(color: colors.text, fontWeight: FontWeight.w800),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: colors.textSecondary, fontSize: 12),
      ),
      trailing: selected
          ? Icon(Icons.check_rounded, size: 20, color: colors.text)
          : Icon(
              Icons.chevron_right_rounded,
              size: 19,
              color: colors.textSecondary,
            ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('과목 연결')),
    body: SafeArea(
      child: blocked
          ? ScrollBody(children: [AlertText('로그인 상태 변경 · 이전 화면에서 다시 확인 필요')])
          : WidthLimit(
              child: ListView.builder(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 28),
                itemCount: items.length + 2,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          widget.forTimer ? '학습할 과목 선택' : '공부한 과목 선택',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        SizedBox(height: 10),
                        HelpText(
                          widget.assignedOnly
                              ? '이 날짜에 배정된 과목만 연결 가능 · 다른 분량은 홈의 "다음 분량 미리 하기" 이용'
                              : '현재 학습계획의 과목만 한 번씩 표시',
                        ),
                        const SizedBox(height: 16),
                        if (widget.forTimer)
                          timerChoice(
                            context,
                            title: '자유 학습',
                            subtitle: '과목 연결 없이 시간 측정',
                            icon: Icons.timer_outlined,
                            selected: widget.selectedId == null,
                          )
                        else
                          OutlinedButton(
                            onPressed: () => select(null),
                            child: const Text('과목 연결 없음'),
                          ),
                        const SizedBox(height: 12),
                        if (!loading && error == null)
                          Text(
                            '${items.length}개 과목',
                            style: TextStyle(color: muted),
                          ),
                      ],
                    );
                  }
                  if (index <= items.length) {
                    final item = items[index - 1];
                    final color = widget.colorForSubject?.call(item);
                    if (widget.forTimer) {
                      return timerChoice(
                        context,
                        title: item.name,
                        subtitle: item.certificationName ?? '',
                        icon: Icons.auto_stories_outlined,
                        selected: widget.selectedId == item.id,
                        color: color,
                        task: item,
                      );
                    }
                    return Column(
                      children: [
                        ListTile(
                          key: ValueKey('study-task-${item.id}'),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 10,
                          ),
                          selected: widget.selectedId == item.id,
                          onTap: () => select(item),
                          title: Row(
                            children: [
                              if (color != null) ...[
                                SubjectColorDot(
                                  color,
                                  markerKey: ValueKey(
                                    'study-task-color-${item.id}',
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Text(
                                  item.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            [
                              if (item.certificationName?.trim().isNotEmpty ==
                                  true)
                                item.certificationName!,
                            ].join(' · '),
                            style: TextStyle(color: muted, height: 1.6),
                          ),
                          trailing: widget.selectedId == item.id
                              ? Icon(Icons.check_circle, color: blue)
                              : const Icon(Icons.chevron_right),
                        ),
                        const Divider(),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (loading)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: CircularProgressIndicator(
                              semanticsLabel: '연결할 과목 불러오는 중',
                            ),
                          ),
                        ),
                      if (error != null) ...[
                        AlertText(error!),
                        OutlinedButton(
                          onPressed: load,
                          child: const Text('다시 불러오기'),
                        ),
                      ],
                      if (!loading && error == null && items.isEmpty)
                        EmptyPanel(
                          Icons.link_outlined,
                          widget.assignedOnly
                              ? '이 날짜에 배정된 과목 없음'
                              : '연결할 학습계획 없음',
                          '학습계획 저장 후 선택 또는 과목 연결 없이 기록 가능',
                        ),
                    ],
                  );
                },
              ),
            ),
    ),
  );
}
