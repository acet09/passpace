// [12-05 용성] 회원가입: 비밀번호 확인 실시간 일치 표시, 닉네임 중복 확인
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passpace_mobile/data/session.dart';
import 'package:passpace_mobile/main.dart';
import 'package:passpace_mobile/ui/design.dart';
import 'package:passpace_mobile/ui/pace_colors.dart';

class _Store implements SessionStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
}

http.Response _ok(Map<String, dynamic> data) => http.Response(
  jsonEncode({'status': 'SUCCESS', 'code': 200, 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<void> _openSignup(WidgetTester t, http.Client client) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(412, 900);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  final session = Session(_Store(), client);
  addTearDown(session.dispose);
  await session.restore();
  await t.pumpWidget(PassPaceApp(session));
  await t.pumpAndSettle();
  final signup = find.byKey(const ValueKey('auth-signup-link'));
  await t.ensureVisible(signup);
  await t.tap(signup);
  await t.pumpAndSettle();
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

void main() {
  testWidgets('다크 회원가입의 오류와 확인 완료 안내가 읽힌다', (t) async {
    darkMode.value = true;
    addTearDown(() => darkMode.value = false);
    final client = MockClient(
      (request) async => switch (request.url.path) {
        '/auth/check-id' => _ok({
          'available': false,
          'message': '이미 사용 중인 아이디입니다.',
        }),
        '/auth/email/send-code' => _ok({
          'required': false,
          'resendAfterSeconds': 0,
        }),
        _ => throw StateError(request.url.path),
      },
    );
    addTearDown(client.close);
    await _openSignup(t, client);

    Color displayedColor(String text) {
      final richText = find.descendant(
        of: find.text(text),
        matching: find.byType(RichText),
      );
      return t.widget<RichText>(richText).text.style!.color!;
    }

    final id = _field('아이디');
    await t.enterText(id, 'sample_taken');
    await t.tap(
      find.descendant(
        of: id,
        matching: find.widgetWithText(TextButton, '중복 확인'),
      ),
    );
    await t.pumpAndSettle();
    expect(displayedColor('이미 사용 중인 아이디입니다.'), PaceColors.dark.error);

    await t.enterText(_field('비밀번호'), 'pass1234');
    await t.enterText(_field('비밀번호 확인'), 'pass1234');
    await t.pumpAndSettle();
    expect(displayedColor('✓ 비밀번호가 일치해요'), PaceColors.dark.success);

    await t.enterText(_field('이메일'), 'sample@example.invalid');
    final send = find.widgetWithText(TextButton, '코드 받기');
    await t.ensureVisible(send);
    await t.tap(send);
    await t.pumpAndSettle();
    final verified = find.widgetWithText(TextButton, '인증됨');
    expect(t.widget<TextButton>(verified).onPressed, isNull);
    expect(displayedColor('인증됨'), PaceColors.dark.textSecondary);
  });

  testWidgets('비밀번호 확인은 입력하는 동안 일치 여부를 보여 준다', (t) async {
    final client = MockClient(
      (_) async => throw StateError('입력만으로는 요청하지 않습니다.'),
    );
    addTearDown(client.close);
    await _openSignup(t, client);

    // 확인 칸이 비어 있으면 아무 표시도 없다
    expect(find.text('비밀번호가 일치하지 않아요.'), findsNothing);
    expect(find.text('✓ 비밀번호가 일치해요'), findsNothing);

    await t.enterText(_field('비밀번호'), 'pass1234');
    await t.enterText(_field('비밀번호 확인'), 'pass12');
    await t.pumpAndSettle();
    expect(find.text('비밀번호가 일치하지 않아요.'), findsOneWidget);

    await t.enterText(_field('비밀번호 확인'), 'pass1234');
    await t.pumpAndSettle();
    expect(find.text('✓ 비밀번호가 일치해요'), findsOneWidget);

    // 위 비밀번호를 바꾸면 다시 불일치로 바뀐다
    await t.enterText(_field('비밀번호'), 'pass12345');
    await t.pumpAndSettle();
    expect(find.text('비밀번호가 일치하지 않아요.'), findsOneWidget);
    expect(find.text('✓ 비밀번호가 일치해요'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('닉네임 중복 확인: 사용 중이면 안내하고 가입을 막는다', (t) async {
    final asked = <String>[];
    var signupCalled = false;
    final client = MockClient((r) async {
      if (r.url.path == '/auth/check-nickname') {
        final name = r.url.queryParameters['nickname']!;
        asked.add(name);
        final taken = name == '김패스';
        return _ok({
          'nickname': name,
          'available': !taken,
          'message': taken ? '이미 사용 중인 닉네임입니다.' : '사용할 수 있는 닉네임입니다.',
        });
      }
      if (r.url.path == '/auth/signup') signupCalled = true;
      throw StateError('예상하지 않은 요청: ${r.url.path}');
    });
    addTearDown(client.close);
    await _openSignup(t, client);

    final nick = _field('닉네임');
    await t.enterText(nick, ' 김패스 ');
    final check = find.descendant(
      of: nick,
      matching: find.widgetWithText(TextButton, '중복 확인'),
    );
    await t.ensureVisible(check);
    await t.tap(check);
    await t.pumpAndSettle();
    expect(asked, ['김패스']);
    expect(find.text('이미 사용 중인 닉네임이에요.'), findsOneWidget);

    // 나머지를 다 채워도 사용 중인 닉네임이면 가입 요청을 보내지 않는다
    await t.enterText(_field('아이디'), 'kim_01');
    await t.enterText(_field('비밀번호'), 'pass1234');
    await t.enterText(_field('비밀번호 확인'), 'pass1234');
    await t.enterText(_field('이메일'), 'kim@example.com');
    await t.pumpAndSettle();
    final submit = find.widgetWithText(FilledButton, '가입 완료');
    await t.ensureVisible(submit);
    await t.tap(submit);
    await t.pumpAndSettle();
    expect(signupCalled, isFalse);
    expect(find.text('이미 사용 중인 닉네임이에요.'), findsOneWidget);

    // 다른 닉네임으로 바꾸고 확인하면 통과 표시
    await t.enterText(nick, '이패스');
    await t.ensureVisible(check);
    await t.tap(check);
    await t.pumpAndSettle();
    expect(asked.last, '이패스');
    expect(find.text('✓ 사용할 수 있는 닉네임입니다.'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('가입을 눌러 생긴 비밀번호 확인 오류는 고치면 바로 사라진다', (t) async {
    final client = MockClient(
      (_) async => throw StateError('입력 오류가 있으면 요청하지 않습니다.'),
    );
    addTearDown(client.close);
    await _openSignup(t, client);

    await t.enterText(_field('비밀번호'), 'pass1234');
    await t.enterText(_field('비밀번호 확인'), 'pass9999');
    final submit = find.widgetWithText(FilledButton, '가입 완료');
    await t.ensureVisible(submit);
    await t.tap(submit);
    await t.pumpAndSettle();
    expect(find.text('비밀번호가 일치하지 않아요.'), findsOneWidget);

    await t.enterText(_field('비밀번호 확인'), 'pass1234');
    await t.pumpAndSettle();
    expect(find.text('비밀번호가 일치하지 않아요.'), findsNothing);
    expect(find.text('✓ 비밀번호가 일치해요'), findsOneWidget);
    // 비어 있는 다른 칸에는 오류가 그대로 남는다 (고친 칸만 다시 검사)
    expect(find.text('입력해 주세요.'), findsWidgets);
    expect(t.takeException(), isNull);
  });

  // [12-06 용성] 이메일 인증: 코드 받기 → 틀리면 안내 → 맞으면 인증 완료 → 가입 요청에 토큰
  testWidgets('이메일 인증코드를 확인해야 가입 요청에 인증 토큰이 들어간다', (t) async {
    Map<String, dynamic>? signupBody;
    final sentTo = <String>[];
    final client = MockClient((r) async {
      final body = r.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(r.body) as Map<String, dynamic>;
      switch (r.url.path) {
        case '/auth/email/send-code':
          sentTo.add(body['email'] as String);
          return _ok({
            'email': body['email'],
            'required': true,
            'expiresInSeconds': 300,
            'resendAfterSeconds': 60,
          });
        case '/auth/email/verify':
          if (body['code'] != '123456') {
            return http.Response(
              jsonEncode({
                'status': 'FAIL',
                'code': 400,
                'data': {
                  'code': 'EMAIL_CODE_MISMATCH',
                  'ko': '인증코드가 맞지 않습니다.',
                  'detail': '인증코드가 맞지 않습니다. 남은 시도 4회',
                },
              }),
              400,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return _ok({
            'email': body['email'],
            'verified': true,
            'emailVerifyToken': 'tok-1',
            'expiresInSeconds': 1800,
          });
        case '/auth/check-id':
          return _ok({
            'loginId': 'kim_01',
            'available': true,
            'message': '사용할 수 있는 아이디입니다.',
          });
        case '/auth/check-nickname':
          return _ok({
            'nickname': '김패스',
            'available': true,
            'message': '사용할 수 있는 닉네임입니다.',
          });
        case '/auth/signup':
          signupBody = body;
          return _ok({'userId': 1});
      }
      throw StateError('예상하지 않은 요청: ${r.url.path}');
    });
    addTearDown(client.close);
    await _openSignup(t, client);

    final email = _field('이메일');
    await t.enterText(email, 'kim@example.com');
    await t.pump();
    final getCode = find.descendant(
      of: email,
      matching: find.widgetWithText(TextButton, '코드 받기'),
    );
    await t.ensureVisible(getCode);
    await t.tap(getCode);
    await t.pump();
    await t.pump();
    expect(sentTo, ['kim@example.com']);
    expect(find.text('인증코드를 보냈어요. 메일함을 확인해 주세요 (5분 유효).'), findsOneWidget);

    // 인증 전에 가입하면 이메일 칸에서 막힌다
    await t.enterText(_field('아이디'), 'kim_01');
    await t.enterText(_field('비밀번호'), 'pass1234');
    await t.enterText(_field('비밀번호 확인'), 'pass1234');
    await t.enterText(_field('닉네임'), '김패스');
    await t.pump();
    final submit = find.widgetWithText(FilledButton, '가입 완료');
    await t.ensureVisible(submit);
    await t.tap(submit);
    await t.pump();
    expect(signupBody, isNull);
    expect(find.text('이메일 인증을 완료해 주세요.'), findsOneWidget);

    // 틀린 코드 → 남은 시도 안내
    final code = find.widgetWithText(TextField, '인증코드 6자리');
    await t.ensureVisible(code);
    await t.enterText(code, '000000');
    await t.tap(
      find.descendant(
        of: code,
        matching: find.widgetWithText(TextButton, '확인'),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.text('인증코드가 맞지 않습니다. 남은 시도 4회'), findsOneWidget);

    // 맞는 코드 → 인증 완료, 코드 칸이 사라진다
    await t.enterText(code, '123456');
    await t.tap(
      find.descendant(
        of: code,
        matching: find.widgetWithText(TextButton, '확인'),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.text('✓ 이메일 인증을 완료했어요.'), findsOneWidget);
    expect(find.widgetWithText(TextField, '인증코드 6자리'), findsNothing);

    // 전공 선택 후 가입 → 인증 토큰이 함께 간다
    await t.ensureVisible(find.text('전공 구분'));
    await t.tap(find.text('전공 구분'));
    await t.pumpAndSettle();
    await t.tap(find.text('비전공').last);
    await t.pumpAndSettle();
    await t.ensureVisible(submit);
    await t.tap(submit);
    await t.pumpAndSettle();
    expect(signupBody?['emailVerifyToken'], 'tok-1');
    expect(signupBody?['email'], 'kim@example.com');
    expect(t.takeException(), isNull);
  });

  testWidgets('인증이 꺼진 서버면 코드 받기만으로 통과한다', (t) async {
    final client = MockClient((r) async {
      if (r.url.path == '/auth/email/send-code') {
        return _ok({
          'email': 'kim@example.com',
          'required': false,
          'expiresInSeconds': 0,
          'resendAfterSeconds': 0,
        });
      }
      throw StateError('예상하지 않은 요청: ${r.url.path}');
    });
    addTearDown(client.close);
    await _openSignup(t, client);
    final email = _field('이메일');
    await t.enterText(email, 'kim@example.com');
    await t.pump();
    final getCode = find.descendant(
      of: email,
      matching: find.widgetWithText(TextButton, '코드 받기'),
    );
    await t.ensureVisible(getCode);
    await t.tap(getCode);
    await t.pumpAndSettle();
    expect(find.text('✓ 이 서버는 이메일 인증 없이 가입돼요.'), findsOneWidget);
    expect(find.widgetWithText(TextField, '인증코드 6자리'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
