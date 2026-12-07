import 'dart:async';

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/study_history.dart';
import '../data/study_models.dart';
import '../data/study_timer.dart';
import '../data/study_timer_notifications.dart';
import 'design.dart';
import 'home_study_summary.dart';
import 'pace_colors.dart';
import 'pace_insights.dart';
import 'study_chart.dart';
import 'study_record_form.dart';
import 'study_delete_dialog.dart';
import 'study_range_picker.dart';
import 'study_timer_screen.dart';
import 'study_timeline.dart';
import 'subject_color_picker.dart' show StudySubjectColor;
import 'view_switch.dart';

typedef _SubjectTime = ({
  Object id,
  String name,
  int minutes,
  // 통계를 읽지 못했을 때 기록으로 과목별 시간을 보여 주는 경우에만 채운다.
  List<StudyRecord> sources,
  // [12-06 병합] 서버가 합친 과목별 시간. 있으면 sources(기록)는 비어 있다.
  StudySubjectTime? server,
});

class StudyRecordsScreen extends StatefulWidget {
  final Session session;
  final bool active;
  final DateTime Function() today;
  final VoidCallback? onOpenTimer;
  final ValueChanged<StudyTimer?>? onTimerBound;
  final VoidCallback? onRecordsChanged;
  final StudySubjectColor? colorForSubject;
  final TodayProgressSummary? dailySummary;
  final SavedPlan? insightsPlan;
  final bool insightsPlanReady;
  final Color? Function(StudyRecord)? colorForRecord;

  /// [12-06 병합 · 동건] 자격증·과목 이름으로 찾는 과목 색 (서버가 합친 과목별 통계용).
  final Color? Function(String? exam, String subject)? colorForNames;
  StudyRecordsScreen(
    this.session, {
    super.key,
    required this.active,
    this.today = dayInSeoul,
    this.onOpenTimer,
    this.onTimerBound,
    this.onRecordsChanged,
    this.colorForSubject,
    this.dailySummary,
    this.insightsPlan,
    this.insightsPlanReady = false,
    this.colorForRecord,
    this.colorForNames,
  });
  @override
  State<StudyRecordsScreen> createState() => StudyRecordsScreenState();
}

class StudyRecordsScreenState extends State<StudyRecordsScreen>
    with WidgetsBindingObserver {
  PassApi? account;
  int epoch = 0, view = 0, preset = 7, page = -1, pane = 0;
  late DateTime end = widget.today();
  late DateTime start = plusDays(end, -6);
  List<StudyRecord> records = [];
  final dayExpansion = <DateTime, bool>{};
  (int, DateTime, DateTime)? expansionRange;
  StudyStats? stats;
  List<_SubjectTime>? _subjectTimes;
  final _recordTaskChoices = <int, StudyTaskChoice>{};
  String? subjectTimesError;
  bool loadingRecords = false, loadingStats = false, paging = false;
  bool hasNext = false, denied = false, covered = false;
  String? recordError, statsError, pageError;
  DateTime? uncertainDate;
  DateTime? uncertainOriginalDate;
  int? uncertainMinutes;
  int? uncertainRecordId;
  bool uncertainDelete = false;
  final checkedDates = <String>{};
  final recordsScroll = ScrollController();
  StudyTimer? timer;
  Timer? ticker;
  final notifications = StudyTimerNotifications();
  bool notificationOverlay = false;
  bool get canWrite =>
      !widget.session.accountActionsBlocked &&
      uncertainDate == null &&
      timer?.restoring != true &&
      timer?.loadFailed != true &&
      timer?.locked != true;

  @override
  void initState() {
    super.initState();
    account = widget.session.account;
    widget.session.addListener(accountChanged);
    WidgetsBinding.instance.addObserver(this);
    notifications.addListener(notificationChanged);
    unawaited(
      notifications.attach(() {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || widget.session.accountActionsBlocked) return;
          widget.onOpenTimer?.call();
          unawaited(openNotificationTimer());
        });
      }),
    );
    bindTimer();
    ticker = Timer.periodic(Duration(seconds: 1), (_) => timer?.tick());
    if (widget.active) load();
  }

  void bindTimer() {
    final old = timer;
    if (old != null) {
      notifications.clear();
      old.removeListener(timerChanged);
      unawaited(old.pause());
      old.dispose();
    }
    final user = widget.session.user, api = account;
    if (user == null || api == null) {
      timer = null;
      publishTimer(null);
      return;
    }
    final next = StudyTimer(
      widget.session.drafts,
      widget.session.origin,
      user.id,
      isPlanChanging: () =>
          api.changingPlan || widget.session.accountActionsBlocked,
    );
    timer = api.planTimer = next;
    next.addListener(timerChanged);
    unawaited(next.restore());
    publishTimer(next);
  }

  void publishTimer(StudyTimer? clock) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(timer, clock)) widget.onTimerBound?.call(clock);
    });
  }

  void timerChanged() {
    if (!mounted) return;
    if (!denied && timer != null && !widget.session.accountActionsBlocked) {
      unawaited(notifications.sync(timer!));
    }
    var inspect = false;
    setState(() {
      final clock = timer;
      if (clock?.phase == StudyTimerPhase.uncertain &&
          clock?.date != null &&
          uncertainDate == null) {
        uncertainDate = clock!.date;
        uncertainMinutes = clock.minutes;
        uncertainOriginalDate = null;
        uncertainRecordId = null;
        uncertainDelete = false;
        checkedDates.clear();
        preset = 0;
        view = 0;
        start = clock.date!;
        end = clock.date!;
        inspect = true;
      }
    });
    if (inspect) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) load();
      });
    }
  }

  void notificationChanged() {
    if (mounted) setState(() {});
  }

  Future<void> resumeNotification() async {
    final clock = timer, api = account;
    if (clock == null || denied || widget.session.accountActionsBlocked) return;
    final elapsed = await notifications.elapsed();
    if (!mounted ||
        denied ||
        !identical(timer, clock) ||
        !identical(api, account)) {
      return;
    }
    if (elapsed != null) await clock.alignElapsed(elapsed);
    clock.tick();
    await notifications.sync(clock, refresh: true);
  }

  Future<bool> prepareForWithdrawal() async {
    final clock = timer, api = account;
    if (clock == null || api == null) return false;
    bool ready() =>
        mounted &&
        identical(timer, clock) &&
        identical(widget.session.account, api) &&
        !api.changingPlan &&
        !covered &&
        !notificationOverlay &&
        !denied &&
        uncertainDate == null &&
        clock.available &&
        clock.error == null &&
        !clock.locked;
    if (!ready()) return false;
    try {
      if (!await clock.pause().timeout(Duration(seconds: 5)) || !ready()) {
        return false;
      }
      return await notifications.stopForWithdrawal().timeout(
            Duration(seconds: 5),
          ) &&
          ready();
    } on TimeoutException {
      return false;
    }
  }

  void clear() {
    records = [];
    _recordTaskChoices.clear();
    stats = null;
    _subjectTimes = null;
    subjectTimesError = null;
    page = -1;
    hasNext = false;
    recordError = null;
    statsError = null;
    pageError = null;
    loadingRecords = false;
    loadingStats = false;
    paging = false;
  }

  void accountChanged() {
    if (!mounted || identical(account, widget.session.account)) return;
    if (identical(account?.planTimer, timer)) account?.planTimer = null;
    setState(() {
      epoch++;
      dayExpansion.clear();
      account = widget.session.account;
      denied = false;
      uncertainDate = null;
      uncertainMinutes = null;
      uncertainRecordId = null;
      uncertainDelete = false;
      uncertainOriginalDate = null;
      checkedDates.clear();
      clear();
      bindTimer();
    });
    if (widget.active && !covered) load();
  }

  @override
  void didUpdateWidget(StudyRecordsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      oldWidget.session.removeListener(accountChanged);
      widget.session.addListener(accountChanged);
    }
    if (!identical(account, widget.session.account)) accountChanged();
    if (oldWidget.active != widget.active) {
      if (widget.active) {
        showTimer();
      } else {
        epoch++;
        clear();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(resumeNotification());
    if (state == AppLifecycleState.resumed &&
        mounted &&
        widget.active &&
        !covered &&
        ModalRoute.of(context)?.isCurrent == true) {
      load();
    }
  }

  @override
  void dispose() {
    recordsScroll.dispose();
    if (identical(account?.planTimer, timer)) account?.planTimer = null;
    notifications.removeListener(notificationChanged);
    notifications.dispose();
    ticker?.cancel();
    timer?.removeListener(timerChanged);
    if (timer case final clock?) {
      unawaited(clock.pause());
      clock.dispose();
    }
    epoch++;
    widget.session.removeListener(accountChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool current(PassApi api, int turn) =>
      mounted &&
      widget.active &&
      pane != 0 &&
      !covered &&
      !denied &&
      turn == epoch &&
      identical(account, api) &&
      identical(widget.session.account, api);

  void forbid() {
    if (!mounted) return;
    notifications.clear();
    if (timer case final clock?) unawaited(clock.pause());
    setState(() {
      epoch++;
      denied = true;
      clear();
    });
  }

  bool permissionError(Object e) =>
      e is ApiError && (e.status == 401 || e.status == 403);

  StudyTaskChoice? _matchingTask(StudyRecord record, StudyTaskChoice? task) {
    if (task == null ||
        record.planId != null && task.planId != record.planId ||
        record.subjectId != null &&
            task.subjectId != null &&
            task.subjectId != record.subjectId) {
      return null;
    }
    return task;
  }

  Color? _recordColor(StudyRecord record) {
    final direct = widget.colorForRecord?.call(record);
    if (direct != null) return direct;
    final task = _recordTask(record);
    return task == null ? null : widget.colorForSubject?.call(task);
  }

  StudyTaskChoice? _recordTask(StudyRecord record) {
    final task = _matchingTask(record, _recordTaskChoices[record.taskId]);
    final name = record.subjectName?.trim();
    if (task == null ||
        name != null && name.isNotEmpty && name != task.subjectName?.trim()) {
      return null;
    }
    return task;
  }

  Set<int> _unresolvedColorTasks(Iterable<StudyRecord> history) => {
    if (widget.colorForRecord != null && widget.colorForSubject != null)
      for (final record in history)
        if (record.taskId case final id?
            when !_recordTaskChoices.containsKey(id) &&
                widget.colorForRecord!(record) == null)
          id,
  };

  Future<void> _loadRecordDetails(
    PassApi api,
    int turn,
    List<StudyRecord> items,
  ) async {
    final taskIds = {
      for (final record in items)
        if (record.taskId case final id?
            when !_recordTaskChoices.containsKey(id))
          id,
    };
    if (taskIds.isEmpty) return;
    try {
      final tasks = await readStudyTaskChoices(
        api,
        includeReplaced: true,
        taskIds: taskIds,
        isCurrent: () => current(api, turn),
      );
      if (tasks == null || !current(api, turn)) return;
      setState(
        () => _recordTaskChoices.addEntries(
          tasks.map((task) => MapEntry(task.id, task)),
        ),
      );
    } catch (_) {
      // History remains usable when optional certification metadata is unavailable.
    }
  }

  Future<void> load() async {
    final api = account;
    if (!mounted ||
        !widget.active ||
        pane == 0 ||
        covered ||
        denied ||
        api == null) {
      return;
    }
    if (preset != 0 && uncertainDate == null) {
      end = widget.today();
      start = plusDays(end, 1 - preset);
    }
    final turn = ++epoch, from = start, to = end;
    final range = (preset, from, to);
    final sameRange = expansionRange == range;
    if (!sameRange) {
      dayExpansion.clear();
      expansionRange = range;
    }
    final keepHistory = view == 0 && sameRange && records.isNotEmpty;
    final lastPage = keepHistory ? page : 0;
    setState(() {
      if (!keepHistory) clear();
      paging = false;
      pageError = null;
      recordError = null;
      statsError = null;
      loadingRecords = true;
      loadingStats = true;
    });
    if (view == 0) {
      await Future.wait([
        readHistory(api, turn, from, to, lastPage),
        readStats(api, turn, from, to),
      ]);
      return;
    }
    // [12-06 병합] 과목별·날짜별 합계(계획 연결 시간 포함)는 서버가 합친 값을 그대로 쓴다.
    await readStats(api, turn, from, to);
    if (!current(api, turn)) return;
    final server = stats?.subjects;
    if (server != null) {
      setState(() {
        _subjectTimes = [
          for (final s in server)
            (
              id: s.subjectId ?? (null, null, s.name),
              name: s.name,
              minutes: s.minutes,
              sources: const <StudyRecord>[],
              server: s,
            ),
        ];
      });
      return;
    }
    // 통계를 읽지 못했을 때만 기록으로 과목별 시간을 보여 준다.
    await readSubjectTimes(api, turn, from, to);
  }

  Future<void> readSubjectTimes(
    PassApi api,
    int turn,
    DateTime from,
    DateTime to,
  ) async {
    try {
      final history = await readStudyHistory(
        api,
        from,
        to,
        pageSize: 100,
        isCurrent: () => current(api, turn),
      );
      if (history == null || !current(api, turn)) return;
      String? subjectName(String? value) {
        final name = value?.trim();
        return name == null || name.isEmpty ? null : name;
      }

      final knownNames = <int, String>{};
      for (final record in history) {
        final id = record.subjectId, name = subjectName(record.subjectName);
        if (id != null && name != null) {
          knownNames.putIfAbsent(id, () => name);
        }
      }
      final missing = {
        for (final record in history)
          if (subjectName(record.subjectName) == null &&
              !knownNames.containsKey(record.subjectId) &&
              record.taskId != null)
            record.taskId!,
      };
      final taskIds = {...missing, ..._unresolvedColorTasks(history)};
      final linkedTasks = <int, StudyTaskChoice>{};
      if (taskIds.isNotEmpty) {
        try {
          final found = await readStudyTaskChoices(
            api,
            includeReplaced: true,
            taskIds: taskIds,
            isCurrent: () => current(api, turn),
          );
          if (found == null) return;
          for (final task in found) {
            linkedTasks[task.id] = task;
          }
        } catch (error) {
          if (missing.isNotEmpty && permissionError(error)) rethrow;
          // Keep the confirmed minutes even when optional task details are unavailable.
        }
      }
      if (!current(api, turn)) return;
      final totals = <Object, _SubjectTime>{};
      for (final record in history) {
        final linked = missing.contains(record.taskId)
            ? _matchingTask(record, linkedTasks[record.taskId])
            : null;
        final id = record.subjectId ?? linked?.subjectId;
        final name =
            subjectName(record.subjectName) ??
            knownNames[id] ??
            subjectName(linked?.subjectName);
        final label =
            name ??
            (record.taskId == null && id == null ? '과목 미연결' : '과목 이름 없음');
        // Older records without a subject ID use the saved subject name.
        final Object key = id ?? (null, null, label);
        final prior = totals[key];
        final sources = prior?.sources ?? <StudyRecord>[];
        sources.add(record);
        totals[key] = (
          id: key,
          name: name ?? prior?.name ?? label,
          minutes: (prior?.minutes ?? 0) + record.minutes,
          sources: sources,
          server: null,
        );
      }
      final ordered = totals.values.toList()
        ..sort((a, b) {
          final duration = b.minutes.compareTo(a.minutes);
          return duration != 0 ? duration : a.name.compareTo(b.name);
        });
      setState(() {
        _recordTaskChoices.addAll(linkedTasks);
        _subjectTimes = ordered;
      });
    } catch (e) {
      if (!current(api, turn)) return;
      if (permissionError(e)) {
        forbid();
        return;
      }
      setState(() => subjectTimesError = friendly(e));
    }
  }

  Future<void> readHistory(
    PassApi api,
    int turn,
    DateTime from,
    DateTime to,
    int lastPage,
  ) async {
    Future<({List<StudyRecord> items, int page, bool hasNext})?>
    history() async {
      final items = <int, StudyRecord>{};
      for (var index = 0; index <= lastPage; index++) {
        final result = await api.studySessions(from, to, page: index);
        if (!current(api, turn)) return null;
        if (result.page != index ||
            result.items.any(
              (r) => r.date.isBefore(from) || r.date.isAfter(to),
            )) {
          throw const FormatException('Unexpected study page');
        }
        for (final record in result.items) {
          items.putIfAbsent(record.id, () => record);
        }
        if (!result.hasNext || index == lastPage) {
          return (
            items: items.values.toList(),
            page: index,
            hasNext: result.hasNext,
          );
        }
      }
      return null;
    }

    try {
      final result = await history();
      if (!current(api, turn) || result == null) return;
      setState(() {
        loadingRecords = false;
        records = result.items;
        page = result.page;
        hasNext = result.hasNext;
        markInspectedDate(from, to, result.hasNext);
      });
      unawaited(_loadRecordDetails(api, turn, result.items));
    } catch (error) {
      if (!current(api, turn)) return;
      if (permissionError(error)) {
        forbid();
        return;
      }
      setState(() {
        loadingRecords = false;
        recordError = friendly(error);
      });
    }
  }

  Future<void> readStats(
    PassApi api,
    int turn,
    DateTime from,
    DateTime to,
  ) async {
    try {
      final result = await api.studyStats(from, to);
      if (!current(api, turn)) return;
      if (result.start != from || result.end != to) {
        throw FormatException('Unexpected study range');
      }
      setState(() {
        stats = result;
        loadingStats = false;
      });
    } catch (e) {
      if (!current(api, turn)) return;
      if (permissionError(e)) {
        forbid();
        return;
      }
      setState(() {
        stats = null;
        loadingStats = false;
        statsError = friendly(e);
      });
    }
  }

  Future<void> more() async {
    final api = account;
    if (api == null ||
        denied ||
        paging ||
        loadingRecords ||
        !hasNext ||
        page >= 10000) {
      return;
    }
    final turn = epoch, next = page + 1;
    final from = start, to = end;
    setState(() {
      paging = true;
      pageError = null;
    });
    try {
      final result = await api.studySessions(from, to, page: next);
      if (!current(api, turn)) return;
      if (result.page != next ||
          result.items.any(
            (r) => r.date.isBefore(from) || r.date.isAfter(to),
          )) {
        throw FormatException('Unexpected study page');
      }
      final ids = records.map((r) => r.id).toSet();
      setState(() {
        records = [...records, ...result.items.where((r) => ids.add(r.id))];
        page = next;
        hasNext = result.hasNext;
        markInspectedDate(from, to, result.hasNext);
        paging = false;
      });
      unawaited(_loadRecordDetails(api, turn, result.items));
    } catch (e) {
      if (!current(api, turn)) return;
      if (permissionError(e)) {
        forbid();
        return;
      }
      setState(() {
        paging = false;
        pageError = friendly(e);
      });
    }
  }

  void period(int days) {
    setState(() {
      preset = days;
      end = widget.today();
      start = plusDays(end, 1 - days);
    });
    load();
  }

  Future<void> custom() async {
    final api = account;
    if (api == null || denied || uncertainDate != null) return;
    final range = await pickStudyRange(
      context,
      initial: DateTimeRange(start: start, end: end),
      today: widget.today(),
    );
    if (!mounted ||
        range == null ||
        !identical(account, api) ||
        denied ||
        uncertainDate != null) {
      return;
    }
    setState(() {
      preset = 0;
      start = range.start;
      end = range.end;
    });
    load();
  }

  String? _recordCertification(StudyRecord record) {
    final id = record.taskId;
    if (id == null) return null;
    return _recordTaskChoices[id]?.certificationName ??
        widget.insightsPlan?.byDay.values
            .expand((tasks) => tasks)
            .where((task) => task.id == id)
            .firstOrNull
            ?.exam;
  }

  Future<void> add({StudyRecord? original}) async {
    final api = account;
    if (api == null || denied || covered || !canWrite) return;
    setState(() {
      covered = true;
      epoch++;
      loadingRecords = false;
      loadingStats = false;
      paging = false;
    });
    final result = await Navigator.push<StudyRecord>(
      context,
      MaterialPageRoute(
        builder: (_) => StudyRecordForm(
          widget.session,
          record: original,
          originalCertification: original == null
              ? null
              : _recordCertification(original),
          originalSubjectColor: original == null
              ? null
              : widget.colorForRecord?.call(original),
          colorForSubject: widget.colorForSubject,
          onForbidden: forbid,
          onUncertain: (date, minutes) {
            if (mounted && identical(api, widget.session.account)) {
              setState(() {
                uncertainDate = date;
                uncertainMinutes = minutes;
                uncertainOriginalDate = original?.date;
                uncertainRecordId = original?.id;
                uncertainDelete = false;
                checkedDates.clear();
              });
            }
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() => covered = false);
    if (!identical(api, widget.session.account) || denied) {
      load();
      return;
    }
    final date = result?.date ?? uncertainDate;
    if (date != null) {
      setState(() {
        view = 0;
        dayExpansion[date] = true;
        if (uncertainDate != null ||
            date.isBefore(start) ||
            date.isAfter(end)) {
          preset = 0;
          start = date;
          end = date;
        }
      });
    }
    if (result != null || uncertainDate != null) {
      widget.onRecordsChanged?.call();
    }
    if (result != null) {
      toast(
        context,
        original == null
            ? '공부시간 ${durationLabel(result.minutes)}을 저장했어요.'
            : '공부시간을 ${durationLabel(result.minutes)}으로 수정했어요.',
      );
    }
    await load();
  }

  Future<void> remove(StudyRecord record) async {
    final api = account;
    if (api == null || denied || covered || !canWrite) return;
    setState(() {
      covered = true;
      epoch++;
      loadingRecords = false;
      loadingStats = false;
      paging = false;
    });
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StudyDeleteDialog(
        widget.session,
        api,
        record,
        onForbidden: forbid,
        onUncertain: () {
          if (mounted && identical(api, widget.session.account)) {
            setState(() {
              uncertainDate = record.date;
              uncertainMinutes = record.minutes;
              uncertainOriginalDate = null;
              uncertainRecordId = record.id;
              uncertainDelete = true;
              checkedDates.clear();
            });
          }
        },
      ),
    );
    if (!mounted) return;
    setState(() => covered = false);
    if (!identical(api, widget.session.account) || denied) {
      load();
      return;
    }
    if (uncertainDate != null) {
      setState(() {
        preset = 0;
        view = 0;
        start = uncertainDate!;
        end = uncertainDate!;
      });
    }
    if (deleted == true || uncertainDate != null) {
      widget.onRecordsChanged?.call();
    }
    if (deleted == true) toast(context, '학습기록을 삭제했어요.');
    await load();
  }

  Future<bool> selectPlannedTask(
    SavedPlan plan,
    StudyTask task, {
    required bool Function() isCurrent,
  }) async {
    final api = account;
    final clock = timer;
    if (api == null ||
        clock == null ||
        covered ||
        denied ||
        !canWrite ||
        !clock.available) {
      throw ApiError('기록 화면에서 현재 타이머나 저장 상태를 먼저 확인해 주세요.');
    }
    final planId = plan.id;
    if (planId == null || isoDay(task.date) != isoDay(widget.today())) {
      throw ApiError('오늘 학습계획을 새로고침한 뒤 다시 선택해 주세요.');
    }
    StudyTaskChoice? match;
    for (var page = 0; ; page++) {
      final result = await api.studyPlanTasks(date: task.date, page: page);
      if (!mounted ||
          !isCurrent() ||
          !identical(api, account) ||
          !identical(timer, clock)) {
        return false;
      }
      if (result.page != page || (result.hasNext && result.items.isEmpty)) {
        throw ApiError('과목 목록을 확인하지 못했어요. 다시 시도해 주세요.');
      }
      for (final choice in result.items) {
        if (choice.status != 'ACTIVE' ||
            choice.planId != planId ||
            choice.planVersion != plan.version ||
            task.id != null && choice.id != task.id ||
            choice.scheduledDate == null ||
            isoDay(choice.scheduledDate!) != isoDay(task.date) ||
            choice.certificationName?.trim() != task.exam.trim() ||
            choice.subjectName?.trim() != task.subject.trim()) {
          continue;
        }
        if (match != null && match.id != choice.id) {
          throw ApiError('같은 이름의 계획 항목이 여러 개 있어요. 기록에서 과목을 선택해 주세요.');
        }
        match = choice;
      }
      if (!result.hasNext) break;
    }
    if (match == null || isoDay(task.date) != isoDay(widget.today())) {
      throw ApiError('현재 계획과 과목을 확인하지 못했어요. 홈을 새로고침한 뒤 다시 시도해 주세요.');
    }
    if (covered || denied || !canWrite || !clock.available) {
      throw ApiError('기록 화면에서 현재 타이머나 저장 상태를 먼저 확인해 주세요.');
    }
    if (clock.task?.id == match.id &&
        clock.task?.planVersion == match.planVersion &&
        !clock.dayEnded) {
      return true;
    }
    if (clock.phase == StudyTimerPhase.running ||
        clock.elapsed > Duration.zero ||
        clock.dayEnded) {
      throw ApiError('기존 측정 시간이 남아 있어요. 기록 탭에서 저장하거나 정리한 뒤 과목을 바꿔 주세요.');
    }
    if (!await clock.choose(match)) {
      throw ApiError('선택한 과목을 저장하지 못했어요. 기록 탭에서 타이머를 확인해 주세요.');
    }
    return mounted && isCurrent() && identical(timer, clock);
  }

  /// [12-03] 측정 중인지 (집중 잠금: 측정 중에는 타이머 화면에서 벗어나지 못한다).
  bool get measuring => timer?.phase == StudyTimerPhase.running;

  static const lockedMessage = '측정 중에는 이동할 수 없어요 · 일시정지 후 이동';
  static bool _lockOffered = false;

  /// [12-03] 측정을 시작할 때 "다른 앱 위에 표시" 권한이 없으면 한 번 안내한다.
  /// 권한이 없어도 앱 안의 잠금은 동작하고, 다른 앱으로 나갔을 때 돌아오라는 안내만 빠진다.
  Future<void> offerFocusLock() async {
    if (_lockOffered || !mounted) return;
    final allowed = await notifications.overlayAllowed();
    if (allowed != false || !mounted || _lockOffered) return;
    _lockOffered = true;
    final open = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('집중 잠금 사용'),
        content: Text(
          '측정 중 다른 앱으로 나가면 측정 화면으로 돌아오도록 안내해요.\n'
          '사용하려면 설정에서 PASS PACE 의 "다른 앱 위에 표시"를 허용해 주세요.\n'
          '알림창은 그대로 내려서 볼 수 있고, 일시정지하면 잠금이 풀려요.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text('나중에'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text('설정 열기'),
          ),
        ],
      ),
    );
    if (open == true) await notifications.openOverlaySettings();
  }

  void showTimer() {
    if (!mounted || covered) return;
    if (uncertainDate != null && timer?.phase != StudyTimerPhase.uncertain) {
      openRecords(0);
      return;
    }
    setState(() {
      pane = 0;
      epoch++;
      clear();
    });
  }

  Future<void> openNotificationTimer() async {
    final clock = timer, api = account;
    if (!mounted ||
        clock == null ||
        api == null ||
        denied ||
        notificationOverlay) {
      return;
    }
    if (!Navigator.of(context).canPop()) {
      showTimer();
      return;
    }
    notificationOverlay = true;
    try {
      final result = await Navigator.push<StudyRecord>(
        context,
        MaterialPageRoute(
          builder: (_) => StudyTimerScreen(
            widget.session,
            clock,
            colorForSubject: widget.colorForSubject,
            onForbidden: forbid,
            canSave: () =>
                !widget.session.accountActionsBlocked &&
                !covered &&
                uncertainDate == null &&
                !denied &&
                identical(api, widget.session.account),
            notificationNotice: notifications.notice,
            onNotificationSettings: notifications.openSettings,
            onGoal: (left, minutes) =>
                notifications.setGoal(clock, left, minutes),
            onMeasurementStarted: offerFocusLock,
            onUncertain: (date, minutes) {
              if (mounted && identical(api, widget.session.account)) {
                timerChanged();
              }
            },
            onSaved: (record) {
              if (mounted &&
                  identical(api, widget.session.account) &&
                  identical(clock, timer)) {
                timerSaved(record);
              }
            },
          ),
        ),
      );
      if (mounted && result != null && identical(api, widget.session.account)) {
        timerSaved(result);
      }
    } finally {
      notificationOverlay = false;
    }
  }

  void openRecords(int selectedView) {
    if (!mounted || covered) return;
    setState(() {
      if (selectedView == 0 && pane != 1) dayExpansion.clear();
      pane = selectedView + 1;
      view = selectedView;
      epoch++;
      clear();
    });
    load();
  }

  void timerSaved(StudyRecord record) {
    if (!mounted) return;
    toast(context, '공부시간 ${durationLabel(record.minutes)}을 저장했어요.');
    setState(() {
      if (record.date.isBefore(start) || record.date.isAfter(end)) {
        preset = 0;
        start = record.date;
        end = record.date;
      }
    });
    if (pane != 0) load();
    // [12-02] 타이머 저장으로 계획이 바뀔 수 있다(미리 한 분량을 원래 날짜로 되돌림) → 홈이 계획을 다시 읽게 한다.
    widget.onRecordsChanged?.call();
  }

  Widget withViewSwitch(Widget body) => Column(
    children: [
      ColoredBox(
        color: PaceColors.of(context).canvas,
        child: WidthLimit(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ViewSwitch(
              key: ValueKey('study-pane-switch'),
              selected: pane,
              options: [
                ViewSwitchOption(
                  '타이머',
                  ValueKey('study-timer-open'),
                  timer != null &&
                          (uncertainDate == null ||
                              timer?.phase == StudyTimerPhase.uncertain)
                      ? showTimer
                      : null,
                ),
                ViewSwitchOption(
                  '학습기록',
                  ValueKey('open-study-history'),
                  () => measuring
                      ? toast(context, lockedMessage)
                      : openRecords(0),
                ),
                ViewSwitchOption(
                  '통계',
                  ValueKey('open-study-statistics'),
                  uncertainDate == null
                      ? () => measuring
                            ? toast(context, lockedMessage)
                            : openRecords(1)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
      Expanded(child: body),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (denied || account == null) {
      return ScrollBody(
        children: [
          EmptyPanel(
            Icons.lock_outline,
            '기록을 확인할 수 없어요',
            '로그인 상태와 권한을 다시 확인해 주세요.',
            action: '다시 로그인',
            onTap: widget.session.logout,
          ),
        ],
      );
    }
    final clock = timer;
    if (pane == 0 && clock != null) {
      return withViewSwitch(
        TickerMode(
          enabled: widget.active,
          child: StudyTimerScreen(
            widget.session,
            clock,
            key: ObjectKey(clock),
            colorForSubject: widget.colorForSubject,
            embedded: true,
            dailySummary: widget.dailySummary,
            active: widget.active,
            notificationNotice: notifications.notice,
            onNotificationSettings: notifications.enabled
                ? notifications.openSettings
                : null,
            onForbidden: forbid,
            canSave: () => !widget.session.accountActionsBlocked,
            onGoal: (left, minutes) =>
                notifications.setGoal(clock, left, minutes),
            onMeasurementStarted: offerFocusLock,
            onUncertain: (date, minutes) {
              timerChanged();
            },
            onHistory: () => openRecords(0),
            onSaved: timerSaved,
          ),
        ),
      );
    }
    final Widget content;
    if (view == 0) {
      final byDay = <DateTime, List<StudyRecord>>{};
      for (final record in records) {
        (byDay[record.date] ??= []).add(record);
      }
      final days = byDay.keys.toList()..sort((a, b) => b.compareTo(a));
      final expanded = {
        for (final day in days) day: dayExpansion[day] ?? day == days.first,
      };
      final recordById = {for (final record in records) record.id: record};
      final totals = {
        if (!loadingRecords && !loadingStats)
          for (final day in stats?.days ?? <StudyDay>[]) day.date: day.minutes,
      };
      final today = widget.today();
      DateTime monthOf(DateTime day) => DateTime(day.year, day.month);
      final showMonths = monthOf(start) != monthOf(end);
      final monthStarts = {
        if (showMonths)
          for (var index = 0; index < days.length; index++)
            if (index == 0 || monthOf(days[index - 1]) != monthOf(days[index]))
              days[index],
      };
      final more = hasNext;
      final colors = historyColors;
      content = Theme(
        data: athleticWhiteTheme(Theme.of(context)),
        child: ColoredBox(
          color: colors.canvas,
          child: StudyTimeline(
            key: const ValueKey('study-view-0'),
            controller: recordsScroll,
            range: (preset, start, end),
            header: header(),
            footer: historyFooter(),
            rows: [
              for (final day in days) ...[
                if (monthStarts.contains(day))
                  (date: monthOf(day), recordId: null, month: true),
                (date: day, recordId: null, month: false),
                if (expanded[day]!)
                  for (final record in byDay[day]!)
                    (date: day, recordId: record.id, month: false),
              ],
            ],
            rowBuilder: (row) {
              final day = row.date;
              if (row.month) {
                return Padding(
                  padding: EdgeInsets.only(
                    top: day == monthOf(days.first) ? 6 : 15,
                    bottom: 4,
                  ),
                  child: Row(
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          '${day.year}년 ${day.month}월',
                          key: ValueKey('history-month-${isoDay(day)}'),
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: colors == PaceColors.dark
                              ? colors.divider
                              : const Color(0xffdfe5ed),
                        ),
                      ),
                    ],
                  ),
                );
              }
              final items = byDay[day]!;
              if (row.recordId case final id?) {
                return recordRow(
                  recordById[id]!,
                  first: items.first.id == id,
                  last: items.last.id == id,
                );
              }
              final isOpen = expanded[day]!;
              final loadedMinutes = items.fold(
                0,
                (sum, record) => sum + record.minutes,
              );
              final totalMinutes = totals[day];
              final lastPageBoundary = more && day == days.last;
              return StudyTimelineDay(
                date: day,
                minutes: totalMinutes ?? loadedMinutes,
                recordCount: items.length,
                colors: colors,
                expanded: isOpen,
                today: day == today,
                divider: day != days.first && !monthStarts.contains(day),
                partial: totalMinutes == null && lastPageBoundary,
                partialCount:
                    lastPageBoundary &&
                    (totalMinutes == null || totalMinutes > loadedMinutes),
                onTap: () => setState(() => dayExpansion[day] = !isOpen),
              );
            },
          ),
        ),
      );
    } else {
      content = Theme(
        data: athleticWhiteTheme(Theme.of(context)),
        child: Material(
          color: historyColors.canvas,
          child: ListView(
            key: const ValueKey('study-view-1'),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [header(), statistics()],
          ),
        ),
      );
    }
    return withViewSwitch(
      PopScope(
        canPop: !widget.active,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && widget.active) showTimer();
        },
        child: WidthLimit(
          child: RefreshIndicator(onRefresh: load, child: content),
        ),
      ),
    );
  }

  void markInspectedDate(DateTime from, DateTime to, bool morePages) {
    if (uncertainDate == null || from != to) return;
    final found =
        uncertainRecordId != null &&
        records.any((r) => r.id == uncertainRecordId);
    if (found || !morePages) checkedDates.add(isoDay(from));
  }

  void inspectUncertainDate(DateTime date) {
    if (!mounted ||
        uncertainDate == null ||
        account == null ||
        denied ||
        covered) {
      return;
    }
    setState(() {
      preset = 0;
      start = date;
      end = date;
      dayExpansion[date] = true;
      view = 0;
    });
    load();
  }

  bool get inspectedUncertain =>
      uncertainDate != null &&
      checkedDates.contains(isoDay(uncertainDate!)) &&
      (uncertainOriginalDate == null ||
          checkedDates.contains(isoDay(uncertainOriginalDate!)));

  Widget header() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (uncertainDate != null) ...[
        AlertText(
          uncertainDelete
              ? '${isoDay(uncertainDate!)} · $uncertainMinutes분 기록의 삭제 결과를 확인해 주세요. 목록에서 해당 기록을 찾거나 끝까지 확인한 뒤 계속해 주세요.'
              : uncertainOriginalDate == null
              ? '${isoDay(uncertainDate!)} · $uncertainMinutes분의 저장 결과를 확인해 주세요. 같은 기록이 있는지 목록을 먼저 확인한 후 추가해 주세요.'
              : '수정 결과를 확인해 주세요. 수정 전 ${isoDay(uncertainOriginalDate!)}과 요청한 ${isoDay(uncertainDate!)} · $uncertainMinutes분의 기록을 확인한 후 계속해 주세요.',
        ),
        if (uncertainOriginalDate != null &&
            uncertainOriginalDate != uncertainDate)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () {
                  final date = uncertainOriginalDate;
                  if (date != null) inspectUncertainDate(date);
                },
                child: Text('수정 전 날짜 보기'),
              ),
              OutlinedButton(
                onPressed: () {
                  final date = uncertainDate;
                  if (date != null) inspectUncertainDate(date);
                },
                child: Text('수정 요청 날짜 보기'),
              ),
            ],
          ),
        if (!inspectedUncertain)
          HelpText('확인할 기록이 보이지 않으면 ‘이전 기록 더 보기’로 이어서 확인해 주세요.'),
        OutlinedButton(
          onPressed:
              !loadingRecords &&
                  recordError == null &&
                  inspectedUncertain &&
                  timer?.storing != true
              ? () async {
                  final api = account;
                  final clock = timer;
                  final session = widget.session;
                  if (clock?.phase == StudyTimerPhase.uncertain) {
                    final found = await showDialog<bool>(
                      context: context,
                      builder: (dialog) => AlertDialog(
                        title: Text('타이머 기록 확인'),
                        content: Text(
                          '목록에서 방금 저장한 기록을 찾았나요? 기록이 없다면 측정한 시간을 유지해요. 다시 저장하기 전에는 중복 기록이 없는지 확인해 주세요.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialog),
                            child: Text('다시 확인'),
                          ),
                          OutlinedButton(
                            onPressed: () => Navigator.pop(dialog, false),
                            child: Text('기록 없음 · 측정 유지'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialog, true),
                            child: Text('저장된 기록 확인'),
                          ),
                        ],
                      ),
                    );
                    if (!mounted ||
                        found == null ||
                        !identical(api, widget.session.account) ||
                        !identical(clock, timer)) {
                      return;
                    }
                    final subject = clock!.task;
                    final done = found
                        ? await clock.reset(verified: true)
                        : await clock.retainAfterInspection();
                    if (!done) return;
                    if (found) {
                      await restoreSavedTimerSubject(
                        clock,
                        subject,
                        session,
                        api,
                      );
                    }
                  }
                  if (!mounted || !identical(api, widget.session.account)) {
                    return;
                  }
                  if (recordsScroll.hasClients) recordsScroll.jumpTo(0);
                  setState(() {
                    uncertainDate = null;
                    uncertainMinutes = null;
                    uncertainOriginalDate = null;
                    uncertainRecordId = null;
                    uncertainDelete = false;
                    checkedDates.clear();
                  });
                }
              : null,
          child: Text('기록 확인 완료'),
        ),
      ],
      historyToolbar(),
      if (view == 0) ?historySummary(),
    ],
  );

  PaceColors get historyColors =>
      Theme.of(context).brightness == Brightness.dark
      ? PaceColors.dark
      : PaceColors.homeLight;

  bool get historyIsEmpty =>
      records.isEmpty && !loadingRecords && recordError == null;

  String get historyDateRange {
    final includeYear =
        start.year != end.year || end.year != widget.today().year;
    String date(DateTime day) {
      final iso = isoDay(day);
      return (includeYear ? iso : iso.substring(5)).replaceAll('-', '.');
    }

    return start == end ? date(start) : '${date(start)} – ${date(end)}';
  }

  Widget historyToolbar() {
    final colors = historyColors;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 17),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: PopupMenuButton<int>(
              key: const ValueKey('history-period'),
              tooltip: '조회 기간 변경',
              enabled: uncertainDate == null,
              initialValue: preset,
              color: colors.surface,
              shape: shape,
              onSelected: (days) {
                if (uncertainDate != null) return;
                if (days == 0) {
                  custom();
                } else if (days != preset) {
                  period(days);
                }
              },
              itemBuilder: (_) => [
                for (final days in [7, 30, 0])
                  CheckedPopupMenuItem<int>(
                    key: ValueKey('history-days-$days'),
                    value: days,
                    checked: days == preset,
                    child: Text(days == 0 ? '직접 선택' : '최근 $days일'),
                  ),
              ],
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                decoration: ShapeDecoration(
                  color: colors.surfaceSecondary,
                  shape: shape,
                ),
                padding: const EdgeInsets.fromLTRB(12, 8, 9, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.calendar_month_outlined,
                      size: 18,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        preset == 0 ? historyDateRange : '최근 $preset일',
                        style: TextStyle(
                          color: colors.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(
                      Icons.expand_more,
                      size: 18,
                      color: colors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (view == 0) ...[
            const SizedBox(width: 12),
            historyAddButton(secondary: historyIsEmpty),
          ],
        ],
      ),
    );
  }

  Widget historyAddButton({bool empty = false, bool secondary = false}) {
    final colors = historyColors;
    return TextButton.icon(
      key: ValueKey(empty ? 'history-empty-add' : 'history-add'),
      onPressed: canWrite ? add : null,
      style: TextButton.styleFrom(
        minimumSize: empty ? const Size(154, 50) : const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        backgroundColor: secondary ? colors.surfaceSecondary : colors.brand,
        disabledBackgroundColor: colors.surfaceSecondary,
        foregroundColor: secondary ? colors.text : colors.onBrand,
        disabledForegroundColor: colors.textSecondary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: TextStyle(
          fontSize: empty ? 14 : 13,
          fontWeight: FontWeight.w800,
        ),
      ),
      icon: const Icon(Icons.add, size: 18),
      label: const Text('기록 추가'),
    );
  }

  Widget? historySummary() {
    if (records.isEmpty) return null;
    final colors = historyColors;
    final summary = loadingRecords || loadingStats ? null : stats;
    final minutes =
        summary?.totalMinutes ??
        records.fold<int>(0, (total, record) => total + record.minutes);
    final studyDays =
        summary?.days.where((day) => day.minutes > 0).length ??
        records.map((record) => record.date).toSet().length;
    final partial = summary == null && hasNext;
    final time = durationLabel(minutes);
    final labelStyle = TextStyle(
      color: colors.textSecondary,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );
    final includeYear =
        start.year != end.year || end.year != widget.today().year;
    String displayDay(DateTime day) =>
        includeYear ? '${day.year}년 ${shortDay(day)}' : shortDay(day);
    final range = start == end
        ? displayDay(start)
        : '${displayDay(start)} ~ ${displayDay(end)}';
    Widget metric(String label, String value, String id) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: labelStyle),
          const SizedBox(height: 2),
          Text(
            value,
            key: ValueKey(id),
            style: TextStyle(
              color: colors.text,
              fontSize: 21,
              height: 1.13,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
    return Padding(
      key: const ValueKey('history-summary'),
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '누적 공부시간',
            style: labelStyle.copyWith(
              color: colors.text,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 3),
          Text.rich(
            TextSpan(
              children: [
                for (final match in RegExp(r'\d+|\D+').allMatches(time))
                  TextSpan(
                    text: match.group(0),
                    style: RegExp(r'^\d').hasMatch(match.group(0)!)
                        ? null
                        : TextStyle(
                            color: colors.text,
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                          ),
                  ),
                if (partial) TextSpan(text: ' 이상', style: labelStyle),
              ],
            ),
            style: TextStyle(
              color: colors.text,
              fontSize: 40,
              height: 1.13,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            range,
            key: const ValueKey('history-summary-range'),
            style: labelStyle,
          ),
          const SizedBox(height: 13),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              metric(
                '학습한 날',
                '$studyDays일${partial ? ' 이상' : ''}',
                'history-day-count',
              ),
              const SizedBox(width: 12),
              metric(
                '학습기록',
                '${records.length}개${hasNext ? ' 이상' : ''}',
                'history-record-count',
              ),
            ],
          ),
          if (recordError case final error?) AlertText(error),
        ],
      ),
    );
  }

  Widget recordRow(
    StudyRecord record, {
    required bool first,
    required bool last,
  }) {
    final subject = record.subjectName?.trim();
    final hasName = subject != null && subject.isNotEmpty;
    final free = !hasName && record.taskId == null && record.subjectId == null;
    final certification = hasName
        ? _recordTask(record)?.certificationName?.trim()
        : null;
    return StudyTimelineRecord(
      key: ValueKey('study-record-${record.id}'),
      record: record,
      name: hasName
          ? subject
          : free
          ? '자유 학습'
          : record.taskId == null
          ? '과목 미연결'
          : '연결된 과목 이름 없음',
      certification: certification?.isNotEmpty == true ? certification : null,
      accent: hasName ? _recordColor(record) : null,
      free: free,
      first: first,
      last: last,
      colors: historyColors,
      canWrite: canWrite,
      onEdit: () => add(original: record),
      onDelete: () => remove(record),
    );
  }

  Widget failure(String message) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AlertText(message),
      OutlinedButton.icon(
        onPressed: load,
        icon: Icon(Icons.refresh),
        label: Text('다시 불러오기'),
      ),
    ],
  );

  Widget historyFooter() {
    if (loadingRecords && records.isEmpty) {
      return Padding(
        padding: EdgeInsets.all(28),
        child: Center(
          child: CircularProgressIndicator(semanticsLabel: '학습기록 불러오는 중'),
        ),
      );
    }
    if (recordError != null) {
      return records.isEmpty
          ? failure(recordError!)
          : OutlinedButton.icon(
              onPressed: load,
              icon: const Icon(Icons.refresh),
              label: const Text('다시 불러오기'),
            );
    }
    if (historyIsEmpty) {
      final colors = historyColors;
      return Padding(
        padding: EdgeInsets.fromLTRB(
          10,
          (MediaQuery.sizeOf(context).height * .12).clamp(42.0, 112.0),
          10,
          32,
        ),
        child: Column(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceSecondary,
                borderRadius: BorderRadius.circular(19),
              ),
              child: SizedBox.square(
                dimension: 60,
                child: Icon(
                  Icons.history_edu_outlined,
                  color: colors.textSecondary,
                  size: 27,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '이 기간에 저장한 기록이 없어요',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colors.text,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '공부한 시간을 기록해 보세요.',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 19),
            historyAddButton(empty: true),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pageError != null) AlertText(pageError!),
        if (hasNext && page < 10000)
          Padding(
            padding: EdgeInsets.only(top: 16),
            child: OutlinedButton(
              onPressed: paging || loadingRecords ? null : more,
              child: Text(paging ? '불러오는 중…' : '이전 기록 더 보기'),
            ),
          ),
      ],
    );
  }

  Widget statistics() {
    final api = account;
    if (api == null) return const SizedBox.shrink();
    final subjects = _subjectTimes;
    InsightsSubject insight(_SubjectTime subject) => (
      id: subject.id,
      name: subject.name == '과목 미연결' ? '자유 학습' : subject.name,
      minutes: subject.minutes,
      color: _subjectColor(subject),
    );
    // 날짜별 값은 서버가 합친 과목에만 있다 (통계를 읽지 못했으면 null).
    final subjectRecords =
        subjects == null || subjects.any((subject) => subject.server == null)
        ? null
        : <InsightsSubjectRecords>[
            for (final subject in subjects)
              (
                subject: insight(subject),
                daily: {
                  for (final MapEntry(:key, :value)
                      in subject.server!.byDay.entries)
                    key: (
                      minutes: value,
                      onPlan: subject.server!.onPlanByDay[key] ?? 0,
                    ),
                },
              ),
          ];
    final value = stats;
    return PaceInsights(
      key: ObjectKey(api),
      stats: value,
      today: widget.today(),
      presetDays: preset,
      readRange: api.studyStats,
      plan: widget.insightsPlan,
      planReady: widget.insightsPlanReady,
      loading: loadingStats,
      failure: statsError == null ? null : failure(statsError!),
      subjectFailure: subjectTimesError == null
          ? null
          : failure(subjectTimesError!),
      onHistory: () => openRecords(0),
      onUnlinked: subjects?.any((subject) => subject.name == '과목 미연결') == true
          ? () => openRecords(0)
          : null,
      subjects: subjects?.map(insight).toList(),
      subjectRecords: subjectRecords,
      details: value == null
          ? null
          : StudyChart(
              value,
              showSummary: false,
              subjectsByDay: _dailySubjects(),
            ),
    );
  }

  Map<DateTime, List<StudySubjectSlice>>? _dailySubjects() {
    final times = _subjectTimes;
    if (times == null) return null;
    final days = <DateTime, List<StudySubjectSlice>>{};
    for (final subject in times) {
      final color = _subjectColor(subject);
      final minutesByDay = subject.server?.byDay ?? const <DateTime, int>{};
      for (final entry in minutesByDay.entries) {
        (days[entry.key] ??= []).add((
          name: subject.name,
          minutes: entry.value,
          color: color,
        ));
      }
    }
    return days;
  }

  Color? _subjectColor(_SubjectTime subject) {
    // [12-06 병합] 서버 합계에는 기록이 없으니 자격증·과목 이름으로 색을 찾는다 (동건 방식).
    if (subject.server case final server?) {
      return server.linked
          ? widget.colorForNames?.call(server.exam, server.name)
          : null;
    }
    final colors = subject.sources.map(_recordColor).toSet();
    return colors.length == 1 ? colors.single : null;
  }
}
