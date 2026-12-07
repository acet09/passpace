import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/ui/cert_info.dart';
import 'package:passpace_mobile/ui/design.dart';
import 'package:passpace_mobile/ui/pace_colors.dart';

import 'planner_features_test.dart' show success;

void main() {
  testWidgets('라이트 모드의 자격증 필터와 긴 시험 방식을 읽을 수 있다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 960);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    const examinationMethod = '객관식 4지 택일형 · 총 다섯 과목';
    const certificate = {
      'certificationId': 1,
      'name': '정보처리기사',
      'category': 'IT',
    };
    final client = MockClient((request) async {
      return switch (request.url.path) {
        '/api/certifications' => success({
          'certifications': [certificate],
        }),
        '/api/certifications/1' => success({
          'basic': certificate,
          'exams': [
            {'examType': 'WRITTEN', 'method': examinationMethod},
          ],
        }),
        _ => throw StateError(request.url.path),
      };
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: paceTheme(),
        home: CertListScreen(PassApi(client, emulatorOrigin)),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text('IT')).style?.color,
      PaceColors.light.text,
    );
    await tester.tap(find.text('IT'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text('IT')).style?.color,
      PaceColors.light.onBrand,
    );

    await tester.tap(find.text('정보처리기사'));
    await tester.pumpAndSettle();
    final method = tester.widget<Text>(find.text(examinationMethod));
    expect(method.maxLines, isNull);
    expect(method.overflow, isNot(TextOverflow.ellipsis));
    expect(tester.takeException(), isNull);
  });
}
