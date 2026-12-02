import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'data/session.dart';
import 'ui/auth.dart';
import 'ui/dashboard.dart';
import 'ui/design.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // [12-02] 저장해 둔 다크 모드 설정을 읽는다 (읽지 못하면 밝은 화면).
  FlutterSecureStorage()
      .read(key: darkModeKey)
      .then((value) => darkMode.value = value == '1', onError: (Object _) {});
  runApp(PassPaceApp(Session(AndroidStore(), http.Client())..restore()));
}

final darkModeKey = 'passpace.darkMode';

/// 다크 모드를 바꾸고 기기에 저장한다.
Future<void> setDarkMode(bool on) async {
  darkMode.value = on;
  // 색을 화면마다 직접 읽어 쓰므로, 열려 있는 화면을 모두 다시 그린다 (입력하던 내용은 그대로 남는다).
  await WidgetsBinding.instance.reassembleApplication();
  try {
    await FlutterSecureStorage().write(key: darkModeKey, value: on ? '1' : '0');
  } catch (_) {
    // 저장하지 못해도 이번 실행에는 적용된다.
  }
}

class PassPaceApp extends StatelessWidget {
  final Session session;
  PassPaceApp(this.session, {super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    // [12-02] 다크 모드를 바꾸면 테마를 다시 만든다.
    builder: (context, _) => ValueListenableBuilder<bool>(
      valueListenable: darkMode,
      builder: (context, _, _) => MaterialApp(
        key: ValueKey(session.user?.id),
        title: 'PASS PACE',
        debugShowCheckedModeBanner: false,
        theme: paceTheme(),
        locale: Locale('ko'),
        supportedLocales: [Locale('ko')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: session.restoring
            ? Scaffold(body: Center(child: CircularProgressIndicator()))
            : session.restoreError != null
            ? _RestoreScreen(session)
            : session.user != null
            ? Dashboard(session)
            : AuthScreen(session),
      ),
    ),
  );
}

class _RestoreScreen extends StatelessWidget {
  final Session session;
  _RestoreScreen(this.session);
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ScrollBody(
        children: [
          Brand(),
          Heading('로그인 연결 확인'),
          AlertText(session.restoreError!),
          FieldGap(),
          PrimaryAction('다시 연결', session.restore),
          TextButton(
            onPressed: () => showConnection(context, session),
            child: const Text('서버 연결 설정'),
          ),
          OutlinedButton(
            onPressed: () async {
              try {
                await session.logout();
              } catch (_) {
                if (context.mounted) toast(context, '기기에서 로그인 정보를 지우지 못했어요.');
              }
            },
            child: const Text('로그인 화면으로'),
          ),
        ],
      ),
    ),
  );
}
