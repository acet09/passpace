import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';
import 'plan_draft.dart';

/// 서버가 "채팅 안에서 계획 입력을 열어라"는 뜻으로 보내는 notice 값.
const autoPlanNotice = 'AUTO_PLAN_SETUP';

/// 하루 시간·요일·시험별 기간과 이해도. 같은 상담 화면의 모든 계획 카드가 함께 쓴다.
class ChatPlanInputs extends ChangeNotifier {
  int? minutes;

  /// 자격증별로 하루 시간을 따로 정하는가, 그리고 시험 key별 하루 상한(분).
  bool split = false;
  final examMinutes = <String, int>{};

  /// 요일마다 시간을 다르게 정하는가, 그리고 요일(1=월 … 7=일)별 시간(분). 없는 요일은 쉬는 날.
  bool byWeekday = false;
  final dayMinutes = <int, int>{};
  final weekdays = <int>{1, 2, 3, 4, 5, 6, 7};

  /// 요일별 시간을 정하고, 공부 요일을 시간이 있는 요일로 맞춘다.
  void setDayMinutes(Map<int, int> minutes) {
    dayMinutes
      ..clear()
      ..addAll(minutes);
    if (minutes.isNotEmpty) {
      weekdays
        ..clear()
        ..addAll(minutes.keys);
    }
  }

  final goals = <String, ExamDraft>{};
  void update(VoidCallback change) {
    change();
    notifyListeners();
  }
}

bool validDailyMinutes(int? n) => n != null && n >= 30 && n <= 960;

/// 요일 묶음을 "월·수·금"처럼 적는다.
String weekdayNames(Iterable<int> days) =>
    (days.toList()..sort()).map((d) => weekdays[d - 1]).join('·');

/// 지원하는 자격증 이름 (안내 문구용).
/// [12-05] 앱에 적어 두지 않고 서버 카탈로그의 시험 이름에서 만든다 ("정보처리기사 필기 (2027~)" → "정보처리기사").
String supportedCertNames(Catalog catalog) => {
  for (final exam in catalog.exams)
    exam.name.replaceFirst(RegExp(r'\s*(?:필기|실기).*$'), ''),
}.join(', ');

/// 질문 한 건에서 열린 계획 카드의 상태. 목록에서 스크롤로 사라져도 유지된다.
class ChatPlanSetup {
  final List<CatalogExam> exams;
  final bool datesFromQuestion;
  final int? budgetHours;

  /// 질문에 적힌 하루 공부시간을 먼저 넣어 두었으면 그 값(분).
  final int? minutesFromQuestion;

  /// 질문에 자격증별 시간이 적혀 있어 나눠서 넣어 두었는가.
  final bool splitFromQuestion;

  /// 질문에 적힌 공부 요일을 먼저 넣어 두었으면 그 요일(1=월 … 7=일).
  final Set<int>? weekdaysFromQuestion;

  /// 질문에 요일마다 다른 시간이 적혀 있어 요일별 시간으로 넣어 두었는가.
  final bool dayMinutesFromQuestion;

  /// 카드는 한 번에 한 가지씩 묻는다. 답을 마친 단계와, 다시 고치려고 연 단계.
  final confirmed = <String>{};
  String? editing;
  Json? request;
  ChatPlanReply? result;
  bool busy = false, saving = false, saved = false;
  String? error, saveNote;
  ChatPlanSetup._(
    this.exams,
    this.datesFromQuestion,
    this.budgetHours,
    this.minutesFromQuestion,
    this.splitFromQuestion,
    this.weekdaysFromQuestion,
    this.dayMinutesFromQuestion,
  );

  /// 서버가 질문에서 읽은 값([asked])으로 카드를 연다: 시험을 고르고, 말한 시간·요일·기간을 먼저 넣는다.
  ///
  /// [12-05] 질문 글은 서버(ChatPlanQuestion)만 읽는다. 앱은 받은 값을 카드에 넣기만 하므로
  /// 자격증이 늘거나 읽는 규칙이 바뀌어도 앱을 고치지 않는다.
  factory ChatPlanSetup.from(
    PlanSetup asked,
    Catalog catalog,
    ChatPlanInputs inputs,
    DateTime today,
  ) {
    final active = catalog.exams
        .where((e) => asked.exams.contains(e.name))
        .toList();
    if (active.isEmpty) {
      throw ApiError('현재 지원하는 자격증(${supportedCertNames(catalog)})을 찾지 못했어요.');
    }
    final limit = plusDays(today, 540);
    for (final exam in active) {
      final goal = inputs.goals.putIfAbsent(
        exam.key,
        () => ExamDraft(today, null),
      );
      final suggested = exam.suggested;
      if (goal.end == null &&
          suggested != null &&
          suggested.isAfter(today) &&
          !suggested.isAfter(limit)) {
        goal.end = suggested;
      }
      if (asked.start != null) goal.start = asked.start!;
      if (asked.end != null) goal.end = asked.end;
    }
    // 자격증마다 시간을 말했으면 나눠 넣는다. 일부만 말했으면 말한 것만 넣고 빠진 자격증은 카드에서 묻는다.
    final own = active.length >= 2 ? asked.examMinutes : null;
    // "평일 2시간, 주말 4시간"처럼 요일마다 다른 시간을 말했으면 요일별 시간으로 넣는다.
    final perDay = own == null ? asked.weekdayMinutes : null;
    final daily = asked.dailyMinutes;
    if (own != null) {
      inputs.update(() {
        inputs.split = true;
        inputs.byWeekday = false;
        for (final e in active) {
          if (own[e.name] case final n?) {
            inputs.examMinutes[e.key] = n;
          } else {
            inputs.examMinutes.remove(e.key);
          }
        }
      });
    } else if (perDay != null) {
      inputs.update(() {
        inputs.split = false;
        inputs.byWeekday = true;
        inputs.setDayMinutes(perDay);
      });
    } else if (daily != null) {
      inputs.update(() {
        inputs.split = false;
        inputs.byWeekday = false;
        inputs.minutes = daily;
      });
    }
    // "월수금만 가능", "주말은 안 돼"처럼 요일을 말했으면 공부할 요일에 먼저 넣는다.
    final days = perDay?.keys.toSet() ?? asked.weekdays;
    if (days != null && perDay == null) {
      inputs.update(() {
        inputs.weekdays
          ..clear()
          ..addAll(days);
        // 요일별 시간을 쓰던 중이면 안 되는 요일의 시간을 지운다.
        inputs.dayMinutes.removeWhere((day, _) => !days.contains(day));
      });
    }
    final setup = ChatPlanSetup._(
      active,
      asked.start != null || asked.end != null,
      asked.budgetHours,
      daily,
      own != null,
      days,
      perDay != null,
    );
    // 질문에서 이미 읽은 것은 다시 묻지 않는다 (카드에서 눌러 고칠 수는 있다).
    if (daily != null && setup.dailyTotal(inputs) != null) {
      setup.confirmed.add(stepTime);
    }
    if (days != null) setup.confirmed.add(stepDays);
    if (setup.datesFromQuestion && setup.datesChosen(inputs)) {
      setup.confirmed.add(stepPeriod);
    }
    return setup;
  }

  static const stepTime = 'time', stepDays = 'days', stepPeriod = 'period';
  static String stepLevel(CatalogExam exam) => 'level:${exam.key}';

  /// 이 카드가 차례로 묻는 단계. 요일별 시간을 쓰면 요일은 시간 단계에서 함께 정한다.
  List<String> steps(ChatPlanInputs inputs) => [
    stepTime,
    if (!inputs.byWeekday) stepDays,
    stepPeriod,
    for (final exam in exams) stepLevel(exam),
  ];

  /// 지금 물어볼 단계. 모두 답했으면 null (계산할 차례).
  String? current(ChatPlanInputs inputs) {
    final all = steps(inputs);
    if (editing != null && all.contains(editing)) return editing;
    for (final step in all) {
      // 답했더라도 값이 비게 됐으면(다른 카드에서 바뀐 경우) 다시 묻는다.
      if (!confirmed.contains(step) || !answered(step, inputs)) return step;
    }
    return null;
  }

  /// 그 단계의 답이 채워졌는가.
  bool answered(String step, ChatPlanInputs inputs) {
    if (step == stepTime) return dailyTotal(inputs) != null;
    if (step == stepDays) return inputs.weekdays.isNotEmpty;
    if (step == stepPeriod) return datesChosen(inputs);
    final exam = exams.firstWhere((e) => stepLevel(e) == step);
    return exam.subjects.every(
      (s) => inputs.goals[exam.key]?.familiarity[s['name']] != null,
    );
  }

  /// 모든 시험의 끝낼 날짜가 정해졌는가 (상시시험은 처음에 비어 있다).
  bool datesChosen(ChatPlanInputs inputs) =>
      exams.every((e) => inputs.goals[e.key]?.end != null);

  /// 이 카드에서 자격증별 시간을 쓰는가 (자격증이 둘 이상일 때만 의미가 있다).
  bool splits(ChatPlanInputs inputs) =>
      exams.length >= 2 && inputs.split && !inputs.byWeekday;

  /// 서버에 보낼 하루 총 시간. 나눠 쓰면 자격증별 시간의 합, 요일별 시간이면 가장 긴 요일의 시간.
  /// 아직 못 정하면 null.
  int? dailyTotal(ChatPlanInputs inputs) {
    if (inputs.byWeekday) {
      final times = inputs.dayMinutes.values;
      return times.isNotEmpty && times.every(validDailyMinutes)
          ? times.reduce((a, b) => a > b ? a : b)
          : null;
    }
    if (!splits(inputs)) {
      return validDailyMinutes(inputs.minutes) ? inputs.minutes : null;
    }
    var sum = 0;
    for (final e in exams) {
      final n = inputs.examMinutes[e.key];
      if (!validDailyMinutes(n)) return null;
      sum += n!;
    }
    return sum <= 960 ? sum : null;
  }

  /// 서버에 질문과 함께 보내는 이 카드의 지금 상태 (조정 요청을 읽는 데 쓴다).
  Json cardState(ChatPlanInputs inputs) {
    final each = splits(inputs);
    final days =
        (inputs.byWeekday ? inputs.dayMinutes.keys : inputs.weekdays).toList()
          ..sort();
    return {
      'exams': [
        for (final exam in exams)
          {
            'key': exam.key,
            'name': exam.name,
            'startDate': isoDay(inputs.goals[exam.key]!.start),
            'endDate': switch (inputs.goals[exam.key]!.end) {
              final end? => isoDay(end),
              null => null,
            },
            // 자격증별 시간을 쓰는 중이면 이 시험의 하루 시간.
            'dailyMinutes': each ? inputs.examMinutes[exam.key] : null,
            // 과목과 지금 고른 이해도 → "모델링은 처음이에요" 같은 말을 과목에 맞춰 읽는다.
            'subjects': [
              for (final s in exam.subjects)
                {
                  'name': s['name'],
                  'level': inputs.goals[exam.key]!.familiarity[s['name']],
                },
            ],
          },
      ],
      'dailyMinutes':
          !inputs.byWeekday && !each && validDailyMinutes(inputs.minutes)
          ? inputs.minutes
          : null,
      'weekdays': days,
      'weekdayMinutes': inputs.byWeekday
          ? {for (final day in days) '$day': inputs.dayMinutes[day]}
          : null,
      'split': each,
      'calculated': result != null,
      // 계산 결과 요약 → "왜 부족해요?" 같은 질문에 이 숫자로 답한다.
      if (result?.plan case final plan?)
        'result': {
          'requiredMinutes': plan.requiredMinutes,
          'shortfallMinutes': plan.missingMinutes,
          'feasible': plan.feasible,
          'minimumDailyMinutes': plan.minimumDailyMinutes,
          'additionalDailyMinutes': plan.additionalDailyMinutes,
          'studyDays': plan.days
              .where((d) => (d['allocatedMinutes'] as int? ?? 0) > 0)
              .length,
          'goals': [
            for (final g in plan.goals)
              {
                'key': g['key'],
                'requiredMinutes': g['remainingMinutes'],
                'shortfallMinutes': g['shortfallMinutes'],
              },
          ],
        },
    };
  }

  /// 서버가 보낸 변경을 카드 입력에 반영한다. 반영한 것이 있으면 true.
  /// 채팅으로 정한 단계는 답한 것으로 보고 다시 묻지 않는다 (카드에서 눌러 고칠 수는 있다).
  bool apply(PlanChange change, ChatPlanInputs inputs) {
    var changed = false;
    inputs.update(() {
      final perDay = {
        for (final e in (change.weekdayMinutes ?? const <int, int>{}).entries)
          if (validDailyMinutes(e.value)) e.key: e.value,
      };
      // 자격증별 시간: 이 카드의 모든 시험에 30~960분, 합 960분 이하일 때만 바꾼다.
      final perExam = change.examMinutes ?? const <String, int>{};
      final wholeCard =
          exams.length >= 2 &&
          exams.every((e) => validDailyMinutes(perExam[e.key])) &&
          exams.fold(0, (sum, e) => sum + perExam[e.key]!) <= 960;
      if (perDay.isNotEmpty) {
        inputs.split = false;
        inputs.byWeekday = true;
        inputs.setDayMinutes(perDay);
        confirmed.add(stepTime);
        changed = true;
      } else if (wholeCard) {
        inputs.byWeekday = false;
        inputs.split = true;
        for (final e in exams) {
          inputs.examMinutes[e.key] = perExam[e.key]!;
        }
        confirmed.add(stepTime);
        // 요일별 시간에서 돌아오면 요일 단계가 다시 생긴다. 쓰던 요일을 그대로 둔다.
        if (inputs.weekdays.isNotEmpty) confirmed.add(stepDays);
        changed = true;
      }
      if (perDay.isEmpty) {
        // 자격증별 시간을 쓰는 카드는 하루 총 시간으로 덮어쓰지 않는다.
        if (validDailyMinutes(change.dailyMinutes) && !splits(inputs)) {
          inputs.byWeekday = false;
          inputs.split = false;
          inputs.minutes = change.dailyMinutes;
          confirmed.add(stepTime);
          // 요일별 시간에서 돌아오면 요일 단계가 다시 생긴다. 쓰던 요일을 그대로 둔다.
          if (inputs.weekdays.isNotEmpty) confirmed.add(stepDays);
          changed = true;
        }
        final days = change.weekdays;
        if (days != null && days.isNotEmpty) {
          inputs.weekdays
            ..clear()
            ..addAll(days);
          inputs.dayMinutes.removeWhere((day, _) => !days.contains(day));
          confirmed.add(stepDays);
          changed = true;
        }
      }
      var period = false;
      for (final p in change.periods) {
        final goal = inputs.goals[p.key];
        if (goal == null || !exams.any((e) => e.key == p.key)) continue;
        final start = p.start ?? goal.start, end = p.end ?? goal.end;
        if (end != null && !start.isBefore(end)) continue;
        goal
          ..start = start
          ..end = end;
        period = true;
      }
      if (period && datesChosen(inputs)) confirmed.add(stepPeriod);
      changed = changed || period;
      // 이해도: 이 카드의 시험·과목일 때만 바꾸고, 그 시험의 과목을 모두 골랐으면 답한 것으로 본다.
      for (final l in change.levels) {
        final exam = exams.where((e) => e.key == l.key).firstOrNull;
        final goal = inputs.goals[l.key];
        if (exam == null ||
            goal == null ||
            l.level < 1 ||
            l.level > 3 ||
            !exam.subjects.any((s) => s['name'] == l.subject)) {
          continue;
        }
        goal.familiarity[l.subject] = l.level;
        if (answered(stepLevel(exam), inputs)) confirmed.add(stepLevel(exam));
        changed = true;
      }
      if (changed) editing = null;
    });
    return changed;
  }

  bool familiarityChosen(ChatPlanInputs inputs) => exams.every(
    (e) => e.subjects.every(
      (s) => inputs.goals[e.key]?.familiarity[s['name']] != null,
    ),
  );

  /// 서버에 보낼 계획 요청 (학습계획 만들기 화면과 같은 모양).
  Json buildRequest(ChatPlanInputs inputs) {
    final total = dailyTotal(inputs), each = splits(inputs);
    if (total == null) {
      throw ApiError(
        inputs.byWeekday
            ? '공부할 요일의 시간을 하나 이상, 각각 30~960분으로 정해 주세요.'
            : each
            ? '자격증별 하루 시간을 각각 30분 이상, 합계 960분 이하로 입력해 주세요.'
            : '하루 공부 가능시간을 먼저 선택하거나 30~960분으로 입력해 주세요.',
      );
    }
    if (!inputs.byWeekday && inputs.weekdays.isEmpty) {
      throw const ApiError('공부할 요일을 하나 이상 선택해 주세요.');
    }
    final goals = <Json>[];
    for (final exam in exams) {
      final g = inputs.goals[exam.key]!;
      if (g.end == null) throw ApiError('${exam.name}: 끝낼 날짜를 선택해 주세요.');
      if (!g.start.isBefore(g.end!)) {
        throw ApiError('${exam.name}: 공부 시작일은 끝낼 날짜 이전이어야 해요.');
      }
      final subjects = <Json>[];
      for (final s in exam.subjects) {
        final name = s['name'] as String, level = g.familiarity[name];
        if (level == null) {
          throw ApiError('${exam.name} / $name: 이해도를 선택해 주세요.');
        }
        // 기준시간은 서버가 자기 값으로 넣는다 (앱은 보내지 않는다).
        subjects.add({'name': name, 'familiarity': level});
      }
      goals.add({
        'key': exam.key,
        'certificationName': exam.name,
        'startDate': isoDay(g.start),
        'examDate': isoDay(g.end!),
        if (each) 'dailyMinutes': inputs.examMinutes[exam.key],
        'subjects': subjects,
      });
    }
    final days =
        (inputs.byWeekday ? inputs.dayMinutes.keys : inputs.weekdays).toList()
          ..sort();
    return {
      'dailyMinutes': total,
      'studyWeekdays': days,
      // 요일마다 시간이 다르면 요일 → 분. 서버는 이 요일에만, 그날의 시간까지만 배정한다.
      if (inputs.byWeekday)
        'weekdayMinutes': {
          for (final day in days) '$day': inputs.dayMinutes[day],
        },
      'goals': goals,
    };
  }
}
