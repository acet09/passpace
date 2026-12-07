import 'api.dart';
import 'study_models.dart';

/// 0쪽부터 마지막 쪽까지 차례로 읽어 쪽마다 [onPage]에 넘긴다 (최대 10000쪽).
/// [onPage]가 true 를 돌려주면 다음 쪽이 있어도 거기서 끝낸다.
/// 끝까지 읽으면 true, 그사이 요청이 낡았으면([isCurrent] false) false.
/// 쪽 번호가 다르면 [unexpected], 다음 쪽이 있다는데 빈 쪽이 오거나 끝이 없으면 [incomplete] 형식 오류.
Future<bool> readAllPages<T>(
  Future<StudyPage<T>> Function(int page) fetch, {
  required bool Function() isCurrent,
  required bool Function(List<T> items) onPage,
  required String unexpected,
  required String incomplete,
}) async {
  for (var page = 0; page <= 10000; page++) {
    final result = await fetch(page);
    if (!isCurrent()) return false;
    if (result.page != page) throw FormatException(unexpected);
    final enough = onPage(result.items);
    if (!result.hasNext || enough) return true;
    if (result.items.isEmpty) break;
  }
  throw FormatException(incomplete);
}

/// 지금 쓰는 계획의 할 일을 모두 읽는다. 진행 중이 아닌 계획의 항목이 섞여 있으면 형식 오류.
/// 그사이 요청이 낡았으면 null. [what]은 오류 구분용 이름.
Future<List<StudyTaskChoice>?> readActivePlanTasks(
  PassApi api, {
  required bool Function() isCurrent,
  required String what,
}) async {
  final all = <StudyTaskChoice>[];
  final complete = await readAllPages<StudyTaskChoice>(
    (page) => api.studyPlanTasks(page: page),
    isCurrent: isCurrent,
    unexpected: 'Unexpected $what',
    incomplete: 'Incomplete $what',
    onPage: (items) {
      if (items.any((t) => t.status != 'ACTIVE')) {
        throw FormatException('Unexpected $what');
      }
      all.addAll(items);
      return false;
    },
  );
  return complete ? all : null;
}

Future<List<StudyTaskChoice>?> readStudyTaskChoices(
  PassApi api, {
  DateTime? date,
  bool includeReplaced = false,
  Set<int>? taskIds,
  required bool Function() isCurrent,
}) async {
  final choices = <int, StudyTaskChoice>{};
  final complete = await readAllPages<StudyTaskChoice>(
    (page) => api.studyPlanTasks(
      date: date,
      includeReplaced: includeReplaced,
      page: page,
    ),
    isCurrent: isCurrent,
    unexpected: 'Unexpected study task page',
    incomplete: 'Incomplete study task list',
    onPage: (items) {
      for (final choice in items) {
        if (taskIds == null || taskIds.contains(choice.id)) {
          choices[choice.id] = choice;
        }
      }
      return taskIds != null && choices.length == taskIds.length;
    },
  );
  return complete ? choices.values.toList() : null;
}

/// Reads a complete range without using stale results after a date or account change.
Future<List<StudyRecord>?> readStudyHistory(
  PassApi api,
  DateTime start,
  DateTime end, {
  required bool Function() isCurrent,
  int pageSize = 20,
}) async {
  final records = <int, StudyRecord>{};
  final complete = await readAllPages<StudyRecord>(
    (page) => api.studySessions(start, end, page: page, pageSize: pageSize),
    isCurrent: isCurrent,
    unexpected: 'Unexpected study history page',
    incomplete: 'Incomplete study history',
    onPage: (items) {
      if (items.any((r) => r.date.isBefore(start) || r.date.isAfter(end))) {
        throw const FormatException('Unexpected study history page');
      }
      for (final record in items) {
        final old = records[record.id];
        if (old != null &&
            (
                  old.date,
                  old.minutes,
                  old.taskId,
                  old.planId,
                  old.subjectId,
                  old.subjectName,
                ) !=
                (
                  record.date,
                  record.minutes,
                  record.taskId,
                  record.planId,
                  record.subjectId,
                  record.subjectName,
                )) {
          throw const FormatException('Study record changed between pages');
        }
        records[record.id] = record;
      }
      return false;
    },
  );
  return complete ? records.values.toList() : null;
}
