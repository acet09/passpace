import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import '../data/session.dart';
import 'account_withdrawal.dart';
import '../admin/admin_link.dart';
import 'auth_intro.dart';
import '../main.dart' show setDarkMode;
import 'design.dart';
import 'profile_edit.dart';
import 'pace_colors.dart';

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
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? PaceColors.dark
        : PaceColors.homeLight;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, viewport) {
            final topSpace = (viewport.maxHeight * .135).clamp(24.0, 112.0);
            return SingleChildScrollView(
              child: Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 432,
                    minHeight: viewport.maxHeight,
                  ),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      26,
                      keyboardOpen ? 18 : topSpace,
                      26,
                      8,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (!keyboardOpen) ...[
                              const Center(child: PaceMark(size: 64)),
                              const SizedBox(height: 15),
                              Text(
                                'PASS PACE',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: colors.text,
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.8,
                                ),
                              ),
                              const SizedBox(height: 5),
                              AuthIntro(color: colors.textSecondary),
                              const SizedBox(height: 32),
                            ],
                            Semantics(
                              header: true,
                              child: Text(
                                '로그인',
                                style: TextStyle(
                                  color: colors.text,
                                  fontSize: 23,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            if (success != null)
                              Semantics(
                                liveRegion: true,
                                child: Padding(
                                  padding: EdgeInsets.only(bottom: 14),
                                  child: Pane(
                                    color: (pal.dark
                                        ? Color(0xff13261f)
                                        : Color(0xffeaf6f0)),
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
                            if (widget.session.notice != null)
                              AlertText(widget.session.notice!),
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
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _label('아이디', colors),
                                    Semantics(
                                      label: '아이디',
                                      child: TextFormField(
                                        controller: id,
                                        enabled: !busy,
                                        autofillHints: const [
                                          AutofillHints.username,
                                        ],
                                        autocorrect: false,
                                        textInputAction: TextInputAction.next,
                                        decoration: _input(context),
                                        validator: (v) =>
                                            (v ?? '').trim().isEmpty
                                            ? '아이디를 입력해 주세요.'
                                            : null,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    _label('비밀번호', colors),
                                    Semantics(
                                      label: '비밀번호',
                                      child: TextFormField(
                                        controller: password,
                                        enabled: !busy,
                                        autofillHints: const [
                                          AutofillHints.password,
                                        ],
                                        obscureText: hidden,
                                        textInputAction: TextInputAction.done,
                                        onFieldSubmitted: (_) => enter(),
                                        decoration: _input(context).copyWith(
                                          suffixIcon: IconButton(
                                            tooltip: hidden
                                                ? '비밀번호 보기'
                                                : '비밀번호 숨기기',
                                            onPressed: busy
                                                ? null
                                                : () => setState(
                                                    () => hidden = !hidden,
                                                  ),
                                            icon: Icon(
                                              hidden
                                                  ? Icons.visibility_outlined
                                                  : Icons
                                                        .visibility_off_outlined,
                                              size: 21,
                                            ),
                                          ),
                                        ),
                                        validator: (v) => (v ?? '').isEmpty
                                            ? '비밀번호를 입력해 주세요.'
                                            : null,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (error != null) AlertText(error!),
                            const SizedBox(height: 24),
                            PrimaryAction('로그인', enter, busy: busy),
                            const SizedBox(height: 18),
                            Text(
                              '아직 계정이 없으신가요?',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 14,
                              ),
                            ),
                            Center(
                              child: TextButton(
                                key: const ValueKey('auth-signup-link'),
                                onPressed: busy ? null : register,
                                style: TextButton.styleFrom(
                                  foregroundColor: colors.actionText,
                                ),
                                child: const Text('회원가입'),
                              ),
                            ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Center(
                            child: TextButton.icon(
                              onPressed: busy
                                  ? null
                                  : () =>
                                        showConnection(context, widget.session),
                              icon: const Icon(Icons.tune_rounded, size: 15),
                              label: const Text('서버 연결 설정'),
                              style: TextButton.styleFrom(
                                foregroundColor: colors.textSecondary,
                                textStyle: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _label(String text, PaceColors colors) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: ExcludeSemantics(
      child: Text(
        text,
        style: TextStyle(
          color: colors.text,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );

  InputDecoration _input(BuildContext context) =>
      athleticInputDecoration(context).copyWith(
        constraints: const BoxConstraints(minHeight: 52),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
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

  /// [12-05 용성] 닉네임 중복 확인 결과. nickTaken = 서버가 "이미 사용 중"이라고 답했는가.
  String? checkedNick, nickMessage;
  bool nickAvailable = false, nickTaken = false, checkingNick = false;

  Future<void> checkNickname() async {
    final name = fields[3].text.trim();
    if (checkingNick || name.isEmpty) return;
    setState(() => checkingNick = true);
    try {
      final result = await widget.api.checkNickname(name);
      if (!mounted) return;
      setState(() {
        checkedNick = name;
        nickAvailable = result.available;
        nickTaken = !result.available;
        nickMessage = result.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        checkedNick = name;
        nickAvailable = false;
        nickTaken = false;
        nickMessage = e is ApiError && e.status == 404
            ? '이 서버는 중복 확인을 지원하지 않아요. 가입할 때 확인됩니다.'
            : friendly(e);
      });
    } finally {
      if (mounted) setState(() => checkingNick = false);
    }
  }

  /// [12-05 용성] 비밀번호 확인 칸: 입력하는 동안 일치 여부를 바로 보여 준다 (비어 있으면 표시 안 함).
  bool? get passwordMatches =>
      fields[2].text.isEmpty ? null : fields[2].text == fields[1].text;

  bool get nickChecked =>
      checkedNick == fields[3].text.trim() && nickMessage != null;

  /// [12-06 용성] 이메일 인증: 코드 메일 받기 → 6자리 확인 → 가입 요청에 인증 토큰을 넣는다.
  /// 이메일을 바꾸면 인증이 풀린다. 인증이 꺼진 서버(required=false)는 바로 통과.
  final codeField = TextEditingController();
  final emailKey = GlobalKey<FormFieldState<String>>();
  String? sentEmail, verifiedEmail, emailToken, emailMessage, codeError;
  bool emailRequired = false, sendingCode = false, verifyingCode = false;
  int resendLeft = 0;
  Timer? resendTimer;

  String get currentEmail => fields[4].text.trim();
  bool get emailVerified =>
      verifiedEmail != null && verifiedEmail == currentEmail;
  bool get showCodeField =>
      emailRequired && sentEmail == currentEmail && !emailVerified;
  static final _emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  void _startResendCountdown(int seconds) {
    resendTimer?.cancel();
    resendLeft = seconds;
    resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => resendLeft = resendLeft > 0 ? resendLeft - 1 : 0);
      if (resendLeft == 0) t.cancel();
    });
  }

  Future<void> sendCode() async {
    final email = currentEmail;
    if (sendingCode) return;
    if (!_emailPattern.hasMatch(email)) {
      setState(() {
        sentEmail = email;
        emailMessage = '이메일 주소를 확인해 주세요.';
      });
      return;
    }
    setState(() => sendingCode = true);
    try {
      final r = await widget.api.sendEmailCode(email);
      if (!mounted) return;
      setState(() {
        sentEmail = email;
        emailRequired = r.required;
        emailToken = null;
        codeError = null;
        codeField.clear();
        if (r.required) {
          verifiedEmail = null;
          emailMessage = '인증코드를 보냈어요. 메일함을 확인해 주세요 (5분 유효).';
          _startResendCountdown(r.resendAfter);
        } else {
          verifiedEmail = email;
          emailMessage = '이 서버는 이메일 인증 없이 가입돼요.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        sentEmail = email;
        if (e is ApiError && e.status == 404) {
          emailRequired = false;
          verifiedEmail = email;
          emailMessage = '이 서버는 이메일 인증을 지원하지 않아요. 바로 가입할 수 있어요.';
        } else {
          emailMessage = friendly(e);
        }
      });
    } finally {
      if (mounted) setState(() => sendingCode = false);
    }
  }

  Future<void> verifyCode() async {
    final email = currentEmail;
    final code = codeField.text.trim();
    if (verifyingCode) return;
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => codeError = '인증코드 숫자 6자리를 입력해 주세요.');
      return;
    }
    setState(() => verifyingCode = true);
    try {
      final token = await widget.api.verifyEmailCode(email, code);
      if (!mounted) return;
      setState(() {
        verifiedEmail = email;
        emailToken = token;
        emailMessage = '이메일 인증을 완료했어요.';
        codeError = null;
        resendTimer?.cancel();
        resendLeft = 0;
      });
      // 가입을 눌러 생긴 "이메일 인증을 완료해 주세요." 오류를 지운다
      final st = emailKey.currentState;
      if (st != null && st.hasError) st.validate();
    } catch (e) {
      if (mounted) setState(() => codeError = friendly(e));
    } finally {
      if (mounted) setState(() => verifyingCode = false);
    }
  }

  @override
  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
    codeField.dispose();
    resendTimer?.cancel();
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
        if (checkedNick == s.trim() && nickTaken) return '이미 사용 중인 닉네임이에요.';
      case 4:
        if (s.trim().length > 255 ||
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(s.trim())) {
          return '이메일 주소를 확인해 주세요.';
        }
        // [12-06 용성] 코드를 보낸 뒤(인증이 켜진 서버) 인증을 끝내지 않았으면 가입을 막는다
        if (emailRequired && sentEmail == s.trim() && !emailVerified) {
          return '이메일 인증을 완료해 주세요.';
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
        if (emailVerified && emailToken != null) 'emailVerifyToken': emailToken,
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
                  Align(alignment: Alignment.centerLeft, child: Brand()),
                  const SizedBox(height: 20),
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
                              key: i == 4 ? emailKey : null,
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
                              decoration: athleticInputDecoration(context).copyWith(
                                labelText: label,
                                helperText: i == 0
                                    ? (checkedId == fields[0].text.trim() &&
                                              idMessage != null
                                          ? '${idAvailable ? '✓ ' : ''}$idMessage'
                                          : '영문·숫자·밑줄 4~20자')
                                    : i == 1
                                    ? '8~50자 입력'
                                    : i == 2 && passwordMatches == true
                                    ? '✓ 비밀번호가 일치해요'
                                    : i == 3 && nickChecked
                                    ? '${nickAvailable ? '✓ ' : ''}$nickMessage'
                                    : i == 4 &&
                                          sentEmail == currentEmail &&
                                          emailMessage != null
                                    ? '${emailVerified ? '✓ ' : ''}$emailMessage'
                                    : null,
                                helperStyle: switch (i) {
                                  0
                                      when checkedId == fields[0].text.trim() &&
                                          idMessage != null =>
                                    _checkStyle(context, idAvailable),
                                  2 when passwordMatches == true => _checkStyle(
                                    context,
                                    true,
                                  ),
                                  3 when nickChecked => _checkStyle(
                                    context,
                                    nickAvailable,
                                  ),
                                  // 보냈다는 안내는 기본색, 인증 완료는 초록, 오류는 빨강
                                  4
                                      when sentEmail == currentEmail &&
                                          emailMessage != null &&
                                          !emailMessage!.startsWith(
                                            '인증코드를 보냈',
                                          ) =>
                                    _checkStyle(context, emailVerified),
                                  _ => null,
                                },
                                suffixIcon: i == 0
                                    ? TextButton(
                                        onPressed: busy || checkingId
                                            ? null
                                            : checkId,
                                        child: Text(
                                          checkingId ? '확인 중' : '중복 확인',
                                        ),
                                      )
                                    : i == 3
                                    ? TextButton(
                                        onPressed: busy || checkingNick
                                            ? null
                                            : checkNickname,
                                        child: Text(
                                          checkingNick ? '확인 중' : '중복 확인',
                                        ),
                                      )
                                    : i == 4
                                    ? TextButton(
                                        onPressed:
                                            busy ||
                                                sendingCode ||
                                                emailVerified ||
                                                (resendLeft > 0 &&
                                                    sentEmail == currentEmail)
                                            ? null
                                            : sendCode,
                                        child: Text(
                                          emailVerified
                                              ? '인증됨'
                                              : sendingCode
                                              ? '보내는 중'
                                              : resendLeft > 0 &&
                                                    sentEmail == currentEmail
                                              ? '다시 받기 $resendLeft초'
                                              : sentEmail == currentEmail &&
                                                    emailRequired
                                              ? '다시 받기'
                                              : '코드 받기',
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
                              // [12-05 용성] 입력할 때마다 일치·중복 확인 안내를 다시 그린다
                              onChanged: i == 0 ? null : (_) => setState(() {}),
                              // [12-05 용성] 비밀번호 확인·닉네임 칸은 한 번 입력한 뒤부터 매번 다시 검사한다
                              // → 불일치·사용 중 안내가 바로 뜨고, 고치면 바로 사라진다
                              autovalidateMode: i == 2 || i == 3
                                  ? AutovalidateMode.onUserInteraction
                                  : null,
                              validator: (v) => validate(i, v),
                            ),
                            FieldGap(),
                            // [12-06 용성] 코드를 보낸 뒤 인증코드 입력 칸
                            if (i == 4 && showCodeField) ...[
                              TextField(
                                controller: codeField,
                                enabled: !busy && !verifyingCode,
                                keyboardType: TextInputType.number,
                                maxLength: 6,
                                decoration: athleticInputDecoration(context)
                                    .copyWith(
                                      labelText: '인증코드 6자리',
                                      counterText: '',
                                      errorText: codeError,
                                      suffixIcon: TextButton(
                                        onPressed: busy || verifyingCode
                                            ? null
                                            : verifyCode,
                                        child: Text(
                                          verifyingCode ? '확인 중' : '확인',
                                        ),
                                      ),
                                    ),
                                onSubmitted: (_) => verifyCode(),
                              ),
                              FieldGap(),
                            ],
                          ],
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            decoration: athleticInputDecoration(context)
                                .copyWith(labelText: '전공 구분'),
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
    final colors = Theme.of(context).brightness == Brightness.dark
        ? PaceColors.dark
        : PaceColors.homeLight;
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
              Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: colors.surfaceSecondary,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.person_outline_rounded,
                      color: colors.actionText,
                      size: 25,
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
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(height: 1, color: colors.divider),
              const SizedBox(height: 14),
              _InfoRow('아이디', p.id),
              SizedBox(height: 12),
              _InfoRow('이메일', p.email),
              SizedBox(height: 12),
              _InfoRow('전공 구분', p.major),
              SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: edit,
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('회원정보 수정'),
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
              subtitle: Text(
                on ? '현재 다크 모드 사용 중' : '현재 라이트 모드 사용 중',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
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

/// 가입 확인 텍스트는 다크 모드에서 상태별 대비 색상을 사용한다.
TextStyle _checkStyle(BuildContext context, bool ok) {
  final theme = Theme.of(context);
  final colors = PaceColors.of(context);
  final color = theme.brightness == Brightness.dark
      ? (ok ? colors.success : colors.error)
      : (ok ? const Color(0xFF15803D) : const Color(0xFFB91C1C));
  return TextStyle(color: color, fontWeight: FontWeight.w600);
}
