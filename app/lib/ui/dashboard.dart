import 'dart:async';

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/study_timer.dart';
import '../data/subject_colors.dart';
import 'auth.dart';
import 'cert_info.dart';
import 'chat.dart';
import 'design.dart';
import 'planner.dart';
import 'plan_list.dart';
import 'plan_month_calendar.dart';
import 'replan.dart';
import 'schedule_editor.dart';
import 'study_records.dart';
import 'subject_color_picker.dart';
import 'today_study_progress.dart';
import 'whole_plan_editor.dart';

class Dashboard extends StatefulWidget {
  final Session session;
  Dashboard(this.session, {super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  int tab = 0;
  late Future<SavedPlan?> saved;
  late Future<GoalData> target;

  /// 계획이 많이 밀렸을 때 서버가 주는 재편성 추천 (없거나 읽지 못하면 null).
  late Future<ReplanAdvice?> advice;
  bool adviceHidden = false;
  late final fade = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 200),
    value: 1,
  );
  final chatKey = GlobalKey<ChatScreenState>();
  final planKey = GlobalKey<_PlanPageState>();
  final recordsKey = GlobalKey<StudyRecordsScreenState>();
  final studyTimer = ValueNotifier<StudyTimer?>(null);
  int studyRecordsRevision = 0;
  bool completingTask = false;

  /// [12-02] 홈에서 보고 있는 날짜 (null = 오늘). 주간 달력에서 날짜를 누르면 위쪽 진행률과 학습 목록이 그 날짜로 바뀐다.
  DateTime? homeDay;
  bool openingPlannedTimer = false;
  DateTime today = dayInSeoul();
  Timer? dayBoundary;
  late PassApi planAccount;
  SubjectColorPreferences? _colorPreferences;
  Map<String, String> _subjectColors = {};
  late Future<bool> _colorsReady;
  bool _editingSubjectColor = false;
  PassApi get api => widget.session.account!;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    planAccount = api;
    _loadSubjectColors();
    _load();
    scheduleDayBoundary();
  }

  void _load() {
    saved = api.saved();
    target = api.goal();
    // 추천은 부가 기능이라 읽지 못해도 홈을 막지 않는다.
    advice = api.replan().then<ReplanAdvice?>(
      (value) => value,
      onError: (Object _) => null,
    );
    adviceHidden = false;
  }

  void _loadSubjectColors() {
    final session = widget.session;
    final preferences = SubjectColorPreferences(
      session.drafts,
      session.origin,
      session.user!.id,
    );
    if (_colorPreferences?.key == preferences.key) return;
    _colorPreferences = preferences;
    _subjectColors = {};
    _colorsReady = _readSubjectColors(preferences);
  }

  Future<bool> _readSubjectColors(SubjectColorPreferences preferences) async {
    try {
      final restored = await preferences.read();
      if (mounted && identical(preferences, _colorPreferences)) {
        setState(() => _subjectColors = restored);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _editSubjectColor(StudyTask task, Color automatic) async {
    if (_editingSubjectColor || widget.session.accountActionsBlocked) return;
    final preferences = _colorPreferences!;
    final account = api;
    final subjectKey = SubjectColorPreferences.subjectKey(task);
    bool current() =>
        identical(preferences, _colorPreferences) &&
        identical(account, widget.session.account) &&
        !widget.session.accountActionsBlocked;

    _editingSubjectColor = true;
    try {
      if (!await _colorsReady) {
        if (!mounted || !current()) return;
        _colorsReady = _readSubjectColors(preferences);
        if (!await _colorsReady) {
          if (mounted && current()) toast(context, '과목 색상 불러오기 실패');
          return;
        }
      }
      if (!mounted || !current()) return;
      final selected = SubjectColorChoice.fromName(_subjectColors[subjectKey]);
      final choice = await showSubjectColorPicker(
        context,
        subject: task.subject,
        selected: selected,
        automatic: automatic,
      );
      if (choice == null || choice == selected || !mounted || !current()) {
        return;
      }
      final updated = {..._subjectColors};
      if (choice == SubjectColorChoice.standard) {
        updated.remove(subjectKey);
      } else {
        updated[subjectKey] = choice.name;
      }
      await preferences.save(updated);
      if (mounted && current()) setState(() => _subjectColors = updated);
    } catch (_) {
      if (mounted && current()) toast(context, '과목 색상 저장 실패');
    } finally {
      _editingSubjectColor = false;
    }
  }

  Future<void> openReplan(ReplanAdvice value) async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ReplanScreen(api, value)),
    );
    if (ok != true || !mounted) return;
    await refresh();
    if (mounted) toast(context, '일정 재편성 완료 · 이전 계획은 계획 목록에 보관');
  }

  Future<void> laterReplan() async {
    setState(() => adviceHidden = true);
    try {
      await api.dismissReplan();
      if (mounted) toast(context, '7일간 다시 묻지 않음');
    } catch (e) {
      if (!mounted) return;
      setState(() => adviceHidden = false);
      toast(context, friendly(e));
    }
  }

  @override
  void didUpdateWidget(Dashboard old) {
    super.didUpdateWidget(old);
    if (!identical(planAccount, api)) {
      planAccount = api;
      _loadSubjectColors();
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    fade.dispose();
    studyTimer.dispose();
    dayBoundary?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        widget.session.account != null) {
      refreshDay();
    }
  }

  void refreshDay() {
    setState(() {
      today = dayInSeoul();
      homeDay = null;
      _load();
    });
    scheduleDayBoundary();
  }

  void scheduleDayBoundary() {
    dayBoundary?.cancel();
    final next = DateTime.utc(
      today.year,
      today.month,
      today.day + 1,
    ).subtract(Duration(hours: 9));
    dayBoundary = Timer(next.difference(DateTime.now().toUtc()), () {
      if (mounted && widget.session.account != null) refreshDay();
    });
  }

  void selectTab(int i) {
    if (i == tab) return;
    // leaving or re-entering the home tab shows today again
    setState(() {
      tab = i;
      homeDay = null;
    });
    if (!MediaQuery.disableAnimationsOf(context)) fade.forward(from: 0);
  }

  /// [12-02] 배정 시간보다 일찍 끝낸 할 일을 완료로 표시한다: 배정 시간을 실제 공부한 시간으로 줄여
  /// 진행률이 100%가 되고, 공부 시간과 통계는 실제 값 그대로 남는다.
  Future<void> completeTask(SavedPlan plan, StudyTask task, int done) async {
    final id = task.id, planId = plan.id;
    // 서버가 센 기록(날짜와 상관없이)과 오늘 화면의 기록 중 큰 쪽을 실제 공부 시간으로 본다.
    final studied = done > task.done ? done : task.done;
    if (completingTask ||
        id == null ||
        planId == null ||
        task.completed ||
        studied < 1 ||
        studied >= task.minutes) {
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('학습 완료로 표시'),
        content: Text(
          '${task.subject} · 배정 ${durationLabel(task.minutes)} 중 ${durationLabel(studied)} 공부\n'
          '끝낸 것으로 표시 (진행률 100%)\n'
          '배정 시간과 공부 시간(${durationLabel(studied)})은 유지',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text('완료로 표시'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => completingTask = true);
    try {
      // 배정 시간도 공부 시간도 바꾸지 않고 완료 표시만 남긴다 → 진행률 100%, 통계는 실제 시간.
      await api.completePlanTask(planId, id);
      if (mounted) {
        toast(context, '${task.subject} 학습 완료 표시');
        await refresh();
      }
    } catch (e) {
      if (mounted) toast(context, friendly(e));
    } finally {
      if (mounted) setState(() => completingTask = false);
    }
  }

  /// [12-02] 오늘이 아닌 날짜를 골랐을 때: 그날의 전체 진행률과 과목별 진행률.
  /// 전체 진행률은 시간 기준이다 — (과목마다 배정 시간까지만 센 기록의 합) ÷ (그날 배정 시간의 합).
  /// 자격증이 여러 개여도 배정 시간이 긴 과목이 그만큼 더 반영된다.
  Widget _dayReview(
    SavedPlan plan,
    DateTime day,
    Map<String, Color> automaticColors,
  ) {
    final tasks = plan.assignedOn(day);
    final planned = tasks.fold<int>(0, (sum, t) => sum + t.minutes);
    // 공부 시간은 실제 기록, 진행률은 조기 완료한 분량까지 친다.
    final done = tasks.fold<int>(0, (sum, t) => sum + t.done);
    final credited = tasks.fold<int>(0, (sum, t) => sum + t.credited);
    final past = day.isBefore(today);
    final multipleExams = tasks.map((t) => t.exam).toSet().length > 1;
    return Column(
      key: const ValueKey('home-week-selected-day'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tasks.isEmpty)
          EmptyPanel(
            Icons.event_note_outlined,
            '계획된 학습 없음',
            '${shortDay(day)} 배정된 학습 없음',
          )
        else ...[
          TodayProgressSummary(
            heading: '${shortDay(day)} 전체 진행률',
            plannedMinutes: planned,
            studied: Duration(minutes: done > planned ? planned : done),
            credit: Duration(minutes: credited > done ? credited - done : 0),
          ),
          SizedBox(height: 32),
          Semantics(
            header: true,
            child: Text(
              past ? '${shortDay(day)}에 했어야 한 학습' : '${shortDay(day)}에 할 학습',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          for (final task in tasks)
            TaskTile(
              task,
              onDetails: () => showTaskDetails(context, task, onAsk: ask),
              subjectColor: SubjectColorChoice.fromName(
                _subjectColors[SubjectColorPreferences.subjectKey(task)],
              ),
              automaticColor:
                  automaticColors[SubjectColorPreferences.subjectKey(task)],
              progress: task.id == null
                  ? null
                  : (taskId: task.id!, time: Duration(minutes: task.done)),
              creditCompleted: true,
              showProgress: true,
              showExam: multipleExams,
            ),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => homeDay = null),
            icon: Icon(Icons.today_rounded, size: 18),
            label: Text('오늘로 돌아가기'),
          ),
        ),
      ],
    );
  }

  /// 오늘 이후에 배정된 할 일 중 가장 빠른 것 (없으면 null).
  StudyTask? _nextUpcoming(SavedPlan plan) {
    final days =
        plan.byDay.keys.where((d) => d.compareTo(isoDay(today)) > 0).toList()
          ..sort();
    for (final day in days) {
      for (final task in plan.byDay[day]!) {
        if (task.id != null && task.credited < task.minutes) return task;
      }
    }
    return null;
  }

  /// 미리 당겨 온 분량을 원래 날짜로 되돌린다. 그동안 기록한 시간은 그 할 일에 그대로 남는다.
  Future<void> returnPulledTask(SavedPlan plan, StudyTask task) async {
    final id = task.id, planId = plan.id, original = task.carriedFrom;
    if (completingTask || id == null || planId == null || original == null) {
      return;
    }
    setState(() => completingTask = true);
    try {
      await api.changePlanTask(planId, id, plan.version, date: original);
      if (mounted) {
        toast(context, '${task.subject} · ${shortDay(original)}로 되돌림');
        await refresh();
      }
    } catch (e) {
      if (mounted) toast(context, friendly(e));
    } finally {
      if (mounted) setState(() => completingTask = false);
    }
  }

  /// [12-02] 다음 분량 미리 하기: 다음에 배정된 할 일을 오늘로 당겨 온다.
  /// 당겨 온 뒤에는 오늘 할 일과 똑같다 — 타이머로 재고, 일찍 끝나면 "조기 학습 종료",
  /// 다 못 하면 한 만큼만 기록된다(남은 양은 밀린 시간으로 잡힌다).
  Future<void> pullNextTask(SavedPlan plan, StudyTask task) async {
    final id = task.id, planId = plan.id;
    if (completingTask || id == null || planId == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('다음 분량 오늘로 당기기'),
        content: Text(
          '${shortDay(task.date)} ${task.subject} ${durationLabel(task.minutes)} '
          // 원래 날짜가 오늘보다 앞이면(미뤄 둔 밀린 분량) 오늘 할 학습으로 들어온다.
          '${task.carriedFrom != null && task.carriedFrom!.isBefore(today) ? '오늘 학습 · 원래 ${shortDay(task.carriedFrom!)} 분량이라 오늘 진행률에 포함' : '오늘 미리 학습 · 오늘 진행률에서 제외\n다 못 끝내면 한 만큼만 기록 후 원래 날짜로 복귀'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text('오늘로 당기기'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => completingTask = true);
    try {
      await api.changePlanTask(planId, id, plan.version, date: today);
      if (mounted) {
        toast(context, '${task.subject} 오늘 할 학습에 추가');
        await refresh();
      }
    } catch (e) {
      if (mounted) toast(context, friendly(e));
    } finally {
      if (mounted) setState(() => completingTask = false);
    }
  }

  /// [12-02] 밀린 분량을 오늘로 가져온다 (오늘 할 학습의 맨 앞에 놓인다).
  Future<void> bringOverdueTask(SavedPlan plan, StudyTask task) async {
    final id = task.id, planId = plan.id;
    if (completingTask || id == null || planId == null) return;
    setState(() => completingTask = true);
    try {
      await api.bringPlanTaskToToday(planId, id);
      if (mounted) {
        toast(context, '밀린 ${task.subject} 오늘 맨 앞에 배치');
        await refresh();
      }
    } catch (e) {
      if (mounted) toast(context, friendly(e));
    } finally {
      if (mounted) setState(() => completingTask = false);
    }
  }

  /// [12-02] 밀린 분량을 남은 날에 다시 나눈다 (추천 기준에 못 미쳐도 사용자가 고르면 한다).
  Future<void> replanOverdue() async {
    if (completingTask) return;
    setState(() => completingTask = true);
    ReplanAdvice? found;
    try {
      found = await api.replan(force: true);
    } catch (e) {
      if (mounted) toast(context, friendly(e));
    } finally {
      if (mounted) setState(() => completingTask = false);
    }
    if (!mounted) return;
    if (found == null) {
      toast(context, '다시 나눌 분량 없음');
      return;
    }
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ReplanScreen(api, found!, force: true)),
    );
    if (ok != true || !mounted) return;
    await refresh();
    if (mounted) toast(context, '밀린 분량 재배정 완료 · 이전 계획은 계획 목록에 보관');
  }

  /// [12-02] 홈 맨 위의 "밀린 학습" 안내. 밀린 것이 없으면 null.
  ///  - 밀린 지 이틀까지: 오늘 분량 전에 먼저 하도록 권한다 ("먼저 하기"가 주 버튼).
  ///  - 사흘 넘게 밀림: 하루에 몰아서 하기 어려우므로 남은 날에 다시 나누기를 권한다.
  Widget? _overdueCard(SavedPlan plan) {
    final late = plan.overdue(today);
    if (plan.id == null || late.isEmpty) return null;
    final oldest = late.first;
    final total = late.fold<int>(0, (n, t) => n + t.minutes - t.credited);
    final days = today.difference(oldest.date).inDays;
    final stale = days >= 3;
    final bring = completingTask ? null : () => bringOverdueTask(plan, oldest);
    final again = completingTask ? null : replanOverdue;
    final bringLabel = Text('먼저 하기 · ${oldest.subject}');
    final againLabel = Text('남은 날에 다시 나누기');
    return Padding(
      padding: EdgeInsets.only(top: 12),
      child: Semantics(
        container: true,
        label: '밀린 학습 안내',
        child: Pane(
          key: ValueKey('home-overdue-card'),
          color: pal.warm,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.history_toggle_off_rounded,
                    size: 19,
                    color: amber,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '밀린 학습 ${late.length}개 · ${durationLabel(total)}',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 8),
              Text(
                stale
                    ? '${shortDay(oldest.date)}부터 $days일째 밀림 · '
                          '남은 날에 다시 나누기 권장'
                    : '오늘 분량보다 먼저 하기 권장 · ${shortDay(oldest.date)} '
                          '${oldest.subject} (남은 ${durationLabel(oldest.minutes - oldest.credited)})',
                style: TextStyle(fontSize: 13, height: 1.55),
              ),
              SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: stale
                    ? [
                        FilledButton(onPressed: again, child: againLabel),
                        TextButton(onPressed: bring, child: bringLabel),
                      ]
                    : [
                        FilledButton(onPressed: bring, child: bringLabel),
                        TextButton(onPressed: again, child: againLabel),
                      ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> openPlannedTimer(SavedPlan plan, StudyTask task) async {
    final records = recordsKey.currentState;
    if (openingPlannedTimer || records == null) return;
    setState(() => openingPlannedTimer = true);
    final source = saved;
    final account = api;
    bool isCurrent() =>
        mounted &&
        tab == 0 &&
        identical(saved, source) &&
        identical(widget.session.account, account);
    try {
      if (await records.selectPlannedTask(plan, task, isCurrent: isCurrent) &&
          isCurrent()) {
        records.showTimer();
        selectTab(2);
      }
    } catch (e) {
      if (mounted && isCurrent()) toast(context, friendly(e));
    } finally {
      if (mounted) setState(() => openingPlannedTimer = false);
    }
  }

  Future<void> editSchedule(
    SavedPlan plan, {
    StudyTask? task,
    bool moveOnly = false,
  }) async {
    final account = api;
    final result = await showScheduleEditor(
      context,
      account,
      plan,
      task: task,
      moveOnly: moveOnly,
    );
    if (result != null &&
        mounted &&
        identical(widget.session.account, account)) {
      await refresh();
    }
  }

  Future<void> editWholePlan(SavedPlan plan) async {
    final account = api;
    final id = plan.id;
    if (id == null) return;
    final edited = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => WholePlanEditor(account, id)),
    );
    if (edited == true &&
        mounted &&
        identical(widget.session.account, account)) {
      await refresh();
      if (mounted && identical(widget.session.account, account)) {
        toast(context, '전체 학습계획 수정 완료');
      }
    }
  }

  void openLearningPlan({DateTime? day}) {
    if (day != null) planKey.currentState?.showCalendarOn(day);
    selectTab(1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && tab == 1) planKey.currentState?.showOverview();
    });
  }

  Future<void> refresh() async {
    setState(_load);
    try {
      await Future.wait([saved.then<void>((_) {}), target.then<void>((_) {})]);
    } catch (_) {
      // The affected section provides its own retry action.
    }
  }

  Future<void> create({int? certId}) async {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    final account = api;
    final ok = await Navigator.push<PlanSaveResult>(
      context,
      MaterialPageRoute(
        builder: (_) => PlannerScreen(
          account,
          draftRepository: widget.session.planDraft,
          initialCertId: certId,
          onDefaultsChanged: (updatedGoal) {
            if (!mounted || !identical(widget.session.account, account)) return;
            setState(() {
              target = updatedGoal;
            });
          },
        ),
      ),
    );
    if (mounted && ok != null) {
      selectTab(1);
      await refresh();
      if (mounted) {
        final message = ok.activated
            ? '학습계획 저장 및 적용 완료'
            : '계획 목록에 저장 · 저장한 계획에서 사용 가능';
        toast(context, ok.draftCleared ? message : '$message (기기 초안 정리 실패)');
      }
    }
  }

  void ask(String message) {
    selectTab(3);
    chatKey.currentState?.prepareQuestion(message);
  }

  static final names = ['홈', '학습계획', '기록', '학습 상담', '내 정보'];
  static final navigation = [
    (
      tab: 1,
      item: NavigationDestination(
        icon: Icon(Icons.calendar_today_outlined),
        selectedIcon: Icon(Icons.calendar_month_rounded),
        label: '학습계획',
      ),
    ),
    (
      tab: 2,
      item: NavigationDestination(
        icon: Icon(Icons.history_outlined),
        selectedIcon: Icon(Icons.history_rounded),
        label: '기록',
      ),
    ),
    (
      tab: 0,
      item: NavigationDestination(
        icon: Icon(Icons.home_outlined),
        selectedIcon: Icon(Icons.home_rounded),
        label: '홈',
      ),
    ),
    (
      tab: 3,
      item: NavigationDestination(
        icon: Icon(Icons.chat_bubble_outline_rounded),
        selectedIcon: Icon(Icons.chat_bubble_rounded),
        label: '상담',
      ),
    ),
    (
      tab: 4,
      item: NavigationDestination(
        icon: Icon(Icons.person_outline_rounded),
        selectedIcon: Icon(Icons.person_rounded),
        label: '내 정보',
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: tab == 0 ? Brand(useLauncherIcon: true) : Text(names[tab]),
      actions: [
        if (tab == 1) ...[
          IconButton(
            tooltip: '저장한 계획 목록',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PlanListScreen(api, onChanged: refresh),
              ),
            ),
            icon: Icon(Icons.list_alt_rounded, size: 22),
          ),
          if (MediaQuery.sizeOf(context).width >= 360 &&
              MediaQuery.textScalerOf(context).scale(14) <= 20)
            Tooltip(
              message: '새 계획 만들기',
              child: TextButton.icon(
                onPressed: create,
                icon: Icon(Icons.add_rounded, size: 18),
                label: Text('새 계획'),
              ),
            )
          else
            IconButton(
              tooltip: '새 계획 만들기',
              onPressed: create,
              icon: Icon(Icons.add_rounded),
            ),
          FutureBuilder<SavedPlan?>(
            future: saved,
            builder: (context, snapshot) {
              final plan = snapshot.data;
              if (snapshot.hasError || plan == null || !plan.canEditSchedule) {
                return SizedBox.shrink();
              }
              return PopupMenuButton<_PlanEditAction>(
                tooltip: '계획 수정',
                enabled: snapshot.connectionState == ConnectionState.done,
                icon: Icon(Icons.edit_outlined, color: blue),
                onSelected: (action) => switch (action) {
                  _PlanEditAction.whole => editWholePlan(plan),
                  _PlanEditAction.period => editSchedule(plan),
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: _PlanEditAction.whole,
                    child: Text('전체 계획 수정'),
                  ),
                  PopupMenuItem(
                    value: _PlanEditAction.period,
                    child: Text('계획 기간 수정'),
                  ),
                ],
              );
            },
          ),
        ],
        if (tab == 3)
          IconButton(
            tooltip: '지난 대화',
            onPressed: () => chatKey.currentState?.openHistory(),
            icon: Icon(Icons.history_rounded, size: 22),
          ),
        if (tab == 3)
          IconButton(
            tooltip: '새 대화',
            onPressed: () => chatKey.currentState?.newChat(),
            icon: Icon(Icons.edit_square, size: 21),
          ),
        SizedBox(width: 6),
      ],
    ),
    body: SafeArea(
      child: FadeTransition(
        opacity: fade,
        child: FutureBuilder<SavedPlan?>(
          future: saved,
          builder: (context, snapshot) => _tabs(snapshot),
        ),
      ),
    ),
    bottomNavigationBar: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: line)),
      ),
      child: NavigationBar(
        height: MediaQuery.textScalerOf(context).scale(12) > 16 ? 104 : 76,
        selectedIndex: navigation.indexWhere((entry) => entry.tab == tab),
        onDestinationSelected: (index) {
          final i = navigation[index].tab;
          if (i == 1 && i == tab) planKey.currentState?.showOverview();
          if (i == 2) recordsKey.currentState?.showTimer();
          selectTab(i);
        },
        destinations: [for (final entry in navigation) entry.item],
      ),
    ),
  );
  Widget _plans(
    AsyncSnapshot<SavedPlan?> snap,
    Color? Function(StudyTask) colorForSubject,
    Map<StudyTask, TaskProgress>? todayProgress,
    Widget? progressStatus,
  ) => _PlanPage(
    key: planKey,
    plan: snap.data,
    loading: snap.connectionState != ConnectionState.done,
    error: snap.error,
    refresh: refresh,
    onCreate: create,
    onAsk: ask,
    onEditTask: (plan, task) => editSchedule(plan, task: task),
    colorForSubject: colorForSubject,
    todayProgress: todayProgress,
    progressStatus: progressStatus,
  );

  Widget _error(Object error) => ScrollBody(
    refresh: refresh,
    children: [
      EmptyPanel(
        Icons.cloud_off_outlined,
        '계획 불러오기 실패',
        friendly(error),
        action: '다시 시도',
        onTap: refresh,
      ),
    ],
  );
  Widget _tabs(AsyncSnapshot<SavedPlan?> snapshot) {
    final plan = snapshot.connectionState == ConnectionState.done
        ? snapshot.data
        : null;
    final automaticColors = automaticSubjectColors(
      plan?.byDay.values
              .expand((day) => day)
              .map(SubjectColorPreferences.subjectKey) ??
          [],
      _colorPreferences!.key,
    );
    Color? colorForKey(String key) =>
        SubjectColorChoice.fromName(_subjectColors[key]).color ??
        automaticColors[key];
    final hasSubjectColors =
        automaticColors.isNotEmpty || _subjectColors.isNotEmpty;
    final tasksById = {
      if (plan != null)
        for (final day in plan.byDay.values)
          for (final task in day) ?task.id: task,
    };

    final records = StudyRecordsScreen(
      widget.session,
      key: recordsKey,
      active: tab == 2,
      onOpenTimer: () => selectTab(2),
      onTimerBound: (timer) => studyTimer.value = timer,
      // [12-02] 기록을 저장하면서 계획이 바뀔 수 있다(미리 한 분량을 원래 날짜로 되돌림) → 계획도 다시 읽는다.
      onRecordsChanged: () {
        setState(() => studyRecordsRevision++);
        unawaited(refresh());
      },
      colorForRecord: hasSubjectColors
          ? (record) {
              if (record.planId != null && record.planId != plan?.id) {
                return null;
              }
              final task = tasksById[record.taskId];
              final name = record.subjectName?.trim();
              if (task == null ||
                  name != null &&
                      name.isNotEmpty &&
                      name != task.subject.trim()) {
                return null;
              }
              return colorForKey(SubjectColorPreferences.subjectKey(task));
            }
          : null,
      colorForSubject: (task) {
        final name = task.subjectName;
        if (name == null || name.trim().isEmpty) return null;
        final key = SubjectColorPreferences.keyForNames(
          task.certificationName,
          name,
        );
        return colorForKey(key);
      },
    );
    final chat = ChatScreen(api, key: chatKey, onPlanSaved: refresh);
    final profile = ProfileScreen(
      widget.session,
      prepareWithdrawal: () async =>
          await recordsKey.currentState?.prepareForWithdrawal() ?? false,
    );
    // 오늘 전체 진행률은 오늘 원래 분량만 센다. 미리 당겨 온 분량은 따로 보여 준다.
    final plannedMinutes = (plan?.on(today) ?? <StudyTask>[])
        .where((task) => !task.pulledAhead)
        .fold(0, (sum, task) => sum + task.minutes);

    Widget pages(
      Map<StudyTask, TaskProgress>? studied,
      Widget? summary,
      Widget? status,
    ) => IndexedStack(
      index: tab,
      children: [
        _home(snapshot, automaticColors, studied, summary, status),
        _plans(
          snapshot,
          (task) => colorForKey(SubjectColorPreferences.subjectKey(task)),
          studied,
          status,
        ),
        records,
        chat,
        profile,
      ],
    );
    return ValueListenableBuilder(
      valueListenable: studyTimer,
      builder: (context, timer, _) => TodayStudyProgress(
        api: api,
        plan: plan?.id != null && plannedMinutes > 0 ? plan : null,
        day: today,
        plannedMinutes: plannedMinutes,
        refreshSignal: (saved, studyRecordsRevision),
        timer: timer,
        builder: pages,
      ),
    );
  }

  Widget _home(
    AsyncSnapshot<SavedPlan?> snap,
    Map<String, Color> automaticColors,
    Map<StudyTask, TaskProgress>? studied,
    Widget? summary,
    Widget? progressStatus,
  ) => FutureBuilder<GoalData>(
    future: target,
    builder: (context, goalSnap) {
      if (snap.connectionState != ConnectionState.done) {
        return LoadingPanel();
      }
      if (snap.hasError) return _error(snap.error!);
      final plan = snap.data;
      final tasks = plan?.on(today) ?? [];
      final plannedMinutes = tasks
          .where((t) => !t.pulledAhead)
          .fold<int>(0, (sum, task) => sum + task.minutes);

      Widget taskList() {
        if (plan == null) return SizedBox.shrink();
        final viewDay = homeDay;
        if (viewDay != null && viewDay != today) {
          return _dayReview(plan, viewDay, automaticColors);
        }
        final overdueCard = _overdueCard(plan);
        if (tasks.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?overdueCard,
              EmptyPanel(
                Icons.event_note_outlined,
                '계획된 학습 없음',
                '다른 날짜의 과목은 이번 주 학습에서 확인',
              ),
            ],
          );
        }

        // Preserve an open measurement. Otherwise offer the first item with time left.
        final clock = studyTimer.value;
        final current = clock?.task;
        final currentId =
            current != null &&
                current.planId == plan.id &&
                current.scheduledDate == today &&
                (clock!.phase == StudyTimerPhase.running ||
                    clock.elapsed > Duration.zero)
            ? current.id
            : null;
        final resumable = tasks
            .where(
              (task) =>
                  currentId != null &&
                  (task.id == currentId || studied?[task]?.taskId == currentId),
            )
            .firstOrNull;
        // 밀린 분량을 오늘로 가져온 것이 있으면 그것부터 한다.
        final next =
            resumable ??
            [
              ...tasks.where((t) => t.broughtForward),
              ...tasks.where((t) => !t.broughtForward),
            ].where((task) {
              if (task.completed) return false;
              final time = studied?[task]?.time;
              return time == null || time < Duration(minutes: task.minutes);
            }).firstOrNull;
        final multipleExams = tasks.map((t) => t.exam).toSet().length > 1;
        Widget tile(StudyTask task) {
          final key = SubjectColorPreferences.subjectKey(task);
          final automatic = automaticColors[key]!;
          return TaskTile(
            task,
            onTap: openingPlannedTimer
                ? null
                : () => openPlannedTimer(plan, task),
            onDetails: () => showTaskDetails(context, task, onAsk: ask),
            onColor: () => _editSubjectColor(task, automatic),
            subjectColor: SubjectColorChoice.fromName(_subjectColors[key]),
            automaticColor: automatic,
            onMove: plan.id != null && task.id != null
                ? () => editSchedule(plan, task: task, moveOnly: true)
                : null,
            // 기록을 읽은 뒤(studied != null), 공부한 기록이 있고 배정 시간을 아직 다 채우지 않은 할 일에만 보인다.
            onComplete:
                plan.id != null &&
                    task.id != null &&
                    studied != null &&
                    !task.completed &&
                    (studied[task]?.time.inMinutes ?? 0) >= 1 &&
                    (studied[task]?.time.inMinutes ?? 0) < task.minutes
                ? () => completeTask(
                    plan,
                    task,
                    studied[task]?.time.inMinutes ?? 0,
                  )
                : null,
            progress: studied?[task],
            showProgress: plan.id != null,
            showExam: multipleExams,
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            summary ?? TodayProgressSummary(plannedMinutes: plannedMinutes),
            if (progressStatus != null)
              Padding(padding: EdgeInsets.only(top: 8), child: progressStatus),
            ?overdueCard,
            SizedBox(height: 32),
            Semantics(
              header: true,
              child: Text(
                '오늘 할 학습',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            if (tasks.any((t) => t.broughtForward))
              HelpText('밀린 분량 맨 앞 배치 · 오늘 진행률에 포함'),
            if (next != null && !next.pulledAhead) tile(next),
            for (final task in tasks)
              if (task != next && !task.pulledAhead) tile(task),
            // [12-02] 미리 당겨 온 분량: 오늘 전체 진행률에는 넣지 않고 따로 진행률을 보여 준다.
            if (tasks.any((t) => t.pulledAhead)) ...[
              SizedBox(height: 18),
              Text(
                '미리 하는 분량',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
              HelpText('오늘 진행률에서 제외'),
              for (final task in tasks)
                if (task.pulledAhead) ...[
                  tile(task),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: completingTask
                          ? null
                          : () => returnPulledTask(plan, task),
                      child: Text('${shortDay(task.carriedFrom!)}로 되돌리기'),
                    ),
                  ),
                ],
            ],
            // [12-02] 오늘 분량(미리 하는 분량 포함)을 다 했거나 오늘 할 일이 없으면 다음 분량을 당겨 올 수 있다.
            if (plan.id != null &&
                studied != null &&
                tasks.every(
                  (t) =>
                      t.completed ||
                      (studied[t]?.time.inMinutes ?? 0) >= t.minutes,
                ))
              if (overdueCard == null)
                if (_nextUpcoming(plan) case final upcoming?)
                  Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: OutlinedButton.icon(
                      key: ValueKey('home-pull-next-task'),
                      onPressed: completingTask
                          ? null
                          : () => pullNextTask(plan, upcoming),
                      icon: Icon(Icons.fast_forward_rounded, size: 18),
                      label: Text(
                        '다음 분량 미리 하기 · ${upcoming.subject} ${durationLabel(upcoming.minutes)}',
                      ),
                    ),
                  ),
          ],
        );
      }

      return ScrollBody(
        key: PageStorageKey('home-scroll'),
        refresh: refresh,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Text(
                '${shortDay(today)} ${weekdays[today.weekday - 1]}요일',
                style: TextStyle(color: muted, fontWeight: FontWeight.w600),
              ),
              if (goalSnap.data?.examDate case final DateTime examDate)
                _HomeGoal(
                  name: goalSnap.data!.examLabel,
                  examDate: examDate,
                  today: today,
                  onTap: openLearningPlan,
                ),
            ],
          ),
          SizedBox(height: 8),
          if (plan == null)
            EmptyPanel(
              Icons.auto_stories_outlined,
              '합격을 향한 첫 계획',
              '시험과 공부 시간을 정하면 오늘 할 학습 표시',
              action: '학습계획 만들기',
              onTap: create,
            )
          else ...[
            taskList(),
            SizedBox(height: 20),
            _HomeWeekSchedule(
              plan: plan,
              today: today,
              selected: homeDay ?? today,
              onSelect: (day) =>
                  setState(() => homeDay = day == today ? null : day),
              onOpenSchedule: (day) => openLearningPlan(day: day),
              subjectColor: (task) {
                final key = SubjectColorPreferences.subjectKey(task);
                return SubjectColorChoice.fromName(_subjectColors[key]).color ??
                    automaticColors[key];
              },
            ),
          ],
          SizedBox(height: 8),
          if (goalSnap.hasError)
            TextButton.icon(
              onPressed: refresh,
              icon: Icon(Icons.refresh_rounded),
              label: Text('목표 다시 불러오기'),
            )
          else if (goalSnap.hasData &&
              goalSnap.data?.examDate == null &&
              plan != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: create,
                icon: Icon(Icons.flag_outlined, size: 18),
                label: Text('새 계획에서 목표 정하기'),
              ),
            ),
          if (plan != null && !adviceHidden)
            FutureBuilder<ReplanAdvice?>(
              future: advice,
              builder: (context, found) => found.data == null
                  ? SizedBox.shrink()
                  : ReplanCard(
                      found.data!,
                      onOpen: () => openReplan(found.data!),
                      onLater: laterReplan,
                    ),
            ),
          // [11-26] 지원 자격증 정보 메뉴 (읽지 못하면 숨김)
          SizedBox(height: 12),
          SupportedCertsSection(api, onPlan: (id) => create(certId: id)),
        ],
      );
    },
  );
}

class _HomeGoal extends StatelessWidget {
  final String name;
  final DateTime examDate, today;
  final VoidCallback onTap;
  _HomeGoal({
    required this.name,
    required this.examDate,
    required this.today,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final delta = examDate.difference(today).inDays;
    final label = delta == 0
        ? 'D-DAY'
        : delta > 0
        ? 'D-$delta'
        : 'D+${-delta}';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: 48),
          child: Wrap(
            runAlignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Text(name, style: TextStyle(fontWeight: FontWeight.w700)),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: line,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: Color(0xff675747),
                      fontWeight: FontWeight.w700,
                      fontSize: 11,
                    ),
                  ),
                ),
              ),
              if (delta < 0) HelpText('목표일 지남'),
            ],
          ),
        ),
      ),
    );
  }
}

class WeekStrip extends StatelessWidget {
  final DateTime selected, today;
  final SavedPlan? plan;
  final ValueChanged<DateTime> change;
  WeekStrip({
    super.key,
    required this.selected,
    required this.today,
    required this.plan,
    required this.change,
  });
  @override
  Widget build(BuildContext context) {
    final mon = plusDays(selected, 1 - selected.weekday);
    final period = mon.month == plusDays(mon, 6).month
        ? '${mon.year}년 ${mon.month}월'
        : '${shortDay(mon)} – ${shortDay(plusDays(mon, 6))}';
    final previous = IconButton(
      tooltip: '이전 주',
      onPressed: () => change(plusDays(selected, -7)),
      icon: Icon(Icons.chevron_left_rounded, size: 21),
    );
    final next = IconButton(
      tooltip: '다음 주',
      onPressed: () => change(plusDays(selected, 7)),
      icon: Icon(Icons.chevron_right_rounded, size: 21),
    );
    final now = TextButton(
      onPressed: () => change(today),
      child: Text('오늘', style: TextStyle(fontSize: 13)),
    );
    final title = Text(
      period,
      textAlign: TextAlign.center,
      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    );
    return Column(
      children: [
        if (MediaQuery.textScalerOf(context).scale(14) > 20)
          Column(
            children: [
              title,
              Row(children: [previous, Spacer(), now, Spacer(), next]),
            ],
          )
        else
          Row(
            children: [
              previous,
              Expanded(child: title),
              now,
              next,
            ],
          ),
        SizedBox(height: 8),
        HorizontalChoices(
          key: ValueKey(isoDay(mon)),
          selectedIndex: selected.weekday - 1,
          children: List.generate(7, (i) {
            final d = plusDays(mon, i),
                on = d == selected,
                has = plan?.on(d).isNotEmpty ?? false,
                isToday = d == today;
            return Semantics(
              key: ValueKey('week-day-${isoDay(d)}'),
              button: true,
              selected: on,
              onTap: () => change(d),
              label:
                  '${shortDay(d)} ${weekdays[i]}요일${isToday ? ', 오늘' : ''}${has ? ', 계획 있음' : ''}',
              child: ExcludeSemantics(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 2),
                  child: Material(
                    color: on ? blue : Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => change(d),
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          children: [
                            Text(
                              weekdays[i],
                              style: TextStyle(
                                fontSize: 12,
                                color: on ? Colors.white : muted,
                              ),
                            ),
                            SizedBox(height: 6),
                            Text(
                              '${d.day}',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: on
                                    ? Colors.white
                                    : isToday
                                    ? blue
                                    : ink,
                              ),
                            ),
                            SizedBox(height: 6),
                            Container(
                              width: 4,
                              height: 4,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: has
                                    ? (on ? Colors.white : blue)
                                    : Colors.transparent,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
        SizedBox(height: 4),
      ],
    );
  }
}

enum _TaskAction { complete, move, details, color }

/// [11-29] 홈 주간 일정: 월~일 7칸에 날짜와 그날 계획 시간. 날짜를 누르면 그날 학습을 아래에 보여 준다
class _HomeWeekSchedule extends StatefulWidget {
  final SavedPlan plan;
  final DateTime today;
  final Color? Function(StudyTask) subjectColor;
  final ValueChanged<DateTime> onOpenSchedule;

  /// 보고 있는 날짜와, 날짜를 바꿨을 때 알릴 곳 (홈 화면이 위쪽 진행률·학습 목록을 그 날짜로 바꾼다).
  final DateTime selected;
  final ValueChanged<DateTime> onSelect;

  _HomeWeekSchedule({
    required this.plan,
    required this.today,
    required this.selected,
    required this.onSelect,
    required this.subjectColor,
    required this.onOpenSchedule,
  });

  @override
  State<_HomeWeekSchedule> createState() => _HomeWeekScheduleState();
}

class _HomeWeekScheduleState extends State<_HomeWeekSchedule> {
  DateTime get selected => widget.selected;

  @override
  void didUpdateWidget(_HomeWeekSchedule oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 계획이 바뀌면 오늘로 돌아간다.
    if (oldWidget.plan.id != widget.plan.id && selected != widget.today) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSelect(widget.today);
      });
    }
  }

  static DateTime _monday(DateTime d) => plusDays(d, 1 - d.weekday);

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final today = widget.today;
    final mon = _monday(selected);
    final thisWeek = mon == _monday(today);
    final scheduleKey = ValueKey('home-open-schedule');
    return Container(
      key: PageStorageKey('home-week-schedule'),
      padding: EdgeInsets.only(top: 16, bottom: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    thisWeek ? '이번 주 학습' : '주간 학습',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              TextButton(
                key: scheduleKey,
                onPressed: () => widget.onOpenSchedule(
                  PlanMonthCalendar.dateInPlan(plan, selected),
                ),
                style: TextButton.styleFrom(foregroundColor: ink),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('전체 일정'),
                    Icon(Icons.chevron_right_rounded, size: 20),
                  ],
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${shortDay(mon)} – ${shortDay(plusDays(mon, 6))}',
                  style: TextStyle(color: muted, fontSize: 14),
                ),
              ),
              IconButton(
                tooltip: '이전 주',
                visualDensity: VisualDensity.compact,
                onPressed: () => widget.onSelect(plusDays(selected, -7)),
                icon: Icon(Icons.chevron_left_rounded, size: 20),
              ),
              if (!thisWeek)
                TextButton(
                  onPressed: () => widget.onSelect(today),
                  child: Text('오늘', style: TextStyle(fontSize: 13)),
                ),
              IconButton(
                tooltip: '다음 주',
                visualDensity: VisualDensity.compact,
                onPressed: () => widget.onSelect(plusDays(selected, 7)),
                icon: Icon(Icons.chevron_right_rounded, size: 20),
              ),
            ],
          ),
          SizedBox(height: 8),
          Row(
            children: List.generate(7, (i) {
              final d = plusDays(mon, i);
              final minutes = plan
                  .assignedOn(d)
                  .fold<int>(0, (sum, task) => sum + task.minutes);
              final isToday = d == today, isSelected = d == selected;
              return Expanded(
                child: Semantics(
                  key: ValueKey('home-week-day-${isoDay(d)}'),
                  button: true,
                  selected: isSelected,
                  label:
                      '${shortDay(d)} ${weekdays[i]}요일${isToday ? ', 오늘' : ''}'
                      '${minutes > 0 ? ', ${durationLabel(minutes)}' : ', 계획 없음'}',
                  child: ExcludeSemantics(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => widget.onSelect(d),
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          children: [
                            Text(
                              weekdays[i],
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: ink,
                              ),
                            ),
                            SizedBox(height: 8),
                            Container(
                              width: 34,
                              height: 34,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isSelected && !isToday
                                    ? pale
                                    : Colors.transparent,
                                border: isToday
                                    ? Border.all(color: blue, width: 2)
                                    : null,
                              ),
                              child: Text(
                                '${d.day}',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: minutes > 0 || isToday
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                  color: ink,
                                ),
                              ),
                            ),
                            SizedBox(height: 6),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                minutes > 0 ? durationLabel(minutes) : '–',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: minutes > 0
                                      ? FontWeight.w700
                                      : FontWeight.w400,
                                  color: minutes > 0 ? ink : muted,
                                ),
                              ),
                            ),
                            // [12-02] 그날의 진도율. 지난 날·오늘은 항상, 앞날은 미리 한 기록이 있을 때만 보인다.
                            SizedBox(
                              height: 18,
                              child: () {
                                final percent = plan.assignedPercentOn(d);
                                if (percent == null ||
                                    d.isAfter(today) && percent == 0) {
                                  return null;
                                }
                                return Text(
                                  '$percent%',
                                  key: ValueKey(
                                    'home-week-percent-${isoDay(d)}',
                                  ),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: percent >= 100
                                        ? green
                                        : percent == 0
                                        ? amber
                                        : blue,
                                  ),
                                );
                              }(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

/// [12-02] 학습계획 목록의 날짜 줄에 붙이는 진도율 (" · 50%"). 지난 날·오늘은 항상, 앞날은 미리 한 기록이 있을 때만.
String _dayPercent(SavedPlan plan, DateTime day) {
  final percent = plan.percentOn(day);
  if (percent == null || day.isAfter(dayInSeoul()) && percent == 0) return '';
  return ' · $percent%';
}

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
  });

  Widget? actions() {
    if (onMove != null || onColor != null || onComplete != null) {
      return PopupMenuButton<_TaskAction>(
        key: ValueKey('planned-task-actions-${task.id}'),
        tooltip: '${task.subject} 메뉴',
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
    final subject = Text(
      task.subject,
      style: TextStyle(
        fontSize: 17,
        height: 1.35,
        fontWeight: FontWeight.w700,
        letterSpacing: -.3,
      ),
    );
    return Material(
      color: Colors.transparent,
      child: Semantics(
        hint: onTap == null ? null : '타이머 열기',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          highlightColor: (color ?? blue).withValues(alpha: .09),
          splashColor: (color ?? blue).withValues(alpha: .14),
          child: Container(
            constraints: BoxConstraints(minHeight: 48),
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                if (color != null) ...[
                  SubjectColorDot(
                    color,
                    size: 12,
                    label: '과목 색상 ${subjectColor.labelFor(color)}',
                    markerKey: ValueKey('today-task-color-${task.id}'),
                  ),
                  SizedBox(width: 10),
                ],
                Expanded(
                  child: showBar
                      ? StudyProgressBar(
                          barKey: progress != null || task.id != null
                              ? ValueKey(
                                  'today-task-progress-${progress?.taskId ?? task.id}',
                                )
                              : ObjectKey(task),
                          compact: true,
                          label: '${task.subject} 진행률',
                          studied: progress?.time,
                          plannedMinutes: task.minutes,
                          // 조기 완료한 할 일은 남은 시간을 진행률에 쳐서 100%로 보인다 (공부 시간은 실제 값).
                          credit: task.completed && progress != null
                              ? Duration(
                                  minutes:
                                      progress!.time.inMinutes >= task.minutes
                                      ? 0
                                      : task.minutes - progress!.time.inMinutes,
                                )
                              : Duration.zero,
                          detail: '',
                          trackColor: color == null
                              ? line
                              : subjectColorTrack(color),
                          fillColor: color,
                          header: (percent) => Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    subject,
                                    if (showExam) HelpText(task.exam),
                                  ],
                                ),
                              ),
                              SizedBox(width: 8),
                              Text(
                                percent,
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            subject,
                            HelpText(
                              '${task.exam} · 배정 ${durationLabel(task.minutes)}',
                            ),
                          ],
                        ),
                ),
                ?menu,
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

enum _PlanEditAction { whole, period }

class _PlanPage extends StatefulWidget {
  final SavedPlan? plan;
  final bool loading;
  final Object? error;
  final Future<void> Function() refresh;
  final VoidCallback onCreate;
  final ValueChanged<String> onAsk;
  final void Function(SavedPlan, StudyTask) onEditTask;
  final Color? Function(StudyTask) colorForSubject;
  final Map<StudyTask, TaskProgress>? todayProgress;
  final Widget? progressStatus;
  _PlanPage({
    super.key,
    required this.plan,
    required this.loading,
    required this.error,
    required this.refresh,
    required this.onCreate,
    required this.onAsk,
    required this.onEditTask,
    required this.colorForSubject,
    required this.todayProgress,
    required this.progressStatus,
  });
  @override
  State<_PlanPage> createState() => _PlanPageState();
}

class _PlanPageState extends State<_PlanPage> {
  bool calendarList = false;
  DateTime selected = dayInSeoul();
  final scroll = ScrollController();
  void showCalendarOn(DateTime day) {
    if (!calendarList && selected == day) return;
    setState(() {
      selected = day;
      calendarList = false;
    });
  }

  void showOverview() {
    if (!scroll.hasClients) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      scroll.jumpTo(0);
      return;
    }
    scroll.animateTo(
      0,
      duration: Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  @override
  void dispose() {
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.plan;
    if (widget.error != null || p == null) {
      return ScrollBody(
        key: PageStorageKey('plan-scroll'),
        controller: scroll,
        refresh: widget.refresh,
        children: [
          if (widget.loading)
            Pane(
              child: Column(
                children: [
                  LinearProgressIndicator(semanticsLabel: '계획을 불러오는 중'),
                  SizedBox(height: 16),
                  HelpText('저장된 계획 불러오는 중'),
                ],
              ),
            )
          else if (widget.error != null)
            EmptyPanel(
              Icons.cloud_off_outlined,
              '계획 불러오기 실패',
              friendly(widget.error!),
              action: '다시 시도',
              onTap: widget.refresh,
            )
          else
            EmptyPanel(
              Icons.calendar_month_outlined,
              '저장한 계획 없음',
              '공부할 요일·시간 선택 후 미리보기에서 일정 확인',
              action: '학습계획 만들기',
              onTap: widget.onCreate,
            ),
        ],
      );
    }
    final today = dayInSeoul();
    final keys = p.byDay.keys.toList()..sort();
    final calendarDay = PlanMonthCalendar.dateInPlan(p, selected);
    final visible = calendarList
        ? keys
        : [if (p.on(calendarDay).isNotEmpty) isoDay(calendarDay)];
    final status = today.isBefore(p.start)
        ? '시작 예정'
        : today.isAfter(p.end)
        ? '학습 기간 종료'
        : '학습 기간 중';
    final dayLabel = p.start.year == today.year && p.end.year == today.year
        ? shortDay
        : isoDay;
    return WidthLimit(
      child: RefreshIndicator(
        onRefresh: widget.refresh,
        child: ListView.builder(
          key: PageStorageKey('plan-scroll'),
          controller: scroll,
          physics: AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(20, 12, 20, 28),
          itemCount: visible.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PageTitle(
                    p.name.trim().isNotEmpty ? p.name : '나의 학습계획',
                    eyebrow: '저장된 학습계획',
                    eyebrowIcon: p.ai ? Icons.auto_awesome : null,
                    description:
                        '${dayLabel(p.start)} – ${dayLabel(p.end)} · $status',
                  ),
                  if (!p.canEditSchedule && p.byDay.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: HelpText(scheduleServerMessage),
                    ),
                  SizedBox(height: 16),
                  if (!calendarList) Divider(),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          calendarList ? '날짜별 학습' : '월간 일정',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: calendarList ? '달력으로 보기' : '목록으로 보기',
                        child: TextButton.icon(
                          onPressed: () =>
                              setState(() => calendarList = !calendarList),
                          icon: Icon(
                            calendarList
                                ? Icons.calendar_month_outlined
                                : Icons.view_list_outlined,
                            size: 20,
                          ),
                          label: Text(calendarList ? '달력으로' : '목록으로'),
                        ),
                      ),
                    ],
                  ),
                  if (!calendarList) ...[
                    SizedBox(height: 8),
                    KeyedSubtree(
                      key: PageStorageKey('plan-calendar-position'),
                      child: PlanMonthCalendar(
                        key: ValueKey('plan-month-calendar'),
                        plan: p,
                        selected: calendarDay,
                        today: today,
                        onSelect: (date) => setState(() => selected = date),
                        subjectColor: widget.colorForSubject,
                        showMonthSummary: false,
                      ),
                    ),
                    SizedBox(height: 10),
                    Divider(),
                    SizedBox(height: 10),
                    Heading('날짜별 학습'),
                  ],
                  if (visible.contains(isoDay(today)) &&
                      widget.progressStatus != null)
                    widget.progressStatus!,
                  if (visible.isEmpty)
                    EmptyPanel(
                      Icons.calendar_today_outlined,
                      '계획된 학습 없음',
                      calendarList
                          ? '계획에 배정된 학습 없음'
                          : '${shortDay(calendarDay)} 배정된 학습 없음',
                    ),
                ],
              );
            }
            final d = DateTime.parse(visible[i - 1]),
                tasks = p.byDay[visible[i - 1]]!,
                on = d == today;
            final minutes = tasks.fold<int>(
              0,
              (sum, task) => sum + task.minutes,
            );
            final dayText = calendarList
                ? '${d.day}일 ${weekdays[d.weekday - 1]}요일'
                : shortDay(d);
            final dayTile = ExpansionTile(
              tilePadding: EdgeInsets.zero,
              key: PageStorageKey(
                'day-${p.version}-$calendarList-${visible[i - 1]}',
              ),
              shape: const Border(),
              collapsedShape: const Border(),
              initiallyExpanded: on || !calendarList,
              title: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    on ? '오늘 · $dayText' : dayText,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: on ? blue : ink,
                    ),
                  ),
                  if (calendarList)
                    Text(
                      '${tasks.length}개 항목 · ${durationLabel(minutes)}'
                      '${_dayPercent(p, d)}',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                ],
              ),
              subtitle: calendarList
                  ? null
                  : Text(
                      '${tasks.length}개 항목 · ${durationLabel(minutes)}'
                      '${_dayPercent(p, d)}',
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
              children: tasks.map((t) {
                final color = widget.colorForSubject(t);
                final progress = on ? (widget.todayProgress?[t]) : null;
                final allocated = durationLabel(t.minutes);
                return ListTile(
                  contentPadding: const EdgeInsetsDirectional.only(start: 10),
                  title: Row(
                    children: [
                      if (color != null) ...[
                        SubjectColorDot(
                          color,
                          markerKey: t.id == null
                              ? ObjectKey(t)
                              : ValueKey('plan-task-color-${t.id}'),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          t.subject,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 5, bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t.exam,
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                        const SizedBox(height: 6),
                        if (on)
                          StudyProgressBar(
                            barKey: progress != null || t.id != null
                                ? ValueKey(
                                    'plan-task-progress-${progress?.taskId ?? t.id}',
                                  )
                                : ObjectKey(t),
                            label: '${t.subject} 진행률',
                            // [12-02] 오늘이 아닌 날짜도 그 할 일에 기록한 시간(미리 한 분량)을 보여 준다
                            detail: progress != null
                                ? '공부 ${durationLabel(progress.time.inMinutes)} · 배정 $allocated'
                                : t.done > 0
                                ? '공부 ${durationLabel(t.done)} · 배정 $allocated'
                                : '계획 $allocated',
                            studied:
                                progress?.time ??
                                (t.done > 0 ? Duration(minutes: t.done) : null),
                            plannedMinutes: t.minutes,
                            compact: true,
                            fillColor: color,
                            trackColor: color == null
                                ? line
                                : subjectColorTrack(color),
                          )
                        else
                          Text(
                            '계획 $allocated',
                            style: TextStyle(
                              color: blue,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                      ],
                    ),
                  ),
                  onTap: () => showTaskDetails(context, t, onAsk: widget.onAsk),
                  trailing: canEditTask(p, t)
                      ? Tooltip(
                          message: '${t.subject} 날짜·배정시간 수정',
                          child: TextButton(
                            onPressed: widget.loading
                                ? null
                                : () => widget.onEditTask(p, t),
                            child: const Text('수정'),
                          ),
                        )
                      : null,
                );
              }).toList(),
            );
            if (!calendarList) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: line)),
                ),
                child: dayTile,
              );
            }
            final firstOfMonth =
                i == 1 ||
                visible[i - 2].substring(0, 7) !=
                    visible[i - 1].substring(0, 7);
            if (!firstOfMonth) return dayTile;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: i == 1 ? 8 : 20, bottom: 4),
                  child: Semantics(
                    header: true,
                    child: Text(
                      '${d.year}년 ${d.month}월',
                      style: TextStyle(
                        color: muted,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                dayTile,
              ],
            );
          },
        ),
      ),
    );
  }
}
