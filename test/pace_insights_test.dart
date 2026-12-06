import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/data/study_models.dart';
import 'package:passpace_mobile/ui/pace_insights.dart';
import 'package:passpace_mobile/ui/study_chart.dart';

StudyStats _stats(
  DateTime start,
  DateTime end,
  Map<DateTime, int> minutes, {
  double? completionRate,
}) {
  final days = [
    for (var day = start; !day.isAfter(end); day = plusDays(day, 1))
      {'studyDate': isoDay(day), 'durationMinutes': minutes[day] ?? 0},
  ];
  return StudyStats.from({
    'startDate': isoDay(start),
    'endDate': isoDay(end),
    'timezone': 'Asia/Seoul',
    'totalMinutes': days.fold<int>(
      0,
      (total, day) => total + (day['durationMinutes'] as int),
    ),
    'dailyStudyMinutes': days,
    'completionRate': ?completionRate,
  });
}

void main() {
  testWidgets('기록이 없어도 기간의 계획 완료율과 일별 그래프를 열 수 있다', (t) async {
    final today = DateTime(2026, 12, 6);
    final value = _stats(today, today, {}, completionRate: 0);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PaceInsights(
              stats: value,
              today: today,
              readRange: (from, to) async => _stats(from, to, {}),
              plan: null,
              planReady: true,
              loading: false,
              subjects: const [],
              details: StudyChart(value, showSummary: false),
              onHistory: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('계획 완료율 0%'), findsOneWidget);
    expect(find.text('이 기간에 기록한 공부시간이 없어요'), findsOneWidget);
    final detail = find.byKey(const ValueKey('insights-details'));
    await t.ensureVisible(detail);
    await t.tap(detail);
    await t.pumpAndSettle();
    expect(find.text('꺾은선'), findsOneWidget);
    expect(find.text('막대'), findsOneWidget);
    expect(find.text('일별 공부시간'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('미래 날짜와 확인되지 않은 공부시간으로 달성률을 만들지 않는다', (t) async {
    final today = DateTime(2026, 12, 6);
    final yesterday = plusDays(today, -1);
    final tomorrow = plusDays(today, 1);
    final minutes = {yesterday: 50, today: 80};
    final plan = SavedPlan.from({
      'planId': 5,
      'planName': '학습계획',
      'startDate': isoDay(yesterday),
      'endDate': isoDay(tomorrow),
      'versionNo': 1,
      'tasks': [
        for (final (index, date) in [today, tomorrow].indexed)
          {
            'taskId': index + 1,
            'date': isoDay(date),
            'subjectName': '보안 관리',
            'minutes': 120,
          },
      ],
    });
    final record = StudyRecord.from({
      'sessionId': 1,
      'taskId': 1,
      'studyDate': isoDay(today),
      'durationMinutes': 30,
    });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PaceInsights(
              stats: _stats(yesterday, tomorrow, minutes),
              today: today,
              readRange: (from, to) async => _stats(from, to, minutes),
              plan: plan,
              planReady: true,
              loading: false,
              subjects: null,
              subjectRecords: [
                (
                  subject: (id: 1, name: '보안 관리', minutes: 30, color: null),
                  records: [record],
                  daily: null,
                ),
              ],
              onHistory: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('insights-mode-rate')));
    await t.pumpAndSettle();
    final selected = find.byKey(const ValueKey('insights-selected-rate'));
    final bar = find.byKey(const ValueKey('insights-trend-bar'));
    final missing = find.byKey(const ValueKey('insights-rate-empty'));
    expect(t.widget<Text>(selected).data, '미래 날짜');
    expect(bar, findsNothing);
    expect(t.widgetList<Text>(missing).map((it) => it.data), everyElement('–'));
    await t.tap(find.byTooltip('추세 이전 날짜'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(selected).data, '달성률 확인 불가');
    expect(bar, findsNothing);
    await t.tap(find.byTooltip('추세 이전 날짜'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(selected).data, '과거 계획 조회 불가');
    expect(bar, findsNothing);
    await t.tap(find.byKey(const ValueKey('insights-mode-actual')));
    await t.pumpAndSettle();
    expect(bar, findsNWidgets(2));
    expect(t.takeException(), isNull);
  });

  testWidgets('320dp 화면에서 달성률과 긴 과목명을 크게 표시한다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 840);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final today = DateTime(2026, 12, 6);
    const name = '데이터베이스 시스템 구축과 데이터베이스 성능 최적화';
    final stats = _stats(today, today, {today: 300});
    final plan = SavedPlan.from({
      'planId': 1,
      'planName': '학습계획',
      'startDate': isoDay(today),
      'endDate': isoDay(today),
      'versionNo': 1,
      'tasks': [
        {
          'taskId': 1,
          'date': isoDay(today),
          'subjectName': name,
          'minutes': 120,
        },
      ],
    });
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.35)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PaceInsights(
              stats: stats,
              today: today,
              readRange: (from, to) async => _stats(from, to, const {}),
              plan: plan,
              planReady: true,
              loading: false,
              subjects: null,
              subjectRecords: [
                (
                  subject: (
                    id: 1,
                    name: name,
                    minutes: 300,
                    color: Colors.teal,
                  ),
                  records: [
                    StudyRecord.from({
                      'sessionId': 1,
                      'taskId': 1,
                      'studyDate': isoDay(today),
                      'durationMinutes': 300,
                    }),
                  ],
                  daily: null,
                ),
              ],
              onHistory: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final rateTab = find.byKey(const ValueKey('insights-mode-rate'));
    await t.ensureVisible(rateTab);
    await t.tap(rateTab);
    await t.pumpAndSettle();
    final rate = find.byKey(const ValueKey('insights-selected-rate'));
    final status = find.text('3시간 초과');
    final detail = find.byKey(
      const ValueKey<(String, Object)>(('insights-trend-detail', 1)),
    );
    final title = find.descendant(of: detail, matching: find.text(name));
    final time = find.descendant(of: detail, matching: find.text('5시간'));
    expect(t.widget<Text>(rate).textSpan!.toPlainText(), '250%');
    expect(t.getRect(rate).overlaps(t.getRect(status)), isFalse);
    expect(t.getRect(title).right, lessThan(t.getRect(time).left));
    expect(t.getRect(time).right, lessThan(320));
    expect(t.takeException(), isNull);
  });

  testWidgets('서버가 보낸 날짜별 계획 연결 시간으로 달성률을 만든다 (기록 없이)', (t) async {
    // [12-06 병합] 300분 중 그날 계획한 할 일에 쓴 시간은 60분 → 60 / 배정 120 = 50%
    final today = DateTime(2026, 12, 6);
    final plan = SavedPlan.from({
      'planId': 1,
      'planName': '학습계획',
      'startDate': isoDay(today),
      'endDate': isoDay(today),
      'versionNo': 1,
      'tasks': [
        {
          'taskId': 1,
          'date': isoDay(today),
          'subjectName': '보안 관리',
          'minutes': 120,
        },
      ],
    });
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PaceInsights(
              stats: _stats(today, today, {today: 300}),
              today: today,
              readRange: (from, to) async => _stats(from, to, const {}),
              plan: plan,
              planReady: true,
              loading: false,
              subjects: null,
              subjectRecords: [
                (
                  subject: (id: 1, name: '보안 관리', minutes: 300, color: null),
                  records: const [],
                  daily: {today: (minutes: 300, onPlan: 60)},
                ),
              ],
              onHistory: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final rateTab = find.byKey(const ValueKey('insights-mode-rate'));
    await t.ensureVisible(rateTab);
    await t.tap(rateTab);
    await t.pumpAndSettle();
    final rate = find.byKey(const ValueKey('insights-selected-rate'));
    expect(t.widget<Text>(rate).textSpan!.toPlainText(), '50%');
    expect(t.takeException(), isNull);
  });

  testWidgets('연도 경계를 넘겨도 히트맵의 각 분 구간과 범례가 일치한다', (t) async {
    final start = DateTime(2026, 12, 27);
    final today = DateTime(2027, 1, 3);
    const samples = [0, 1, 29, 30, 59, 60, 119, 120];
    const bands = [0, 1, 1, 2, 2, 3, 3, 4];
    final minutes = {
      for (final (index, value) in samples.indexed)
        plusDays(start, index): value,
    };
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PaceInsights(
              stats: _stats(start, today, minutes),
              today: today,
              readRange: (from, to) async => _stats(from, to, minutes),
              plan: null,
              planReady: true,
              loading: false,
              subjects: null,
              onHistory: () {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final month = find.byKey(const ValueKey('insights-activity-month'));
    final legend = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          (widget.properties.label?.startsWith('활동량 기준.') ?? false),
    );
    final swatches = t
        .widgetList<DecoratedBox>(
          find.descendant(of: legend, matching: find.byType(DecoratedBox)),
        )
        .map((swatch) => (swatch.decoration as BoxDecoration).color)
        .toList();
    expect(swatches, hasLength(5));

    void checkCells(int activeMonth) {
      for (final (index, date) in minutes.keys.indexed) {
        if (date.month != activeMonth) continue;
        final cell = find.byKey(ValueKey('insights-activity-${isoDay(date)}'));
        final decoration =
            t
                    .widget<AnimatedContainer>(
                      find.descendant(
                        of: cell,
                        matching: find.byType(AnimatedContainer),
                      ),
                    )
                    .decoration!
                as BoxDecoration;
        expect(
          decoration.color,
          swatches[bands[index]],
          reason: '${minutes[date]}분',
        );
      }
    }

    expect(t.widget<Text>(month).data, '2027년 1월');
    checkCells(1);
    final back = find.byTooltip('활동 이전 달');
    await t.ensureVisible(back);
    await t.pumpAndSettle();
    await t.tap(back);
    await t.pumpAndSettle();
    expect(t.widget<Text>(month).data, '2026년 12월');
    checkCells(12);
    expect(t.takeException(), isNull);
  });

  for (final (preset, length, previous, caption, badgeText) in [
    (7, 7, 335, '이전 7일 대비', '+22%'),
    (30, 30, 500, '이전 30일 대비', '−18%'),
    (0, 7, 409, '11월 23일 ~ 11월 29일 대비', '1% 미만'),
    (0, 5, 410, '이전 기간과 같아요', null),
    (7, 7, 0, '이전 기간 학습기록 없음', null),
    (7, 7, null, '이전 기간을 확인할 수 없어요', null),
  ]) {
    testWidgets('기간 비교 표시: $caption', (t) async {
      final end = DateTime(2026, 12, 6);
      final start = plusDays(end, 1 - length);
      final requested = <(DateTime, DateTime)>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PaceInsights(
                stats: _stats(start, end, {end: 410}),
                today: end,
                presetDays: preset,
                readRange: (from, to) async {
                  requested.add((from, to));
                  if (to == plusDays(start, -1)) {
                    if (previous == null) {
                      throw StateError('comparison unavailable');
                    }
                    return _stats(from, to, {from: previous});
                  }
                  return _stats(from, to, {end: 410});
                },
                plan: null,
                planReady: true,
                loading: false,
                subjects: null,
                onHistory: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        requested,
        contains((plusDays(start, -length), plusDays(start, -1))),
      );
      expect(find.text(caption), findsOneWidget);
      expect(
        find.byKey(const ValueKey('insights-comparison-badge')),
        badgeText == null ? findsNothing : findsOneWidget,
      );
      if (badgeText != null) expect(find.text(badgeText), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  for (final (minutes, percentages) in [
    ([1, 1, 1], ['33%', '33%', '33%']),
    ([4, 1, 1], ['67%', '17%', '17%']),
    ([1439, 1], ['100%', '0%']),
  ]) {
    testWidgets('$minutes분 배열의 과목별 비중은 실제 비율을 반올림한다', (t) async {
      final day = DateTime(2026, 12, 6);
      final total = minutes.reduce((sum, value) => sum + value);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PaceInsights(
                stats: _stats(day, day, {day: total}),
                today: day,
                readRange: (start, end) async => _stats(start, end, {}),
                plan: null,
                planReady: true,
                loading: false,
                subjects: [
                  for (final (index, value) in minutes.indexed)
                    (
                      id: index,
                      name: '과목 ${index + 1}',
                      minutes: value,
                      color: null,
                    ),
                ],
                onHistory: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('insights-donut')), findsOneWidget);
      for (final (index, percentage) in percentages.indexed) {
        final share = find.byKey(ValueKey('insights-subject-share-$index'));
        final minutesCell = find.byKey(
          ValueKey('insights-subject-time-$index'),
        );
        expect(t.widget<Text>(share).data, percentage);
        expect(t.widget<Text>(minutesCell).data, durationLabel(minutes[index]));
      }
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('366일 조회에서 가로 탐색으로 첫날과 마지막 날의 분을 정확히 고른다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 900);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final first = DateTime(2025, 12, 7);
    final last = plusDays(first, 365);
    final values = {first: 35, last: 140};
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            disableAnimations: true,
            textScaler: TextScaler.linear(1.8),
          ),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: PaceInsights(
                stats: _stats(first, last, values),
                today: last,
                readRange: (start, end) async => _stats(start, end, values),
                plan: null,
                planReady: true,
                loading: false,
                subjects: const [
                  (id: 1, name: '표시 검증용 과목', minutes: 160, color: null),
                ],
                onHistory: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    final plot = find.byKey(const ValueKey('insights-trend-scroll'));
    final scroller = find.descendant(
      of: plot,
      matching: find.byType(Scrollable),
    );
    final position = t.state<ScrollableState>(scroller).position;
    final selected = find.byKey(const ValueKey('insights-selected-time'));
    String selectedLabel() => t.widget<Text>(selected).textSpan!.toPlainText();
    expect(position.maxScrollExtent, greaterThan(8000));
    expect(selectedLabel(), '2시간 20분');
    position.jumpTo(position.maxScrollExtent);
    await t.pumpAndSettle();
    final firstBar = find.byKey(ValueKey('insights-trend-${isoDay(first)}'));
    await t.ensureVisible(firstBar);
    await t.pumpAndSettle();
    await t.tap(firstBar);
    await t.pumpAndSettle();
    expect(selectedLabel(), '35분');
    expect(find.byKey(const ValueKey('insights-donut')), findsNothing);
    expect(find.text('총 시간과 과목별 기록을 아직 대조할 수 없어요.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
