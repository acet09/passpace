import 'models.dart';

typedef ScheduleKey = ({String date, String exam, String subject});

class ScheduleChange {
  final ScheduleKey key;
  final int before, after;
  const ScheduleChange(this.key, this.before, this.after);
  String get label => before == 0
      ? '추가'
      : after == 0
      ? '제외'
      : '시간 변경';
}

/// 지금 쓰는 계획과 새로 계산한 계획의 차이.
/// [12-05] 서버가 계산해 미리보기 응답에 넣어 준다 (앱은 두 계획을 직접 맞대지 않는다).
class PlanComparison {
  /// 비교할 "지금 쓰는 계획"이 있는가 (없으면 첫 학습계획).
  final bool hasPrevious;

  /// 저장할 때 서버에 돌려보내는 값. 그사이 쓰던 계획이 바뀌었으면 서버가 저장을 막는다.
  final String token;
  final int beforeMinutes, afterMinutes, added, removed, adjusted;
  final List<ScheduleChange> changes;

  PlanComparison.from(Json j)
    : hasPrevious = j['planId'] != null,
      token = j['token'] as String,
      beforeMinutes = j['beforeMinutes'] as int,
      afterMinutes = j['afterMinutes'] as int,
      added = j['added'] as int,
      removed = j['removed'] as int,
      adjusted = j['adjusted'] as int,
      changes = List.unmodifiable([
        for (final c in rows(j['changes']))
          ScheduleChange(
            (
              date: c['date'] as String,
              exam: c['certificationName'] as String? ?? '',
              subject: c['subjectName'] as String,
            ),
            c['before'] as int,
            c['after'] as int,
          ),
      ]);
}
