import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/chat_plan.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/ui/chat.dart';
import 'package:passpace_mobile/ui/design.dart';

http.Response envelope(Object? data) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'SUCCESS', 'code': 200, 'data': data})),
  200,
);

Json catalogFor(DateTime end) => {
  'goals': [
    {
      'key': 'db-2-WRITTEN',
      'certificationName': 'SQLD',
      'suggestedExamDate': isoDay(end),
      'subjects': [],
    },
  ],
  'notices': [],
};

void main() {
  test('서버가 보낸 변경에서 모양이 맞는 값만 읽는다', () {
    expect(PlanChange.from(null), isNull);
    expect(PlanChange.from('주말 빼기'), isNull);
    // 반영할 것이 없으면 변경이 없는 것으로 본다.
    expect(
      PlanChange.from({
        'dailyMinutes': null,
        'weekdays': null,
        'weekdayMinutes': null,
        'periods': null,
      }),
      isNull,
    );
    expect(
      PlanChange.from({
        'weekdays': [1, 9],
      }),
      isNull,
    );
    expect(PlanChange.from({'weekdays': []}), isNull);

    final change = PlanChange.from({
      'dailyMinutes': 180,
      'weekdays': [1, 2, 3, 4, 5],
      'weekdayMinutes': {'1': 60, '6': 180, '8': 60, '화': 60},
      'periods': [
        {'key': 'db-2-WRITTEN', 'startDate': null, 'endDate': '2027-04-07'},
        {'startDate': '2027-01-01'},
      ],
    })!;
    expect(change.dailyMinutes, 180);
    expect(change.weekdays, {1, 2, 3, 4, 5});
    expect(change.weekdayMinutes, {1: 60, 6: 180});
    expect(change.periods.single.key, 'db-2-WRITTEN');
    expect(change.periods.single.start, isNull);
    expect(change.periods.single.end, DateTime(2027, 4, 7));
  });

  test('과목 이해도를 카드 상태에 싣고, 받은 이해도 변경을 그 과목에만 반영한다', () {
    final inputs = ChatPlanInputs();
    addTearDown(inputs.dispose);
    final setup = ChatPlanSetup.from(
      'SQLD 계획 세워줘. 하루 2시간',
      Catalog.from({
        'goals': [
          {
            'key': 'db-2-WRITTEN',
            'certificationName': 'SQLD',
            'suggestedExamDate': '2027-03-07',
            'subjects': [
              {'name': '데이터 모델링의 이해', 'baseHours': 7.6},
              {'name': 'SQL 기본 및 활용', 'baseHours': 11.4},
            ],
          },
        ],
        'notices': [],
      }),
      inputs,
      DateTime(2026, 12, 1),
    );
    final exam = setup.exams.single;
    expect(rows(rows(setup.cardState(inputs)['exams']).single['subjects']), [
      {'name': '데이터 모델링의 이해', 'level': null},
      {'name': 'SQL 기본 및 활용', 'level': null},
    ]);

    final change = PlanChange.from({
      'levels': [
        {'key': 'db-2-WRITTEN', 'subject': '데이터 모델링의 이해', 'level': 1},
        {'key': 'db-2-WRITTEN', 'subject': '없는 과목', 'level': 2},
        {'key': 'db-2-WRITTEN', 'subject': 'SQL 기본 및 활용', 'level': 7},
        {'key': '다른 시험', 'subject': 'SQL 기본 및 활용', 'level': 3},
      ],
    })!;
    // 범위 밖 값은 읽을 때 버린다.
    expect(change.levels, hasLength(3));
    expect(setup.apply(change, inputs), isTrue);
    expect(inputs.goals['db-2-WRITTEN']!.familiarity, {'데이터 모델링의 이해': 1});
    // 아직 안 고른 과목이 남아 있으면 이해도 질문은 끝나지 않는다.
    expect(setup.confirmed, isNot(contains(ChatPlanSetup.stepLevel(exam))));

    expect(
      setup.apply(
        const PlanChange(
          levels: [(key: 'db-2-WRITTEN', subject: 'SQL 기본 및 활용', level: 3)],
        ),
        inputs,
      ),
      isTrue,
    );
    expect(setup.confirmed, contains(ChatPlanSetup.stepLevel(exam)));
    expect(
      rows(rows(setup.cardState(inputs)['exams']).single['subjects']).last,
      {'name': 'SQL 기본 및 활용', 'level': 3},
    );
    // 이 카드에 없는 과목만 온 변경은 반영한 것이 없다.
    expect(
      setup.apply(
        const PlanChange(
          levels: [(key: 'db-2-WRITTEN', subject: '없는 과목', level: 1)],
        ),
        inputs,
      ),
      isFalse,
    );
  });

  test('새 3종을 질문에서 찾고, 서버가 읽어 준 시험 이름으로도 카드를 연다', () {
    expect(certsInMessage('빅분기 필기 계획 짜줘').single.id, 'BIGDATA');
    expect(certsInMessage('산업안전기사 실기 준비').single, (
      id: 'SAFETY',
      written: false,
      practical: true,
    ));
    // 2급은 2급, 급수를 말하지 않으면 1급
    expect(certsInMessage('컴활 2급 계획').single.id, 'CA2');
    expect(certsInMessage('컴활 계획').single.id, 'CA1');

    Json goal(String key, String name) => {
      'key': key,
      'certificationName': name,
      'suggestedExamDate': '2027-03-07',
      'subjects': [],
    };
    final catalog = Catalog.from({
      'goals': [
        goal('db-2-WRITTEN', 'SQLD'),
        goal('db-7-WRITTEN', '빅데이터분석기사 필기'),
        goal('db-7-PRACTICAL', '빅데이터분석기사 실기'),
        goal('db-5-WRITTEN', '산업안전기사 필기'),
        goal('db-6-WRITTEN', '컴퓨터활용능력 2급 필기'),
      ],
      'notices': [],
    });
    final today = DateTime(2026, 12, 2);
    ChatPlanSetup open(String message, [List<String>? goals]) {
      final inputs = ChatPlanInputs();
      addTearDown(inputs.dispose);
      return ChatPlanSetup.from(message, catalog, inputs, today, goals: goals);
    }

    expect(open('빅분기 필기랑 컴활 2급 계획').exams.map((e) => e.name), [
      '빅데이터분석기사 필기',
      '컴퓨터활용능력 2급 필기',
    ]);
    // 단어 목록에 없는 말: 앱은 못 찾지만 서버가 읽어 준 이름으로 연다.
    expect(() => open('에스큐엘디 계획 짜줘'), throwsA(isA<ApiError>()));
    expect(open('에스큐엘디 계획 짜줘', ['SQLD']).exams.single.name, 'SQLD');
    expect(
      open('빅데이터 기사 필기 실기 둘 다', ['빅데이터분석기사 필기', '빅데이터분석기사 실기']).exams,
      hasLength(2),
    );
    // 서버 목록이 비었거나 카탈로그에 없는 이름이면 질문 글에서 찾는다.
    expect(open('SQLD 계획', []).exams.single.name, 'SQLD');
    expect(open('SQLD 계획', ['없는 시험']).exams.single.name, 'SQLD');
    // 자격증은 3개까지 (필기·실기는 1개로 센다).
    expect(
      () => open('전부', ['SQLD', '빅데이터분석기사 필기', '산업안전기사 필기', '컴퓨터활용능력 2급 필기']),
      throwsA(isA<ApiError>()),
    );
    expect(
      Reply.from({
        'conId': 1,
        'answer': '답',
        'planGoals': ['SQLD', 3],
      }).planGoals,
      ['SQLD'],
    );
    expect(Reply.from({'conId': 1, 'answer': '답'}).planGoals, isNull);
  });

  test('서버가 읽어 준 자격증별 시간으로 카드를 열고, 말로 바꾼 자격증별 시간을 반영한다', () {
    Json goal(String key, String name) => {
      'key': key,
      'certificationName': name,
      'suggestedExamDate': '2027-03-07',
      'subjects': [],
    };
    final catalog = Catalog.from({
      'goals': [
        goal('db-2-WRITTEN', 'SQLD'),
        goal('db-5-WRITTEN', '산업안전기사 필기'),
      ],
      'notices': [],
    });
    final today = DateTime(2026, 12, 2);
    final inputs = ChatPlanInputs();
    addTearDown(inputs.dispose);
    // 이름을 틀리게 써서 앱은 시간을 한쪽만 읽지만, 서버가 읽어 준 값으로 둘 다 넣는다.
    final setup = ChatPlanSetup.from(
      '에스큐엘디 1시간, 산안기 2시간 계획',
      catalog,
      inputs,
      today,
      goals: ['SQLD', '산업안전기사 필기'],
      goalMinutes: {'SQLD': 60, '산업안전기사 필기': 120},
    );
    expect(inputs.split, isTrue);
    expect(inputs.examMinutes, {'db-2-WRITTEN': 60, 'db-5-WRITTEN': 120});
    expect(setup.dailyTotal(inputs), 180);
    expect(setup.confirmed, contains(ChatPlanSetup.stepTime));
    // 카드 상태에 시험별 시간이 실린다.
    expect(
      rows(setup.cardState(inputs)['exams']).map((e) => e['dailyMinutes']),
      [60, 120],
    );
    expect(setup.buildRequest(inputs)['dailyMinutes'], 180);

    // "SQLD는 90분으로": 서버는 카드의 모든 시험 값을 채워 보낸다.
    final change = PlanChange.from({
      'examMinutes': {'db-2-WRITTEN': 90, 'db-5-WRITTEN': 120},
    })!;
    expect(setup.apply(change, inputs), isTrue);
    expect(inputs.examMinutes['db-2-WRITTEN'], 90);
    // 한 시험만 있거나 합이 960분을 넘으면 반영하지 않는다.
    expect(
      setup.apply(const PlanChange(examMinutes: {'db-2-WRITTEN': 30}), inputs),
      isFalse,
    );
    expect(
      setup.apply(
        const PlanChange(
          examMinutes: {'db-2-WRITTEN': 600, 'db-5-WRITTEN': 600},
        ),
        inputs,
      ),
      isFalse,
    );
    expect(inputs.examMinutes, {'db-2-WRITTEN': 90, 'db-5-WRITTEN': 120});

    // 나누지 않던 카드도 말로 나눌 수 있다.
    final plain = ChatPlanInputs();
    addTearDown(plain.dispose);
    final shared = ChatPlanSetup.from(
      'SQLD랑 산업안전기사 필기 하루 2시간 계획',
      catalog,
      plain,
      today,
    );
    expect(plain.split, isFalse);
    expect(shared.apply(change, plain), isTrue);
    expect(plain.split, isTrue);
    expect(shared.dailyTotal(plain), 210);
    // 서버가 일부 시험의 시간만 줬으면 나누지 않는다.
    final partial = ChatPlanInputs();
    addTearDown(partial.dispose);
    ChatPlanSetup.from(
      '에스큐엘디랑 산안기 계획',
      catalog,
      partial,
      today,
      goals: ['SQLD', '산업안전기사 필기'],
      goalMinutes: {'SQLD': 60},
    );
    expect(partial.split, isFalse);
  });

  test('계획 카드의 상태를 보내고, 받은 변경을 카드 입력에 반영한다', () {
    final today = DateTime(2026, 12, 1);
    final inputs = ChatPlanInputs();
    addTearDown(inputs.dispose);
    final setup = ChatPlanSetup.from(
      'SQLD 계획 세워줘. 하루 2시간',
      Catalog.from(catalogFor(DateTime(2027, 3, 7))),
      inputs,
      today,
    );
    expect(setup.cardState(inputs), {
      'exams': [
        {
          'key': 'db-2-WRITTEN',
          'name': 'SQLD',
          'startDate': '2026-12-01',
          'endDate': '2027-03-07',
          'dailyMinutes': null,
          'subjects': [],
        },
      ],
      'dailyMinutes': 120,
      'weekdays': [1, 2, 3, 4, 5, 6, 7],
      'weekdayMinutes': null,
      'split': false,
      'calculated': false,
    });

    // "주말은 빼줘": 요일만 바뀌고, 요일 질문은 답한 것으로 본다.
    expect(
      setup.apply(const PlanChange(weekdays: {1, 2, 3, 4, 5}), inputs),
      isTrue,
    );
    expect(inputs.weekdays, {1, 2, 3, 4, 5});
    expect(inputs.minutes, 120);
    expect(setup.confirmed, contains(ChatPlanSetup.stepDays));

    // "하루 3시간으로 바꿔줘"
    expect(setup.apply(const PlanChange(dailyMinutes: 180), inputs), isTrue);
    expect(inputs.minutes, 180);
    expect(setup.apply(const PlanChange(dailyMinutes: 5000), inputs), isFalse);
    expect(inputs.minutes, 180);

    // "평일 1시간, 토요일 3시간": 요일별 시간으로 바뀌고 상태에도 그렇게 실린다.
    expect(
      setup.apply(
        const PlanChange(weekdayMinutes: {1: 60, 2: 60, 6: 180}),
        inputs,
      ),
      isTrue,
    );
    expect(inputs.byWeekday, isTrue);
    expect(inputs.weekdays, {1, 2, 6});
    final state = setup.cardState(inputs);
    expect(state['dailyMinutes'], isNull);
    expect(state['weekdays'], [1, 2, 6]);
    expect(state['weekdayMinutes'], {'1': 60, '2': 60, '6': 180});

    // 다시 하루 시간으로 말하면 요일별 시간을 끄고, 쓰던 요일은 그대로 둔다 (요일을 다시 묻지 않는다).
    expect(setup.apply(const PlanChange(dailyMinutes: 90), inputs), isTrue);
    expect(inputs.byWeekday, isFalse);
    expect(inputs.minutes, 90);
    expect(inputs.weekdays, {1, 2, 6});
    expect(setup.steps(inputs).where((s) => !setup.confirmed.contains(s)), [
      ChatPlanSetup.stepPeriod,
      'level:db-2-WRITTEN',
    ]);

    // "시험일 한 달 미뤄줘": 끝낼 날짜만 바뀐다. 모르는 시험·거꾸로 된 기간은 반영하지 않는다.
    expect(
      setup.apply(
        PlanChange(
          periods: [
            (key: 'db-2-WRITTEN', start: null, end: DateTime(2027, 4, 7)),
          ],
        ),
        inputs,
      ),
      isTrue,
    );
    expect(inputs.goals['db-2-WRITTEN']!.start, today);
    expect(inputs.goals['db-2-WRITTEN']!.end, DateTime(2027, 4, 7));
    expect(setup.confirmed, contains(ChatPlanSetup.stepPeriod));
    expect(
      setup.apply(
        PlanChange(
          periods: [
            (key: '없는-시험', start: null, end: DateTime(2027, 5, 1)),
            (key: 'db-2-WRITTEN', start: DateTime(2027, 6, 1), end: null),
          ],
        ),
        inputs,
      ),
      isFalse,
    );
    expect(inputs.goals['db-2-WRITTEN']!.end, DateTime(2027, 4, 7));
  });

  testWidgets('계산한 카드에 "주말은 빼줘"라고 하면 요일을 바꾸고 바로 다시 계산한다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 3200);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final today = dayInSeoul();
    final chats = <Json>[], previews = <Json>[];
    final api = PassApi(
      MockClient((r) async {
        final path = r.url.path;
        if (path == '/api/chat') {
          final body = object(jsonDecode(r.body));
          chats.add(body);
          final message = body['message'] as String;
          final question = message.contains('될까요');
          final adjust = message.contains('주말') && !question;
          return envelope({
            'answer': adjust
                ? '공부 요일을 월~금으로 바꿨어요.'
                : question
                ? '주말에 몰아서 해도 괜찮아요.'
                : '학습계획을 계산할게요.',
            'conId': 7,
            'llmUsed': !message.contains('계획'),
            'sources': [],
            'notice': message.contains('계획') ? 'AUTO_PLAN_SETUP' : null,
            'planChange': adjust
                ? {
                    'dailyMinutes': null,
                    'weekdays': [1, 2, 3, 4, 5],
                    'weekdayMinutes': null,
                    'periods': null,
                  }
                : null,
          });
        }
        if (path == '$plannerPath/catalog') {
          return envelope(catalogFor(plusDays(today, 40)));
        }
        if (path == '$plannerPath/preview-chat') {
          previews.add(object(object(jsonDecode(r.body))['plan']));
          return envelope({
            'answer': '계산 요약 ${previews.length}',
            'plan': {
              'calculatedOn': isoDay(today),
              'dailyMinutes': 120,
              'totalRemainingMinutes': 0,
              'totalShortfallMinutes': 0,
              'minimumDailyMinutes': 60,
              'additionalDailyMinutes': 0,
              'feasible': true,
              'notices': [],
              'goals': [],
              'days': [],
            },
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

    await ask('SQLD 계획 세워줘');
    // 카드가 없을 때는 상태를 보내지 않는다.
    expect(chats.single.containsKey('plan'), isFalse);
    await t.tap(find.text('2시간'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(ChoiceChip, '매일'));
    await t.pumpAndSettle();
    await t.tap(find.text('다음')); // 기간
    await t.pumpAndSettle();
    await t.tap(find.text('다음')); // 과목이 없는 시험의 이해도
    await t.pumpAndSettle();
    await t.tap(find.text('학습계획 자동 생성'));
    await t.pumpAndSettle();
    expect(previews.single['studyWeekdays'], [1, 2, 3, 4, 5, 6, 7]);
    expect(find.text('계산 요약 1'), findsOneWidget);

    await ask('주말은 빼줘');
    // 질문과 함께 카드의 지금 상태를 보냈다.
    final sent = object(chats.last['plan']);
    expect(sent['dailyMinutes'], 120);
    expect(sent['weekdays'], [1, 2, 3, 4, 5, 6, 7]);
    expect(sent['calculated'], isTrue);
    expect(rows(sent['exams']).single['key'], 'db-2-WRITTEN');
    // 서버가 보낸 변경을 반영해 누르지 않아도 다시 계산했다.
    expect(previews, hasLength(2));
    expect(previews.last['studyWeekdays'], [1, 2, 3, 4, 5]);
    expect(previews.last['dailyMinutes'], 120);
    expect(find.text('공부 요일을 월~금으로 바꿨어요.'), findsOneWidget);
    expect(find.text('계획 카드를 바뀐 값으로 다시 계산했어요.'), findsOneWidget);
    expect(find.text('계산 요약 2'), findsOneWidget);
    expect(find.text('월·화·수·목·금'), findsOneWidget);
    // 카드는 하나뿐이고, 조정한 답변 바로 아래로 옮겨 보여 준다.
    expect(find.text('자동 학습계획'), findsOneWidget);
    expect(find.text('이 계획 카드는 조정한 답변 아래로 옮겼어요.'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('자동 학습계획')).dy,
      greaterThan(t.getTopLeft(find.text('공부 요일을 월~금으로 바꿨어요.')).dy),
    );
    // 앱의 요일 정규식 안내는 겹쳐 나오지 않는다.
    expect(find.textContaining('공부 요일을 바꿨어요:'), findsNothing);

    // AI 가 읽고 바꿀 것이 없다고 답한 질문은 요일 낱말이 있어도 카드를 건드리지 않는다.
    await ask('주말만 될까요');
    expect(previews, hasLength(2));
    expect(find.text('월·화·수·목·금'), findsOneWidget);
    expect(find.textContaining('공부 요일을 바꿨어요:'), findsNothing);
    expect(object(chats.last['plan'])['weekdays'], [1, 2, 3, 4, 5]);
    expect(t.takeException(), isNull);
  });
}
