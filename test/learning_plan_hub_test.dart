import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:passpace_mobile/ui/dashboard.dart' show TaskTile;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/data/session.dart';
import 'package:passpace_mobile/main.dart';

import 'support/draft_storage.dart';

class _Store implements SessionStore {
  String value = jsonEncode({'origin': emulatorOrigin, 'token': 'SAMPLE'});
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async {
    value = next;
  }
}

http.Response ok(Object? data, [int code = 200]) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'status': code == 200 ? 'SUCCESS' : 'ERROR',
      'code': code,
      'data': data,
    }),
  ),
  code,
);

class HubFixture {
  final today = dayInSeoul();
  late Json goal = {
    'examRoundId': null,
    'targetExamDate': isoDay(plusDays(today, 35)),
    'dailyMinutes': 90,
    'familiarity': {'11': 3},
  };
  final goalWrites = <Json>[];
  int planWrites = 0;
  int taskDays = 1;
  http.Response? historyResponse;
  Completer<http.Response>? pendingGoal, pendingPlan;
  bool goalError = false, planError = false, updateError = false;
  Json goalData() => {
    'goal': goal,
    'examRounds': [],
    'subjects': [
      {'subjectId': 11, 'subjectName': 'SQL 활용'},
    ],
  };
  Json planData() => {
    'plan': {
      'planId': 11,
      'versionNo': 2,
      'planName': 'SQLD',
      'startDate': isoDay(today),
      'endDate': isoDay(plusDays(today, 35)),
      'tasks': [
        for (var i = 0; i < taskDays; i++)
          {
            if (historyResponse != null) 'taskId': 200 + i,
            'date': isoDay(plusDays(today, i)),
            'certificationName': 'SQLD',
            'subjectName': 'SQL 활용',
            'minutes': 45,
            'creditedMinutes': 0,
          },
      ],
    },
  };
  late final http.Client client = MockClient((r) async {
    if (r.url.path == '/auth/user-info') {
      return ok({
        'loginId': 'SAMPLE',
        'nickname': '목표검증',
        'email': 'sample@example.invalid',
        'majorType': 'RELATED',
        'majorTypeLabel': '유사전공',
      });
    }
    if (r.url.path == '/users/me/goal') {
      if (r.method == 'PUT') {
        goalWrites.add(object(jsonDecode(r.body)));
        if (updateError) return ok({'ko': '저장 실패'}, 503);
        goal = object(jsonDecode(r.body));
        return ok({});
      }
      if (goalError) return ok({'ko': '목표 조회 실패'}, 503);
      if (pendingGoal != null) return pendingGoal!.future;
      return ok(goalData());
    }
    if (r.url.path == '$plannerPath/saved') {
      if (planError) return ok({'ko': '계획 조회 실패'}, 503);
      if (pendingPlan != null) return pendingPlan!.future;
      return ok(planData());
    }
    if (r.url.path == '/study/sessions' && historyResponse != null) {
      return historyResponse!;
    }
    if (r.url.path == '$plannerPath/catalog') {
      return ok({
        'profileDailyMinutes': 150,
        'notices': [],
        'goals': [
          {
            'key': 'sqld',
            'certificationName': 'SQLD',
            'suggestedExamDate': isoDay(plusDays(today, 35)),
            'subjects': [
              {'subjectId': 11, 'name': 'SQL 활용', 'baseHours': 10},
            ],
          },
        ],
      });
    }
    if (r.url.path == '$plannerPath/save') {
      planWrites++;
      return ok({'planId': 12});
    }
    throw StateError('${r.method} ${r.url.path}');
  });
  late final session = Session(_Store(), client, drafts: MemoryDraftStorage());
}

Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Finder tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

Future<void> open(WidgetTester t, HubFixture f) async {
  addTearDown(f.client.close);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(360, 720);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  await f.session.restore();
  await t.pumpWidget(PassPaceApp(f.session));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('라이트 목록에서 펼친 날짜의 화살표가 선명하게 보인다', (t) async {
    final f = HubFixture();
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('목록으로 보기'));
    final today = find.byKey(
      PageStorageKey<(String, int?, String)>(('plan-day', 11, isoDay(f.today))),
    );
    final arrow = find.descendant(
      of: today,
      matching: find.byIcon(Icons.expand_more),
    );
    await t.ensureVisible(today);
    await t.pumpAndSettle();
    final context = t.element(arrow);
    final foreground =
        t.widget<Icon>(arrow).color ?? IconTheme.of(context).color!;
    final background = Theme.of(context).scaffoldBackgroundColor;
    expect(
      (background.computeLuminance() + .05) /
          (foreground.computeLuminance() + .05),
      greaterThanOrEqualTo(3),
    );
  });

  testWidgets('관리 항목은 팝업에만 표시되고 열어도 달력이 이동하지 않는다', (t) async {
    await open(t, HubFixture());
    await tap(t, tab('학습계획'));
    final calendar = find.byKey(const ValueKey('plan-month-calendar'));
    final top = t.getTopLeft(calendar);
    expect(find.text('현재 학습계획'), findsNothing);
    expect(find.text('저장된 계획'), findsNothing);
    await tap(t, find.byTooltip('학습계획 관리'));
    for (final label in ['저장된 계획', '새 계획', '계획 수정', '기간 수정', '과목 색상 관리']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(t.getTopLeft(calendar), top);
  });

  testWidgets('계획이 비어도 저장 목록과 새 계획을 관리 메뉴에서 열 수 있다', (t) async {
    final f = HubFixture();
    f.pendingPlan = Completer<http.Response>()..complete(ok({'plan': null}));
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('학습계획 관리'));
    for (final id in ['saved', 'create', 'whole', 'period', 'colors']) {
      final entry = t.widget<PopupMenuItem<String>>(
        find.byKey(ValueKey('plan-menu-$id')),
      );
      expect(entry.enabled, id == 'saved' || id == 'create');
    }
  });

  testWidgets('조회 실패에는 0을 표시하지 않고 성공한 빈 기록만 0으로 표시한다', (t) async {
    final f = HubFixture()..historyResponse = ok({'ko': '기록 조회 실패'}, 503);
    await open(t, f);
    await tap(t, tab('학습계획'));
    final summary = find.byKey(const ValueKey('plan-day-summary'));
    Finder text(String value) =>
        find.descendant(of: summary, matching: find.text(value));
    expect(text('실제 학습'), findsOneWidget);
    expect(text('0분'), findsNothing);
    expect(text('0%'), findsNothing);
    f.historyResponse = ok({
      'items': [],
      'page': 0,
      'pageSize': 20,
      'hasNext': false,
    });
    await tap(t, find.text('오늘 진행률 다시 불러오기'));
    expect(text('0분'), findsOneWidget);
    expect(text('0%'), findsOneWidget);
    expect(
      t.getTopLeft(text('0분')).dy,
      greaterThan(t.getBottomLeft(text('실제 학습')).dy),
    );
  });

  testWidgets('월간 달력에서 선택한 날짜의 과목 목록이 열린다', (t) async {
    final f = HubFixture()..taskDays = 2;
    await open(t, f);
    await tap(t, tab('학습계획'));
    final tomorrow = plusDays(f.today, 1);
    if (tomorrow.month != f.today.month) {
      await tap(t, find.byTooltip('다음 달'));
    }
    await tap(t, find.byKey(ValueKey('calendar-day-${isoDay(tomorrow)}')));
    final selected = find.byKey(
      ValueKey('plan-day-section-${isoDay(tomorrow)}'),
    );
    expect(selected, findsOneWidget);
    final summary = find.descendant(
      of: selected,
      matching: find.byKey(const ValueKey('plan-day-summary')),
    );
    expect(
      find.descendant(of: summary, matching: find.text('상태')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summary, matching: find.text('예정')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summary, matching: find.text('0%')),
      findsNothing,
    );
    expect(
      find.descendant(of: selected, matching: find.text('SQL 활용')),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('달력의 조회 월을 유지하며 목록에서 전체 배정일을 월별로 본다', (t) async {
    final f = HubFixture()..taskDays = 35;
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('다음 달'));
    await tap(t, find.byTooltip('목록으로 보기'));
    Finder row(DateTime date) => find.byKey(
      PageStorageKey<(String, int?, String)>(('plan-day', 11, isoDay(date))),
    );
    final toggle = find.byKey(const ValueKey('plan-list-range-toggle'));
    final nextMonth = DateTime(f.today.year, f.today.month + 1, 1);
    final list = find.byKey(const PageStorageKey('plan-scroll'));
    final controller = t.widget<ListView>(list).controller!;
    expect(row(f.today), findsNothing);
    await tap(t, toggle);
    expect(row(f.today), findsOneWidget);
    expect(find.text('${f.today.year}년 ${f.today.month}월'), findsOneWidget);
    await t.scrollUntilVisible(
      row(nextMonth),
      260,
      maxScrolls: 24,
      scrollable: find
          .descendant(of: list, matching: find.byType(Scrollable))
          .first,
    );
    expect(find.text('${nextMonth.year}년 ${nextMonth.month}월'), findsOneWidget);
    controller.jumpTo(0);
    await t.pumpAndSettle();
    await tap(t, toggle);
    expect(row(f.today), findsNothing);
    expect(row(nextMonth), findsOneWidget);
    expect(find.text('${nextMonth.year}년 ${nextMonth.month}월'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('전체 일정의 달력에서 빈 날짜를 선택하고 기존 목록으로 전환한다', (t) async {
    final f = HubFixture();
    await open(t, f);
    await tap(t, tab('학습계획'));
    expect(find.byKey(const ValueKey('plan-month-calendar')), findsOneWidget);
    // 선택한 날짜의 과목을 확인한다.
    await t.scrollUntilVisible(
      find.widgetWithText(TaskTile, 'SQL 활용'),
      240,
      scrollable: find
          .descendant(
            of: find.byKey(const PageStorageKey('plan-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tap(t, find.text('SQL 활용').last);
    expect(find.text('계획 45분'), findsWidgets);
    expect(find.text('SQLD'), findsWidgets);
    expect(find.text('이 과목 공부 방법 상담'), findsOneWidget);
    await t.tapAt(const Offset(10, 100));
    await t.pumpAndSettle();
    final tomorrow = plusDays(f.today, 1);
    if (tomorrow.month != f.today.month) {
      await tap(t, find.byTooltip('다음 달'));
    }
    await tap(t, find.byKey(ValueKey('calendar-day-${isoDay(tomorrow)}')));
    expect(find.text('계획된 학습 없음'), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(find.text('계획된 학습 없음'), findsOneWidget);
    expect(
      t
          .widget<Semantics>(
            find.byKey(ValueKey('calendar-day-${isoDay(tomorrow)}')),
          )
          .properties
          .selected,
      true,
    );
    await tap(t, find.byTooltip('목록으로 보기'));
    expect(find.byKey(const ValueKey('plan-month-calendar')), findsNothing);
    expect(find.text('월간 일정'), findsOneWidget);
    final monthHeading = find.text('${f.today.year}년 ${f.today.month}월');
    final dayHeading = find.text(
      '오늘 · ${f.today.day}일 ${weekdays[f.today.weekday - 1]}요일',
    );
    expect(monthHeading, findsOneWidget);
    expect(
      t.getTopLeft(monthHeading).dy,
      lessThan(t.getTopLeft(dayHeading).dy),
    );
    expect(
      t.getTopLeft(dayHeading).dy,
      lessThan(t.getTopLeft(find.text('SQL 활용').last).dy),
    );
    expect(f.goalWrites, isEmpty);
    expect(f.planWrites, 0);
    await tap(t, find.byTooltip('달력으로 보기'));
    expect(
      t
          .widget<Semantics>(
            find.byKey(ValueKey('calendar-day-${isoDay(tomorrow)}')),
          )
          .properties
          .selected,
      isTrue,
    );
    expect(t.takeException(), isNull);
  });
  testWidgets('기본값은 학습계획 탭에 없고 새 계획 첫 단계에서만 열 수 있다', (t) async {
    final f = HubFixture()..taskDays = 30;
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('목록으로 보기'));
    expect(find.text('기본 학습 설정'), findsNothing);
    expect(find.byTooltip('목표와 기본 설정'), findsNothing);
    await tap(t, tab('내 정보'));
    await tap(t, tab('학습계획'));
    expect(find.text('기본 학습 설정'), findsNothing);
    await tap(t, find.byTooltip('학습계획 관리'));
    await tap(t, find.byKey(const ValueKey('plan-menu-create')));
    expect(find.text('기본 학습 설정'), findsOneWidget);
    await tap(t, find.text('기본 학습 설정'));
    expect(find.text('기존 값 불러오기'), findsOneWidget);
    expect(find.text('기본값 수정'), findsOneWidget);
    expect(f.goalWrites, isEmpty);
    expect(f.planWrites, 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('달력과 목록 전환에서 상단 위치와 조회 월, 선택 날짜를 유지한다', (t) async {
    final f = HubFixture()..taskDays = 35;
    await open(t, f);
    await tap(t, tab('학습계획'));
    final overview = find.byKey(const ValueKey('plan-overview'));
    final scroll = t
        .widget<ListView>(find.byKey(const PageStorageKey('plan-scroll')))
        .controller!;
    final nextMonth = DateTime(f.today.year, f.today.month + 1, 1);
    await tap(t, find.byTooltip('다음 달'));
    final date = find.byKey(ValueKey('calendar-day-${isoDay(nextMonth)}'));
    await tap(t, date);
    scroll.jumpTo(0);
    await t.pumpAndSettle();
    final month = find.text('${nextMonth.year}년 ${nextMonth.month}월');
    final top = t.getTopLeft(overview);
    final monthTop = t.getTopLeft(month);
    expect(find.text('SQLD').hitTestable(), findsWidgets);
    expect(find.text('진행 중').hitTestable(), findsOneWidget);
    expect(t.widget<Semantics>(date).properties.selected, isTrue);

    await t.tap(find.byTooltip('목록으로 보기'));
    await t.pumpAndSettle();
    expect(t.getTopLeft(overview), top);
    expect(t.getTopLeft(month), monthTop);
    expect(scroll.offset, 0);
    expect(find.text('1과목 · 예정 45분'), findsWidgets);
    final row = find.byKey(
      PageStorageKey<(String, int?, String)>((
        'plan-day',
        11,
        isoDay(nextMonth),
      )),
    );
    expect(
      find.descendant(
        of: row,
        matching: find.byKey(const ValueKey('plan-day-summary')),
      ),
      findsOneWidget,
    );

    await t.tap(find.byTooltip('달력으로 보기'));
    await t.pumpAndSettle();
    expect(t.getTopLeft(overview), top);
    expect(t.getTopLeft(month), monthTop);
    expect(t.widget<Semantics>(date).properties.selected, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('기본값 저장 후에도 현재 입력을 유지하고 필요할 때 다시 불러올 수 있다', (t) async {
    final f = HubFixture();
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('학습계획 관리'));
    await tap(t, find.byKey(const ValueKey('plan-menu-create')));
    await t.enterText(find.byType(TextField).first, '130');
    await tap(t, find.text('기본 학습 설정'));
    await tap(t, find.text('기본값 수정'));
    await t.enterText(find.byType(TextField).first, '180');
    await tap(t, find.text('기본값 저장'));
    await tap(t, find.text('현재 입력 유지'));
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      '130',
    );
    await tap(t, find.text('기본 학습 설정'));
    await tap(t, find.text('기존 값 불러오기'));
    await tap(t, find.text('불러오기'));
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      '180',
    );
    expect(f.goalWrites, hasLength(1));
    expect(f.planWrites, 0);
    expect(t.takeException(), isNull);
  });
  testWidgets('애니메이션 제거 설정에서도 내려간 학습계획에서 요약으로 돌아온다', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final f = HubFixture()..taskDays = 30;
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('목록으로 보기'));
    final list = find.byKey(const PageStorageKey('plan-scroll'));
    final controller = t.widget<ListView>(list).controller!;
    controller.jumpTo(1200);
    await t.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    await tap(t, tab('학습계획'));
    expect(t.takeException(), isNull);
    expect(controller.offset, 0);
    expect(find.text('진행 중').hitTestable(), findsOneWidget);
    expect(find.text('기본 학습 설정'), findsNothing);
  });
  testWidgets('다시 불러오는 동안에도 보고 있던 일정과 위치를 유지한다', (t) async {
    final f = HubFixture()..taskDays = 30;
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('목록으로 보기'));
    final list = find.byKey(const PageStorageKey('plan-scroll'));
    final controller = t.widget<ListView>(list).controller!;
    controller.jumpTo(1200);
    await t.pumpAndSettle();
    final offset = controller.offset;
    f.pendingGoal = Completer<http.Response>();
    f.pendingPlan = Completer<http.Response>();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump(const Duration(milliseconds: 20));
    try {
      expect(t.widget(list), isA<ListView>());
      expect(controller.offset, closeTo(offset, 1));
    } finally {
      f.pendingGoal!.complete(ok(f.goalData()));
      f.pendingPlan!.complete(ok(f.planData()));
      await t.pumpAndSettle();
    }
    expect(controller.offset, closeTo(offset, 1));
    expect(f.goalWrites, isEmpty);
    expect(f.planWrites, 0);
    expect(t.takeException(), isNull);
  });
  testWidgets('홈의 목표일은 기본값이 없는 학습계획 탭을 연다', (t) async {
    final f = HubFixture();
    await open(t, f);
    String selectedTab() {
      final bar = t.widget<NavigationBar>(find.byType(NavigationBar));
      return (bar.destinations[bar.selectedIndex] as NavigationDestination)
          .label;
    }

    await tap(t, find.text('D-35'));
    expect(selectedTab(), '학습계획');
    expect(find.text('기본 학습 설정'), findsNothing);
    expect(find.text('진행 중'), findsOneWidget);
    await tap(t, tab('내 정보'));
    expect(find.text('학습계획 관리'), findsNothing);
    expect(find.text('학습 설정'), findsNothing);
    expect(find.text('회원정보 수정'), findsOneWidget);
    await tap(t, tab('학습계획'));
    expect(selectedTab(), '학습계획');
    expect(find.text('진행 중').hitTestable(), findsOneWidget);
    expect(find.text('기본 학습 설정'), findsNothing);
    expect(f.goalWrites, isEmpty);
    expect(f.planWrites, 0);
  });
  testWidgets('설정 저장 후 같은 화면에서 불러온 값으로 계획 작성을 이어간다', (t) async {
    final f = HubFixture();
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('학습계획 관리'));
    await tap(t, find.byKey(const ValueKey('plan-menu-create')));
    await tap(t, find.text('기본 학습 설정'));
    await tap(t, find.text('기본값 수정'));
    await t.enterText(find.byType(TextField).first, '180');
    await tap(t, find.text('기본값 저장'));
    await tap(t, find.text('기본값 적용'));
    expect(find.text('저장한 기본값을 적용했어요.'), findsOneWidget);
    expect(f.goalWrites.single, {
      'examRoundId': null,
      'targetExamDate': isoDay(plusDays(f.today, 35)),
      'dailyMinutes': 180,
      'familiarity': {'11': 3},
    });
    expect(f.planWrites, 0);
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      '180',
    );
    await tap(t, find.widgetWithText(FilledButton, '다음'));
    await tap(t, find.byType(CheckboxListTile));
    await tap(t, find.widgetWithText(FilledButton, '다음'));
    expect(
      t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '익숙함')).selected,
      true,
    );
    expect(f.planWrites, 0);
    expect(t.takeException(), isNull);
  });
  testWidgets('설정 취소와 저장 실패는 기존 일정과 입력을 유지한다', (t) async {
    final f = HubFixture();
    await open(t, f);
    await tap(t, tab('학습계획'));
    await tap(t, find.byTooltip('학습계획 관리'));
    await tap(t, find.byKey(const ValueKey('plan-menu-create')));
    await tap(t, find.text('기본 학습 설정'));
    await tap(t, find.text('기본값 수정'));
    await t.enterText(find.byType(TextField).first, '120');
    await tap(t, find.byType(BackButton));
    expect(f.goalWrites, isEmpty);
    await tap(t, find.text('기본 학습 설정'));
    await tap(t, find.text('기본값 수정'));
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      '90',
    );
    await t.enterText(find.byType(TextField).first, '120');
    f.updateError = true;
    await tap(t, find.text('기본값 저장'));
    expect(find.byType(TextField), findsOneWidget);
    expect(
      t.widget<TextField>(find.byType(TextField).first).controller!.text,
      '120',
    );
    expect(f.planWrites, 0);
    expect(f.goal['dailyMinutes'], 90);
    expect(t.takeException(), isNull);
  });
  for (final goalFails in [true, false]) {
    testWidgets('조회 오류는 다른 영역을 막지 않는다: 목표 오류 $goalFails', (t) async {
      final f = HubFixture()
        ..goalError = goalFails
        ..planError = !goalFails;
      await open(t, f);
      await tap(t, tab('학습계획'));
      expect(find.text('기본 학습 설정'), findsNothing);
      if (goalFails) {
        expect(find.text('진행 중'), findsOneWidget);
        await tap(t, find.byTooltip('학습계획 관리'));
        await tap(t, find.byKey(const ValueKey('plan-menu-create')));
        expect(find.textContaining('저장한 목표를 불러오지 못했어요'), findsOneWidget);
      } else {
        expect(find.text('계획 불러오기 실패'), findsOneWidget);
        await tap(t, find.byTooltip('학습계획 관리'));
        await tap(t, find.byKey(const ValueKey('plan-menu-create')));
        await tap(t, find.text('기본 학습 설정'));
        await tap(t, find.text('기본값 수정'));
        expect(find.text('기본값 저장'), findsOneWidget);
      }
      expect(f.goalWrites, isEmpty);
      expect(f.planWrites, 0);
    });
  }
}
