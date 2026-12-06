import 'plan_comparison.dart';

typedef Json = Map<String, dynamic>;

Json object(Object? value) {
  if (value is! Json) throw const FormatException('object expected');
  return value;
}

List<Json> rows(Object? value) => (value as List).map(object).toList();
List<String> strings(Object? value) => (value as List? ?? []).cast<String>();
const majors = {'MAJOR': '전공', 'RELATED': '유사전공', 'NON_MAJOR': '비전공'};

/// [11-30] 유사전공 삭제: 가입·내 정보에서 고를 수 있는 전공 구분 (예전 값 표시는 위 majors 로)
const majorChoices = {'MAJOR': '전공', 'NON_MAJOR': '비전공'};
const levels = ['낯섦', '보통', '익숙함'];
const weekdays = ['월', '화', '수', '목', '금', '토', '일'];

final _legacyPlanName = RegExp(r'^(챗봇|AI|직접 짠) 학습계획 \((.*)\)$');

/// [12-02] 계획 이름. 예전에 "AI 학습계획 (정보처리기사 필기, 하루 120분)"처럼 길게 저장된 이름은
/// 자격증 이름만 남겨 보여 준다 ("정보처리기사 필기"). AI/직접 구분은 아이콘으로, 하루 시간은 요약으로 본다.
String planTitle(String name) {
  final inner = _legacyPlanName.firstMatch(name.trim())?.group(2);
  if (inner == null) return name;
  final cut = inner.lastIndexOf(', ');
  final exams = (cut < 0 ? inner : inner.substring(0, cut)).replaceAll(
    ' + ',
    ', ',
  );
  return exams.trim().isEmpty ? name : exams;
}

/// [12-02] 상담 AI 가 짠 계획인가 (아니면 "학습계획 만들기"에서 직접 짠 계획).
bool planIsAi(Json j) => j['ai'] is bool
    ? j['ai'] as bool
    : !(j['planName'] as String? ?? '').startsWith('직접 짠');

/// 저장할 계획에 붙일 기본 이름: 고른 자격증 이름을 이어 붙인다 ("정보처리기사 필기, SQLD").
String suggestedPlanName(Json form) {
  final goals = form['goals'];
  final names = [
    if (goals is List)
      for (final goal in goals)
        if (goal is Map && goal['certificationName'] is String)
          (goal['certificationName'] as String).trim(),
  ].where((n) => n.isNotEmpty).toSet();
  return names.isEmpty ? '학습계획' : names.join(', ');
}

DateTime dayInSeoul([DateTime? now]) {
  final kst = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 9));
  return DateTime(kst.year, kst.month, kst.day);
}

DateTime plusDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);
String isoDay(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
String shortDay(DateTime d) => '${d.month}월 ${d.day}일';
String durationLabel(int minutes) {
  if (minutes < 60) return '$minutes분';
  final rest = minutes % 60;
  return '${minutes ~/ 60}시간${rest == 0 ? '' : ' $rest분'}';
}

/// [12-06] 공부한 시간 문구. [studied]는 넘어온 시간([carriedIn])을 포함한다.
/// 넘어온 시간만 있으면 같은 숫자를 두 번 쓰지 않는다.
String studiedLabel(int studied, int carriedIn) {
  if (carriedIn <= 0) return '공부 ${durationLabel(studied)}';
  if (studied <= carriedIn) return '${durationLabel(carriedIn)} 넘어옴';
  return '공부 ${durationLabel(studied)} (${durationLabel(carriedIn)} 넘어옴)';
}

class Profile {
  final String id, name, email, major;
  final int? userId;
  Profile.from(Json j)
    : id = j['loginId'] as String,
      userId = j['userId'] as int?,
      name = j['nickname'] as String,
      email = j['email'] as String? ?? '',
      major = j['majorTypeLabel'] as String? ?? majors[j['majorType']] ?? '미설정';
}

class StudyTask {
  final DateTime date;
  final String exam, subject;
  final int minutes;
  final int? id;

  /// [12-02] 다른 날짜에서 옮겨 온 할 일이면 원래 날짜.
  final DateTime? carriedFrom;

  /// [12-02] 이 할 일에 연결해 기록한 시간(분, 날짜와 상관없이).
  final int done;

  /// [12-02] 조기 학습 종료로 끝낸 할 일 (배정 시간·공부 시간은 그대로, 진행률만 100%).
  final bool completed;

  /// 진행률에 치는 시간(분): 조기 완료면 배정 시간 전부, 아니면 배정 시간까지만 센 기록.
  /// [12-05] 규칙은 서버에만 있다 (creditedMinutes). 앱은 받은 값을 쓴다.
  final int credited;

  /// [12-05] 같은 과목의 다른 분량에서 배정 시간을 넘겨 공부해 이 분량으로 넘어온 시간(분).
  /// 서버가 계산한다 (carriedInMinutes). 예전 서버는 보내지 않는다 → 0.
  final int carriedIn;

  /// 뒤 날짜의 분량을 앞으로 당겨 온 것인가 ("다음 분량 미리 하기").
  /// [12-05] 구분은 서버가 한다 (moveKind).
  final bool pulledAhead;

  /// [12-02] 앞 날짜의 분량을 뒤로 옮겨 온 것인가 (밀린 분량을 오늘로 가져온 경우 등).
  final bool broughtForward;

  /// creditedMinutes 를 보내지 않는 응답(예전 서버·테스트 자료)은 서버와 같은 규칙으로 센다:
  /// 조기 완료면 배정 시간 전부, 아니면 기록 + 넘어온 시간을 배정 시간까지.
  static int _creditedFallback(Json j) {
    final minutes = j['minutes'] as int;
    if (j['completed'] == true) return minutes;
    final done = j['doneMinutes'] is int ? j['doneMinutes'] as int : 0;
    final carried = j['carriedInMinutes'] is int ? j['carriedInMinutes'] as int : 0;
    final time = (done < 0 ? 0 : done) + (carried < 0 ? 0 : carried);
    return time < minutes ? time : minutes;
  }

  StudyTask.from(Json j)
    : date = DateTime.parse(j['date']),
      carriedFrom = j['carriedFromDate'] is String
          ? DateTime.tryParse(j['carriedFromDate'] as String)
          : null,
      done = j['doneMinutes'] is int ? j['doneMinutes'] as int : 0,
      credited = j['creditedMinutes'] is int
          ? j['creditedMinutes'] as int
          : _creditedFallback(j),
      carriedIn = j['carriedInMinutes'] is int
          ? j['carriedInMinutes'] as int
          : 0,
      pulledAhead = j['moveKind'] == 'PULLED_AHEAD',
      broughtForward = j['moveKind'] == 'BROUGHT_FORWARD',
      completed = j['completed'] == true,
      id = j['taskId'] as int?,
      exam = j['certificationName'] as String? ?? '',
      subject = j['subjectName'] as String,
      minutes = j['minutes'] as int;
}

class SavedPlan {
  final int? id;
  final String name;
  final DateTime start, end;
  final int version;

  /// [12-02] 상담 AI 가 짠 계획인가.
  final bool ai;
  final Map<String, List<StudyTask>> byDay = {};
  SavedPlan.from(Json j)
    : id = j['planId'] as int?,
      ai = planIsAi(j),
      name = planTitle(j['planName'] as String),
      start = DateTime.parse(j['startDate']),
      end = DateTime.parse(j['endDate']),
      version = j['versionNo'] as int {
    for (final item in rows(j['tasks']).map(StudyTask.from)) {
      byDay.putIfAbsent(isoDay(item.date), () => []).add(item);
    }
    final late = j['overdue'];
    if (late is Map) {
      final ids = (late['taskIds'] as List? ?? const []).toSet();
      final days = byDay.keys.toList()..sort();
      overdue = [
        for (final day in days)
          for (final task in byDay[day]!)
            if (ids.contains(task.id)) task,
      ];
      overdueMinutes = late['remainingMinutes'] as int? ?? 0;
      overdueDays = late['days'] as int? ?? 0;
      overdueStale = late['stale'] == true;
    }
  }
  List<StudyTask> on(DateTime d) => byDay[isoDay(d)] ?? const [];

  /// [12-02] 밀린 학습: 오늘 전 날짜에 배정됐는데 아직 끝내지 않은 할 일 (오래된 것부터).
  /// [12-05] 무엇이 밀렸는지, 남은 시간, 다시 나누기를 권할 만큼 오래됐는지는 서버가 정한다.
  List<StudyTask> overdue = const [];
  int overdueMinutes = 0, overdueDays = 0;
  bool overdueStale = false;

  /// [12-02] 그날의 진도율(%): 과목마다 진행률에 치는 시간의 합 ÷ 배정 시간의 합 (시간 기준 평균).
  /// 배정된 학습이 없으면 null.
  int? percentOn(DateTime d) {
    var planned = 0, credited = 0;
    for (final task in on(d)) {
      planned += task.minutes;
      credited += task.credited;
    }
    return planned <= 0 ? null : credited * 100 ~/ planned;
  }

  /// [12-02] Tasks that belong to day [d] on the home screen: a task pulled ahead to an earlier day still
  /// counts for its original day, so "today's progress" is not diluted by work done in advance.
  List<StudyTask> assignedOn(DateTime d) {
    final key = isoDay(d);
    return [
      for (final tasks in byDay.values)
        for (final task in tasks)
          if (isoDay(task.pulledAhead ? task.carriedFrom! : task.date) == key)
            task,
    ];
  }

  /// Progress (%) of [assignedOn] for day [d]; null when nothing belongs to that day.
  int? assignedPercentOn(DateTime d) {
    var planned = 0, credited = 0;
    for (final task in assignedOn(d)) {
      planned += task.minutes;
      credited += task.credited;
    }
    return planned <= 0 ? null : credited * 100 ~/ planned;
  }

  bool get canEditSchedule =>
      id != null &&
      byDay.values.expand((tasks) => tasks).any((task) => task.id != null);
  List<String> get exams => byDay.values
      .expand((v) => v)
      .map((t) => t.exam)
      .where((e) => e.isNotEmpty)
      .toSet()
      .toList();
  int get totalMinutes =>
      byDay.values.expand((v) => v).fold(0, (n, t) => n + t.minutes);
}

/// 저장한 계획 목록의 한 줄. 지금 쓰는 계획 하나만 [active] 이고 나머지는 보관 중이다.
class PlanSummary {
  final int id, days, totalMinutes;
  final String name;
  final DateTime start, end;
  final bool active, ai;
  PlanSummary.from(Json j)
    : id = j['planId'] as int,
      ai = planIsAi(j),
      name = planTitle(j['planName'] as String? ?? '학습계획'),
      start = DateTime.parse(j['startDate']),
      end = DateTime.parse(j['endDate']),
      active = j['active'] == true,
      days = j['days'] as int? ?? 0,
      totalMinutes = j['totalMinutes'] as int? ?? 0;
}

class GoalData {
  final int? roundId, minutes;
  final DateTime? date;
  final Map<String, int> familiarity;
  final List<Json> rounds, subjects;
  GoalData.from(Json j)
    : this._(
        object(j['goal'] ?? <String, dynamic>{}),
        rows(j['examRounds']),
        rows(j['subjects']),
      );
  GoalData._(Json goal, this.rounds, this.subjects)
    : roundId = goal['examRoundId'] as int?,
      minutes = goal['dailyMinutes'] as int?,
      date = DateTime.tryParse(goal['targetExamDate'] as String? ?? ''),
      familiarity = Map<String, int>.from(goal['familiarity'] ?? {});
  Json? get selectedRound =>
      rounds.where((r) => r['examRoundId'] == roundId).firstOrNull;
  DateTime? get examDate =>
      date ??
      DateTime.tryParse(selectedRound?['examStartDate'] as String? ?? '');
  String get examLabel => selectedRound?['label'] as String? ?? '나의 목표 시험';
}

class CatalogExam {
  final String key, name;
  final DateTime? suggested;
  final String? scheduleNote, evidence;

  /// DB 자격증 번호 (자격증 정보 화면과 잇는 값, DB 에 없는 임시 항목은 null)
  final int? certId;
  final bool temporary;
  final List<Json> subjects;

  /// 크롤링한 합격 후기의 실측 평균이 적용된 시험인가 (아니면 잠정 기준시간).
  final bool reviewBased;
  final int? reviewCount;
  final String? majorLabel, majorNote;
  final bool majorFallback;
  CatalogExam.from(Json j)
    : key = j['key'] as String,
      name = j['certificationName'] as String,
      certId = (j['certificationId'] as num?)?.toInt(),
      suggested = DateTime.tryParse(j['suggestedExamDate'] as String? ?? ''),
      scheduleNote = j['scheduleNotice'] as String?,
      temporary = j['temporaryCatalog'] == true,
      evidence = (j['evidence'] as Json?)?['warning'] as String?,
      reviewBased = (j['evidence'] as Json?)?['status'] == 'REVIEW_VERIFIED',
      reviewCount = ((j['evidence'] as Json?)?['baselineAuthors'] as num?)
          ?.toInt(),
      majorLabel = (j['majorEvidence'] as Json?)?['userMajorLabel'] as String?,
      majorNote = (j['majorEvidence'] as Json?)?['warning'] as String?,
      majorFallback = (j['majorEvidence'] as Json?)?['fallback'] == true,
      subjects = rows(j['subjects']);
}

class Catalog {
  final List<CatalogExam> exams;
  final List<String> notices;
  final int? minutes;
  final String? majorLabel;
  Catalog.from(Json j)
    : exams = rows(j['goals']).map(CatalogExam.from).toList(),
      notices = strings(j['notices']),
      minutes = j['profileDailyMinutes'] as int?,
      majorLabel = j['loginMajorLabel'] as String?;
}

class Preview {
  final int requiredMinutes, missingMinutes;
  final bool feasible;
  final List<Json> days;
  final List<String> notices;
  final int? minimumDailyMinutes;
  final int additionalDailyMinutes;

  /// [12-02] 과목별 시간을 30분 단위로 올리면서 늘어난 시간(분).
  final int roundingMinutes;

  /// [12-02] 사용자가 동의해서 하루 가능시간 위로 더 배정한 시간(분)과 그 날짜들.
  final int stretchMinutes;
  final List<DateTime> stretchedDates;

  /// [12-05] 아래 넷은 서버가 정한다 (앱은 부족 여부나 안내 문장을 따로 계산하지 않는다).
  /// 부족분이 전부 30분 올림 때문에 생긴 것인가.
  final bool shortByRounding;

  /// 그럴 때 30분씩 더 해야 하는 날 수.
  final int stretchDaysNeeded;

  /// 부족 안내 문장 (부족하지 않으면 null), 자격증별 최소 시간 안내.
  final String? shortageAdvice;
  final List<String> shortageDetails;

  /// 지금 쓰는 계획과의 차이 (학습계획 만들기의 미리보기에만 온다).
  final PlanComparison? comparison;
  final List<Json> goals;
  late final List<Json> _orderedDays = [...days]
    ..sort((a, b) => (a['date'] as String).compareTo(b['date'] as String));
  int get calendarWeeks => _orderedDays.isEmpty
      ? 0
      : DateTime.parse(_orderedDays.last['date'])
                    .difference(DateTime.parse(_orderedDays.first['date']))
                    .inDays ~/
                7 +
            1;
  List<Json> weekAt(int index) {
    if (_orderedDays.isEmpty) return [];
    final start = plusDays(
      DateTime.parse(_orderedDays.first['date']),
      index * 7,
    );
    final byDate = {for (final day in _orderedDays) day['date'] as String: day};
    return List.generate(7, (i) {
      final date = isoDay(plusDays(start, i));
      return byDate[date] ??
          {'date': date, 'allocatedMinutes': 0, 'allocations': <Json>[]};
    });
  }

  Preview.from(Json j)
    : requiredMinutes = j['totalRemainingMinutes'] as int,
      missingMinutes = j['totalShortfallMinutes'] as int,
      feasible = j['feasible'] as bool,
      days = rows(j['days']),
      notices = strings(j['notices']),
      minimumDailyMinutes = j['minimumDailyMinutes'] as int?,
      additionalDailyMinutes = j['additionalDailyMinutes'] as int? ?? 0,
      roundingMinutes = j['roundingMinutes'] as int? ?? 0,
      stretchMinutes = j['stretchMinutes'] as int? ?? 0,
      stretchedDates = [
        if (j['stretchedDates'] is List)
          for (final d in j['stretchedDates'] as List)
            if (d is String) DateTime.parse(d),
      ],
      shortByRounding = j['shortByRounding'] == true,
      stretchDaysNeeded = j['stretchDaysNeeded'] as int? ?? 0,
      shortageAdvice = j['shortageAdvice'] as String?,
      shortageDetails = strings(j['shortageDetails'] ?? const []),
      comparison = j['comparison'] is Map
          ? PlanComparison.from(object(j['comparison']))
          : null,
      goals = rows(j['goals'] ?? []);
}

/// 계획이 밀려 서버가 일정을 다시 짜 보라고 추천한 내용.
/// 밀린 시간이 계획 전체의 [threshold]% 이상일 때만 온다.
class ReplanAdvice {
  final String planName;
  final int totalMinutes, dueMinutes, doneMinutes, behindMinutes;
  final int percent, threshold;

  /// 남은 공부량을 다시 나눈 일정.
  final Preview proposal;

  /// [12-02] true = 오늘 분량과 오늘 한 기록은 그대로 두고 내일부터 다시 나눈 일정.
  final bool keepsToday;
  ReplanAdvice.from(Json j)
    : this._(
        planTitle(j['planName'] as String? ?? '학습계획'),
        object(j['status']),
        Preview.from(object(j['proposal'])),
        j['keepsToday'] == true,
      );
  ReplanAdvice._(this.planName, Json status, this.proposal, this.keepsToday)
    : totalMinutes = status['totalMinutes'] as int,
      dueMinutes = status['dueMinutes'] as int,
      doneMinutes = status['doneMinutes'] as int,
      behindMinutes = status['behindMinutes'] as int,
      percent = status['behindPercent'] as int,
      threshold = status['thresholdPercent'] as int;
}

/// 채팅 안에서 계산한 계획과, 대화방에 남긴 요약 답변.
class ChatPlanReply {
  final Preview plan;
  final String answer;
  ChatPlanReply.from(Json j)
    : plan = Preview.from(object(j['plan'])),
      answer = j['answer'] as String? ?? '';
}

class Reply {
  final int conversation;
  final String answer;
  final bool llm;
  final List<String> sources;
  final String? notice;

  /// 열려 있는 계획 카드에 반영할 변경 (조정 요청이 아니면 null).
  final PlanChange? planChange;

  /// 자격증을 추천한 답변이면 추천한 시험 이름 ("계획 만들기" 버튼으로 보여 준다).
  final List<String>? planGoals;

  /// 계획 카드를 열 때(notice = AUTO_PLAN_SETUP) 넣어 둘 처음 값. 서버가 질문 글에서 읽었다.
  final PlanSetup? planSetup;

  /// true = a stored answer loaded from a past conversation (no card, no change to apply).
  final bool past;

  /// A stored answer of a past conversation.
  Reply.past(this.conversation, this.answer)
    : llm = false,
      past = true,
      sources = const [],
      notice = null,
      planChange = null,
      planGoals = null,
      planSetup = null;
  Reply.from(Json j)
    : conversation = j['conId'] as int,
      answer = j['answer'] as String,
      past = false,
      llm = j['llmUsed'] == true,
      notice = j['notice'] as String?,
      planChange = PlanChange.from(j['planChange']),
      planGoals = j['planGoals'] is List
          ? (j['planGoals'] as List).whereType<String>().toList()
          : null,
      planSetup = PlanSetup.from(j['planSetup']),
      sources = strings(j['sources']);
}

/// 서버가 질문 글에서 읽은, 계획 카드를 열 때 넣어 둘 처음 값. 말하지 않은 항목은 null.
/// [12-05] 앱은 질문 글을 직접 읽지 않는다 (자격증·시간·요일·기간 모두 서버 ChatPlanQuestion 이 읽는다).
class PlanSetup {
  /// 카드를 열 시험 이름 (카탈로그의 시험 이름).
  final List<String> exams;

  /// 하루 총 공부시간(분). 자격증별 시간이면 그 합, 요일별 시간이면 가장 긴 요일의 시간.
  final int? dailyMinutes;

  /// 시험 이름 → 그 시험의 하루 시간(분). 있으면 자격증별 시간으로 연다 (빠진 시험은 카드에서 묻는다).
  final Map<String, int>? examMinutes;

  /// 공부 요일 (1=월 … 7=일).
  final Set<int>? weekdays;

  /// 요일 → 분. 있으면 요일별 시간으로 연다.
  final Map<int, int>? weekdayMinutes;
  final DateTime? start, end;

  /// "총 100시간"처럼 말한 전체 공부시간(시간).
  final int? budgetHours;
  const PlanSetup({
    required this.exams,
    this.dailyMinutes,
    this.examMinutes,
    this.weekdays,
    this.weekdayMinutes,
    this.start,
    this.end,
    this.budgetHours,
  });

  /// 모양이 맞지 않는 값은 버린다. 시험이 하나도 없으면 null.
  static PlanSetup? from(Object? value) {
    if (value is! Json || value['exams'] is! List) return null;
    final exams = (value['exams'] as List).whereType<String>().toList();
    if (exams.isEmpty) return null;
    bool minutes(Object? n) => n is int && n >= 30 && n <= 960;
    bool day(Object? d) => d is int && d >= 1 && d <= 7;
    final daily = value['dailyMinutes'];
    final perExam = value['examMinutes'];
    final days = value['weekdays'];
    final perDay = value['weekdayMinutes'];
    final budget = value['budgetHours'];
    final examMinutes = perExam is Json
        ? {
            for (final e in perExam.entries)
              if (minutes(e.value)) e.key: e.value as int,
          }
        : null;
    final dayMinutes = perDay is Json
        ? {
            for (final e in perDay.entries)
              if (day(int.tryParse(e.key)) && minutes(e.value))
                int.parse(e.key): e.value as int,
          }
        : null;
    return PlanSetup(
      exams: exams,
      dailyMinutes: minutes(daily) ? daily as int : null,
      examMinutes: examMinutes == null || examMinutes.isEmpty
          ? null
          : examMinutes,
      weekdays: days is List && days.isNotEmpty && days.every(day)
          ? days.cast<int>().toSet()
          : null,
      weekdayMinutes: dayMinutes == null || dayMinutes.isEmpty
          ? null
          : dayMinutes,
      start: DateTime.tryParse(value['startDate'] as String? ?? ''),
      end: DateTime.tryParse(value['endDate'] as String? ?? ''),
      budgetHours: budget is int ? budget : null,
    );
  }
}

/// 서버가 "계획 카드를 이렇게 바꿔라"고 보낸 값. 범위는 서버가 확인했고, 바꾸지 않는 항목은 null·빈 목록.
class PlanChange {
  final int? dailyMinutes;

  /// 바꾼 뒤의 공부 요일 (1=월 … 7=일).
  final Set<int>? weekdays;

  /// 요일별 시간(요일 → 분). 있으면 요일별 시간으로 바꾸고, 여기 없는 요일은 쉬는 날.
  final Map<int, int>? weekdayMinutes;

  /// 시험 key별 공부 기간. 바꾸지 않는 쪽 날짜는 null.
  final List<({String key, DateTime? start, DateTime? end})> periods;

  /// 과목별 이해도 변경 (level: 1=낯섦, 2=보통, 3=익숙함).
  final List<({String key, String subject, int level})> levels;

  /// 시험 key별 하루 시간(분). 있으면 자격증별 시간으로 바꾼다 (카드의 모든 시험이 들어 있다).
  final Map<String, int>? examMinutes;
  const PlanChange({
    this.dailyMinutes,
    this.weekdays,
    this.weekdayMinutes,
    this.periods = const [],
    this.levels = const [],
    this.examMinutes,
  });

  /// 모양이 맞지 않는 값은 버린다. 반영할 것이 하나도 없으면 null.
  static PlanChange? from(Object? value) {
    if (value is! Json) return null;
    final daily = value['dailyMinutes'];
    final days = value['weekdays'];
    final perDay = value['weekdayMinutes'];
    final periods = value['periods'];
    final levels = value['levels'];
    final perExam = value['examMinutes'];
    bool day(Object? d) => d is int && d >= 1 && d <= 7;
    final change = PlanChange(
      dailyMinutes: daily is int ? daily : null,
      weekdays: days is List && days.isNotEmpty && days.every(day)
          ? days.cast<int>().toSet()
          : null,
      weekdayMinutes: perDay is Json && perDay.isNotEmpty
          ? {
              for (final e in perDay.entries)
                if (day(int.tryParse(e.key)) && e.value is int)
                  int.parse(e.key): e.value as int,
            }
          : null,
      periods: [
        if (periods is List)
          for (final p in periods)
            if (p is Json && p['key'] is String)
              (
                key: p['key'] as String,
                start: DateTime.tryParse(p['startDate'] as String? ?? ''),
                end: DateTime.tryParse(p['endDate'] as String? ?? ''),
              ),
      ],
      levels: [
        if (levels is List)
          for (final l in levels)
            if (l is Json &&
                l['key'] is String &&
                l['subject'] is String &&
                l['level'] is int &&
                (l['level'] as int) >= 1 &&
                (l['level'] as int) <= 3)
              (
                key: l['key'] as String,
                subject: l['subject'] as String,
                level: l['level'] as int,
              ),
      ],
      examMinutes: perExam is Json && perExam.isNotEmpty
          ? {
              for (final e in perExam.entries)
                if (e.value is int) e.key: e.value as int,
            }
          : null,
    );
    return change.dailyMinutes == null &&
            change.weekdays == null &&
            (change.weekdayMinutes?.isEmpty ?? true) &&
            change.periods.isEmpty &&
            change.levels.isEmpty &&
            (change.examMinutes?.isEmpty ?? true)
        ? null
        : change;
  }
}
