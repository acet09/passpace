// [12-06 용성] 관리자 홈 3탭 (수집 / 정제 / 결과): 수집과 LLM 정제 버튼 분리, 정제 확인 창, 옛 서버 안내
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admin_native_test.dart' show openAdmin, tapVisible;
import 'support/admin_fixture.dart';

const _collectLabels = ['새 후기 찾기 (velog·티스토리)', '네이버 검색 수집'];

Map<String, dynamic> _status(String state, String? scope, int current, List<String> stepStates) => {
  'state': state,
  'scope': scope,
  'current': current,
  'total': stepStates.length,
  'message': state == 'CANCELLED' ? '후기 업데이트를 중단했습니다.' : '',
  'steps': [
    for (final (i, s) in stepStates.indexed)
      {'key': 'k$i', 'label': _collectLabels[i], 'state': s, 'message': ''},
  ],
};

/// 글자를 담은 버튼 (FilledButton.icon 같은 하위 형태도 찾는다)
ButtonStyleButton _button(WidgetTester t, String label) => t.widget<ButtonStyleButton>(
  find.ancestor(of: find.text(label), matching: find.bySubtype<ButtonStyleButton>()).first,
);

List<Map<String, String>> _starts(AdminFixture f) => [
  for (final r in f.requests)
    if (r.url.path == '/admin/collect/jobs/update/start') r.bodyFields,
];

void main() {
  testWidgets('홈은 수집·정제·결과 탭과 관리 메뉴를 보여 준다', (t) async {
    await openAdmin(t);
    for (final tab in ['수집', '정제', '결과']) {
      expect(find.text(tab), findsOneWidget);
    }
    for (final text in ['새 후기 찾기', '일정·정보 가져오기', '수집 범위', '후기 수집']) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text('후기 업데이트'), findsNothing);
    expect(find.text('DB 연결 정상'), findsOneWidget);
    await t.tap(find.byTooltip('관리 메뉴'));
    await t.pumpAndSettle();
    expect(find.text('DB 상세'), findsOneWidget);
    expect(find.text('출처별·자격증별 건수'), findsOneWidget);
    expect(find.text('복구 리포트·후기 초기화'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('새 후기 찾기는 scope=collect 로 보내고 단계와 중단을 보여 준다', (t) async {
    var phase = 'idle';
    final f = AdminFixture(
      override: (r) async {
        switch (r.url.path) {
          case '/admin/collect/jobs/update':
            return adminResponse(phase == 'idle'
                ? sampleUpdate
                : phase == 'running'
                ? _status('RUNNING', 'collect', 2, ['DONE', 'RUNNING'])
                : _status('CANCELLED', 'collect', 2, ['DONE', 'CANCELLED']));
          case '/admin/collect/jobs/update/start':
            phase = 'running';
            return adminResponse(_status('RUNNING', 'collect', 1, ['RUNNING', 'WAIT']));
          case '/admin/collect/jobs/update/cancel':
            phase = 'cancelled';
            return adminResponse(_status('CANCELLED', 'collect', 2, ['DONE', 'CANCELLED']));
        }
        return null;
      },
    );
    await openAdmin(t, fixture: f);
    await tapVisible(t, find.text('새 후기 찾기'));
    expect(_starts(f), [
      {'scope': 'collect'},
    ]);
    expect(find.text('업데이트 중 1/2'), findsOneWidget);

    // 3초마다 진행을 다시 읽는다
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.text('업데이트 중 2/2'), findsOneWidget);
    expect(find.textContaining('1. 새 후기 찾기 (velog·티스토리) · 완료'), findsOneWidget);
    expect(find.textContaining('2. 네이버 검색 수집 · 진행 중'), findsOneWidget);

    await tapVisible(t, find.text('중단'));
    expect(f.requests.any((r) => r.url.path == '/admin/collect/jobs/update/cancel'), isTrue);
    expect(find.text('후기 업데이트를 중단했습니다.'), findsOneWidget);
    expect(find.text('새 후기 찾기'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('정제는 LLM 확인 창을 띄우고 LLM 빼고 실행을 보낸다', (t) async {
    final f = AdminFixture(
      override: (r) async => r.url.path == '/admin/collect/jobs/update/start'
          ? adminResponse({...sampleUpdate, 'scope': 'refine', 'state': 'DONE'})
          : null,
    );
    await openAdmin(t, fixture: f);
    await tapVisible(t, find.text('정제'));
    await tapVisible(t, find.text('후기 정리 실행'));
    expect(find.textContaining('최대 300건 (남은 대상 40건)'), findsOneWidget);
    await t.tap(find.text('취소'));
    await t.pumpAndSettle();
    expect(_starts(f), isEmpty);

    await tapVisible(t, find.text('후기 정리 실행'));
    await t.tap(find.text('LLM 빼고 실행'));
    await t.pumpAndSettle();
    expect(_starts(f), [
      {'scope': 'refine', 'llm': 'false'},
    ]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('정제 확인 창에서 LLM 포함 실행을 고르면 llm=true 로 보낸다', (t) async {
    final f = AdminFixture(
      override: (r) async => r.url.path == '/admin/collect/jobs/update/start'
          ? adminResponse({...sampleUpdate, 'scope': 'refine', 'state': 'DONE'})
          : null,
    );
    await openAdmin(t, fixture: f);
    await tapVisible(t, find.text('정제'));
    await tapVisible(t, find.text('후기 정리 실행'));
    await t.tap(find.text('LLM 포함 실행'));
    await t.pumpAndSettle();
    expect(_starts(f), [
      {'scope': 'refine', 'llm': 'true'},
    ]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('정제 탭과 확인 창에 추정 비용을 보여 준다', (t) async {
    final f = AdminFixture(
      override: (r) async => r.url.path == '/admin/collect/overview/llm'
          ? adminResponse({...sampleLlm, 'costUsd': 21.04, 'recentCostPerReviewUsd': 0.00085})
          : null,
    );
    await openAdmin(t, fixture: f);
    await tapVisible(t, find.text('정제'));
    expect(find.textContaining('누적 비용 약 \$21.04'), findsOneWidget);
    await tapVisible(t, find.text('후기 정리 실행'));
    // 남은 40건 × 건당 0.00085 달러
    expect(find.textContaining('예상 비용 최대 약 \$0.03'), findsOneWidget);
    await t.tap(find.text('취소'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('비용을 안 보내는 서버면 비용 줄을 숨긴다', (t) async {
    await openAdmin(t);
    await tapVisible(t, find.text('정제'));
    expect(find.textContaining('누적 비용'), findsNothing);
    await tapVisible(t, find.text('후기 정리 실행'));
    expect(find.textContaining('예상 비용'), findsNothing);
    await t.tap(find.text('취소'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('LLM 이 꺼진 서버는 확인 창 없이 실행한다', (t) async {
    final f = AdminFixture(
      override: (r) async => switch (r.url.path) {
        '/admin/collect/overview/llm' => adminResponse({...sampleLlm, 'enabled': false}),
        '/admin/collect/jobs/update/start' =>
          adminResponse({...sampleUpdate, 'scope': 'refine', 'state': 'DONE'}),
        _ => null,
      },
    );
    await openAdmin(t, fixture: f);
    await tapVisible(t, find.text('정제'));
    expect(find.text('LLM 꺼짐 — 규칙 판정만'), findsOneWidget);
    await tapVisible(t, find.text('후기 정리 실행'));
    expect(find.byType(AlertDialog), findsNothing);
    expect(_starts(f), [
      {'scope': 'refine', 'llm': 'false'},
    ]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('수집이 도는 동안 정제 버튼은 꺼진다', (t) async {
    final f = AdminFixture(
      override: (r) async => r.url.path == '/admin/collect/jobs/update'
          ? adminResponse(_status('RUNNING', 'collect', 1, ['RUNNING', 'WAIT']))
          : null,
    );
    await openAdmin(t, fixture: f);
    expect(find.text('업데이트 중 1/2'), findsOneWidget);
    await tapVisible(t, find.text('정제'));
    expect(_button(t, '후기 정리 실행').onPressed, isNull);
    expect(find.text('중단'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('홈 묶음을 못 읽어도 탭·실행 버튼·관리 메뉴는 쓸 수 있다', (t) async {
    final f = AdminFixture(
      override: (r) async => r.url.path == '/admin/collect/overview/home'
          ? adminResponse({'detail': 'SAMPLE 오류'}, 503)
          : null,
    );
    await openAdmin(t, fixture: f);
    expect(find.text('다시 불러오기'), findsOneWidget);
    expect(_button(t, '새 후기 찾기').onPressed, isNotNull);
    await tapVisible(t, find.text('결과'));
    expect(find.text('수집 데이터'), findsOneWidget);
    await t.tap(find.byTooltip('관리 메뉴'));
    await t.pumpAndSettle();
    expect(find.text('복구 리포트·후기 초기화'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('예전 방식(전체) 실행도 새 화면에서 진행을 보고 중단할 수 있다', (t) async {
    final f = AdminFixture(
      override: (r) async => switch (r.url.path) {
        '/admin/collect/jobs/update' =>
          adminResponse(_status('RUNNING', 'all', 1, ['RUNNING', 'WAIT'])),
        '/admin/collect/jobs/update/cancel' =>
          adminResponse(_status('CANCELLED', 'all', 1, ['CANCELLED', 'CANCELLED'])),
        _ => null,
      },
    );
    await openAdmin(t, fixture: f);
    expect(find.text('업데이트 중 1/2'), findsOneWidget);
    await tapVisible(t, find.text('중단'));
    expect(f.requests.any((r) => r.url.path == '/admin/collect/jobs/update/cancel'), isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('옛 서버면 실행 버튼을 끄고 업데이트 필요를 알린다', (t) async {
    final old = Map<String, dynamic>.of(sampleUpdate)..remove('scope');
    final f = AdminFixture(
      override: (r) async =>
          r.url.path == '/admin/collect/jobs/update' ? adminResponse(old) : null,
    );
    await openAdmin(t, fixture: f);
    expect(_button(t, '새 후기 찾기').onPressed, isNull);
    expect(find.textContaining('서버 업데이트 필요'), findsWidgets);
    await tapVisible(t, find.text('정제'));
    expect(_button(t, '후기 정리 실행').onPressed, isNull);
    await t.pumpWidget(const SizedBox());
  });
}
