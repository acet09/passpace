import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show SynchronousFuture;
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
import 'home_week_schedule.dart';
import 'pace_colors.dart';
import 'planner.dart';
import 'plan_list.dart';
import 'plan_preview.dart';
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

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  int tab = 0;
  late Future<SavedPlan?> saved;
  late Future<GoalData> target;

  /// 계획이 많이 밀렸을 때 서버가 주는 재편성 추천 (없거나 읽지 못하면 null).
  late Future<ReplanAdvice?> advice;
  bool adviceHidden = false;
  final chatKey = GlobalKey<ChatScreenState>();
  final planKey = GlobalKey<_PlanPageState>();
  final recordsKey = GlobalKey<StudyRecordsScreenState>();
  final studyTimer = ValueNotifier<StudyTimer?>(null);
  int studyRecordsRevision = 0;
  bool completingTask = false;

  /// [12-02] 홈에서 보고 있는 날짜 (null = 오늘). 주간 달력에서 날짜를 누르면 위쪽 진행률과 학습 목록이 그 날짜로 바뀐다.
  DateTime? homeDay;
  Map<DateTime, int>? _homeWeekActual;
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

  DateTime loadedAt = DateTime.now();

  void _load() {
    loadedAt = DateTime.now();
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
      final days = await api.dismissReplan();
      if (mounted) {
        toast(context, days == null ? '당분간 다시 묻지 않음' : '$days일간 다시 묻지 않음');
      }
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
      _homeWeekActual = null;
      _loadSubjectColors();
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watchedTimer?.removeListener(_timerPhaseChanged);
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

  /// [12-03] 집중 잠금: 측정 중에는 기록 탭(타이머)에서 벗어나지 못한다.
  bool get measuring => studyTimer.value?.phase == StudyTimerPhase.running;
  StudyTimer? _watchedTimer;
  bool _wasMeasuring = false;

  void _timerPhaseChanged() {
    if (!mounted || measuring == _wasMeasuring) return;
    setState(() => _wasMeasuring = measuring);
    // 측정을 시작하면 타이머 화면을 보여 준다.
    if (measuring && tab != 2) {
      recordsKey.currentState?.showTimer();
      selectTab(2);
    }
  }

  void _watchTimer(StudyTimer? timer) {
    _watchedTimer?.removeListener(_timerPhaseChanged);
    _watchedTimer = timer;
    timer?.addListener(_timerPhaseChanged);
    studyTimer.value = timer;
    _timerPhaseChanged();
  }

  void selectTab(int i) {
    if (i == tab) return;
    if (measuring && i != 2) {
      toast(context, StudyRecordsScreenState.lockedMessage);
      return;
    }
    // leaving or re-entering the home tab shows today again
    setState(() {
      tab = i;
      homeDay = null;
    });
    if (i == 0 || i == 1) quietReload();
  }

  /// [12-06 동건] 홈·학습계획 탭에 들어올 때 계획을 조용히 다시 읽는다 (로딩 화면 없이, 실패하면 보던 화면 유지).
  /// 다른 기기·상담에서 바뀐 계획이나 서버가 새로 계산한 진행률이 탭 이동만으로 보이게 한다.
  void quietReload() {
    if (DateTime.now().difference(loadedAt) < const Duration(seconds: 10))
      return;
    loadedAt = DateTime.now();
    final account = api;
    final before = saved;
    account.saved().then((plan) {
      if (!mounted || !identical(account, widget.session.account)) return;
      // 그사이 새로 불러왔으면(미리 하기·가져오기 뒤의 refresh 등) 늦게 온 예전 계획으로 덮지 않는다.
      if (!identical(saved, before)) return;
      setState(() => saved = SynchronousFuture(plan));
    }, onError: (Object _) {});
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
    BuildContext context,
    SavedPlan plan,
    DateTime day,
    Map<String, Color> automaticColors,
  ) {
    final tasks = plan.assignedOn(day);
    final planned = tasks.fold<int>(0, (sum, t) => sum + t.minutes);
    // 공부 시간은 실제 기록, 진행률은 조기 완료한 분량까지 친다.
    final done = tasks.fold<int>(0, (sum, t) => sum + t.done);
    // [12-06 동건] 진행률은 할 일마다 배정 시간까지만 센다 (서버의 creditedMinutes 와 같은 값).
    //   진행한 시간 = 기록 + 같은 과목 앞 분량에서 넘어온 시간 (할 일마다 배정 시간까지).
    //   그날 기록을 합쳐 배정 합계까지만 자르면, 한 과목을 몰아서 했을 때 다른 과목까지 100%로 보인다.
    int progressed(StudyTask t) {
      final time = t.done + t.carriedIn;
      return time > t.minutes ? t.minutes : time;
    }

    final counted = tasks.fold<int>(0, (sum, t) => sum + progressed(t));
    final credited = tasks.fold<int>(0, (sum, t) => sum + t.credited);
    final actual = _homeWeekActual?[day];
    final past = day.isBefore(today);
    final multipleExams = tasks.map((t) => t.exam).toSet().length > 1;
    return Column(
      key: const ValueKey('home-week-selected-day'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Pane(
          padding: 18,
          child: TodayProgressSummary(
            heading: '${shortDay(day)} 공부한 시간',
            plannedMinutes: planned,
            studied: Duration(minutes: counted),
            recorded: Duration(minutes: done),
            totalStudied: actual == null ? null : Duration(minutes: actual),
            credit: Duration(
              minutes: credited > counted ? credited - counted : 0,
            ),
            includesCarried: tasks.any((t) => t.carriedIn > 0),
          ),
        ),
        const SizedBox(height: 24),
        if (tasks.isEmpty)
          EmptyPanel(
            Icons.event_note_outlined,
            '계획된 학습 없음',
            '${shortDay(day)} 배정된 학습 없음',
          )
        else ...[
          _taskHeading(
            past ? '${shortDay(day)}에 했어야 한 학습' : '${shortDay(day)}에 할 학습',
          ),
          const SizedBox(height: 8),
          for (final (index, task) in tasks.indexed) ...[
            if (index > 0) _cardLine(),
            TaskTile(
              task,
              key: task.id == null ? ObjectKey(task) : ValueKey(task.id),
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
              homeItem: true,
              showExam: multipleExams,
            ),
          ],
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

  /// [12-03] 지금까지 공부한 것이 그 과목 전체·자격증 전체 배정 시간의 몇 %인지 (누적 진도).
  /// 예: "지금까지 · 과목의 28% · ADsP 전체의 6%"
  ///  - 지난 날짜에 한 것도 모두 더한다 (계획의 모든 날짜를 본다).
  ///  - 조기 종료(완료 표시)한 분량은 1분만 했어도 배정 시간을 다 한 것으로 친다.
  ///  - 배정 시간보다 더 공부한 분량은 배정 시간까지만 친다.
  ///  - 오늘 분량은 방금 저장한 기록과 측정 중인 시간까지 반영한다.
  String? _taskShare(
    SavedPlan plan,
    StudyTask task,
    Map<StudyTask, TaskProgress>? studied,
  ) {
    var subjectDone = 0, subjectTotal = 0, examDone = 0, examTotal = 0;
    for (final day in plan.byDay.values) {
      for (final t in day) {
        if (t.exam.trim() != task.exam.trim() || t.minutes <= 0) continue;
        final live = studied?[t]?.time.inMinutes ?? 0;
        final done = t.completed || live >= t.minutes
            ? t.minutes
            : live > t.credited
            ? live
            : t.credited;
        examTotal += t.minutes;
        examDone += done;
        if (t.subject.trim() == task.subject.trim()) {
          subjectTotal += t.minutes;
          subjectDone += done;
        }
      }
    }
    if (subjectTotal <= 0 || examTotal <= 0) return null;
    String percent(int done, int total) {
      if (done <= 0) return '0%';
      final value = done * 100 / total;
      return value < 1 ? '1% 미만' : '${value.floor()}%';
    }

    return '누적  과목 ${percent(subjectDone, subjectTotal)}'
        '  ·  시험 ${percent(examDone, examTotal)}';
  }

  /// [12-03] 오늘의 달성률 (위쪽 카드와 같은 규칙). 주간 칸의 오늘도 이 값을 써서 두 숫자가 어긋나지 않게 한다.
  /// 과목마다 배정 시간까지만 인정하고, 조기 완료는 배정 시간만큼 친다. 기록을 아직 읽지 못했으면 null.
  int? _todayPercent(SavedPlan plan, Map<StudyTask, TaskProgress>? studied) {
    if (studied == null) return null;
    var planned = 0, counted = 0;
    for (final task in plan.on(today)) {
      if (task.pulledAhead || task.minutes <= 0) continue;
      final time = studied[task]?.time ?? Duration(minutes: task.done);
      final cap = Duration(minutes: task.minutes);
      planned += cap.inMilliseconds;
      counted += task.completed || time > cap
          ? cap.inMilliseconds
          : time.inMilliseconds;
    }
    return planned <= 0 ? null : counted * 100 ~/ planned;
  }

  Widget _cardLine() => const Divider(height: 1);

  Widget _taskHeading(String label) => Semantics(
    header: true,
    child: Text(
      label,
      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
    ),
  );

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
          '${shortDay(task.date)} ${task.subject} ${durationLabel(task.minutes)}'
          // [12-06 동건] 넘어온 시간으로 일부 채운 분량은 남은 시간도 적는다 (버튼 문구와 같게).
          '${task.credited > 0 && task.credited < task.minutes ? '(남은 ${durationLabel(task.minutes - task.credited)})' : ''} '
          // 원래 날짜가 오늘보다 앞이면(미뤄 둔 밀린 분량) 오늘 할 학습으로 들어온다.
          '${task.carriedFrom != null && !task.carriedFrom!.isAfter(today) ? '오늘 학습 · 원래 ${shortDay(task.carriedFrom!)} 분량이라 오늘 진행률에 포함' : '오늘 미리 학습 · 오늘 진행률에서 제외\n다 못 끝내면 한 만큼만 기록 후 원래 날짜로 복귀'}',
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
  Widget? _overdueCard(SavedPlan plan, PaceColors colors) {
    final late = plan.overdue;
    if (plan.id == null || late.isEmpty) return null;
    final oldest = late.first;
    final total = plan.overdueMinutes;
    final days = plan.overdueDays;
    final stale = plan.overdueStale;
    final bring = completingTask ? null : () => bringOverdueTask(plan, oldest);
    final again = completingTask ? null : replanOverdue;
    final bringLabel = Text('먼저 하기 · ${oldest.subject}');
    final againLabel = Text('남은 날에 다시 나누기');
    return Padding(
      padding: EdgeInsets.only(bottom: 12),
      child: Semantics(
        container: true,
        label: '밀린 학습 안내',
        child: Pane(
          key: ValueKey('home-overdue-card'),
          color: colors.warningSurface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.history_toggle_off_rounded,
                    size: 19,
                    color: colors.warning,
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
          subjectColors: _colorPreferences,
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
  Widget build(BuildContext context) => PopScope(
    // 측정 중에는 뒤로가기로 앱을 벗어나지 못한다.
    canPop: !measuring,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && measuring) {
        toast(context, StudyRecordsScreenState.lockedMessage);
      }
    },
    child: Theme(
      data: tab == 0
          ? athleticWhiteTheme(Theme.of(context))
          : Theme.of(context),
      child: Builder(builder: _scaffold),
    ),
  );

  Widget _scaffold(BuildContext context) => Scaffold(
    appBar: AppBar(
      toolbarHeight: tab <= 1 ? 52 : null,
      backgroundColor: tab == 1 || tab == 2
          ? PaceColors.of(context).canvas
          : null,
      foregroundColor: tab == 1 || tab == 2
          ? PaceColors.of(context).text
          : null,
      title: tab == 0
          ? Brand()
          : Text(
              names[tab],
              style: tab == 1
                  ? const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)
                  : null,
            ),
      actions: [
        // [12-03] 시안: 홈 오른쪽 위의 "오늘" — 다른 날짜를 보고 있으면 오늘로 돌아온다.
        if (tab == 0)
          TextButton.icon(
            key: ValueKey('home-today'),
            onPressed: () => setState(() => homeDay = null),
            style: TextButton.styleFrom(
              foregroundColor: PaceColors.of(context).textSecondary,
              textStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            icon: Icon(Icons.calendar_today_outlined, size: 17),
            label: Text('오늘'),
          ),
        if (tab == 1) _planManagement(context),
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
      child: FutureBuilder<SavedPlan?>(
        key: ValueKey((widget.session.origin, widget.session.user?.id)),
        future: saved,
        builder: (context, snapshot) => _tabs(snapshot),
      ),
    ),
    bottomNavigationBar: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: PaceColors.of(context).divider)),
      ),
      child: NavigationBarTheme(
        data: athleticNavigationTheme(
          Theme.of(context).navigationBarTheme,
          PaceColors.of(context),
        ),
        child: NavigationBar(
          animationDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200),
          height: MediaQuery.textScalerOf(context).scale(12) > 16 ? 104 : 76,
          selectedIndex: navigation.indexWhere((entry) => entry.tab == tab),
          onDestinationSelected: (index) {
            final i = navigation[index].tab;
            if (measuring && i != 2) {
              toast(context, StudyRecordsScreenState.lockedMessage);
              return;
            }
            if (i == 1 && i == tab) planKey.currentState?.showOverview();
            if (i == 2) recordsKey.currentState?.showTimer();
            selectTab(i);
          },
          destinations: [for (final entry in navigation) entry.item],
        ),
      ),
    ),
  );
  Widget _planManagement(BuildContext context) => Theme(
    data: athleticWhiteTheme(Theme.of(context)),
    child: FutureBuilder<SavedPlan?>(
      key: ValueKey((widget.session.origin, widget.session.user?.id)),
      future: saved,
      builder: (context, snapshot) {
        final colors = PaceColors.of(context);
        final dark = Theme.of(context).brightness == Brightness.dark;
        final hasLoaded =
            snapshot.connectionState == ConnectionState.done &&
            !snapshot.hasError;
        final plan = hasLoaded ? snapshot.data : null;
        final canEdit = plan?.canEditSchedule == true;
        final manageColors =
            plan?.byDay.values.any((tasks) => tasks.isNotEmpty) ?? false;
        return SizedBox.square(
          dimension: 48,
          child: PopupMenuButton<String>(
            tooltip: '학습계획 관리',
            padding: EdgeInsets.zero,
            position: PopupMenuPosition.under,
            color: colors.surface,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            elevation: dark ? 4 : 2,
            icon: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.surfaceSecondary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.grid_view_rounded,
                size: 19,
                color: dark ? colors.text : colors.actionText,
              ),
            ),
            onSelected: (item) {
              switch (item) {
                case 'saved':
                  Navigator.push<void>(
                    this.context,
                    MaterialPageRoute(
                      builder: (_) => PlanListScreen(api, onChanged: refresh),
                    ),
                  );
                case 'create':
                  create();
                case 'whole':
                  if (canEdit) editWholePlan(plan!);
                case 'period':
                  if (canEdit) editSchedule(plan!);
                case 'colors':
                  if (manageColors) _showPlanSubjectColors(plan!);
              }
            },
            itemBuilder: (context) => [
              for (final (id, icon, label, enabled) in [
                ('saved', Icons.folder_outlined, '저장된 계획', true),
                ('create', Icons.note_add_outlined, '새 계획', true),
                ('whole', Icons.edit_outlined, '계획 수정', canEdit),
                ('period', Icons.date_range_outlined, '기간 수정', canEdit),
                ('colors', Icons.palette_outlined, '과목 색상 관리', manageColors),
              ])
                PopupMenuItem(
                  key: ValueKey('plan-menu-$id'),
                  value: id,
                  enabled: enabled,
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 18,
                        color: enabled ? colors.textSecondary : colors.outline,
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: Text(label)),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  Future<void> _showPlanSubjectColors(SavedPlan plan) async {
    if (widget.session.accountActionsBlocked) return;
    final preferences = _colorPreferences!;
    final account = api;
    if (!await _colorsReady) {
      if (!mounted || !identical(preferences, _colorPreferences)) return;
      _colorsReady = _readSubjectColors(preferences);
      if (!await _colorsReady) {
        if (mounted && identical(preferences, _colorPreferences)) {
          toast(context, '과목 색상 불러오기 실패');
        }
        return;
      }
    }
    if (!mounted ||
        !identical(preferences, _colorPreferences) ||
        !identical(account, widget.session.account) ||
        widget.session.accountActionsBlocked) {
      return;
    }
    final subjects = <String, StudyTask>{};
    for (final task in plan.byDay.values.expand((tasks) => tasks)) {
      final key = SubjectColorPreferences.subjectKey(task);
      if (subjects.containsKey(key)) continue;
      subjects[key] = task;
    }
    final automatic = automaticSubjectColors(subjects.keys, preferences.key);
    final theme = athleticWhiteTheme(Theme.of(context));
    final colors = theme.extension<PaceColors>()!;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: colors.surface,
      builder: (context) => Theme(
        data: theme,
        child: StatefulBuilder(
          builder: (sheetContext, update) => SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * .68,
              ),
              child: Column(
                key: const ValueKey('plan-subject-colors'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                    child: Semantics(
                      header: true,
                      child: const Text(
                        '과목 색상 관리',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      children: [
                        for (final MapEntry(:key, value: task)
                            in subjects.entries)
                          ListTile(
                            leading: SubjectColorDot(
                              SubjectColorChoice.fromName(_subjectColors[key])
                                      .color ??
                                  automatic[key]!,
                              size: 16,
                            ),
                            title: Text(task.subject),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (task.exam.trim().isNotEmpty)
                                  Text(
                                    task.exam,
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                    ),
                                  ),
                                Text(
                                  SubjectColorChoice.fromName(
                                    _subjectColors[key],
                                  ).labelFor(automatic[key]!),
                                ),
                              ],
                            ),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: colors.textSecondary,
                            ),
                            onTap: () async {
                              if (!mounted ||
                                  !identical(preferences, _colorPreferences) ||
                                  !identical(account, widget.session.account)) {
                                return;
                              }
                              await _editSubjectColor(task, automatic[key]!);
                              if (sheetContext.mounted) update(() {});
                            },
                          ),
                      ],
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

  Widget _plans(
    AsyncSnapshot<SavedPlan?> snap,
    Color? Function(StudyTask) colorForSubject,
    Map<StudyTask, TaskProgress>? todayProgress,
    Widget? progressStatus,
  ) {
    final theme = athleticWhiteTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: Material(
        color: theme.scaffoldBackgroundColor,
        child: TickerMode(
          enabled: tab == 1,
          child: _PlanPage(
            key: planKey,
            plan: snap.data,
            loading: snap.connectionState != ConnectionState.done,
            error: snap.error,
            exam: target,
            refresh: refresh,
            onShowTask: (task) => showTaskDetails(context, task, onAsk: ask),
            onEditTask: (plan, task) => editSchedule(plan, task: task),
            colorForSubject: colorForSubject,
            todayProgress: todayProgress,
            progressStatus: progressStatus,
            onReplan: completingTask ? null : replanOverdue,
          ),
        ),
      ),
    );
  }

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
    final plan = snapshot.data;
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

    StudyRecordsScreen records(TodayProgressSummary? summary) =>
        StudyRecordsScreen(
          widget.session,
          key: recordsKey,
          active: tab == 2,
          dailySummary: summary,
          insightsPlan: plan,
          insightsPlanReady:
              snapshot.connectionState == ConnectionState.done &&
              !snapshot.hasError,
          onOpenTimer: () => selectTab(2),
          onTimerBound: _watchTimer,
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
          // [12-06 병합 · 동건] 서버가 합친 과목별 통계는 자격증·과목 이름으로 색을 찾는다.
          colorForNames: (exam, name) =>
              colorForKey(SubjectColorPreferences.keyForNames(exam, name)),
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
      TodayProgressSummary? summary,
      Widget? status,
    ) => IndexedStack(
      index: tab,
      children: [
        TickerMode(
          enabled: tab == 0,
          child: _home(snapshot, automaticColors, studied, summary, status),
        ),
        _plans(
          snapshot,
          (task) => colorForKey(SubjectColorPreferences.subjectKey(task)),
          studied,
          status,
        ),
        records(summary),
        chat,
        profile,
      ],
    );
    return ValueListenableBuilder(
      valueListenable: studyTimer,
      builder: (context, timer, _) => TodayStudyProgress(
        api: api,
        // [12-06 동건] 쉬는 날에 미리 당겨 온 분량만 있어도 그 분량의 진행률은 계산한다.
        plan: plan?.id != null && plan!.on(today).isNotEmpty ? plan : null,
        day: today,
        plannedMinutes: plannedMinutes,
        showUnplanned:
            plannedMinutes == 0 &&
            snapshot.connectionState == ConnectionState.done &&
            !snapshot.hasError,
        refreshSignal: (snapshot.data, studyRecordsRevision),
        timer: timer,
        builder: pages,
      ),
    );
  }

  Widget _home(
    AsyncSnapshot<SavedPlan?> snap,
    Map<String, Color> automaticColors,
    Map<StudyTask, TaskProgress>? studied,
    TodayProgressSummary? summary,
    Widget? progressStatus,
  ) => FutureBuilder<GoalData>(
    future: target,
    builder: (context, goalSnap) {
      final colors = PaceColors.of(context);
      if (snap.connectionState != ConnectionState.done && !snap.hasData) {
        return LoadingPanel();
      }
      if (snap.hasError) return _error(snap.error!);
      final plan = snap.data;
      final tasks = plan?.on(today) ?? [];
      final plannedMinutes = tasks
          .where((t) => !t.pulledAhead)
          .fold<int>(0, (sum, task) => sum + task.minutes);
      final hero = Pane(
        padding: 16,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            summary ?? TodayProgressSummary(plannedMinutes: plannedMinutes),
            if (progressStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: progressStatus,
              ),
          ],
        ),
      );

      Widget taskList() {
        if (plan == null) return SizedBox.shrink();
        final viewDay = homeDay;
        if (viewDay != null && viewDay != today) {
          return _dayReview(context, plan, viewDay, automaticColors);
        }
        final overdueCard = _overdueCard(plan, colors);
        // [12-02] 오늘 분량(미리 하는 분량 포함)을 다 했거나 오늘 할 일이 없으면 다음 분량을 당겨 올 수 있다.
        // [12-05 동건] 쉬는 날(오늘 할 일 없음)에도 같은 버튼을 보여 준다.
        Widget? pullButton() {
          if (plan.id == null || overdueCard != null) return null;
          // 쉬는 날은 오늘 진행률을 계산하지 않는다(studied == null) → 할 일이 없으면 바로 보여 준다.
          if (tasks.isNotEmpty && studied == null) return null;
          if (!tasks.every(
            (t) =>
                t.completed || (studied?[t]?.time.inMinutes ?? 0) >= t.minutes,
          )) {
            return null;
          }
          final upcoming = _nextUpcoming(plan);
          if (upcoming == null) return null;
          return Padding(
            padding: EdgeInsets.only(top: 10),
            child: OutlinedButton.icon(
              key: ValueKey('home-pull-next-task'),
              onPressed: completingTask
                  ? null
                  : () => pullNextTask(plan, upcoming),
              icon: Icon(Icons.fast_forward_rounded, size: 18),
              label: Text(
                // [12-06 동건] 넘어온 시간으로 이미 일부 채운 분량은 남은 시간만 보여 준다.
                upcoming.credited > 0 && upcoming.credited < upcoming.minutes
                    ? '다음 분량 미리 하기 · ${upcoming.subject} 남은 ${durationLabel(upcoming.minutes - upcoming.credited)}'
                    : '다음 분량 미리 하기 · ${upcoming.subject} ${durationLabel(upcoming.minutes)}',
              ),
            ),
          );
        }

        if (tasks.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              hero,
              const SizedBox(height: 20),
              ?overdueCard,
              EmptyPanel(
                Icons.event_note_outlined,
                '계획된 학습 없음',
                '다른 날짜의 과목은 이번 주 학습에서 확인',
              ),
              ?pullButton(),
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
            key: task.id == null ? ObjectKey(task) : ValueKey(task.id),
            onTap: openingPlannedTimer
                ? null
                : () => openPlannedTimer(plan, task),
            onDetails: () => showTaskDetails(context, task, onAsk: ask),
            onColor: () => _editSubjectColor(task, automatic),
            subjectColor: SubjectColorChoice.fromName(_subjectColors[key]),
            automaticColor: automatic,
            // [12-05 동건] 다 채운 분량은 옮길 수 없다 (서버가 막는다) → 메뉴에서도 뺀다.
            onMove:
                plan.id != null &&
                    task.id != null &&
                    !task.completed &&
                    task.credited < task.minutes
                ? () => editSchedule(plan, task: task, moveOnly: true)
                : null,
            // 기록을 읽은 뒤(studied != null), 공부한 기록이 있고 배정 시간을 아직 다 채우지 않은 할 일에만 보인다.
            onComplete:
                plan.id != null &&
                    task.id != null &&
                    studied != null &&
                    !task.completed &&
                    // [12-05 동건] 재는 중인(아직 저장하지 않은) 시간만으로는 완료 표시를 할 수 없다.
                    !(clock?.task?.id == task.id &&
                        clock!.elapsed > Duration.zero) &&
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
            homeItem: true,
            showExam: multipleExams,
            share: _taskShare(plan, task, studied),
          );
        }

        final main = [
          if (next != null && !next.pulledAhead) next,
          for (final task in tasks)
            if (task != next && !task.pulledAhead) task,
        ];
        final hasCarriedWork = main.any(
          (task) =>
              task.broughtForward &&
              task.credited < task.minutes &&
              (studied?[task]?.time ?? Duration.zero) <
                  Duration(minutes: task.minutes),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            hero,
            const SizedBox(height: 20),
            ?overdueCard,
            // [12-06 동건] 쉬는 날에 미리 당겨 온 분량만 있으면 빈 "오늘 할 학습"은 보이지 않는다.
            if (main.isNotEmpty) _taskHeading('오늘 할 학습'),
            if (hasCarriedWork) ...[
              const SizedBox(height: 5),
              HelpText('밀린 분량 맨 앞 배치 · 오늘 진행률에 포함'),
            ],
            for (final (index, task) in main.indexed) ...[
              if (index > 0) _cardLine(),
              tile(task),
            ],
            // [12-02] 미리 당겨 온 분량: 오늘 전체 진행률에는 넣지 않고 따로 진행률을 보여 준다.
            if (tasks.any((t) => t.pulledAhead)) ...[
              if (main.isNotEmpty) _cardLine(),
              const SizedBox(height: 12),
              _taskHeading('미리 하는 분량'),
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
            ?pullButton(),
          ],
        );
      }

      return ScrollBody(
        key: PageStorageKey('home-scroll'),
        refresh: refresh,
        topPadding: 8,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${shortDay(today)} ${weekdays[today.weekday - 1]}요일',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(height: 2),
                  Semantics(
                    header: true,
                    child: Text(
                      '오늘의 학습',
                      style: TextStyle(
                        fontSize: 25,
                        height: 1.3,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -1.4,
                      ),
                    ),
                  ),
                ],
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
          const SizedBox(height: 12),
          if (plan == null) ...[
            hero,
            const SizedBox(height: 20),
            EmptyPanel(
              Icons.auto_stories_outlined,
              '합격을 향한 첫 계획',
              '시험과 공부 시간을 정하면 오늘 할 학습 표시',
              action: '학습계획 만들기',
              onTap: create,
            ),
          ] else ...[
            if (MediaQuery.disableAnimationsOf(context))
              taskList()
            else
              AnimatedSize(
                alignment: Alignment.topCenter,
                curve: Curves.easeOutCubic,
                duration: const Duration(milliseconds: 190),
                child: taskList(),
              ),
            const SizedBox(height: 20),
            HomeWeekSchedule(
              api: api,
              plan: plan,
              today: today,
              selected: homeDay ?? today,
              todayPercent: _todayPercent(plan, studied),
              refreshSignal: (snap.data, studyRecordsRevision),
              onRecordedWeek: (actual) {
                if (homeDay != null) {
                  setState(() => _homeWeekActual = actual);
                } else {
                  _homeWeekActual = actual;
                }
              },
              onSelect: (day) =>
                  setState(() => homeDay = day == today ? null : day),
              onOpenSchedule: (day) => openLearningPlan(day: day),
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
            InkWell(
              onTap: create,
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: colors.surfaceSecondary,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(
                          Icons.flag_outlined,
                          size: 18,
                          color: colors.text,
                        ),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '새 계획에서 목표 정하기',
                          style: TextStyle(
                            color: colors.actionText,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colors.textSecondary,
                      ),
                    ],
                  ),
                ),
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
    final colors = PaceColors.of(context);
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
                  color: colors.surfaceSecondary,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: colors.text,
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
                    color: on
                        ? PaceColors.of(context).brand
                        : Colors.transparent,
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
                                color: on
                                    ? PaceColors.of(context).onBrand
                                    : muted,
                              ),
                            ),
                            SizedBox(height: 6),
                            Text(
                              '${d.day}',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: on
                                    ? PaceColors.of(context).onBrand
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
                                    ? (on
                                          ? PaceColors.of(context).onBrand
                                          : blue)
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

class TaskTile extends StatelessWidget {
  final StudyTask task;
  final VoidCallback? onTap, onDetails, onMove, onColor;
  final VoidCallback? onEditSchedule;
  final bool planItem, planEditsDisabled;

  /// [12-02] 배정 시간을 다 채우지 않았을 때만 준다: "학습 완료로 표시".
  final VoidCallback? onComplete;
  final SubjectColorChoice subjectColor;
  final Color? automaticColor;
  final TaskProgress? progress;
  final bool showProgress;
  final bool showExam;
  final bool homeItem;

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
    this.onEditSchedule,
    this.planItem = false,
    this.planEditsDisabled = false,
    this.subjectColor = SubjectColorChoice.standard,
    this.automaticColor,
    this.progress,
    this.showProgress = false,
    this.showExam = false,
    this.homeItem = false,
    this.creditCompleted = false,
    this.share,
  });

  Widget? actions(Color iconColor) {
    if (onEditSchedule != null) {
      return IconButton(
        tooltip: '${task.subject} 날짜·배정시간 수정',
        onPressed: planEditsDisabled ? null : onEditSchedule,
        icon: Icon(
          Icons.edit_outlined,
          size: 20,
          color: planEditsDisabled ? null : iconColor,
        ),
      );
    }
    if (onMove != null || onColor != null || onComplete != null) {
      return PopupMenuButton<_TaskAction>(
        key: ValueKey('planned-task-actions-${task.id}'),
        tooltip: '${task.subject} 메뉴',
        icon: Icon(Icons.more_horiz_rounded, size: 20, color: iconColor),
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
      icon: Icon(Icons.info_outline_rounded, color: iconColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.maybeOf(context);
    final secondary = colors?.textSecondary ?? muted;
    final menu = actions(secondary);
    final showBar = showProgress && task.minutes > 0;
    final color = subjectColor.color ?? automaticColor;
    final textColor = colors?.text ?? ink;
    final recorded = progress?.time.inMinutes;
    final symbolColor = color ?? secondary;
    final enhanceDarkIcon =
        (homeItem || planItem) &&
        Theme.of(context).brightness == Brightness.dark;
    final symbolSurface = Color.alphaBlend(
      symbolColor.withValues(alpha: enhanceDarkIcon ? .17 : .13),
      colors?.canvas ?? Theme.of(context).scaffoldBackgroundColor,
    );
    final symbolInk =
        colors?.graphicOutline(
          symbolColor,
          symbolSurface,
          minimum: enhanceDarkIcon ? 4.5 : 3,
        ) ??
        symbolColor;
    return Material(
      color: Colors.transparent,
      child: Semantics(
        hint: onTap == null ? null : (planItem ? '학습 상세 보기' : '타이머 열기'),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          highlightColor: (color ?? colors?.text ?? blue).withValues(
            alpha: .09,
          ),
          splashColor: (color ?? colors?.text ?? blue).withValues(alpha: .14),
          child: Container(
            constraints: BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Semantics(
                      label: color == null
                          ? null
                          : '과목 색상 ${subjectColor.labelFor(color)}',
                      child: SizedBox.square(
                        dimension: 26,
                        child: DecoratedBox(
                          key: ValueKey(
                            '${planItem ? 'plan' : 'today'}-task-color-${task.id}',
                          ),
                          decoration: BoxDecoration(
                            color: symbolSurface,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.auto_stories_outlined,
                            size: 15,
                            color: symbolInk,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              task.exam,
                              style: TextStyle(
                                color: secondary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              task.subject,
                              style: TextStyle(
                                fontSize: 17,
                                height: 1.2,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.55,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (menu != null)
                      SizedBox.square(dimension: 48, child: menu),
                  ],
                ),
                const SizedBox(height: 3),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 7,
                  runSpacing: 3,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: '기록 ',
                        children: [
                          TextSpan(
                            text: recorded == null
                                ? '—'
                                : durationLabel(recorded),
                            style: TextStyle(
                              color: textColor,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      style: TextStyle(color: secondary, fontSize: 12),
                    ),
                    Text.rich(
                      TextSpan(
                        text: '/  배정 ',
                        children: [
                          TextSpan(
                            text: durationLabel(task.minutes),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      style: TextStyle(color: secondary, fontSize: 12),
                    ),
                    if (task.carriedIn > 0)
                      // [12-06 동건] 같은 과목 앞 분량에서 넘친 시간이 섞여 있으면 알려 준다.
                      Text(
                        '${durationLabel(task.carriedIn)} 넘어옴 포함',
                        style: TextStyle(color: secondary, fontSize: 12),
                      ),
                  ],
                ),
                if (showBar) ...[
                  const SizedBox(height: 5),
                  StudyProgressBar(
                    barKey: progress != null || task.id != null
                        ? ValueKey(
                            '${planItem ? 'plan' : 'today'}-task-progress-${progress?.taskId ?? task.id}',
                          )
                        : ObjectKey(task),
                    compact: true,
                    animate: true,
                    trackOnlyAtZero: homeItem,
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
                    trackColor:
                        colors?.progressTrack ??
                        (color == null ? rail : subjectColorTrack(color)),
                    fillColor: color ?? colors?.progressFill ?? purple,
                  ),
                ],
                if (share != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    share!,
                    key: ValueKey('today-task-share-${task.id}'),
                    style: TextStyle(color: secondary, fontSize: 12),
                  ),
                ],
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
            Text(
              t.exam,
              style: TextStyle(
                color: PaceColors.maybeOf(c)?.textSecondary ?? muted,
                fontSize: 13,
              ),
            ),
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
                    style: TextStyle(
                      color: PaceColors.maybeOf(c)?.actionText ?? blue,
                      fontWeight: FontWeight.w700,
                    ),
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

class _PlanPage extends StatefulWidget {
  const _PlanPage({
    super.key,
    required this.plan,
    required this.loading,
    required this.error,
    required this.exam,
    required this.refresh,
    required this.onShowTask,
    required this.onEditTask,
    required this.colorForSubject,
    required this.todayProgress,
    required this.progressStatus,
    this.onReplan,
  });

  final SavedPlan? plan;
  final bool loading;
  final Object? error;
  final Future<GoalData> exam;
  final Future<void> Function() refresh;
  final ValueChanged<StudyTask> onShowTask;
  final void Function(SavedPlan, StudyTask) onEditTask;
  final Color? Function(StudyTask) colorForSubject;
  final Map<StudyTask, TaskProgress>? todayProgress;
  final Widget? progressStatus;
  final VoidCallback? onReplan;

  @override
  State<_PlanPage> createState() => _PlanPageState();
}

class _PlanPageState extends State<_PlanPage> {
  bool calendarList = false;
  bool wholePlanList = false;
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
      duration: const Duration(milliseconds: 180),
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
    final plan = widget.plan;
    final usable = widget.error == null ? plan : null;
    final today = dayInSeoul();
    final colors = PaceColors.of(context);
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final activeDay = usable == null
        ? today
        : PlanMonthCalendar.dateInPlan(usable, selected);
    final wholeRange = calendarList && wholePlanList;
    final month = isoDay(activeDay).substring(0, 7);
    final dates = <String>{
      if (!wholeRange) isoDay(activeDay),
      if (calendarList && usable != null)
        ...usable.byDay.keys.where(
          (day) => wholeRange || day.startsWith(month),
        ),
    }.toList()..sort();
    final replan = usable?.canEditSchedule == true && widget.onReplan != null;
    return WidthLimit(
      child: RefreshIndicator(
        onRefresh: widget.refresh,
        child: ListView.builder(
          key: const PageStorageKey('plan-scroll'),
          controller: scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          itemCount: usable == null ? 1 : dates.length + 1 + (replan ? 1 : 0),
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (usable != null) ...[
                    _PlanOverview(
                      key: const ValueKey('plan-overview'),
                      plan: usable,
                      today: today,
                    ),
                    if (!usable.canEditSchedule && usable.byDay.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: HelpText(scheduleServerMessage),
                      ),
                    const SizedBox(height: 12),
                    _scheduleHeader(colors, motion),
                    const SizedBox(height: 3),
                    if (!wholeRange)
                      _scheduleView(usable, activeDay, today, motion),
                    if (calendarList)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          key: const ValueKey('plan-list-range-toggle'),
                          onPressed: () =>
                              setState(() => wholePlanList = !wholePlanList),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.actionText,
                            textStyle: const TextStyle(fontSize: 12),
                          ),
                          child: Text(wholeRange ? '선택한 월만 보기' : '전체 기간 보기'),
                        ),
                      ),
                    if (wholeRange && dates.isEmpty) HelpText('계획에 배정된 학습 없음'),
                    const SizedBox(height: 20),
                  ] else if (widget.loading)
                    const LinearProgressIndicator(semanticsLabel: '계획을 불러오는 중')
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
                      '새 계획에서 공부할 요일과 시간을 정할 수 있어요.',
                    ),
                ],
              );
            }
            if (index > dates.length) {
              return ListTile(
                key: const ValueKey('plan-replan'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 2),
                onTap: widget.loading ? null : widget.onReplan,
                leading: Icon(
                  Icons.event_repeat_outlined,
                  color: colors.textSecondary,
                  size: 20,
                ),
                title: const Text(
                  '일정 재편성',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '남은 날에 학습 분량 다시 나누기',
                  style: TextStyle(fontSize: 12, color: colors.textSecondary),
                ),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: colors.textSecondary,
                  size: 19,
                ),
              );
            }
            final d = DateTime.parse(dates[index - 1]);
            final tasks = usable!.on(d);
            final row = _day(usable, d, activeDay, today, tasks, colors);
            if (!wholeRange ||
                (index > 1 &&
                    dates[index - 2].startsWith(
                      dates[index - 1].substring(0, 7),
                    ))) {
              return row;
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: index == 1 ? 0 : 14, bottom: 4),
                  child: Semantics(
                    header: true,
                    child: Text(
                      '${d.year}년 ${d.month}월',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                row,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _scheduleHeader(PaceColors colors, Duration motion) {
    final tabWidth = math.max(
      48.0,
      MediaQuery.textScalerOf(context).scale(13) * 2 + 20,
    );
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 3,
      children: [
        Semantics(
          header: true,
          child: const Text(
            '월간 일정',
            style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
          ),
        ),
        Stack(
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedAlign(
                  alignment: calendarList
                      ? Alignment.bottomRight
                      : Alignment.bottomLeft,
                  duration: motion,
                  curve: Curves.easeOut,
                  child: SizedBox(
                    width: tabWidth,
                    height: 6,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Container(
                        width: 22,
                        height: 2,
                        decoration: BoxDecoration(
                          color: colors.brand,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (list, label, tooltip) in [
                  (false, '달력', '달력으로 보기'),
                  (true, '목록', '목록으로 보기'),
                ])
                  Semantics(
                    selected: calendarList == list,
                    child: Tooltip(
                      message: tooltip,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: Size(tabWidth, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          foregroundColor: calendarList == list
                              ? colors.text
                              : colors.textSecondary,
                          textStyle: TextStyle(
                            fontSize: 13,
                            fontWeight: calendarList == list
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                        onPressed: () {
                          if (calendarList != list) {
                            setState(() => calendarList = list);
                          }
                        },
                        child: Text(label),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _scheduleView(
    SavedPlan p,
    DateTime day,
    DateTime today,
    Duration motion,
  ) {
    final content = FutureBuilder<GoalData>(
      future: widget.exam,
      builder: (context, snapshot) => Pane(
        padding: 5,
        child: PlanMonthCalendar(
          key: ValueKey(
            calendarList ? 'plan-list-month' : 'plan-month-calendar',
          ),
          plan: p,
          selected: day,
          today: today,
          examDate: snapshot.data?.examDate,
          examLabel: snapshot.data?.examLabel,
          onSelect: (date) => setState(() => selected = date),
          showMonthSummary: false,
          showDates: !calendarList,
        ),
      ),
    );
    if (motion == Duration.zero) return content;
    return AnimatedSize(
      duration: motion,
      alignment: Alignment.topCenter,
      curve: Curves.easeOutCubic,
      child: content,
    );
  }

  Widget _day(
    SavedPlan plan,
    DateTime day,
    DateTime activeDay,
    DateTime today,
    List<StudyTask> tasks,
    PaceColors colors,
  ) {
    final current = day == today;
    final date =
        '${calendarList ? '${day.day}일' : shortDay(day)} ${weekdays[day.weekday - 1]}요일';
    final title = Text(
      current ? '오늘 · $date' : date,
      style: TextStyle(
        color: colors.text,
        fontSize: 17,
        fontWeight: FontWeight.w800,
      ),
    );
    TaskProgress? progress(StudyTask task) {
      final live = current ? (widget.todayProgress?[task]) : null;
      if (live != null) return live;
      final id = task.id;
      // [12-06 동건] 같은 과목 앞 분량에서 넘어온 시간도 진행률에 친다.
      final time = task.done + task.carriedIn;
      return id == null || (time == 0 && !task.completed)
          ? null
          : (taskId: id, time: Duration(minutes: time));
    }

    final assigned = tasks.fold(0, (total, task) => total + task.minutes);
    // 실제 기록 합계에는 넘어온 시간을 넣지 않는다 (앞 분량의 기록에 이미 들어 있다).
    final actual = tasks.fold(
      Duration.zero,
      (total, task) =>
          total +
          (progress(task)?.time ?? Duration(minutes: task.done)) -
          Duration(minutes: task.carriedIn),
    );
    final credited = tasks.fold(Duration.zero, (total, task) {
      final limit = Duration(minutes: task.minutes);
      final recorded = progress(task)?.time ?? Duration(minutes: task.done);
      return total + (task.completed || recorded >= limit ? limit : recorded);
    });
    final percent =
        assigned <= 0 || (day.isAfter(today) && credited == Duration.zero)
        ? null
        : credited.inMilliseconds *
              100 ~/
              Duration(minutes: assigned).inMilliseconds;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PlanDaySummary(
          assigned: assigned,
          actual: actual,
          percent: percent,
          upcoming: day.isAfter(today),
          recordsAvailable:
              !current ||
              (widget.todayProgress != null && widget.progressStatus == null),
        ),
        if (current && widget.progressStatus != null) ...[
          const SizedBox(height: 5),
          widget.progressStatus!,
        ],
        if (tasks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Text(
              '계획된 학습 없음',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
          )
        else ...[
          const SizedBox(height: 4),
          for (final (i, task) in tasks.indexed) ...[
            if (i > 0) const Divider(height: 1),
            TaskTile(
              task,
              key: ValueKey(('plan-task', task.id ?? task)),
              planItem: true,
              planEditsDisabled: widget.loading,
              automaticColor: widget.colorForSubject(task),
              onTap: () => widget.onShowTask(task),
              onEditSchedule: canEditTask(plan, task)
                  ? () => widget.onEditTask(plan, task)
                  : null,
              progress: progress(task),
              showProgress: current || progress(task) != null,
            ),
          ],
        ],
      ],
    );
    final count = Text(
      '${tasks.length}과목',
      style: TextStyle(color: colors.textSecondary, fontSize: 12),
    );
    if (!calendarList) {
      final section = Column(
        key: ValueKey('plan-day-section-${isoDay(day)}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Semantics(header: true, child: title)),
              count,
            ],
          ),
          const SizedBox(height: 9),
          body,
        ],
      );
      if (MediaQuery.disableAnimationsOf(context)) return section;
      return TweenAnimationBuilder<double>(
        key: ValueKey(day),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        tween: Tween(begin: .65, end: 1),
        builder: (context, opacity, child) =>
            Opacity(opacity: opacity, child: child),
        child: section,
      );
    }
    return Column(
      children: [
        ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 2),
          childrenPadding: const EdgeInsets.only(bottom: 7),
          key: PageStorageKey(('plan-day', plan.id, isoDay(day))),
          shape: const Border(),
          collapsedShape: const Border(),
          initiallyExpanded: day == activeDay || current,
          title: title,
          subtitle: Text(
            '${tasks.length}과목 · ${assigned == 0 ? '일정 없음' : '예정 ${durationLabel(assigned)}'}',
            style: TextStyle(color: colors.textSecondary, fontSize: 12),
          ),
          onExpansionChanged: (open) {
            if (open && day != activeDay) setState(() => selected = day);
          },
          children: [body],
        ),
        const Divider(height: 1),
      ],
    );
  }
}

class _PlanOverview extends StatelessWidget {
  const _PlanOverview({super.key, required this.plan, required this.today});

  final SavedPlan plan;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final status = today.isBefore(plan.start)
        ? '시작 예정'
        : today.isAfter(plan.end)
        ? '기간 종료'
        : '진행 중';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  plan.name.trim().isEmpty ? '나의 학습계획' : plan.name,
                  style: const TextStyle(
                    fontSize: 23,
                    height: 1.2,
                    letterSpacing: -.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.textScalerOf(context).scale(12) * 5,
              ),
              child: Text(
                status,
                textAlign: TextAlign.end,
                style: TextStyle(
                  color: colors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          plan.start.year == plan.end.year && plan.start.year == today.year
              ? '${shortDay(plan.start)} ~ ${shortDay(plan.end)}'
              : '${isoDay(plan.start)} ~ ${isoDay(plan.end)}',
          style: TextStyle(fontSize: 12, color: colors.textSecondary),
        ),
      ],
    );
  }
}

class _PlanDaySummary extends StatelessWidget {
  const _PlanDaySummary({
    required this.assigned,
    required this.actual,
    required this.percent,
    required this.upcoming,
    required this.recordsAvailable,
  });

  final int assigned;
  final Duration actual;
  final int? percent;
  final bool upcoming, recordsAvailable;

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.of(context);
    final actualLabel = !recordsAvailable
        ? '—'
        : actual > Duration.zero
        ? durationLabel(actual.inMinutes)
        : upcoming || assigned <= 0
        ? '—'
        : '0분';
    final fields = [
      ('예정 학습', assigned > 0 ? durationLabel(assigned) : '없음'),
      ('실제 학습', actualLabel),
      if (upcoming && assigned > 0 && percent == null)
        ('상태', '예정')
      else
        ('달성률', recordsAvailable && percent != null ? '$percent%' : '—'),
    ];
    return Semantics(
      key: const ValueKey('plan-day-summary'),
      label: fields
          .map(
            (field) => '${field.$1} ${field.$2 == '—' ? '표시할 값 없음' : field.$2}',
          )
          .join(', '),
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceSecondary,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Table(
            children: [
              TableRow(
                children: [
                  for (final (label, _) in fields)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(3, 0, 3, 3),
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 11,
                          height: 1.15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              TableRow(
                children: [
                  for (final (_, value) in fields)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Text(
                        value,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: colors.text,
                          fontSize: 16,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
