// [12-06 용성] 관리자 결과 탭: 저장된 참고 학습시간 · LLM 정제 결과(자격증별 공부 팁·난이도) · 과목별 공부 팁 화면
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'admin_native_test.dart' show openAdmin, tapVisible;
import 'support/admin_fixture.dart';

void main() {
  testWidgets('결과 탭은 참고 학습시간과 LLM 자격증 목록을 보여 준다', (t) async {
    final f = await openAdmin(t);
    expect(
      f.requests.where((r) => r.url.path == '/admin/collect/overview/reference'),
      isEmpty,
      reason: '결과 탭을 열기 전에는 읽지 않는다',
    );
    await tapVisible(t, find.text('결과'));
    expect(find.textContaining('80시간'), findsOneWidget);
    expect(find.textContaining('60시간'), findsNothing);
    await tapVisible(t, find.text('전공별 줄도 보기'));
    expect(find.textContaining('60시간'), findsOneWidget);
    expect(find.textContaining('팁 3 · 어려움 5 · 쉬움 1'), findsOneWidget);
    expect(f.requests.where((r) => r.method != 'GET'), isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('자격증을 누르면 과목별 공부 팁을 보여 준다', (t) async {
    final f = await openAdmin(t);
    await tapVisible(t, find.text('결과'));
    await tapVisible(t, find.byKey(const ValueKey('llm-cert-1')));
    expect(
      f.requests.any(
        (r) =>
            r.url.path == '/admin/collect/overview/llm' &&
            r.url.queryParameters['certId'] == '1',
      ),
      isTrue,
    );
    expect(find.text('SAMPLE 기출 위주'), findsNothing);
    await tapVisible(t, find.text('소프트웨어 설계'));
    expect(find.text('SAMPLE 기출 위주'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('잠정값 줄은 중앙값이 아니라 잠정값으로 보여 준다', (t) async {
    final f = AdminFixture(
      override: (r) async => r.url.path == '/admin/collect/overview/reference'
          ? adminResponse([
              {
                'certId': 1,
                'certName': '정보처리기사',
                'examType': 'PRACTICAL',
                'majorType': null,
                'meanHours': 60.25,
                'minHours': null,
                'maxHours': null,
                'sampleCount': 1,
                'status': 'PROVISIONAL',
                'updatedAt': '2026-12-06T18:49:00',
              },
            ])
          : null,
    );
    await openAdmin(t, fixture: f);
    await tapVisible(t, find.text('결과'));
    expect(find.textContaining('잠정값 60.3시간'), findsOneWidget);
    expect(find.textContaining('중앙값'), findsNothing);
    expect(find.textContaining('-~-'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('옛 서버면 결과 카드에 업데이트 필요를 보여 준다', (t) async {
    final f = AdminFixture(
      override: (r) async =>
          r.url.path == '/admin/collect/overview/llm' ||
              r.url.path == '/admin/collect/overview/reference'
          ? adminResponse({'detail': 'part 는 home, all, db 중 하나입니다.'}, 400)
          : null,
    );
    await openAdmin(t, fixture: f);
    await tapVisible(t, find.text('결과'));
    expect(find.byKey(const ValueKey('admin-reference-failure')), findsOneWidget);
    expect(find.byKey(const ValueKey('admin-llm-failure')), findsOneWidget);
    expect(find.textContaining('서버 업데이트 필요'), findsWidgets);
    // 자격증별 유효 합격 후기는 홈 묶음으로 그대로 보인다
    expect(find.textContaining('필기 21건'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
