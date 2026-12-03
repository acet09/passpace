import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/session.dart';
import 'account_withdrawal.dart';
import 'admin_link.dart';
import 'auth_intro.dart';
import '../main.dart' show setDarkMode;
import 'design.dart';
import 'profile_edit.dart';

bool _validateAndReveal(FormState form) {
  final invalid = form.validateGranularly();
  if (invalid.isEmpty) return true;
  final first = invalid.first.context;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (first.mounted) {
      Scrollable.ensureVisible(first, alignment: .12);
    }
  });
  return false;
}

class AuthScreen extends StatefulWidget {
  final Session session;
  AuthScreen(this.session, {super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final form = GlobalKey<FormState>();
  final id = TextEditingController(), password = TextEditingController();
  bool busy = false, hidden = true;
  String? error, success;
  @override
  void dispose() {
    id.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> enter() async {
    if (busy || widget.session.accountActionsBlocked) return;
    if (!_validateAndReveal(form.currentState!)) {
      if (error != null) setState(() => error = null);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
      success = null;
    });
    try {
      await widget.session.signIn(id.text.trim(), password.text);
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> register() async {
    final registered = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => SignupScreen(widget.session.publicApi)),
    );
    if (registered == null || !mounted) return;
    setState(() {
      id.text = registered;
      password.clear();
      error = null;
      success = '회원가입이 완료됐어요. 가입한 아이디로 로그인해 주세요.';
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: ScrollBody(
        children: [
          if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
            Align(alignment: Alignment.centerLeft, child: Brand()),
            SizedBox(height: 8),
          ],
          SizedBox(height: 12),
          PageTitle('계정 로그인'),
          SizedBox(height: 18),
          if (success != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: EdgeInsets.only(bottom: 14),
                child: Pane(
                  color: (pal.dark ? Color(0xff13261f) : Color(0xffeaf6f0)),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_outline_rounded,
                        color: green,
                        size: 22,
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          success!,
                          style: TextStyle(
                            color: green,
                            fontSize: 13,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (widget.session.notice != null) AlertText(widget.session.notice!),
          if (widget.session.withdrawalCleanupRequired)
            OutlinedButton(
              onPressed: widget.session.withdrawing
                  ? null
                  : widget.session.retryWithdrawalCleanup,
              child: Text('기기 정보 정리 다시 시도'),
            ),
          Form(
            key: form,
            child: AutofillGroup(
              child: Column(
                children: [
                  TextFormField(
                    controller: id,
                    enabled: !busy,
                    autofillHints: [AutofillHints.username],
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: '아이디',
                      prefixIcon: Icon(Icons.person_outline_rounded, size: 21),
                    ),
                    validator: (v) =>
                        (v ?? '').trim().isEmpty ? '아이디를 입력해 주세요.' : null,
                  ),
                  SizedBox(height: 13),
                  TextFormField(
                    controller: password,
                    enabled: !busy,
                    autofillHints: [AutofillHints.password],
                    obscureText: hidden,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => enter(),
                    decoration: InputDecoration(
                      labelText: '비밀번호',
                      prefixIcon: Icon(Icons.lock_outline_rounded, size: 21),
                      suffixIcon: IconButton(
                        tooltip: hidden ? '비밀번호 보기' : '비밀번호 숨기기',
                        onPressed: busy
                            ? null
                            : () => setState(() => hidden = !hidden),
                        icon: Icon(
                          hidden
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 21,
                        ),
                      ),
                    ),
                    validator: (v) =>
                        (v ?? '').isEmpty ? '비밀번호를 입력해 주세요.' : null,
                  ),
                ],
              ),
            ),
          ),
          if (error != null) AlertText(error!),
          SizedBox(height: 21),
          PrimaryAction('로그인', enter, busy: busy),
          SizedBox(height: 12),
          OutlinedButton(
            onPressed: busy ? null : register,
            child: Text('회원가입'),
          ),
          if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
            SizedBox(height: 6),
            Align(
              alignment: Alignment.center,
              child: TextButton.icon(
                onPressed: busy
                    ? null
                    : () => showConnection(context, widget.session),
                icon: Icon(Icons.tune_rounded, size: 18),
                label: Text('서버 연결 설정'),
              ),
            ),
            SizedBox(height: 10),
            AuthIntro(),
          ],
        ],
      ),
    ),
  );
}

class SignupScreen extends StatefulWidget {
  final PassApi api;
  SignupScreen(this.api, {super.key});
  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final form = GlobalKey<FormState>();
  final fields = List.generate(5, (_) => TextEditingController());
  String? major, error;
  bool busy = false, hidden = true;

  /// [12-02] 아이디 중복 확인 결과: 확인한 아이디, 쓸 수 있는가, 안내 문구.
  String? checkedId, idMessage;
  bool idAvailable = false, checkingId = false;

  Future<void> checkId() async {
    final id = fields[0].text.trim();
    if (checkingId || id.isEmpty) return;
    setState(() => checkingId = true);
    try {
      final result = await widget.api.checkLoginId(id);
      if (!mounted) return;
      setState(() {
        checkedId = id;
        idAvailable = result.available;
        idMessage = result.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        checkedId = id;
        idAvailable = false;
        idMessage = e is ApiError && e.status == 404
            ? '이 서버는 중복 확인을 지원하지 않아요. 가입할 때 확인됩니다.'
            : friendly(e);
      });
    } finally {
      if (mounted) setState(() => checkingId = false);
    }
  }

  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    super.dispose();
  }

  String? validate(int i, String? v) {
    final s = v ?? '';
    if (s.trim().isEmpty) return '입력해 주세요.';
    switch (i) {
      case 0:
        if (!RegExp(r'^[A-Za-z0-9_]{4,20}$').hasMatch(s.trim())) {
          return '영문, 숫자, 밑줄로 4~20자를 입력해 주세요.';
        }
      case 1:
        if (s.length < 8 || s.length > 50 || utf8.encode(s).length > 72) {
          return '비밀번호는 8~50자, UTF-8 기준 72바이트 이내예요.';
        }
      case 2:
        if (s != fields[1].text) return '비밀번호가 일치하지 않아요.';
      case 3:
        if (s.trim().length > 50) return '닉네임은 50자까지 입력할 수 있어요.';
      case 4:
        if (s.trim().length > 255 ||
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(s.trim())) {
          return '이메일 주소를 확인해 주세요.';
        }
    }
    return null;
  }

  Future<void> submit() async {
    if (busy) return;
    if (!_validateAndReveal(form.currentState!)) {
      if (error != null) setState(() => error = null);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final id = fields[0].text.trim();
      await widget.api.signup({
        'loginId': id,
        'password': fields[1].text,
        'passwordConfirm': fields[2].text,
        'nickname': fields[3].text.trim(),
        'email': fields[4].text.trim(),
        'majorType': major,
      });
      if (mounted) Navigator.pop(context, id);
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: Text('회원가입')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ScrollBody(
                children: [
                  Form(
                    key: form,
                    child: AutofillGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, label) in [
                            '아이디',
                            '비밀번호',
                            '비밀번호 확인',
                            '닉네임',
                            '이메일',
                          ].indexed) ...[
                            TextFormField(
                              controller: fields[i],
                              enabled: !busy,
                              obscureText: (i == 1 || i == 2) && hidden,
                              autocorrect: false,
                              keyboardType: i == 4
                                  ? TextInputType.emailAddress
                                  : TextInputType.text,
                              textInputAction: i == 4
                                  ? TextInputAction.done
                                  : TextInputAction.next,
                              autofillHints: [
                                [AutofillHints.newUsername],
                                [AutofillHints.newPassword],
                                [AutofillHints.newPassword],
                                [AutofillHints.nickname],
                                [AutofillHints.email],
                              ][i],
                              decoration: InputDecoration(
                                labelText: label,
                                helperText: i == 0
                                    ? (checkedId == fields[0].text.trim() &&
                                              idMessage != null
                                          ? '${idAvailable ? '✓ ' : ''}$idMessage'
                                          : '영문·숫자·밑줄 4~20자')
                                    : i == 1
                                    ? '8~50자 입력'
                                    : null,
                                helperStyle:
                                    i == 0 &&
                                        checkedId == fields[0].text.trim() &&
                                        idMessage != null
                                    ? TextStyle(
                                        color: idAvailable
                                            ? Color(0xFF15803D)
                                            : Color(0xFFB91C1C),
                                        fontWeight: FontWeight.w600,
                                      )
                                    : null,
                                suffixIcon: i == 0
                                    ? TextButton(
                                        onPressed: busy || checkingId
                                            ? null
                                            : checkId,
                                        child: Text(
                                          checkingId ? '확인 중' : '중복 확인',
                                        ),
                                      )
                                    : i == 1
                                    ? IconButton(
                                        tooltip: hidden
                                            ? '가입 비밀번호 보기'
                                            : '가입 비밀번호 숨기기',
                                        onPressed: busy
                                            ? null
                                            : () => setState(
                                                () => hidden = !hidden,
                                              ),
                                        icon: Icon(
                                          hidden
                                              ? Icons.visibility_outlined
                                              : Icons.visibility_off_outlined,
                                          size: 21,
                                        ),
                                      )
                                    : null,
                              ),
                              validator: (v) => validate(i, v),
                            ),
                            FieldGap(),
                          ],
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            decoration: InputDecoration(labelText: '전공 구분'),
                            items: majorChoices.entries
                                .map(
                                  (e) => DropdownMenuItem(
                                    value: e.key,
                                    child: Text(e.value),
                                  ),
                                )
                                .toList(),
                            onChanged: busy
                                ? null
                                : (v) => setState(() => major = v),
                            validator: (v) =>
                                v == null ? '전공 구분을 선택해 주세요.' : null,
                          ),
                          SizedBox(height: 10),
                          HelpText('선택한 전공 구분은 학습계획과 상담에 활용해요.'),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            StickyActions('가입 완료', submit, busy: busy, error: error),
          ],
        ),
      ),
    ),
  );
}

Future<void> showConnection(BuildContext context, Session session) =>
    Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => _Connection(session)),
    );

class _Connection extends StatefulWidget {
  final Session session;
  _Connection(this.session);
  @override
  State<_Connection> createState() => _ConnectionState();
}

class _ConnectionState extends State<_Connection> {
  late final field = TextEditingController(text: widget.session.origin);
  bool busy = false;
  String? error;
  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.session.changeOrigin(field.text);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('서버 연결')),
    body: SafeArea(
      child: ScrollBody(
        children: [
          Heading('팀 서버 주소'),
          HelpText('같은 서버에 연결하면 웹의 계정과 학습계획을 앱에서 사용할 수 있어요.'),
          SizedBox(height: 19),
          TextField(
            controller: field,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: InputDecoration(labelText: '서버 주소'),
            onSubmitted: (_) => save(),
          ),
          SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: Text('서버 연결'),
                onPressed: () => setState(() => field.text = teamServerOrigin),
              ),
              if (kDebugMode) ...[
                ActionChip(
                  label: Text('에뮬레이터'),
                  onPressed: () => setState(() => field.text = emulatorOrigin),
                ),
                ActionChip(
                  label: Text('USB 연결'),
                  onPressed: () => setState(() => field.text = usbOrigin),
                ),
              ],
            ],
          ),
          SizedBox(height: 10),
          HelpText('서버 연결은 팀 서버(도커)에 연결해요. Tailscale을 켜 두세요.'),
          if (kDebugMode)
            HelpText(
              '에뮬레이터·USB 연결은 내 PC의 IntelliJ 서버에 연결해요. USB 연결은 PC에서 서버 켜기를 실행한 뒤 사용하세요.',
            ),
          if (error != null) AlertText(error!),
          SizedBox(height: 21),
          PrimaryAction('연결 주소 저장', save, busy: busy),
        ],
      ),
    ),
  );
}

class ProfileScreen extends StatelessWidget {
  final Session session;
  final Future<bool> Function()? prepareWithdrawal;
  ProfileScreen(this.session, {super.key, this.prepareWithdrawal});
  @override
  Widget build(BuildContext context) {
    final p = session.user!;
    Future<void> edit() async {
      final ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => EditProfile(session)),
      );
      if (ok == true && context.mounted) {
        toast(context, '회원정보를 수정했어요.');
      }
    }

    return ScrollBody(
      children: [
        Pane(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // [12-03] 시안: 아바타 + 이름, 정보 줄, 옅은 보라색 수정 버튼
              Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: pale,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.person_outline_rounded,
                      color: blue,
                      size: 29,
                    ),
                  ),
                  SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            p.name,
                            style: TextStyle(
                              fontSize: 20,
                              height: 1.3,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1,
                            ),
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          '회원 정보',
                          style: TextStyle(color: muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 15),
              _InfoRow('아이디', p.id),
              SizedBox(height: 12),
              _InfoRow('이메일', p.email),
              SizedBox(height: 12),
              _InfoRow('전공 구분', p.major),
              SizedBox(height: 12),
              FilledButton.icon(
                onPressed: edit,
                style: FilledButton.styleFrom(
                  backgroundColor: pale,
                  foregroundColor: blue,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  textStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                icon: Icon(Icons.edit_outlined, size: 16),
                label: Text('회원정보 수정'),
              ),
            ],
          ),
        ),
        if (showsAdminPage(session)) ...[
          Heading('관리자'),
          Pane(padding: 0, child: AdminPageLink(session)),
        ],
        Heading('화면'),
        Pane(
          padding: 4,
          child: ValueListenableBuilder<bool>(
            valueListenable: darkMode,
            builder: (context, on, _) => SwitchListTile(
              key: ValueKey('dark-mode-switch'),
              contentPadding: EdgeInsets.symmetric(horizontal: 9),
              secondary: _SettingIcon(Icons.dark_mode_outlined),
              title: Text(
                '다크 모드',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: Text('어두운 화면으로 봐요', style: TextStyle(fontSize: 11)),
              value: on,
              onChanged: setDarkMode,
            ),
          ),
        ),
        Heading('계정 설정'),
        Pane(
          padding: 4,
          child: ListTile(
            contentPadding: EdgeInsets.symmetric(horizontal: 9),
            onTap: () async {
              try {
                await session.logout();
              } catch (e) {
                if (context.mounted) toast(context, friendly(e));
              }
            },
            leading: _SettingIcon(Icons.logout_rounded, neutral: true),
            title: Text(
              '로그아웃',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            trailing: Icon(Icons.chevron_right_rounded, size: 18, color: muted),
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  AccountWithdrawalScreen(session, prepare: prepareWithdrawal),
            ),
          ),
          child: Text(
            '회원탈퇴',
            style: TextStyle(
              color: Theme.of(context).colorScheme.error,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// [12-03] 설정 줄 앞의 네모 아이콘 (시안의 icon-block).
class _SettingIcon extends StatelessWidget {
  final IconData icon;
  final bool neutral;
  const _SettingIcon(this.icon, {this.neutral = false});
  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: neutral ? paper : pale,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(icon, size: 20, color: neutral ? muted : blue),
  );
}

class _InfoRow extends StatelessWidget {
  final String label, value;
  const _InfoRow(this.label, this.value);
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, b) {
      final name = Text(label, style: TextStyle(color: muted, fontSize: 12));
      final content = Text(
        value,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
      );
      if (b.maxWidth < 260 || MediaQuery.textScalerOf(context).scale(14) > 20) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [name, const SizedBox(height: 5), content],
        );
      }
      return Row(
        children: [
          Expanded(child: name),
          Flexible(child: content),
        ],
      );
    },
  );
}
