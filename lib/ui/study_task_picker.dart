import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart'
    show StudyTask, durationLabel, isoDay, studiedLabel;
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

  /// [12-02] true = 그 날짜에 배정된 분량만 고를 수 있다 (타이머: 계획이 정한 순서대로 공부하도록).
  ///         같은 과목이 그날 두 번 있으면(미리 당겨 온 분량 등) 분량마다 따로 보여 준다.
  /// false = 계획의 모든 과목을 한 번씩 (기록을 직접 입력·수정할 때). 그 날짜에 배정된 과목을 먼저 보여 주고,
  ///         배정이 없는 과목은 가장 가까운 날짜의 분량에 연결한다.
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

  /// [12-05] 할 일 ID → 계획의 할 일 (배정·공부 시간, 미리 당겨 온 분량인지 보여 주는 데 쓴다).
  Map<int, StudyTask> details = {};
  bool loading = false, blocked = false;
  int epoch = 0;
  String? error;
  final search = TextEditingController();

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
    search.dispose();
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
      // 배정·공부 시간은 안내용이다. 읽지 못해도 과목은 고를 수 있다.
      var found = <int, StudyTask>{};
      try {
        final plan = await api.saved();
        if (!current(turn)) return;
        found = {
          for (final tasks in plan?.byDay.values ?? const <List<StudyTask>>[])
            for (final task in tasks) ?task.id: task,
        };
      } on ApiError catch (e) {
        if (e.status == 401 || e.status == 403) rethrow;
      } catch (_) {
        // 안내 없이 과목만 보여 준다.
      }
      if (!current(turn)) return;
      setState(() {
        final today = isoDay(widget.date);
        bool onDay(StudyTaskChoice t) =>
            t.scheduledDate != null && isoDay(t.scheduledDate!) == today;
        details = found;
        bool done(StudyTaskChoice t) {
          final task = found[t.id];
          return task != null &&
              task.minutes > 0 &&
              task.credited >= task.minutes;
        }

        if (widget.assignedOnly) {
          // [12-02] 타이머는 오늘 배정된 분량만 잴 수 있다 (계획이 정한 순서대로 공부하도록).
          //         다른 분량을 미리 하려면 홈의 "다음 분량 미리 하기"로 오늘로 당겨 온다.
          // [12-05] 과목으로 묶지 않는다: 끝낸 오늘 분량과 미리 당겨 온 같은 과목 분량을 따로 고를 수 있어야 한다.
          items = all.where(onDay).toList()
            ..sort((a, b) {
              if (done(a) != done(b)) return done(a) ? 1 : -1;
              return a.id.compareTo(b.id);
            });
        } else {
          // [12-05] 과목 없이 기록했다가 나중에 연결할 수 있게, 계획의 모든 과목을 보여 준다.
          //         그 날짜에 배정된 과목이 먼저 온다.
          items =
              distinctStudySubjects(
                all,
                widget.date,
                selectedId: widget.selectedId,
                filled: done,
              ).toList()..sort((a, b) {
                if (onDay(a) != onDay(b)) return onDay(a) ? -1 : 1;
                return 0;
              });
        }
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

  /// [12-05] 분량 안내: 배정·공부 시간, 미리 당겨 온 분량인지, 다 했는지, 다른 날짜 분량인지.
  List<String> detailLabels(StudyTaskChoice item) {
    final task = details[item.id];
    final day = item.scheduledDate;
    return [
      if (!widget.assignedOnly &&
          day != null &&
          isoDay(day) != isoDay(widget.date))
        '${day.month}월 ${day.day}일 분량',
      if (task != null && task.pulledAhead) '미리 하는 분량',
      if (task != null && task.minutes > 0) ...[
        '배정 ${durationLabel(task.minutes)}',
        if (task.done + task.carriedIn > 0)
          studiedLabel(task.done + task.carriedIn, task.carriedIn),
        if (task.credited >= task.minutes) '완료',
      ],
    ];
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
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final query = search.text.trim().toLowerCase();
    final visibleItems = widget.forTimer || query.isEmpty
        ? items
        : items
              .where(
                (item) =>
                    item.name.toLowerCase().contains(query) ||
                    (item.certificationName ?? '').toLowerCase().contains(
                      query,
                    ),
              )
              .toList();
    return Scaffold(
      appBar: AppBar(title: Text('과목 연결')),
      body: SafeArea(
        child: blocked
            ? ScrollBody(children: [AlertText('로그인 상태 변경 · 이전 화면에서 다시 확인 필요')])
            : WidthLimit(
                child: ListView.builder(
                  padding: EdgeInsets.fromLTRB(20, 12, 20, 28),
                  itemCount: visibleItems.length + 2,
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
                                ? '이 날짜에 배정된 분량만 연결 가능 · 다른 분량은 홈의 "다음 분량 미리 하기" 이용'
                                : '이 날짜에 배정된 과목 먼저 표시 · 배정 시간을 넘긴 만큼은 같은 과목의 다음 분량으로 넘어감',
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
                            ListTile(
                              minTileHeight: 48,
                              tileColor: colors.surface,
                              selectedTileColor: Color.alphaBlend(
                                colors.brand.withValues(alpha: .22),
                                colors.surface,
                              ),
                              selectedColor: colors.actionText,
                              textColor: colors.text,
                              iconColor: colors.textSecondary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              selected: widget.selectedId == null,
                              onTap: () => select(null),
                              leading: const Icon(Icons.link_off_rounded),
                              title: Text(
                                '과목 연결 없음',
                                style: TextStyle(
                                  color:
                                      Theme.of(context).brightness ==
                                              Brightness.dark &&
                                          widget.selectedId == null
                                      ? colors.actionText
                                      : colors.text,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              trailing: widget.selectedId == null
                                  ? Icon(
                                      Icons.check_rounded,
                                      color: colors.actionText,
                                    )
                                  : null,
                            ),
                          if (!widget.forTimer &&
                              !loading &&
                              error == null &&
                              (items.length > 6 || search.text.isNotEmpty)) ...[
                            const SizedBox(height: 12),
                            TextField(
                              controller: search,
                              textInputAction: TextInputAction.search,
                              onChanged: (_) => setState(() {}),
                              decoration: athleticInputDecoration(context)
                                  .copyWith(
                                    hintText: '과목 또는 자격증 검색',
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                    ),
                                    suffixIcon: search.text.isEmpty
                                        ? null
                                        : IconButton(
                                            tooltip: '검색어 지우기',
                                            icon: const Icon(
                                              Icons.close_rounded,
                                            ),
                                            onPressed: () =>
                                                setState(search.clear),
                                          ),
                                  ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          if (!loading && error == null)
                            Text(
                              widget.assignedOnly
                                  ? '${items.length}개 분량'
                                  : '${visibleItems.length}개 과목',
                              style: TextStyle(color: muted),
                            ),
                        ],
                      );
                    }
                    if (index <= visibleItems.length) {
                      final item = visibleItems[index - 1];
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
                            selectedColor: colors.actionText,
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
                                ...detailLabels(item),
                              ].join(' · '),
                              style: TextStyle(color: muted, height: 1.6),
                            ),
                            trailing: widget.selectedId == item.id
                                ? Icon(
                                    Icons.check_circle,
                                    color: colors.actionText,
                                  )
                                : const Icon(Icons.chevron_right),
                          ),
                          const Divider(),
                        ],
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!loading &&
                            error == null &&
                            items.isNotEmpty &&
                            visibleItems.isEmpty)
                          EmptyPanel(
                            Icons.search_off_rounded,
                            '검색 결과가 없어요',
                            '다른 과목명이나 자격증 이름으로 검색해 보세요.',
                          ),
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
}
