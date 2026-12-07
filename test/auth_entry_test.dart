import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/session.dart';
import 'package:passpace_mobile/main.dart';
import 'package:passpace_mobile/ui/design.dart';

class _Store implements SessionStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
}

void main() {
  for (final dark in [false, true]) {
    testWidgets('서버 주소 프리셋이 각 테마에서 읽히고 선택된다 · 다크 $dark', (t) async {
      darkMode.value = dark;
      addTearDown(() => darkMode.value = false);
      final client = MockClient(
        (_) async => throw StateError('주소 선택은 서버 요청을 보내지 않아요.'),
      );
      addTearDown(client.close);
      final session = Session(_Store(), client);
      addTearDown(session.dispose);
      await session.restore();
      await t.pumpWidget(PassPaceApp(session));
      await t.pumpAndSettle();
      final connection = find.text('서버 연결 설정');
      await t.ensureVisible(connection);
      await t.pumpAndSettle();
      await t.tap(connection);
      await t.pumpAndSettle();

      for (final (label, origin) in [
        ('서버 연결', teamServerOrigin),
        ('에뮬레이터', emulatorOrigin),
        ('USB 연결', usbOrigin),
      ]) {
        final chip = find.widgetWithText(ActionChip, label);
        final text = find.descendant(of: chip, matching: find.byType(RichText));
        final foreground = t.widget<RichText>(text).text.style!.color!;
        final background = Theme.of(t.element(chip)).chipTheme.backgroundColor!;
        final textLuma = foreground.computeLuminance() + .05;
        final backgroundLuma = background.computeLuminance() + .05;
        final ratio = textLuma > backgroundLuma
            ? textLuma / backgroundLuma
            : backgroundLuma / textLuma;
        expect(ratio, greaterThanOrEqualTo(4.5), reason: label);

        await t.tap(chip);
        await t.pumpAndSettle();
        expect(
          t.widget<TextField>(find.byType(TextField)).controller?.text,
          origin,
        );
      }
    });
  }

  testWidgets('브랜드 슬로건, 외부 입력 라벨과 로그인 동작이 표시된다', (t) async {
    final client = MockClient(
      (r) async => throw StateError('로그인 전에는 요청하지 않습니다.'),
    );
    addTearDown(client.close);
    final session = Session(_Store(), client);
    addTearDown(session.dispose);
    await session.restore();
    await t.pumpWidget(PassPaceApp(session));
    await t.pumpAndSettle();
    expect(find.text('나만의 속도로, 목표까지.'), findsOneWidget);
    expect(find.text('아이디'), findsOneWidget);
    expect(find.text('비밀번호'), findsOneWidget);
    expect(find.text('서버 연결 설정'), findsOneWidget);
    for (final label in ['목표 설정', '학습계획', '오늘의 학습']) {
      expect(find.text(label), findsNothing);
    }
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.widgetWithText(FilledButton, '로그인'), findsOneWidget);
    expect(find.byKey(const ValueKey('auth-signup-link')), findsOneWidget);
  });

  testWidgets('작은 화면의 가입 입력 오류는 첫 빈 필드로 이동한다', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 620);
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final client = MockClient(
      (_) async => throw StateError('Unexpected write'),
    );
    addTearDown(client.close);
    final session = Session(_Store(), client);
    addTearDown(session.dispose);
    await session.restore();
    await t.pumpWidget(PassPaceApp(session));
    await t.pumpAndSettle();

    final signup = find.byKey(const ValueKey('auth-signup-link'));
    await t.ensureVisible(signup);
    await t.tap(signup);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byType(TextFormField).last);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '가입 완료'));
    await t.pumpAndSettle();

    expect(find.byType(TextFormField).first.hitTestable(), findsOneWidget);
    expect(find.text('입력해 주세요.').first.hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  for (final width in [320.0, 360.0, 412.0]) {
    for (final scale in [1.5, 2.0]) {
      testWidgets('로그인 입력·오류·회원가입 복귀: 너비 $width 글자 $scale', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 720);
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetViewInsets);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final writes = <Map<String, dynamic>>[];
        final client = MockClient((r) async {
          expect(r.url.path, '/auth/login');
          writes.add(jsonDecode(r.body) as Map<String, dynamic>);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'code': 503,
                'data': {'ko': '연결을 다시 확인해 주세요.'},
              }),
            ),
            503,
          );
        });
        addTearDown(client.close);
        final session = Session(_Store(), client);
        await session.restore();
        await t.pumpWidget(PassPaceApp(session));
        await t.pumpAndSettle();
        expect(
          MediaQuery.textScalerOf(t.element(find.byType(Scaffold).first))
              .scale(10),
          10 * scale,
        );
        final id = find.byType(TextFormField).first;
        final password = find.byType(TextFormField).last;
        await t.ensureVisible(id);
        await t.enterText(id, 'SAMPLE');
        await t.ensureVisible(password);
        await t.enterText(password, 'SAMPLE_password');
        t.view.viewInsets = const FakeViewPadding(bottom: 280);
        await t.pumpAndSettle();
        expect(
          MediaQuery.viewInsetsOf(t.element(find.byType(Scaffold).first))
              .bottom,
          280,
        );
        expect(find.text('나만의 속도로, 목표까지.'), findsNothing);
        final login = find.widgetWithText(FilledButton, '로그인');
        await t.ensureVisible(login);
        await t.pumpAndSettle();
        expect(t.getSize(login).height, greaterThanOrEqualTo(48));
        await t.tap(login);
        await t.pumpAndSettle();
        expect(writes.single, {
          'loginId': 'SAMPLE',
          'password': 'SAMPLE_password',
        });
        expect(t.widget<TextFormField>(id).controller!.text, 'SAMPLE');
        expect(
          t.widget<TextFormField>(password).controller!.text,
          'SAMPLE_password',
        );
        expect(t.takeException(), isNull);
        t.view.resetViewInsets();
        await t.pumpAndSettle();
        final signup = find.byKey(const ValueKey('auth-signup-link'));
        await t.ensureVisible(signup);
        await t.pumpAndSettle();
        await t.tap(signup);
        await t.pumpAndSettle();
        expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
        await t.tap(find.byType(BackButton));
        await t.pumpAndSettle();
        expect(t.widget<TextFormField>(id).controller!.text, 'SAMPLE');
        expect(t.takeException(), isNull);
      });
    }
  }
}
