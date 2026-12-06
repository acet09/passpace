import 'models.dart';

DateTime studyDate(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw const FormatException('Invalid study date');
  }
  final date = DateTime.tryParse(value);
  if (date == null || isoDay(date) != value || date.year < 1000) {
    throw const FormatException('Invalid study date');
  }
  return date;
}

int _integer(Object? value, int min, int max) {
  if (value is! int || value < min || value > max) {
    throw const FormatException('Invalid study number');
  }
  return value;
}

int? _id(Object? value) =>
    value == null ? null : _integer(value, 1, 0x7fffffffffffffff);

class StudyRecord {
  final int id, minutes;
  final DateTime date;
  final int? taskId, planId, subjectId;
  final String? subjectName, inputMethod;

  StudyRecord.from(Json data)
    : id = _integer(data['sessionId'], 1, 0x7fffffffffffffff),
      date = studyDate(data['studyDate']),
      minutes = _integer(data['durationMinutes'], 1, 1440),
      taskId = _id(data['taskId']),
      planId = _id(data['planId']),
      subjectId = _id(data['subjectId']),
      subjectName = data['subjectName'] as String?,
      inputMethod = data['inputMethod'] as String?;
}

class StudyRecordPage {
  final List<StudyRecord> items;
  final int page, pageSize;
  final bool hasNext;

  StudyRecordPage.from(Json data)
    : items = List.unmodifiable(rows(data['items']).map(StudyRecord.from)),
      page = _integer(data['page'], 0, 10000),
      pageSize = _integer(data['pageSize'], 1, 100),
      hasNext = data['hasNext'] as bool;
}

class StudyTaskChoice {
  final int id, planId, planVersion;
  final int? subjectId;
  final String? planName, subjectName, certificationName;
  final String status;
  final DateTime? scheduledDate;
  StudyTaskChoice.from(Json data)
    : id = _integer(data['taskId'], 1, 0x7fffffffffffffff),
      planId = _integer(data['planId'], 1, 0x7fffffffffffffff),
      planVersion = _integer(data['planVersion'], 1, 0x7fffffff),
      subjectId = _id(data['subjectId']),
      planName = data['planName'] == null
          ? null
          : planTitle(data['planName'] as String),
      subjectName = data['subjectName'] as String?,
      certificationName = data['certificationName'] as String?,
      scheduledDate = data['scheduledDate'] == null
          ? null
          : studyDate(data['scheduledDate']),
      status = data['planStatus'] as String {
    if (status != 'ACTIVE' && status != 'REPLACED') {
      throw const FormatException('Invalid selectable plan');
    }
  }
  String get name =>
      subjectName?.trim().isNotEmpty == true ? subjectName! : '과목 이름 없음';
  Json toJson() => {
    'taskId': id,
    'planId': planId,
    'planVersion': planVersion,
    'subjectId': subjectId,
    'subjectName': subjectName,
    'planName': planName,
    'certificationName': certificationName,
    'scheduledDate': scheduledDate == null ? null : isoDay(scheduledDate!),
    'planStatus': status,
  };
}

class StudyTaskPage {
  final List<StudyTaskChoice> items;
  final int page, pageSize;
  final bool hasNext;
  StudyTaskPage.from(Json data)
    : items = List.unmodifiable(rows(data['items']).map(StudyTaskChoice.from)),
      page = _integer(data['page'], 0, 10000),
      pageSize = _integer(data['pageSize'], 1, 100),
      hasNext = data['hasNext'] as bool;
}

/// Shows each subject once while preserving an actual, owned task reference.
List<StudyTaskChoice> distinctStudySubjects(
  Iterable<StudyTaskChoice> tasks,
  DateTime date, {
  int? selectedId,

  /// [12-06] 배정 시간을 다 채운 분량인가. 같은 과목이면 덜 채운 분량을 대표로 보여 준다.
  bool Function(StudyTaskChoice task)? filled,
}) {
  final groups = <String, StudyTaskChoice>{};
  String identity(StudyTaskChoice task) {
    final name = task.subjectName?.trim() ?? '';
    final exam = task.certificationName?.trim() ?? '';
    if (task.subjectId != null) return 'id:${task.subjectId}';
    if (name.isEmpty) return 'task:${task.id}';
    final scope = exam.isEmpty ? 'plan:${task.planId}' : 'exam:$exam';
    return '$scope\u0000$name';
  }

  int compare(StudyTaskChoice a, StudyTaskChoice b) {
    if (a.id == selectedId) return -1;
    if (b.id == selectedId) return 1;
    if (a.status != b.status) return a.status == 'ACTIVE' ? -1 : 1;
    if (filled != null && filled(a) != filled(b)) return filled(a) ? 1 : -1;
    final ad = a.scheduledDate?.difference(date).inDays;
    final bd = b.scheduledDate?.difference(date).inDays;
    final distance = (ad?.abs() ?? 0x7fffffff).compareTo(
      bd?.abs() ?? 0x7fffffff,
    );
    if (distance != 0) return distance;
    if (ad != null && bd != null && ad != bd) return ad.compareTo(bd);
    return a.id.compareTo(b.id);
  }

  for (final task in tasks) {
    final key = identity(task), old = groups[identity(task)];
    if (old == null || compare(task, old) < 0) groups[key] = task;
  }
  return List.unmodifiable(groups.values);
}

class StudyDay {
  final DateTime date;
  final int minutes;
  StudyDay.from(Json data)
    : date = studyDate(data['studyDate']),
      minutes = _integer(data['durationMinutes'], 0, 1440);
}

/// [12-05] 한 과목의 공부시간. 서버가 기록을 과목별로 묶어 보낸다 (앱은 합산하지 않는다).
class StudySubjectTime {
  final int? subjectId;
  final String name;

  /// 할 일에 연결한 기록인가 (false = 과목 미연결 묶음).
  final bool linked;

  /// 이 과목의 자격증 (과목 색을 찾는 데 쓴다, 모르면 null).
  final String? exam;
  final int minutes;
  final Map<DateTime, int> byDay;

  /// [12-06 병합] 날짜별 계획 연결 시간: 그날 배정된 할 일(진행 중인 계획)에 연결한 기록의 시간.
  /// 예전 서버는 보내지 않는다 → null (앱이 기록을 읽어 계산한다).
  final Map<DateTime, int>? onPlanByDay;

  StudySubjectTime.from(Json data)
    : subjectId = _id(data['subjectId']),
      name = data['name'] as String,
      linked = data['linked'] == true,
      exam = data['certificationName'] as String?,
      minutes = _integer(data['durationMinutes'], 1, 1440 * 366),
      byDay = {
        for (final day in rows(data['dailyStudyMinutes']))
          studyDate(day['studyDate']): _integer(
            day['durationMinutes'],
            1,
            1440,
          ),
      },
      onPlanByDay = _onPlan(data['dailyStudyMinutes']);

  static Map<DateTime, int>? _onPlan(Object? days) {
    final found = <DateTime, int>{};
    for (final day in rows(days)) {
      final value = day['onPlanMinutes'];
      if (value is! int) return null;
      found[studyDate(day['studyDate'])] = _integer(value, 0, 1440);
    }
    return found;
  }
}

/// [12-05] 과목별 공부시간은 덧붙인 정보다. 한 과목의 값이 이상해도 그 과목만 빼고 통계 화면은 보여 준다.
List<StudySubjectTime> _subjects(Json data) {
  final found = <StudySubjectTime>[];
  for (final row in data['subjectStudyMinutes'] as List) {
    try {
      found.add(StudySubjectTime.from(row as Json));
    } catch (_) {
      // 읽지 못한 과목은 건너뛴다.
    }
  }
  return List.unmodifiable(found);
}

class StudyStats {
  final DateTime start, end;
  final int totalMinutes;
  final List<StudyDay> days;

  /// 과목별 공부시간 (많은 순). 예전 서버는 보내지 않는다 → null.
  final List<StudySubjectTime>? subjects;

  /// [12-02] 기간 안에 배정된 할 일 중 배정 시간만큼 기록한 할 일의 비율(%). 배정된 할 일이 없으면 null.
  final double? completionRate;

  StudyStats._(
    this.start,
    this.end,
    this.totalMinutes,
    this.days, [
    this.completionRate,
    this.subjects,
  ]);

  factory StudyStats.from(Json data) {
    final start = studyDate(data['startDate']);
    final end = studyDate(data['endDate']);
    final total = _integer(data['totalMinutes'], 0, 1440 * 366);
    final days = rows(data['dailyStudyMinutes']).map(StudyDay.from).toList();
    if (data['timezone'] != 'Asia/Seoul' ||
        end.isBefore(start) ||
        days.isEmpty ||
        days.length > 366) {
      throw const FormatException('Invalid study statistics');
    }
    var date = start;
    var checkedTotal = 0;
    for (final day in days) {
      if (day.date != date) {
        throw const FormatException('Missing study statistics day');
      }
      checkedTotal += day.minutes;
      date = plusDays(date, 1);
    }
    // Validate the contract; the UI displays the server's total, not a new metric.
    if (days.last.date != end || checkedTotal != total) {
      throw const FormatException('Inconsistent study statistics');
    }
    return StudyStats._(
      start,
      end,
      total,
      List.unmodifiable(days),
      data['completionRate'] is num
          ? (data['completionRate'] as num).toDouble()
          : null,
      data['subjectStudyMinutes'] is List ? _subjects(data) : null,
    );
  }
}
