import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/chat_plan.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/data/study_timer.dart';
import 'package:passpace_mobile/ui/chat.dart';
import 'package:passpace_mobile/ui/design.dart';

import 'support/draft_storage.dart';

http.Response envelope(Object? data, [int code = 200]) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'status': code == 200 ? 'SUCCESS' : 'ERROR',
      'code': code,
      'data': data,
    }),
  ),
  code,
);

void main() {
  // [12-05] 질문 글을 읽는 일은 서버로 옮겼다 (서버 ChatPlanQuestionTest 가 같은 사례를 확인한다).
  // 여기서는 서버가 읽어 보낸 값(planSetup)을 카드에 넣는 것만 확인한다.
  Catalog catalogOf(List<String> names, {String? suggested}) => Catalog.from({
    'goals': [
      for (final name in names)
        {
          'key': name,
          'certificationName': name,
          'suggestedExamDate': ?suggested,
          'subjects': [
            {'name': '$name 과목', 'baseHours': 10.0},
          ],
        },
    ],
    'notices': [],
  });
  final today = DateTime(2026, 11, 17);

  test('서버가 보낸 계획 카드 처음 값에서 모양이 맞는 값만 읽는다', () {
    expect(PlanSetup.from(null), isNull);
    expect(PlanSetup.from('SQLD'), isNull);
    expect(PlanSetup.from({'exams': []}), isNull);
    final asked = PlanSetup.from({
      'exams': ['SQLD', 3],
      'dailyMinutes': 5000,
      'examMinutes': {'SQLD': 60, 'ADsP': 10},
      'weekdays': [1, 9],
      'weekdayMinutes': {'1': 60, '8': 60, '화': 60},
      'startDate': '2026-11-20',
      'endDate': '없음',
      'budgetHours': 100,
    })!;
    expect(asked.exams, ['SQLD']);
    expect(asked.dailyMinutes, isNull);
    expect(asked.examMinutes, {'SQLD': 60});
    expect(asked.weekdays, isNull);
    expect(asked.weekdayMinutes, {1: 60});
    expect(asked.start, DateTime(2026, 11, 20));
    expect(asked.end, isNull);
    expect(asked.budgetHours, 100);
    expect(
      Reply.from({
        'conId': 1,
        'answer': '답',
        'notice': 'AUTO_PLAN_SETUP',
        'planSetup': {
          'exams': ['SQLD'],
          'weekdays': [1, 3, 5],
        },
      }).planSetup!.weekdays,
      {1, 3, 5},
    );
    expect(Reply.from({'conId': 1, 'answer': '답'}).planSetup, isNull);
  });

  test('서버가 읽은 요일을 공부 요일에 넣고, 말하지 않으면 앞에서 정한 요일을 그대로 둔다', () {
    final catalog = catalogOf(['SQLD']);
    final inputs = ChatPlanInputs();
    final setup = ChatPlanSetup.from(
      const PlanSetup(exams: ['SQLD'], weekdays: {1, 3, 4, 5, 6}),
      catalog,
      inputs,
      today,
    );
    expect(setup.weekdaysFromQuestion, {1, 3, 4, 5, 6});
    expect(inputs.weekdays, {1, 3, 4, 5, 6});
    expect(setup.confirmed, contains(ChatPlanSetup.stepDays));
    final next = ChatPlanSetup.from(
      const PlanSetup(exams: ['SQLD']),
      catalog,
      inputs,
      today,
    );
    expect(next.weekdaysFromQuestion, isNull);
    expect(inputs.weekdays, {1, 3, 4, 5, 6});
  });

  test('요일별 시간으로 열고 그대로 요청한다', () {
    final catalog = catalogOf(['SQLD'], suggested: '2027-03-01');
    final inputs = ChatPlanInputs();
    final setup = ChatPlanSetup.from(
      const PlanSetup(
        exams: ['SQLD'],
        dailyMinutes: 240,
        weekdays: {1, 6},
        weekdayMinutes: {1: 60, 6: 240},
      ),
      catalog,
      inputs,
      today,
    );
    expect(setup.dayMinutesFromQuestion, isTrue);
    expect(inputs.byWeekday, isTrue);
    expect(inputs.weekdays, {1, 6});
    // 요일은 시간 질문에서 함께 정하므로 따로 묻지 않고, 시간은 이미 읽었으니 기간부터 묻는다.
    expect(setup.steps(inputs), ['time', 'period', 'level:SQLD']);
    expect(setup.current(inputs), 'period');
    inputs.goals['SQLD']!.familiarity['SQLD 과목'] = 2;
    final request = setup.buildRequest(inputs);
    expect(request['weekdayMinutes'], {'1': 60, '6': 240});
    expect(request['studyWeekdays'], [1, 6]);
    expect(request['dailyMinutes'], 240);

    // 하루 시간을 다시 말하면 요일별 시간을 끈다.
    final uniform = ChatPlanSetup.from(
      const PlanSetup(exams: ['SQLD'], dailyMinutes: 120),
      catalog,
      inputs,
      today,
    );
    expect(inputs.byWeekday, isFalse);
    expect(uniform.buildRequest(inputs).containsKey('weekdayMinutes'), isFalse);
    expect(uniform.steps(inputs), ['time', 'days', 'period', 'level:SQLD']);
  });

  test('자격증별 시간으로 열고, 하루 총 시간이면 나누지 않는다', () {
    const ipe = '정보처리기사 필기 (2027~)';
    final catalog = catalogOf(['SQLD', ipe, 'ADsP'], suggested: '2027-03-01');
    final inputs = ChatPlanInputs();
    final setup = ChatPlanSetup.from(
      const PlanSetup(
        exams: ['SQLD', ipe],
        dailyMinutes: 180,
        examMinutes: {'SQLD': 60, ipe: 120},
      ),
      catalog,
      inputs,
      today,
    );
    expect(setup.splitFromQuestion, isTrue);
    expect(setup.dailyTotal(inputs), 180);
    expect(setup.confirmed, contains(ChatPlanSetup.stepTime));
    for (final g in inputs.goals.values) {
      g.familiarity.addAll({'SQLD 과목': 2, '$ipe 과목': 2});
    }
    final request = setup.buildRequest(inputs);
    expect(request['dailyMinutes'], 180);
    expect(rows(request['goals']).map((g) => g['dailyMinutes']), [60, 120]);

    // 하루 총 시간만 읽었으면 나누지 않는다.
    final total = ChatPlanSetup.from(
      const PlanSetup(exams: ['SQLD', ipe], dailyMinutes: 120),
      catalog,
      inputs,
      today,
    );
    expect(total.splitFromQuestion, isFalse);
    expect(inputs.split, isFalse);
    expect(total.dailyTotal(inputs), 120);
    expect(
      rows(total.buildRequest(inputs)['goals']).first
          .containsKey('dailyMinutes'),
      isFalse,
    );

    // 셋 중 둘만 시간을 읽었으면 읽은 것은 넣어 두고, 빠진 자격증은 카드에서 묻는다.
    final part = ChatPlanSetup.from(
      const PlanSetup(
        exams: ['SQLD', ipe, 'ADsP'],
        examMinutes: {ipe: 120, 'SQLD': 60},
      ),
      catalog,
      inputs,
      today,
    );
    expect(part.splitFromQuestion, isTrue);
    expect(inputs.split, isTrue);
    expect(inputs.examMinutes, {ipe: 120, 'SQLD': 60});
    expect(part.dailyTotal(inputs), isNull);
    expect(part.current(inputs), ChatPlanSetup.stepTime);

    // 카탈로그에 시험이 하나뿐이면 나눌 것이 없으므로 하루 총 시간으로 넣는다.
    final alone = ChatPlanInputs();
    final one = ChatPlanSetup.from(
      const PlanSetup(
        exams: ['SQLD', '없는 시험'],
        dailyMinutes: 180,
        examMinutes: {'SQLD': 60, '없는 시험': 120},
      ),
      catalog,
      alone,
      today,
    );
    expect(one.exams.single.name, 'SQLD');
    expect(alone.split, isFalse);
    expect(alone.minutes, 180);
  });

  test('서버가 고른 시험으로 카드를 열고, 카탈로그에 없으면 알린다', () {
    final catalog = catalogOf(['SQLD', '정보처리기사 필기 (2027~)', '정보처리기사 실기']);
    List<String> picked(List<String> exams) => ChatPlanSetup.from(
      PlanSetup(exams: exams),
      catalog,
      ChatPlanInputs(),
      today,
    ).exams.map((e) => e.name).toList();
    // 카드의 시험 순서는 카탈로그 순서다.
    expect(picked(['정보처리기사 필기 (2027~)', 'SQLD']), [
      'SQLD',
      '정보처리기사 필기 (2027~)',
    ]);
    expect(picked(['정보처리기사 실기']), ['정보처리기사 실기']);
    // 지원 자격증 안내는 앱에 적어 둔 목록이 아니라 카탈로그의 시험 이름에서 만든다.
    expect(
      () => picked(['토익']),
      throwsA(
        isA<ApiError>().having(
          (e) => e.message,
          'message',
          contains('(SQLD, 정보처리기사)'),
        ),
      ),
    );

    final inputs = ChatPlanInputs()..minutes = 60;
    final setup = ChatPlanSetup.from(
      const PlanSetup(exams: ['SQLD'], dailyMinutes: 180, budgetHours: 100),
      catalog,
      inputs,
      today,
    );
    expect(inputs.minutes, 180);
    expect(setup.minutesFromQuestion, 180);
    expect(setup.budgetHours, 100);
    // 상시시험은 목표일이 비어 있어 날짜를 고르기 전에는 준비되지 않는다.
    expect(setup.datesChosen(inputs), isFalse);
    // 시간을 말하지 않은 다음 질문은 앞에서 정한 시간을 그대로 둔다.
    ChatPlanSetup.from(
      const PlanSetup(exams: ['SQLD']),
      catalog,
      inputs,
      today,
    );
    expect(inputs.minutes, 180);

    // 질문에서 읽은 기간은 먼저 넣고 다시 묻지 않는다.
    final dated = ChatPlanSetup.from(
      PlanSetup(
        exams: const ['SQLD'],
        start: DateTime(2026, 11, 20),
        end: DateTime(2027, 1, 10),
      ),
      catalog,
      inputs,
      today,
    );
    expect(dated.datesFromQuestion, isTrue);
    expect(inputs.goals['SQLD']!.start, DateTime(2026, 11, 20));
    expect(inputs.goals['SQLD']!.end, DateTime(2027, 1, 10));
    expect(dated.confirmed, contains(ChatPlanSetup.stepPeriod));
  });

  testWidgets('과목 목록을 못 읽었을 때만 다시 열기를 보여 주고, 누르면 카드가 열린다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 3200);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var catalogCalls = 0;
    final api = PassApi(
      MockClient((r) async {
        final path = r.url.path;
        if (path == '/api/chat') {
          final message = object(jsonDecode(r.body))['message'] as String;
          // 자격증이 너무 많으면 서버가 카드를 열지 않고 안내만 한다.
          if (message.contains('컴활')) {
            return envelope({
              'answer': '자격증은 한 번에 3개까지 묶을 수 있어요.',
              'conId': 7,
              'llmUsed': false,
              'sources': [],
              'notice': null,
            });
          }
          return envelope({
            'answer': '학습계획을 계산할게요.',
            'conId': 7,
            'llmUsed': false,
            'sources': [],
            'notice': 'AUTO_PLAN_SETUP',
            // 예전 서버는 카드에 넣을 값을 보내지 않는다.
            if (!message.contains('예전'))
              'planSetup': {
                'exams': ['SQLD'],
              },
          });
        }
        if (path == '$plannerPath/catalog') {
          // 첫 번째 요청만 실패한다.
          if (++catalogCalls == 1) return envelope({'ko': '서버 오류'}, 500);
          return envelope({
            'goals': [
              for (final name in ['SQLD', '정보처리기사 필기 (2027~)', 'ADsP'])
                {
                  'key': name,
                  'certificationName': name,
                  'subjects': [
                    {'name': '$name 과목', 'baseHours': 10.0},
                  ],
                },
              {
                'key': 'ca1',
                'certificationName': '컴퓨터활용능력 1급 필기',
                'subjects': [],
              },
            ],
            'notices': [],
          });
        }
        throw StateError(path);
      }),
      emulatorOrigin,
      token: 'fixture',
    );
    await t.pumpWidget(
      MaterialApp(
        theme: paceTheme(),
        home: Scaffold(body: ChatScreen(api)),
      ),
    );
    Future<void> ask(String message) async {
      await t.enterText(find.byType(TextField).last, message);
      await t.pump();
      await t.tap(find.byTooltip('질문 보내기'));
      await t.pumpAndSettle();
    }

    // 목록 요청 실패: 안내와 다시 열기 버튼이 보인다.
    await ask('SQLD 계획 세워줘');
    expect(find.text('자동 학습계획'), findsNothing);
    expect(find.text('계획 입력 다시 열기'), findsOneWidget);
    await t.tap(find.text('계획 입력 다시 열기'));
    await t.pumpAndSettle();
    expect(catalogCalls, 2);
    expect(find.text('자동 학습계획'), findsOneWidget);
    expect(find.text('계획 입력 다시 열기'), findsNothing);

    // 질문 자체의 문제(자격증 4개): 서버의 안내만 보이고 카드도 다시 열기도 없다.
    await ask('정처기, SQLD, ADsP, 컴활 계획 세워줘');
    expect(find.textContaining('한 번에 3개까지'), findsOneWidget);
    expect(find.text('자동 학습계획'), findsOneWidget);
    expect(find.text('계획 입력 다시 열기'), findsNothing);

    // 카드에 넣을 값을 보내지 않는 예전 서버: 다시 열어도 같으므로 안내만 한다.
    await ask('예전 서버에 SQLD 계획');
    expect(find.textContaining('서버를 최신 버전으로'), findsOneWidget);
    expect(find.text('자동 학습계획'), findsOneWidget);
    expect(find.text('계획 입력 다시 열기'), findsNothing);
    expect(catalogCalls, 2);
    expect(t.takeException(), isNull);
  });

  testWidgets('계획 카드를 연 뒤 요일만 다시 말해도 카드의 공부 요일이 바뀐다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 3200);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = PassApi(
      MockClient((r) async {
        final path = r.url.path;
        if (path == '/api/chat') {
          final body = object(jsonDecode(r.body));
          final message = body['message'] as String;
          final plan = message.contains('계획');
          // 상담 도우미가 꺼져 있어도(llmUsed=false) 카드가 열려 있으면 서버가 요일 이야기를 읽어 보낸다.
          final change = !body.containsKey('plan')
              ? null
              : message.contains('수요일')
              ? {
                  'weekdays': [1, 2, 4, 5, 6, 7],
                }
              : message.contains('평일')
              ? {
                  'weekdayMinutes': {
                    for (final day in [1, 2, 3, 4, 5]) '$day': 60,
                    '6': 180,
                  },
                }
              : null;
          return envelope({
            'answer': '답변',
            'conId': 7,
            'llmUsed': false,
            'sources': [],
            'notice': plan ? 'AUTO_PLAN_SETUP' : null,
            if (plan)
              'planSetup': {
                'exams': ['SQLD'],
                'weekdays': [1, 3, 5],
              },
            'planChange': change,
          });
        }
        if (path == '$plannerPath/catalog') {
          return envelope({
            'goals': [
              {'key': 'SQLD', 'certificationName': 'SQLD', 'subjects': []},
            ],
            'notices': [],
          });
        }
        throw StateError(path);
      }),
      emulatorOrigin,
      token: 'fixture',
    );
    await t.pumpWidget(
      MaterialApp(
        theme: paceTheme(),
        home: Scaffold(body: ChatScreen(api)),
      ),
    );
    Future<void> ask(String message) async {
      await t.enterText(find.byType(TextField).last, message);
      await t.pump();
      await t.tap(find.byTooltip('질문 보내기'));
      await t.pumpAndSettle();
    }

    // 카드가 없을 때는 요일을 말해도 아무 안내도 하지 않는다.
    await ask('주말은 안 돼');
    expect(find.textContaining('계획 카드에 반영했어요'), findsNothing);

    // 질문에서 읽은 요일은 다시 묻지 않고 접힌 줄로 보여 준다. 시간부터 묻는다.
    await ask('SQLD 계획 세워줘. 월수금만 가능해');
    expect(find.text('공부할 요일 · 질문에서 읽음'), findsOneWidget);
    expect(find.text('월·수·금'), findsOneWidget);
    expect(find.text('하루에 얼마나 공부할 수 있나요?'), findsOneWidget);
    expect(find.text('어느 요일에 공부할 수 있나요?'), findsNothing);

    await ask('아 그리고 수요일은 안 돼');
    expect(find.text('월·화·목·금·토·일'), findsOneWidget);
    expect(find.textContaining('계획 카드에 반영했어요'), findsOneWidget);
    // 카드는 하나뿐이고, 조정한 답변 아래로 옮겨 보여 준다.
    expect(find.text('자동 학습계획'), findsOneWidget);

    // 접힌 줄을 누르면 그 질문이 다시 열리고, 고른 요일이 그대로 있다.
    await t.tap(find.text('월·화·목·금·토·일'));
    await t.pumpAndSettle();
    expect(find.text('어느 요일에 공부할 수 있나요?'), findsOneWidget);
    expect(
      [
        for (final chip in t.widgetList<FilterChip>(find.byType(FilterChip)))
          if (chip.selected) (chip.label as Text).data!,
      ],
      ['월', '화', '목', '금', '토', '일'],
    );

    // 요일마다 다른 시간을 말하면 요일별 시간으로 바뀌고, 요일 질문은 시간 질문에 합쳐진다.
    // 시간은 말로 정했으므로 다시 묻지 않고 기간을 묻는다.
    await ask('평일엔 1시간, 토요일은 3시간 가능해');
    expect(find.text('어느 요일에 공부할 수 있나요?'), findsNothing);
    expect(find.text('하루에 얼마나 공부할 수 있나요?'), findsNothing);
    expect(find.text('언제부터 언제까지 공부할까요?'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('상담 안에서 계획을 계산하고 학습계획에 저장한다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 3200);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final today = dayInSeoul();
    final calls = <String, Json>{};
    final savedQueries = <String>[];
    var savedCount = 0;
    final api = PassApi(
      MockClient((r) async {
        final path = r.url.path;
        if (r.method == 'POST') calls[path] = object(jsonDecode(r.body));
        if (path == '/api/chat') {
          return envelope({
            'answer': '학습계획을 계산할게요.',
            'conId': 7,
            'llmUsed': false,
            'sources': [],
            'notice': 'AUTO_PLAN_SETUP',
            'planSetup': {
              'exams': ['SQLD'],
            },
          });
        }
        if (path == '$plannerPath/catalog') {
          return envelope({
            'goals': [
              {
                'key': 'db-2-WRITTEN',
                'certificationName': 'SQLD',
                'suggestedExamDate': isoDay(plusDays(today, 40)),
                'subjects': [
                  {'name': '데이터 모델링의 이해', 'baseHours': 10.0},
                  {'name': 'SQL 기본 및 활용', 'baseHours': 20.0},
                ],
              },
            ],
            'notices': [],
          });
        }
        if (path == '$plannerPath/preview-chat') {
          return envelope({
            'answer': '다중 자격증 자동 학습계획 요약',
            'plan': {
              'calculatedOn': isoDay(today),
              'dailyMinutes': 120,
              'totalRemainingMinutes': 1800,
              'totalShortfallMinutes': 0,
              'minimumDailyMinutes': 60,
              'additionalDailyMinutes': 0,
              'feasible': true,
              'notices': [],
              'goals': [
                {
                  'key': 'db-2-WRITTEN',
                  'certificationName': 'SQLD',
                  'startDate': isoDay(today),
                  'examDate': isoDay(plusDays(today, 40)),
                  'remainingMinutes': 1800,
                  'subjects': [
                    {
                      'name': '데이터 모델링의 이해',
                      'baseHours': 10.0,
                      'weight': 1.0,
                      'remainingMinutes': 600,
                    },
                  ],
                },
              ],
              'days': [
                {
                  'date': isoDay(today),
                  'availableMinutes': 120,
                  'allocatedMinutes': 90,
                  'allocations': [
                    {
                      'certificationName': 'SQLD',
                      'subjectName': '데이터 모델링의 이해',
                      'minutes': 90,
                    },
                  ],
                },
              ],
            },
          });
        }
        if (path == '$plannerPath/save') {
          savedQueries.add(r.url.query);
          return envelope({'planId': 1, 'days': 1, 'totalMinutes': 90});
        }
        throw StateError(path);
      }),
      emulatorOrigin,
      token: 'fixture',
    );
    await t.pumpWidget(
      MaterialApp(
        theme: paceTheme(),
        home: Scaffold(body: ChatScreen(api, onPlanSaved: () => savedCount++)),
      ),
    );
    await t.enterText(find.byType(TextField), 'SQLD 계획 세워줘');
    await t.pump();
    await t.tap(find.byTooltip('질문 보내기'));
    await t.pumpAndSettle();

    expect(find.text('학습계획을 계산할게요.'), findsOneWidget);
    expect(find.text('AUTO_PLAN_SETUP'), findsNothing);
    expect(find.text('자동 학습계획'), findsOneWidget);
    // 한 번에 하나씩 묻는다: 처음에는 시간 질문만 보인다.
    expect(find.text('질문 1 / 4'), findsOneWidget);
    expect(find.text('하루에 얼마나 공부할 수 있나요?'), findsOneWidget);
    expect(find.text('하루 공부 가능시간을 먼저 선택해 주세요'), findsOneWidget);
    expect(find.text('어느 요일에 공부할 수 있나요?'), findsNothing);
    expect(find.textContaining('과목별로 얼마나 알고 있나요?'), findsNothing);
    expect(find.text('학습계획 자동 생성'), findsNothing);
    expect(calls.containsKey('$plannerPath/preview-chat'), isFalse);

    // 시간을 누르면 답이 한 줄로 접히고 요일 질문이 열린다.
    await t.tap(find.text('2시간'));
    await t.pumpAndSettle();
    expect(find.text('하루 2시간'), findsOneWidget);
    expect(find.text('질문 2 / 4'), findsOneWidget);
    expect(find.text('어느 요일에 공부할 수 있나요?'), findsOneWidget);
    await t.tap(find.widgetWithText(ChoiceChip, '매일'));
    await t.pumpAndSettle();

    // 기간은 채워진 날짜를 확인하고 [다음].
    expect(find.text('언제부터 언제까지 공부할까요?'), findsOneWidget);
    await t.tap(find.text('다음'));
    await t.pumpAndSettle();

    // 이해도는 마지막 과목을 고르는 순간 넘어가고, 그때 계산 버튼이 나온다.
    expect(find.text('SQLD, 과목별로 얼마나 알고 있나요?'), findsOneWidget);
    expect(find.text('과목별 이해도를 선택해 주세요'), findsOneWidget);
    await t.tap(find.text('보통').at(0));
    await t.pumpAndSettle();
    expect(find.text('학습계획 자동 생성'), findsNothing);
    await t.tap(find.text('익숙함').at(1));
    await t.pumpAndSettle();
    expect(find.text('질문 4개 완료'), findsOneWidget);
    expect(find.text('데이터 모델링의 이해 보통 · SQL 기본 및 활용 익숙함'), findsOneWidget);
    await t.tap(find.text('학습계획 자동 생성'));
    await t.pumpAndSettle();

    final sent = calls['$plannerPath/preview-chat']!;
    expect(sent['conId'], 7);
    final plan = object(sent['plan']);
    expect(plan['dailyMinutes'], 120);
    expect(plan['studyWeekdays'], [1, 2, 3, 4, 5, 6, 7]);
    final goal = rows(plan['goals']).single;
    expect(goal['key'], 'db-2-WRITTEN');
    expect(goal['startDate'], isoDay(today));
    expect(goal['examDate'], isoDay(plusDays(today, 40)));
    expect(rows(goal['subjects']).map((s) => s['familiarity']), [2, 3]);

    expect(find.text('다중 자격증 자동 학습계획 요약'), findsOneWidget);
    expect(find.text('날짜별 계획 (1일)'), findsOneWidget);
    expect(find.text('- SQLD / 데이터 모델링의 이해: 90분'), findsOneWidget);
    expect(find.text('변경된 입력으로 다시 계산'), findsOneWidget);
    expect(calls.containsKey('$plannerPath/save'), isFalse);

    final timer = StudyTimer(MemoryDraftStorage(), emulatorOrigin, 'fixture');
    addTearDown(timer.dispose);
    await timer.restore();
    api.planTimer = timer;
    expect(await timer.start(), isTrue);
    await t.tap(find.text('이 계획을 학습계획에 넣기'));
    await t.pumpAndSettle();
    final apply = find.widgetWithText(FilledButton, '바로 사용');
    expect(t.widget<FilledButton>(apply).onPressed, isNull);
    expect(find.textContaining('타이머 기록 정리 전'), findsOneWidget);
    expect(find.text('목록에만 추가'), findsOneWidget);
    expect(savedQueries, isEmpty);

    expect(await timer.reset(), isTrue);
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(apply).onPressed, isNotNull);
    expect(find.textContaining('타이머 기록 정리 전'), findsNothing);
    expect(find.textContaining('교체'), findsNothing);
    await t.tap(find.text('바로 사용'));
    await t.pumpAndSettle();
    expect(calls['$plannerPath/save'], plan);
    expect(savedQueries.single, isEmpty);
    expect(savedCount, 1);
    expect(find.text('학습계획에 넣기 완료'), findsOneWidget);
    expect(find.textContaining('1일치'), findsOneWidget);
    expect(find.textContaining('계획 목록에 보관'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
