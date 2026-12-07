import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/main.dart';
import 'package:passpace_mobile/ui/focus_fluid.dart';
import 'package:passpace_mobile/ui/pace_colors.dart';
import 'package:passpace_mobile/ui/pace_insights.dart';
import 'package:passpace_mobile/ui/study_records.dart';
import 'package:passpace_mobile/ui/design.dart';

import 'support/study_fixture.dart';

Future<void> settleStudyUi(WidgetTester t) async {
  final surface = find.byKey(const ValueKey('focus-fluid-surface'));
  for (var frame = 0; frame < 60; frame++) {
    await t.pump(const Duration(milliseconds: 100));
    final waves = t
        .widgetList<CustomPaint>(surface)
        .map((widget) => widget.painter)
        .whereType<FocusFluidPainter>();
    if (waves.any((painter) {
      final motion = painter.phase;
      return motion is AnimationController && motion.isAnimating;
    })) {
      // Let finite UI transitions settle without waiting on an ambient loop.
      await t.pump(const Duration(milliseconds: 430));
      return;
    }
    if (!t.binding.hasScheduledFrame) return;
  }
  throw StateError('Study UI did not settle');
}

Future<void> tapStudy(WidgetTester t, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      finder,
      250,
      scrollable: find.byType(Scrollable).hitTestable().first,
    );
  }
  await t.ensureVisible(finder);
  await settleStudyUi(t);
  await t.tap(finder);
  await settleStudyUi(t);
  // [12-02] 배정 시간을 다 채우기 전에 저장하면 "조기 학습 종료 / 그만하기"를 묻는다.
  // 기존 테스트는 잰 시간만 저장하는 흐름이므로 "그만하기"를 고른다.
  final stop = find.widgetWithText(TextButton, '그만하기');
  if (stop.evaluate().isNotEmpty) {
    await t.tap(stop);
    await settleStudyUi(t);
  }
}

/// 큰 글자에서는 기간 요약 카드 아래로 밀려 아직 그려지지 않은 줄이 있다 → 보일 때까지 내린다.
Future<void> revealStudyRow(WidgetTester t, Finder row) async {
  if (row.evaluate().isNotEmpty) return;
  final scrollable = find.descendant(
    of: find.byKey(const ValueKey('study-view-0')),
    matching: find.byType(Scrollable),
  );
  if (scrollable.evaluate().isEmpty) return;
  try {
    await t.scrollUntilVisible(row, 200, scrollable: scrollable.first);
  } on StateError {
    // 목록에 없는 줄이면 원래 위치로 돌아간다.
    t.state<ScrollableState>(scrollable.first).position.jumpTo(0);
    await t.pumpAndSettle();
  }
}

Future<void> selectStudyRecordAction(
  WidgetTester t,
  int id,
  String action,
) async {
  final actions = find.byKey(ValueKey('study-actions-$id'));
  await revealStudyRow(t, actions);
  await tapStudy(t, actions);
  await tapStudy(t, find.byKey(ValueKey('study-$action-$id')));
}

Future<void> openStudyDay(WidgetTester t, DateTime day) async {
  final header = find.byKey(ValueKey('history-day-${isoDay(day)}'));
  await revealStudyRow(t, header);
  final closed = find.ancestor(
    of: header,
    matching: find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.expanded == false,
    ),
  );
  if (closed.evaluate().isNotEmpty) await tapStudy(t, header);
}

Future<void> openStudy(WidgetTester t, StudyFixture fixture) async {
  await fixture.session.restore();
  await t.pumpWidget(PassPaceApp(fixture.session));
  await t.pumpAndSettle();
  await tapStudy(
    t,
    find.descendant(of: find.byType(NavigationBar), matching: find.text('기록')),
  );
  await tapStudy(t, find.byKey(const ValueKey('open-study-history')));
}

void main() {
  setUp(() => WidgetController.hitTestWarningShouldBeFatal = true);
  tearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);

  testWidgets('10분 프리셋과 직접 입력이 같은 공부시간을 표시한다', (t) async {
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('history-add')));
    final input = find.byKey(const ValueKey('study-minutes'));
    final ten = find.widgetWithText(ChoiceChip, '10분');
    final thirty = find.widgetWithText(ChoiceChip, '30분');

    await tapStudy(t, ten);
    expect(t.widget<TextFormField>(input).controller?.text, '10');
    expect(t.widget<ChoiceChip>(ten).selected, isTrue);

    await t.enterText(input, '30');
    await t.pumpAndSettle();
    expect(t.widget<ChoiceChip>(ten).selected, isFalse);
    expect(t.widget<ChoiceChip>(thirty).selected, isTrue);

    await t.enterText(input, '17');
    await t.pumpAndSettle();
    expect(t.widget<ChoiceChip>(thirty).selected, isFalse);
    expect(t.widget<TextFormField>(input).controller?.text, '17');

    await t.enterText(input, '1');
    await tapStudy(t, find.text('공부시간 저장'));
    expect(fixture.history.any((row) => row['durationMinutes'] == 1), isTrue);
  });

  testWidgets('통계가 지연되어도 학습기록 목록과 관리 동작을 먼저 제공한다', (t) async {
    final pending = Completer<http.Response>();
    final today = dayInSeoul();
    final start = plusDays(today, -6);
    final fixture = StudyFixture(
      override: (request) async {
        if (request.url.path == '/dashboard/study-stats' &&
            request.url.queryParameters['startDate'] == isoDay(start) &&
            request.url.queryParameters['endDate'] == isoDay(today)) {
          return pending.future;
        }
        return null;
      },
    );
    addTearDown(fixture.dispose);
    await fixture.session.restore();
    await t.pumpWidget(PassPaceApp(fixture.session));
    await t.pumpAndSettle();
    await tapStudy(
      t,
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('기록'),
      ),
    );
    await t.tap(find.byKey(const ValueKey('open-study-history')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final summary = find.byKey(const ValueKey('history-summary'));
    Finder time(String label) => find.descendant(
      of: summary,
      matching: find.text(label, findRichText: true),
    );
    try {
      expect(
        fixture.requests.any(
          (request) =>
              request.url.path == '/dashboard/study-stats' &&
              request.url.queryParameters['startDate'] == isoDay(start),
        ),
        isTrue,
      );
      expect(find.byKey(const ValueKey('study-record-1')), findsOneWidget);
      expect(time('1시간 30분'), findsOneWidget);
      expect(
        t
            .widget<TextButton>(find.byKey(const ValueKey('history-add')))
            .onPressed,
        isNotNull,
      );
    } finally {
      pending.complete(
        studyEnvelope({
          'startDate': isoDay(start),
          'endDate': isoDay(today),
          'timezone': 'Asia/Seoul',
          'totalMinutes': 115,
          'dailyStudyMinutes': [
            for (var offset = 0; offset <= 6; offset++)
              {
                'studyDate': isoDay(plusDays(today, -offset)),
                'durationMinutes': offset == 0
                    ? 80
                    : offset == 1
                    ? 35
                    : 0,
              },
          ].reversed.toList(),
          'subjectStudyMinutes': [],
        }),
      );
    }
    await t.pumpAndSettle();
    expect(time('1시간 55분'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('과목 ID 없는 날짜별 항목도 기존처럼 이름이 같은 과목으로 합산한다', (t) async {
    final fixture = StudyFixture(empty: true);
    addTearDown(fixture.dispose);
    fixture.history.addAll([
      for (final (id, task, offset, minutes) in [
        (1, 501, 0, 20),
        (2, 510, 1, 30),
      ])
        {
          'sessionId': id,
          'studyDate': isoDay(plusDays(fixture.today, -offset)),
          'durationMinutes': minutes,
          'taskId': task,
          'planId': 5,
          'subjectName': '자료 구조',
          'inputMethod': 'MANUAL',
        },
    ]);
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('open-study-statistics')));
    final first = find.byKey(const ValueKey('insights-subject-0'));
    expect(
      find.descendant(of: first, matching: find.text('자료 구조')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: first, matching: find.text('50분')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('insights-subject-1')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('기록 탭에서 기존 계정의 실제 공부시간 목록을 연다', (t) async {
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    await fixture.session.restore();
    await t.pumpWidget(PassPaceApp(fixture.session));
    await t.pumpAndSettle();
    final entry = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('기록'),
    );
    expect(entry, findsOneWidget);
    await t.tap(entry);
    await t.pumpAndSettle();
    await tapStudy(t, find.byKey(const ValueKey('open-study-history')));
    expect(find.byKey(const ValueKey('history-add')), findsOneWidget);
    expect(find.text('기록 추가'), findsOneWidget);
    expect(find.text('누적 공부시간'), findsOneWidget);
    expect(find.text('학습한 날'), findsOneWidget);
    expect(find.text('2일'), findsOneWidget);
    expect(find.text('2개'), findsOneWidget);
    final latest = find.byKey(ValueKey('history-day-${isoDay(fixture.today)}'));
    expect(
      find.descendant(of: latest, matching: find.text('오늘 · 1개 기록')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: latest, matching: find.text('1시간')),
      findsOneWidget,
    );
    expect(find.text('총 1시간'), findsNothing);
    expect(find.text('SAMPLE 정보처리기사의 긴 과목 이름'), findsOneWidget);
    await tapStudy(t, latest);
    expect(find.text('SAMPLE 정보처리기사의 긴 과목 이름'), findsNothing);
    await openStudyDay(t, plusDays(fixture.today, -1));
    expect(find.text('자유 학습'), findsOneWidget);
    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-30')));
    expect(find.text('SAMPLE 정보처리기사의 긴 과목 이름'), findsOneWidget);
    expect(
      fixture.requests.where((r) => r.url.path == '/study/sessions'),
      isNotEmpty,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('오늘 기록이 없으면 최신 기록일을 펼치고 같은 기간 새로고침은 선택을 보존한다', (t) async {
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    final latest = isoDay(plusDays(fixture.today, -2));
    final older = isoDay(plusDays(fixture.today, -3));
    fixture.history.first['studyDate'] = latest;
    fixture.history.last['studyDate'] = older;
    await openStudy(t, fixture);
    final firstEntry = find.byKey(const ValueKey('study-record-1'));
    final secondEntry = find.byKey(const ValueKey('study-record-2'));
    expect(firstEntry, findsOneWidget);
    expect(secondEntry, findsNothing);
    await tapStudy(t, find.byKey(ValueKey('history-day-$latest')));
    await tapStudy(t, find.byKey(ValueKey('history-day-$older')));
    final refresh = find.ancestor(
      of: find.byKey(const ValueKey('study-view-0')),
      matching: find.byType(RefreshIndicator),
    );
    await t.widget<RefreshIndicator>(refresh).onRefresh();
    await t.pumpAndSettle();
    expect(firstEntry, findsNothing);
    expect(secondEntry, findsOneWidget);
    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-30')));
    expect(firstEntry, findsOneWidget);
    expect(secondEntry, findsNothing);
  });

  testWidgets('같은 기간을 갱신할 때 통계보다 먼저 도착한 기록을 표시한다', (t) async {
    final pendingStats = Completer<void>();
    var blockStats = false;
    final fixture = StudyFixture(
      override: (request) async {
        if (blockStats && request.url.path == '/dashboard/study-stats') {
          await pendingStats.future;
        }
        return null;
      },
    );
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    expect(find.text('2일'), findsOneWidget);
    expect(find.text('2개'), findsOneWidget);
    fixture.history.add({
      ...fixture.history.first,
      'sessionId': 3,
      'durationMinutes': 15,
    });
    blockStats = true;
    final refresh = find.ancestor(
      of: find.byKey(const ValueKey('study-view-0')),
      matching: find.byType(RefreshIndicator),
    );
    final update = t.widget<RefreshIndicator>(refresh).onRefresh();
    await t.pump();
    expect(find.text('2일'), findsOneWidget);
    expect(find.text('3개'), findsOneWidget);
    expect(find.byKey(const ValueKey('study-record-3')), findsOneWidget);
    expect(find.text('1시간 15분'), findsOneWidget);
    pendingStats.complete();
    await update;
    await t.pumpAndSettle();
    expect(find.text('2일'), findsOneWidget);
    expect(find.text('3개'), findsOneWidget);
    expect(find.byKey(const ValueKey('study-record-3')), findsOneWidget);
    expect(find.text('1시간 15분'), findsOneWidget);
  });

  testWidgets('공부시간을 한 번만 저장하고 목록과 서버 통계를 갱신한다', (t) async {
    final response = Completer<http.Response>();
    late StudyFixture fixture;
    fixture = StudyFixture(
      override: (r) async => r.method == 'POST' ? response.future : null,
    );
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('history-add')));
    await t.enterText(find.byKey(const ValueKey('study-minutes')), '45');
    final save = find.text('공부시간 저장');
    await t.ensureVisible(save);
    await t.tap(save);
    await t.tap(save);
    await t.pump();
    expect(fixture.requests.where((r) => r.method == 'POST'), hasLength(1));
    response.complete(
      studyEnvelope(
        fixture.storeRecord({
          'studyDate': isoDay(fixture.today),
          'durationMinutes': 45,
        }),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('45분'), findsOneWidget);
    await tapStudy(t, find.byKey(const ValueKey('open-study-statistics')));
    expect(find.byType(PaceInsights), findsOneWidget);
    expect(
      t
          .widget<Text>(find.byKey(const ValueKey('study-total')))
          .textSpan!
          .toPlainText(),
      '2시간 15분',
    );
    await tapStudy(t, find.byKey(const ValueKey('insights-mode-actual')));
    expect(find.byKey(const ValueKey('insights-trend-scroll')), findsOneWidget);
    expect(find.textContaining('완료율'), findsNothing);
    expect(t.takeException(), isNull);
  });

  for (final code in [400, 409]) {
    testWidgets('저장 $code 실패 후 입력한 날짜와 시간이 남는다', (t) async {
      final fixture = StudyFixture(
        override: (r) async => r.method == 'POST'
            ? studyEnvelope({'detail': 'SAMPLE 하루 공부시간 한도 확인'}, code)
            : null,
      );
      addTearDown(fixture.dispose);
      await openStudy(t, fixture);
      await tapStudy(t, find.byKey(const ValueKey('history-add')));
      await t.enterText(find.byKey(const ValueKey('study-minutes')), '90');
      await tapStudy(t, find.text('공부시간 저장'));
      expect(find.text('SAMPLE 하루 공부시간 한도 확인'), findsOneWidget);
      expect(
        t
            .widget<TextFormField>(find.byKey(const ValueKey('study-minutes')))
            .controller!
            .text,
        '90',
      );
      final date = fixture.today;
      expect(
        find.text(
          '${date.year}년 ${shortDay(date)} (${weekdays[date.weekday - 1]})',
        ),
        findsOneWidget,
      );
      expect(fixture.history.length, 2);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('응답 유실 후 목록을 확인하기 전까지 중복 저장하지 않는다', (t) async {
    late StudyFixture fixture;
    fixture = StudyFixture(
      override: (r) async {
        if (r.method != 'POST') return null;
        fixture.storeRecord(object(jsonDecode(r.body)));
        throw http.ClientException('SAMPLE acknowledgement lost');
      },
    );
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('history-add')));
    await t.enterText(find.byKey(const ValueKey('study-minutes')), '45');
    await tapStudy(t, find.text('공부시간 저장'));
    expect(find.textContaining('이미 저장되었을 수'), findsOneWidget);
    expect(find.text('공부시간 저장'), findsNothing);
    await tapStudy(t, find.text('기록 목록 확인'));
    expect(find.text('45분'), findsOneWidget);
    expect(
      t.widget<TextButton>(find.byKey(const ValueKey('history-add'))).onPressed,
      isNull,
    );
    expect(fixture.requests.where((r) => r.method == 'POST'), hasLength(1));
    await tapStudy(t, find.text('기록 확인 완료'));
    expect(
      t.widget<TextButton>(find.byKey(const ValueKey('history-add'))).onPressed,
      isNotNull,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('목록 페이지와 최근 30일 기간은 조회 API의 조건을 따른다', (t) async {
    final fixture = StudyFixture(empty: true);
    addTearDown(fixture.dispose);
    for (var i = 0; i < 25; i++) {
      fixture.history.add({
        'sessionId': i + 1,
        'studyDate': isoDay(fixture.today),
        'durationMinutes': 1,
        'subjectName': 'SAMPLE 과목 ${i + 1}',
      });
    }
    await openStudy(t, fixture);
    expect(find.text('25분'), findsWidgets);
    expect(find.text('오늘 · 20개 이상 기록'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('이전 기록 더 보기'),
      400,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('study-view-0')),
        matching: find.byType(Scrollable),
      ),
    );
    await tapStudy(t, find.text('이전 기록 더 보기'));
    expect(
      fixture.requests.where((r) => r.url.queryParameters['page'] == '1'),
      hasLength(1),
    );
    await openStudyDay(t, fixture.today);
    await t.scrollUntilVisible(
      find.text('SAMPLE 과목 1'),
      250,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('study-view-0')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('SAMPLE 과목 1'), findsOneWidget);
    await t.fling(
      find.byKey(const ValueKey('study-view-0')),
      const Offset(0, 8000),
      10000,
    );
    await t.pumpAndSettle();
    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-30')));
    final req = fixture.requests.lastWhere(
      (r) => r.url.path == '/study/sessions',
    );
    expect(
      req.url.queryParameters['startDate'],
      isoDay(plusDays(fixture.today, -29)),
    );
    expect(req.url.queryParameters['endDate'], isoDay(fixture.today));
    expect(req.url.queryParameters['page'], '0');
    expect(t.takeException(), isNull);
  });

  testWidgets('403 뒤 늦게 도착한 통계로 개인 정보를 다시 표시하지 않는다', (t) async {
    final history = Completer<http.Response>(),
        stats = Completer<http.Response>();
    final fixture = StudyFixture(
      override: (r) async {
        if (r.url.path == '/study/sessions') return history.future;
        if (r.url.path == '/dashboard/study-stats') return stats.future;
        return null;
      },
    );
    addTearDown(fixture.dispose);
    await fixture.session.restore();
    await t.pumpWidget(PassPaceApp(fixture.session));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('기록'),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('open-study-history')));
    await t.pump(const Duration(milliseconds: 300));
    history.complete(studyEnvelope({'ko': 'SAMPLE 권한 없음'}, 403));
    await t.pumpAndSettle();
    stats.complete(
      studyEnvelope({
        'period': 'CUSTOM',
        'startDate': isoDay(plusDays(fixture.today, -6)),
        'endDate': isoDay(fixture.today),
        'timezone': 'Asia/Seoul',
        'totalMinutes': 420,
        'dailyStudyMinutes': [
          for (var i = 0; i < 7; i++)
            {
              'studyDate': isoDay(plusDays(fixture.today, i - 6)),
              'durationMinutes': 60,
            },
        ],
        'completionRate': null,
        'subjectStudyMinutes': [],
      }),
    );
    await t.pumpAndSettle();
    expect(find.text('기록을 확인할 수 없어요'), findsOneWidget);
    expect(find.byType(PaceInsights), findsNothing);
    expect(find.textContaining('SAMPLE 정보처리'), findsNothing);
    expect(t.takeException(), isNull);
  });

  for (final size in [320.0, 360.0, 412.0]) {
    for (final scale in [1.5, 2.0]) {
      testWidgets('기록·통계·입력 $size/$scale 글자 확대와 키보드에서 넘치지 않는다', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(size, 820);
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          t.view.resetPhysicalSize();
          t.view.resetDevicePixelRatio();
          t.platformDispatcher.clearTextScaleFactorTestValue();
          t.view.resetViewInsets();
        });
        final fixture = StudyFixture();
        addTearDown(fixture.dispose);
        await openStudy(t, fixture);
        expect(t.takeException(), isNull);
        await tapStudy(t, find.byKey(const ValueKey('open-study-statistics')));
        await tapStudy(t, find.byKey(const ValueKey('insights-mode-actual')));
        expect(t.takeException(), isNull);
        await t.fling(
          find.byKey(const ValueKey('study-view-1')),
          const Offset(0, 5000),
          5000,
        );
        await t.pumpAndSettle();
        await tapStudy(t, find.byKey(const ValueKey('open-study-history')));
        await tapStudy(t, find.byKey(const ValueKey('history-add')));
        t.view.viewInsets = const FakeViewPadding(bottom: 300);
        await t.pumpAndSettle();
        await t.enterText(find.byKey(const ValueKey('study-minutes')), '0');
        await tapStudy(t, find.text('공부시간 저장'));
        expect(find.text('공부한 시간을 1~1,440분 사이로 입력해 주세요.'), findsOneWidget);
        expect(fixture.requests.where((r) => r.method == 'POST'), isEmpty);
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets('빈 기록과 통계 0분을 연결 오류 상태와 구분한다', (t) async {
    final fixture = StudyFixture(empty: true);
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    expect(find.text('이 기간에 저장한 기록이 없어요'), findsOneWidget);
    await tapStudy(t, find.byKey(const ValueKey('open-study-statistics')));
    expect(
      t
          .widget<Text>(find.byKey(const ValueKey('study-total')))
          .textSpan!
          .toPlainText(),
      '0분',
    );
    await t.pumpWidget(const SizedBox());
    final failed = StudyFixture(
      override: (r) async =>
          r.url.path == '/study/sessions' ||
              r.url.path == '/dashboard/study-stats'
          ? studyEnvelope({'ko': 'SAMPLE 연결 오류'}, 503)
          : null,
    );
    addTearDown(failed.dispose);
    await openStudy(t, failed);
    expect(find.text('이 기간에 저장한 기록이 없어요'), findsNothing);
    expect(find.text('다시 불러오기'), findsOneWidget);
    await tapStudy(t, find.byKey(const ValueKey('open-study-statistics')));
    expect(find.byKey(const ValueKey('study-total')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('화면에 진입하기 전에는 기록 API를 호출하지 않고 401은 기존 로그인을 만료시킨다', (t) async {
    final fixture = StudyFixture(
      override: (r) async => r.url.path == '/study/sessions'
          ? studyEnvelope({'ko': 'SAMPLE 로그인 만료'}, 401)
          : null,
    );
    addTearDown(fixture.dispose);
    await fixture.session.restore();
    await t.pumpWidget(PassPaceApp(fixture.session));
    await t.pumpAndSettle();
    expect(
      fixture.requests.where((r) => r.url.path == '/study/sessions'),
      isEmpty,
    );
    await tapStudy(
      t,
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('기록'),
      ),
    );
    await tapStudy(t, find.byKey(const ValueKey('open-study-history')));
    expect(fixture.session.account, isNull);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.textContaining('SAMPLE 정보처리'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('학습기록에서는 선택한 기간만 표시하고 직접 선택한 날짜를 유지한다', (t) async {
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    final menu = find.byKey(const ValueKey('history-period'));
    final day = isoDay(fixture.today);
    expect(find.text('최근 30일'), findsNothing);
    await tapStudy(t, menu);
    await tapStudy(t, find.byKey(const ValueKey('history-days-0')));
    final selected = find.byKey(ValueKey('study-range-day-$day'));
    await tapStudy(t, selected);
    await tapStudy(t, selected);
    await tapStudy(t, find.widgetWithText(FilledButton, '조회'));
    expect(
      find.descendant(
        of: menu,
        matching: find.text(day.substring(5).replaceAll('-', '.')),
      ),
      findsOneWidget,
    );
    final request = fixture.requests.lastWhere(
      (r) => r.url.path == '/study/sessions',
    );
    expect(
      request.url.queryParameters,
      allOf(containsPair('startDate', day), containsPair('endDate', day)),
    );
    await tapStudy(t, menu);
    await tapStudy(t, find.byKey(const ValueKey('history-days-7')));
    expect(find.text('최근 7일'), findsOneWidget);
    expect(find.text('직접 선택'), findsNothing);
  });

  testWidgets('기간 선택 시트는 날짜를 차례로 고르고 조회를 눌러야 적용한다', (t) async {
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('open-study-statistics')));
    final end = isoDay(fixture.today);
    final date = find.byKey(ValueKey('study-range-day-$end'));
    final apply = find.widgetWithText(FilledButton, '조회');
    final total = find.byKey(const ValueKey('study-total'));
    int reads() => fixture.requests
        .where((r) => r.url.path == '/dashboard/study-stats')
        .length;
    final before = reads();

    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-0')));
    expect(find.byType(BottomSheet), findsOneWidget);
    await tapStudy(t, date);
    expect(t.widget<FilledButton>(apply).onPressed, isNull);
    expect(reads(), before);
    await tapStudy(t, find.text('취소'));
    expect(reads(), before);
    expect(t.widget<Text>(total).textSpan!.toPlainText(), '1시간 30분');

    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-0')));
    await tapStudy(t, date);
    await tapStudy(t, date);
    expect(find.text('1일'), findsOneWidget);
    expect(reads(), before);
    await tapStudy(t, apply);
    expect(t.widget<Text>(total).textSpan!.toPlainText(), '1시간');
    expect(
      fixture.requests
          .firstWhere(
            (r) =>
                r.url.path == '/dashboard/study-stats' &&
                r.url.queryParameters['endDate'] == end &&
                r.url.queryParameters['startDate'] == end,
          )
          .url
          .queryParameters,
      allOf(containsPair('startDate', end), containsPair('endDate', end)),
    );
  });

  testWidgets('좁은 화면에서도 기간 선택과 최대 366일 안내를 사용할 수 있다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    final today = fixture.today;
    final older = DateTime(today.year - 2, today.month);
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-0')));
    final sheet = find.byType(BottomSheet);
    Finder within(Finder child) => find.descendant(of: sheet, matching: child);
    Finder month(DateTime date) =>
        within(find.text('${date.year}년 ${date.month}월'));
    Finder day(DateTime date) =>
        within(find.byKey(ValueKey('study-range-day-${isoDay(date)}')));
    Future<void> chooseYear(DateTime date, double delta) async {
      final picker = within(
        find.byKey(const ValueKey('study-range-year-picker')),
      );
      final label = MaterialLocalizations.of(t.element(picker))
          .formatYear(date);
      final choice = within(find.text(label));
      if (choice.evaluate().isEmpty) {
        await t.scrollUntilVisible(
          choice,
          delta,
          scrollable: find.descendant(
            of: picker,
            matching: find.byType(Scrollable),
          ),
        );
      }
      await tapStudy(t, choice);
    }

    await tapStudy(t, month(today));
    await chooseYear(older, 80);
    await tapStudy(t, day(older));
    await tapStudy(t, month(older));
    await chooseYear(today, -80);
    await tapStudy(t, day(today));
    expect(within(find.textContaining('366일 이내')), findsOneWidget);
    expect(
      t
          .widget<FilledButton>(within(find.widgetWithText(FilledButton, '조회')))
          .onPressed,
      isNull,
    );
    expect(t.takeException(), isNull);
    await tapStudy(t, within(find.text('취소')));
  });

  testWidgets('총 공부 시간은 최근 7일과 30일의 선택에 따라 달라진다', (t) async {
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    fixture.history.add({
      ...fixture.history.first,
      'sessionId': 3,
      'studyDate': isoDay(plusDays(fixture.today, -12)),
      'durationMinutes': 45,
    });
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('open-study-statistics')));
    final total = find.byKey(const ValueKey('study-total'));
    expect(find.text('총 공부 시간'), findsOneWidget);
    expect(t.widget<Text>(total).textSpan!.toPlainText(), '1시간 30분');
    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-30')));
    expect(t.widget<Text>(total).textSpan!.toPlainText(), '2시간 15분');
    expect(
      fixture.requests
          .lastWhere(
            (r) =>
                r.url.path == '/dashboard/study-stats' &&
                r.url.queryParameters['endDate'] == isoDay(fixture.today),
          )
          .url
          .queryParameters,
      containsPair('startDate', isoDay(plusDays(fixture.today, -29))),
    );
    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-7')));
    expect(t.widget<Text>(total).textSpan!.toPlainText(), '1시간 30분');
  });

  testWidgets('기간을 바꾼 뒤 이전 기간 응답이 도착해도 새 기록을 덮지 않는다', (t) async {
    final oldHistory = Completer<http.Response>(),
        oldStats = Completer<http.Response>();
    var histories = 0, statistics = 0;
    final fixture = StudyFixture(
      override: (r) async {
        if (r.url.path == '/study/sessions' && histories++ == 0) {
          return oldHistory.future;
        }
        if (r.url.path == '/dashboard/study-stats' && statistics++ == 0) {
          return oldStats.future;
        }
        return null;
      },
    );
    addTearDown(fixture.dispose);
    await fixture.session.restore();
    await t.pumpWidget(PassPaceApp(fixture.session));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('기록'),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('open-study-history')));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('history-period')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.byKey(const ValueKey('history-days-30')));
    await t.pumpAndSettle();
    await openStudyDay(t, fixture.today);
    expect(find.text('SAMPLE 정보처리기사의 긴 과목 이름'), findsOneWidget);
    oldHistory.complete(
      studyEnvelope({'items': [], 'page': 0, 'pageSize': 20, 'hasNext': false}),
    );
    oldStats.complete(studyEnvelope({'ko': 'SAMPLE 이전 기간 응답'}, 500));
    await t.pumpAndSettle();
    expect(find.text('SAMPLE 정보처리기사의 긴 과목 이름'), findsOneWidget);
    expect(find.text('이 기간에 저장한 기록이 없어요'), findsNothing);
    await tapStudy(t, find.byKey(const ValueKey('open-study-statistics')));
    expect(
      t
          .widget<Text>(find.byKey(const ValueKey('study-total')))
          .textSpan!
          .toPlainText(),
      '1시간 30분',
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('같은 계정의 인증 갱신 뒤 이전 요청을 폐기하고 다시 조회한다', (t) async {
    final oldHistory = Completer<http.Response>(),
        oldStats = Completer<http.Response>();
    var histories = 0, statistics = 0;
    final fixture = StudyFixture(
      override: (r) async {
        if (r.url.path == '/users/me' && r.method == 'PUT') {
          return studyEnvelope({'accessToken': 'SAMPLE_RENEWED'});
        }
        if (r.url.path == '/study/sessions' && histories++ == 0) {
          return oldHistory.future;
        }
        if (r.url.path == '/dashboard/study-stats' && statistics++ == 0) {
          return oldStats.future;
        }
        return null;
      },
    );
    addTearDown(fixture.dispose);
    await fixture.session.restore();
    await t.pumpWidget(PassPaceApp(fixture.session));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('기록'),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byKey(const ValueKey('open-study-history')));
    await t.pump(const Duration(milliseconds: 300));
    await fixture.session.updateProfile(
      'SAMPLE 갱신',
      'sample@example.invalid',
      'MAJOR',
    );
    await t.pumpAndSettle();
    await openStudyDay(t, fixture.today);
    expect(find.text('SAMPLE 정보처리기사의 긴 과목 이름'), findsOneWidget);
    oldHistory.complete(
      studyEnvelope({'items': [], 'page': 0, 'pageSize': 20, 'hasNext': false}),
    );
    oldStats.complete(studyEnvelope({'ko': 'SAMPLE 이전 인증 응답'}, 500));
    await t.pumpAndSettle();
    expect(find.text('SAMPLE 정보처리기사의 긴 과목 이름'), findsOneWidget);
    expect(histories, 2);
    final query = fixture.requests.lastWhere(
      (r) => r.url.path == '/study/sessions',
    );
    expect(query.headers['Authorization'], 'Bearer SAMPLE_RENEWED');
    expect(t.takeException(), isNull);
  });

  testWidgets('입력 중 인증이 갱신되면 이전 입력을 저장하지 않는다', (t) async {
    final fixture = StudyFixture(
      override: (r) async => r.url.path == '/users/me' && r.method == 'PUT'
          ? studyEnvelope({'accessToken': 'SAMPLE_RENEWED'})
          : null,
    );
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('history-add')));
    await t.enterText(find.byKey(const ValueKey('study-minutes')), '90');
    await fixture.session.updateProfile(
      'SAMPLE 갱신',
      'sample@example.invalid',
      'MAJOR',
    );
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('study-minutes')), findsNothing);
    expect(find.text('기록으로 돌아가기'), findsOneWidget);
    expect(fixture.requests.where((r) => r.method == 'POST'), isEmpty);
    await tapStudy(t, find.text('기록으로 돌아가기'));
    expect(find.byKey(const ValueKey('history-add')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('소수나 긴 숫자를 다른 공부시간으로 바꾸지 않고 입력 오류로 안내한다', (t) async {
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    await tapStudy(t, find.byKey(const ValueKey('history-add')));
    for (final raw in ['1.5', '10000', '-10', 'abc', '1441']) {
      await t.enterText(find.byKey(const ValueKey('study-minutes')), raw);
      await tapStudy(t, find.text('공부시간 저장'));
      expect(find.text('공부한 시간을 1~1,440분 사이로 입력해 주세요.'), findsOneWidget);
      expect(fixture.requests.where((r) => r.method == 'POST'), isEmpty);
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('한국 날짜가 바뀌어 앱에 복귀하면 최근 기간이 오늘까지 갱신된다', (t) async {
    final fixture = StudyFixture();
    addTearDown(fixture.dispose);
    await fixture.session.restore();
    var now = fixture.today;
    await t.pumpWidget(
      MaterialApp(
        theme: paceTheme(),
        home: Scaffold(
          body: StudyRecordsScreen(
            fixture.session,
            active: true,
            today: () => now,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    for (final n in [7, 30]) {
      if (find
          .byKey(const ValueKey('open-study-history'))
          .evaluate()
          .isNotEmpty) {
        await tapStudy(t, find.byKey(const ValueKey('open-study-history')));
      }
      await tapStudy(t, find.byKey(const ValueKey('history-period')));
      await tapStudy(t, find.byKey(ValueKey('history-days-$n')));
      now = plusDays(now, 1);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      final query = fixture.requests.lastWhere(
        (r) => r.url.path == '/study/sessions',
      );
      expect(query.url.queryParameters['endDate'], isoDay(now));
      expect(
        query.url.queryParameters['startDate'],
        isoDay(plusDays(now, 1 - n)),
      );
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('조회 기간이 연도를 넘으면 목록 날짜에 연도를 표시한다', (t) async {
    final fixture = StudyFixture(empty: true);
    addTearDown(fixture.dispose);
    fixture.history.addAll([
      {
        'sessionId': 1,
        'studyDate': '2026-12-31',
        'durationMinutes': 15,
        'inputMethod': 'MANUAL',
      },
      {
        'sessionId': 2,
        'studyDate': '2027-01-01',
        'durationMinutes': 15,
        'inputMethod': 'MANUAL',
      },
    ]);
    await fixture.session.restore();
    await t.pumpWidget(
      MaterialApp(
        theme: paceTheme(),
        home: Scaffold(
          body: StudyRecordsScreen(
            fixture.session,
            active: true,
            today: () => DateTime(2027, 1, 2),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await tapStudy(t, find.byKey(const ValueKey('open-study-history')));
    for (final (iso, month, day, weekday) in [
      ('2026-12-31', '2026년 12월', '31', '목요일'),
      ('2027-01-01', '2027년 1월', '1', '금요일'),
    ]) {
      final header = find.byKey(ValueKey('history-day-$iso'));
      final title = find.text(month);
      expect(title, findsOneWidget);
      final section = find
          .ancestor(of: title, matching: find.byType(Row))
          .first;
      expect(section, findsOneWidget);
      final rule = find.descendant(of: section, matching: find.byType(Divider));
      expect(rule, findsOneWidget);
      expect(t.getTopLeft(title).dx, t.getTopLeft(header).dx);
      expect(t.getTopLeft(rule).dx, greaterThan(t.getTopRight(title).dx));
      expect(t.getTopRight(rule).dx, t.getTopRight(header).dx);
      expect(t.getCenter(rule).dy, t.getCenter(title).dy);
      expect(
        t.widget<Text>(title).style?.color,
        PaceColors.homeLight.textSecondary,
      );
      expect(t.widget<Divider>(rule).color, const Color(0xffdfe5ed));
      expect(t.getTopLeft(title).dy, lessThan(t.getTopLeft(header).dy));
      for (final text in [day, weekday]) {
        expect(
          find.descendant(of: header, matching: find.text(text)),
          findsOneWidget,
        );
      }
    }
    await openStudyDay(t, DateTime(2026, 12, 31));
    await selectStudyRecordAction(t, 1, 'delete');
    await tapStudy(t, find.widgetWithText(FilledButton, '삭제'));
    expect(find.text('2026년 12월'), findsNothing);
    expect(find.text('2027년 1월'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('기간 빈 상태에서 중앙 버튼을 강조하고 저장 뒤 상단 버튼을 복원한다', (t) async {
    final fixture = StudyFixture(empty: true);
    addTearDown(fixture.dispose);
    await openStudy(t, fixture);
    final upper = find.byKey(const ValueKey('history-add'));
    final center = find.byKey(const ValueKey('history-empty-add'));
    final colors = Theme.of(t.element(upper)).brightness == Brightness.dark
        ? PaceColors.dark
        : PaceColors.homeLight;
    ButtonStyle style(Finder finder) => t.widget<TextButton>(finder).style!;
    expect(find.text('이 기간에 저장한 기록이 없어요'), findsOneWidget);
    expect(style(upper).backgroundColor?.resolve({}), colors.surfaceSecondary);
    expect(style(upper).foregroundColor?.resolve({}), colors.text);
    expect(style(center).backgroundColor?.resolve({}), colors.brand);

    await tapStudy(t, upper);
    final input = find.byKey(const ValueKey('study-minutes'));
    expect(input, findsOneWidget);
    Navigator.of(t.element(input)).pop();
    await settleStudyUi(t);
    await tapStudy(t, center);
    await t.enterText(input, '15');
    await tapStudy(t, find.text('공부시간 저장'));
    expect(center, findsNothing);
    expect(style(upper).backgroundColor?.resolve({}), colors.brand);
    expect(style(upper).foregroundColor?.resolve({}), colors.onBrand);
  });
}
