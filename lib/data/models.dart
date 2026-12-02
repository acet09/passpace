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
  StudyTask.from(Json j)
    : date = DateTime.parse(j['date']),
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
  final Map<String, List<StudyTask>> byDay = {};
  SavedPlan.from(Json j)
    : id = j['planId'] as int?,
      name = j['planName'] as String,
      start = DateTime.parse(j['startDate']),
      end = DateTime.parse(j['endDate']),
      version = j['versionNo'] as int {
    for (final item in rows(j['tasks']).map(StudyTask.from)) {
      byDay.putIfAbsent(isoDay(item.date), () => []).add(item);
    }
  }
  List<StudyTask> on(DateTime d) => byDay[isoDay(d)] ?? const [];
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
  final bool active;
  PlanSummary.from(Json j)
    : id = j['planId'] as int,
      name = j['planName'] as String? ?? '학습계획',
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
      goals = rows(j['goals'] ?? []);
}

/// 계획이 밀려 서버가 일정을 다시 짜 보라고 추천한 내용.
/// 밀린 시간이 계획 전체의 [threshold]% 이상일 때만 온다.
class ReplanAdvice {
  final String planName;
  final int totalMinutes, dueMinutes, doneMinutes, behindMinutes;
  final int percent, threshold;

  /// 남은 공부량을 오늘부터 다시 나눈 일정.
  final Preview proposal;
  ReplanAdvice.from(Json j)
    : this._(
        j['planName'] as String? ?? '학습계획',
        object(j['status']),
        Preview.from(object(j['proposal'])),
      );
  ReplanAdvice._(this.planName, Json status, this.proposal)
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

  /// 서버가 질문에서 읽은, 계획 카드를 열 시험 이름 (없으면 앱이 질문 글에서 찾는다).
  final List<String>? planGoals;

  /// 서버가 질문에서 읽은 시험 이름별 하루 시간(분). 자격증마다 시간을 따로 말했을 때만 온다.
  final Map<String, int>? planGoalMinutes;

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
      planGoalMinutes = null;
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
      planGoalMinutes = j['planGoalMinutes'] is Json
          ? {
              for (final e in (j['planGoalMinutes'] as Json).entries)
                if (e.value is int) e.key: e.value as int,
            }
          : null,
      sources = strings(j['sources']);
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
