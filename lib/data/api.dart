import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'certification_info.dart';
import 'models.dart';
import 'study_models.dart';
import 'study_timer.dart';
import 'whole_plan.dart';

const emulatorOrigin = 'http://10.0.2.2:8080';
const usbOrigin = 'http://127.0.0.1:8080';
// 팀 서버 (A-PC Docker, Tailscale). 서버 PC가 바뀌면 이 값과 network_security_config.xml 2곳을 함께 바꾼다
const teamServerOrigin = 'http://100.112.211.106:8102';
const configuredOrigin = String.fromEnvironment(
  'PASS_PACE_API_URL',
  defaultValue: kDebugMode ? emulatorOrigin : '',
);
const plannerPath = '/api/chat/planner/review-based';
const planTimerBlockedMessage =
    '기록 탭에서 타이머를 멈추고 측정 시간을 저장하거나 초기화한 뒤 계획을 변경해 주세요.';

String validOrigin(String raw) {
  final u = Uri.tryParse(raw.trim());
  if (u == null ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.hasQuery ||
      u.hasFragment ||
      (u.path.isNotEmpty && u.path != '/')) {
    throw const ApiError('서버 주소를 포트까지 입력해 주세요. 예: https://study.example.com');
  }
  const local = {'10.0.2.2', '127.0.0.1', 'localhost'};
  final httpAllowed =
      u.scheme == 'http' &&
      (isTailscaleHost(u.host) || (kDebugMode && local.contains(u.host)));
  if (u.scheme != 'https' && !httpAllowed) {
    throw const ApiError(
      'HTTPS 주소를 입력해 주세요. 배포 서버(Tailscale 100.x 주소)와 개발 중 에뮬레이터·USB 주소는 http 도 사용할 수 있어요.',
    );
  }
  return u.origin;
}

/// Tailscale 주소(100.64.0.0/10, 예: 배포 서버 100.95.33.60)인지.
/// Tailscale 연결은 자체 암호화(WireGuard)되므로 이 대역에서는 http 를 허용한다.
/// 안드로이드는 res/xml/network_security_config.xml 에 같은 서버 IP 가 있어야 실제로 연결된다.
bool isTailscaleHost(String host) {
  final parts = host.split('.');
  if (parts.length != 4) return false;
  final n = parts.map(int.tryParse).toList();
  if (n.any((v) => v == null || v < 0 || v > 255)) return false;
  return n[0] == 100 && n[1]! >= 64 && n[1]! <= 127;
}

class ApiError implements Exception {
  final String message;
  final int? status;
  const ApiError(this.message, [this.status]);
  @override
  String toString() => message;
}

/// A study write may have committed. Check records before another request.
class StudySaveUncertain extends ApiError {
  const StudySaveUncertain({bool editing = false})
    : super(
        editing
            ? '수정 결과를 확인하지 못했어요. 이미 수정되었을 수 있으니 기록 목록을 먼저 확인해 주세요.'
            : '저장 결과를 확인하지 못했어요. 이미 저장되었을 수 있으니 기록 목록을 먼저 확인해 주세요.',
      );
}

class StudyDeleteUncertain extends ApiError {
  const StudyDeleteUncertain()
    : super('삭제 결과를 확인하지 못했어요. 이미 삭제되었을 수 있으니 기록 목록을 먼저 확인해 주세요.');
}

/// The server may have withdrawn the account. Never resend automatically.
class AccountWithdrawalUncertain extends ApiError {
  const AccountWithdrawalUncertain()
    : super(
        '회원탈퇴 결과를 확인하지 못했어요. 이미 처리되었을 수 있어요. '
        '자동으로 다시 요청하지 않으니 연결 상태를 확인하고 다시 로그인해 계정 상태를 확인해 주세요.',
      );
}

String friendly(Object e) =>
    e is ApiError ? e.message : '데이터를 읽지 못했어요. 잠시 후 다시 시도해 주세요.';

class PassApi {
  final http.Client client;
  final String origin;
  final String? token;
  final VoidCallback? onExpired;
  PassApi(this.client, this.origin, {this.token, this.onExpired});

  StudyTimer? planTimer;
  bool _changingPlan = false;
  bool get changingPlan => _changingPlan;
  bool get timerBlocksPlanChanges => planTimer?.blocksPlanChanges == true;

  Future<T> _changePlan<T>(
    Future<T> Function() request, {
    bool changesActivePlan = true,
    bool allowWithTimer = false,
  }) async {
    if (_changingPlan) {
      throw const ApiError('계획을 변경하고 있어요. 잠시 후 다시 시도해 주세요.');
    }
    final timer = planTimer;
    if (!allowWithTimer && timerBlocksPlanChanges) {
      throw const ApiError(planTimerBlockedMessage);
    }
    _changingPlan = true;
    var invalidateSelection = changesActivePlan;
    try {
      return await request();
    } on ApiError catch (error) {
      final status = error.status;
      if (status != null && status >= 400 && status < 500 && status != 409) {
        invalidateSelection = false;
      }
      rethrow;
    } finally {
      try {
        // Even a lost response can mean the active plan changed on the server.
        if (invalidateSelection &&
            timer != null &&
            identical(timer, planTimer) &&
            timer.task != null) {
          await timer.choose(null);
        }
      } finally {
        _changingPlan = false;
      }
    }
  }

  Future<Json> _send(
    String method,
    String path, {
    Json? body,
    int seconds = 18,
  }) async {
    final base = validOrigin(origin);
    final request = http.Request(method, Uri.parse(base).resolve(path))
      ..followRedirects = false;
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    try {
      final res = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(Duration(seconds: seconds));
      final status = res.statusCode;
      if (status == 401 && token != null) onExpired?.call();
      Json? envelope;
      try {
        envelope = object(jsonDecode(utf8.decode(res.bodyBytes)));
      } on FormatException {
        throw ApiError(
          status >= 500
              ? '서버가 응답하지 못했어요. 잠시 후 다시 시도해 주세요.'
              : 'PASS PACE 서버 응답을 확인할 수 없어요. 연결 주소를 확인해 주세요.',
          status,
        );
      }
      if (status < 200 || status >= 300 || envelope['status'] != 'SUCCESS') {
        final info = envelope['data'];
        final detail = info is Json ? info['detail'] : null;
        final ko = info is Json ? info['ko'] : null;
        final fallback = status == 401 ? '로그인 정보를 확인해 주세요.' : '요청을 처리하지 못했어요.';
        throw ApiError(
          status < 500 && detail is String && detail.trim().isNotEmpty
              ? detail
              : ko is String
              ? ko
              : fallback,
          status,
        );
      }
      return envelope['data'] == null
          ? <String, dynamic>{}
          : object(envelope['data']);
    } on TimeoutException {
      throw const ApiError('응답을 기다리는 시간이 길어졌어요. 서버 연결을 확인하고 다시 시도해 주세요.');
    } on http.ClientException {
      throw const ApiError('서버에 연결할 수 없어요. 서버 실행 상태와 연결 주소를 확인해 주세요.');
    } on IOException {
      throw const ApiError('서버에 연결할 수 없어요. 네트워크와 연결 주소를 확인해 주세요.');
    }
  }

  Future<String> login(String id, String password) async {
    final result = await _send(
      'POST',
      '/auth/login',
      body: {'loginId': id, 'password': password},
    );
    return result['accessToken'] as String;
  }

  Future<void> signup(Json form) => _send('POST', '/auth/signup', body: form);

  /// [12-02] 아이디 중복 확인: (쓸 수 있는가, 안내 문구).
  Future<({bool available, String message})> checkLoginId(String id) async {
    final data = await _send(
      'GET',
      Uri(path: '/auth/check-id', queryParameters: {'loginId': id}).toString(),
    );
    return (
      available: data['available'] == true,
      message: data['message'] as String? ?? '',
    );
  }

  /// [12-05 용성] 닉네임 중복 확인: (쓸 수 있는가, 안내 문구). 앞뒤 공백은 서버가 빼고 비교한다.
  Future<({bool available, String message})> checkNickname(
    String nickname,
  ) async {
    final data = await _send(
      'GET',
      Uri(
        path: '/auth/check-nickname',
        queryParameters: {'nickname': nickname},
      ).toString(),
    );
    return (
      available: data['available'] == true,
      message: data['message'] as String? ?? '',
    );
  }

  /// [12-06 용성] 이메일 인증코드 보내기. required=false 면 이 서버는 인증 없이 가입된다.
  Future<({bool required, int resendAfter})> sendEmailCode(String email) async {
    final data = await _send(
      'POST',
      '/auth/email/send-code',
      body: {'email': email},
    );
    return (
      required: data['required'] == true,
      resendAfter: (data['resendAfterSeconds'] as num?)?.toInt() ?? 60,
    );
  }

  /// [12-06 용성] 이메일 인증코드 확인 → 회원가입에 넣을 인증 토큰 (인증이 꺼진 서버면 null).
  Future<String?> verifyEmailCode(String email, String code) async {
    final data = await _send(
      'POST',
      '/auth/email/verify',
      body: {'email': email, 'code': code},
    );
    return data['emailVerifyToken'] as String?;
  }

  // [11-26] 지원 자격증 정보 (로그인 없이 열리는 API, 응답 data = {certifications: [...]})
  Future<List<CertSummary>> certifications() async =>
      rows((await _send('GET', '/api/certifications'))['certifications'])
          .map(CertSummary.from)
          .toList();
  Future<CertDetail> certification(int id) async =>
      CertDetail.from(await _send('GET', '/api/certifications/$id'));
  Future<Profile> profile() async =>
      Profile.from(await _send('GET', '/auth/user-info'));
  Future<SavedPlan?> saved() async {
    final data = await _send('GET', '$plannerPath/saved');
    return data['plan'] == null ? null : SavedPlan.from(object(data['plan']));
  }

  Future<GoalData> goal() async =>
      GoalData.from(await _send('GET', '/users/me/goal'));
  Future<void> updateGoal(Json form) =>
      _send('PUT', '/users/me/goal', body: form);
  Future<Catalog> catalog() async =>
      Catalog.from(await _send('GET', '$plannerPath/catalog'));
  Future<String> updateProfile(Json form) async {
    final data = await _send('PUT', '/users/me', body: form);
    return data['accessToken'] as String;
  }

  Future<void> withdrawAccount(String password, String confirmation) async {
    final base = validOrigin(origin);
    if (token == null) throw const ApiError('다시 로그인해 주세요.', 401);
    final request = http.Request('DELETE', Uri.parse(base).resolve('/users/me'))
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json; charset=utf-8',
      })
      ..bodyBytes = utf8.encode(
        jsonEncode({
          'password': password,
          'confirmation': confirmation,
          'deletePersonalData': true,
        }),
      );
    try {
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 18));
      final envelope = object(jsonDecode(utf8.decode(response.bodyBytes)));
      final status = response.statusCode;
      if (status == 200 &&
          envelope['status'] == 'SUCCESS' &&
          envelope['code'] == 200 &&
          envelope['data'] is Json &&
          (envelope['data'] as Json)['withdrawn'] == true &&
          (envelope['data'] as Json)['personalDataDeleted'] == true) {
        return;
      }
      final data = envelope['data'];
      if (envelope['status'] == 'ERROR' &&
          envelope['code'] == status &&
          data is Json &&
          (status == 405 && data['code'] == 'METHOD_NOT_ALLOWED' ||
              status == 404 && data['code'] == 'NOT_FOUND_ENDPOINT')) {
        throw ApiError('회원탈퇴는 1122jhg 서버에 연결하면 사용할 수 있어요.', status);
      }
      if (envelope['status'] == 'ERROR' &&
          envelope['code'] == status &&
          envelope['data'] is Json &&
          const {400, 401, 403, 409}.contains(status)) {
        if (status == 401) onExpired?.call();
        throw ApiError(switch (status) {
          400 => '비밀번호와 아이디 확인 문구를 확인해 주세요.',
          401 => '로그인 정보를 확인할 수 없어요. 다시 로그인해 주세요.',
          403 => '계정의 전공 정보가 바뀌었어요. 다시 로그인해 주세요.',
          _ => '다른 계정 변경이 진행 중이에요. 계정 정보를 확인한 뒤 다시 시도해 주세요.',
        }, status);
      }
      throw const AccountWithdrawalUncertain();
    } on ApiError {
      rethrow;
    } catch (_) {
      throw const AccountWithdrawalUncertain();
    }
  }

  Future<Preview> preview(Json form) async =>
      Preview.from(await _send('POST', '$plannerPath/preview', body: form));

  /// [activate] 가 true 면 바로 사용하고 쓰던 계획은 목록에 보관, false 면 목록에만 추가한다.
  /// [manual] = "학습계획 만들기" 화면에서 직접 짠 계획 (이름이 "직접 짠 학습계획 (…)"으로 저장된다).
  Future<Json> save(
    Json form, {
    bool activate = true,
    bool manual = false,
    String? name,
    String? compared,
  }) {
    final query = [
      if (!activate) 'activate=false',
      if (manual) 'manual=true',
      // 미리보기에서 비교한 계획. 그사이 쓰던 계획이 바뀌었으면 서버가 409 로 막는다.
      if (compared != null) 'compared=${Uri.encodeQueryComponent(compared)}',
      if (name != null && name.trim().isNotEmpty)
        'name=${Uri.encodeQueryComponent(name.trim())}',
    ].join('&');
    return _changePlan(
      () => _send(
        'POST',
        '$plannerPath/save${query.isEmpty ? '' : '?$query'}',
        body: form,
      ),
      changesActivePlan: activate,
      allowWithTimer: !activate,
    );
  }

  /// 저장한 계획 목록 (지금 쓰는 계획이 맨 위).
  Future<List<PlanSummary>> plans() async =>
      rows((await _send('GET', '$plannerPath/plans'))['plans'])
          .map(PlanSummary.from)
          .toList();

  /// 목록의 계획 한 건을 날짜별 할 일까지.
  Future<SavedPlan> plan(int id) async => SavedPlan.from(
    object((await _send('GET', '$plannerPath/plans/$id'))['plan']),
  );
  Future<void> usePlan(int id) =>
      _changePlan(() => _send('POST', '$plannerPath/plans/$id/activate'));
  Future<void> deletePlan(int id) => _changePlan(
    () => _send('DELETE', '$plannerPath/plans/$id'),
    changesActivePlan: planTimer?.task?.planId == id,
  );

  Future<void> movePlanTask(
    int planId,
    int taskId,
    int version,
    DateTime date,
  ) => changePlanTask(planId, taskId, version, date: date);

  Future<void> changePlanTask(
    int planId,
    int taskId,
    int version, {
    DateTime? date,
    int? minutes,
  }) => _changePlan(() async {
    final result = await _send(
      'PATCH',
      '$plannerPath/plans/$planId/tasks/$taskId',
      body: {
        'expectedPlanVersion': version,
        if (date != null) 'scheduledDate': isoDay(date),
        'estimatedMinutes': ?minutes,
      },
    );
    if (result['planId'] != planId ||
        result['taskId'] != taskId ||
        result['planVersion'] is! int ||
        (result['planVersion'] as int) < version ||
        date != null && result['scheduledDate'] != isoDay(date) ||
        minutes != null && result['estimatedMinutes'] != minutes) {
      throw const ApiError('수정 결과를 확인하지 못했어요. 최신 일정을 확인해 주세요.', 409);
    }
  }, changesActivePlan: planTimer?.task?.planId == planId);

  Future<void> changePlanPeriod(
    int planId,
    int version,
    DateTime start,
    DateTime end,
  ) => _changePlan(() async {
    final result = await _send(
      'PATCH',
      '$plannerPath/plans/$planId/period',
      body: {
        'expectedPlanVersion': version,
        'startDate': isoDay(start),
        'endDate': isoDay(end),
      },
    );
    if (result['planId'] != planId ||
        result['planVersion'] is! int ||
        (result['planVersion'] as int) < version ||
        result['startDate'] != isoDay(start) ||
        result['endDate'] != isoDay(end)) {
      throw const ApiError('수정 결과를 확인하지 못했어요. 최신 일정을 확인해 주세요.', 409);
    }
  }, changesActivePlan: planTimer?.task?.planId == planId);

  Future<WholePlanInput> wholePlan(int planId) async {
    final input = WholePlanInput.from(
      await _send('GET', '$plannerPath/plans/$planId/schedule'),
    );
    if (input.id != planId) {
      throw const ApiError('수정할 계획을 확인하지 못했어요.');
    }
    return input;
  }

  Future<WholePlanPreview> previewWholePlan(int planId, Json edit) async =>
      WholePlanPreview.from(
        await _send(
          'POST',
          '$plannerPath/plans/$planId/schedule/preview',
          body: edit,
        ),
      );

  Future<void> applyWholePlan(int planId, Json edit, String approval) =>
      _changePlan(() async {
        final result = await _send(
          'PATCH',
          '$plannerPath/plans/$planId/schedule',
          body: {...edit, 'approval': approval},
        );
        if (result['planId'] != planId ||
            result['planVersion'] != (edit['expectedPlanVersion'] as int) + 1 ||
            result['startDate'] != edit['startDate'] ||
            result['endDate'] != edit['endDate']) {
          throw const ApiError('수정 결과를 확인하지 못했어요. 최신 일정을 확인해 주세요.', 409);
        }
      });

  /// 지금 계획이 많이 밀렸으면 다시 짠 일정을 돌려준다. 추천할 것이 없으면 null.
  /// [force] = 밀린 양이 추천 기준에 못 미쳐도 밀린 것이 있으면 다시 나눈 일정을 받는다.
  Future<ReplanAdvice?> replan({bool force = false}) async {
    final data = await _send(
      'GET',
      '$plannerPath/replan${force ? '?force=true' : ''}',
    );
    return data['needed'] == true && data['proposal'] != null
        ? ReplanAdvice.from(data)
        : null;
  }

  /// 추천을 받아들인다: 다시 짠 일정이 사용 중인 계획이 되고 쓰던 계획은 목록에 보관된다.
  Future<Json> acceptReplan({bool force = false}) => _changePlan(
    () => _send(
      'POST',
      '$plannerPath/replan/accept${force ? '?force=true' : ''}',
    ),
  );

  /// 추천을 거절한다: 한동안 다시 묻지 않는다.
  /// 재편성 추천을 미룬다. 돌려주는 값: 서버가 다시 묻지 않는 날 수.
  Future<int?> dismissReplan() async =>
      (await _send('POST', '$plannerPath/replan/dismiss'))['days'] as int?;

  /// [12-02] AI replan: sends why the plan slipped, gets the cause analysis and the explanation of the new schedule.
  Future<Json> explainReplan(String reason, String? detail) => _send(
    'POST',
    '$plannerPath/replan/explain',
    body: {'reason': reason, 'detail': ?detail},
    seconds: 120,
  );

  /// [12-02] AI study strategy: subject order and methods for the exams of a calculated plan.
  Future<Json> strategy(List<Json> goals) => _send(
    'POST',
    '$plannerPath/strategy',
    body: {'goals': goals},
    seconds: 120,
  );

  /// [12-02] My past conversations, newest first.
  Future<List<Json>> conversations() async =>
      rows((await _send('GET', '/api/chat/con'))['conversations']);

  /// [12-02] Stored messages of one of my conversations, oldest first.
  Future<List<Json>> conversationMessages(int conversation) async => rows(
    (await _send('GET', '/api/chat/con/$conversation/messages'))['messages'],
  );

  /// 채팅 안 계획 계산. 서버가 요약 답변을 같은 대화방에 남긴다.
  Future<ChatPlanReply> previewChat(Json form, int conversation) async =>
      ChatPlanReply.from(
        await _send(
          'POST',
          '$plannerPath/preview-chat',
          body: {'plan': form, 'conId': conversation},
        ),
      );

  /// [plan]: 열려 있는 계획 카드의 지금 상태. 보내면 서버가 "주말은 빼줘" 같은 조정 요청을
  /// 이 값에 비추어 읽고, 바꿀 값을 [Reply.planChange]로 돌려준다.
  Future<Reply> chat(String message, int? conversation, {Json? plan}) async =>
      Reply.from(
        await _send(
          'POST',
          '/api/chat',
          body: {'message': message, 'conId': conversation, 'plan': ?plan},
          seconds: 205,
        ),
      );

  /// [12-02] 계획 이름 바꾸기.
  Future<void> renamePlan(int id, String name) =>
      _send('POST', '$plannerPath/plans/$id/name', body: {'name': name});

  /// [12-02] 밀린 학습을 오늘로 가져온다.
  Future<void> bringPlanTaskToToday(int planId, int taskId) => _changePlan(
    () => _send('POST', '$plannerPath/plans/$planId/tasks/$taskId/bring-today'),
  );

  /// [12-02] 조기 학습 종료: 이 할 일을 끝낸 것으로 표시한다 (배정 시간·공부 시간은 바뀌지 않는다).
  Future<void> completePlanTask(int planId, int taskId) =>
      _send('POST', '$plannerPath/plans/$planId/tasks/$taskId/complete');

  Future<StudyRecord> saveStudySession(
    DateTime date,
    int minutes, {
    StudyTaskChoice? task,
  }) async {
    try {
      return StudyRecord.from(
        await _send(
          'POST',
          '/study/sessions',
          body: {
            'studyDate': isoDay(date),
            'durationMinutes': minutes,
            if (task != null) ...{
              'taskId': task.id,
              'expectedPlanVersion': task.planVersion,
            },
          },
        ),
      );
    } on ApiError catch (e) {
      if (e.status != null && e.status! >= 400 && e.status! < 500) rethrow;
      throw const StudySaveUncertain();
    } on FormatException {
      throw const StudySaveUncertain();
    } on TypeError {
      throw const StudySaveUncertain();
    }
  }

  Future<StudyRecord> updateStudySession(
    StudyRecord original,
    DateTime date,
    int minutes, {
    bool changeTask = false,
    StudyTaskChoice? task,
  }) async {
    try {
      final result = StudyRecord.from(
        await _send(
          'PATCH',
          '/study/sessions/${original.id}',
          body: {
            'studyDate': isoDay(date),
            'durationMinutes': minutes,
            'expectedStudyDate': isoDay(original.date),
            'expectedDurationMinutes': original.minutes,
            'expectedTask': {'taskId': original.taskId},
            if (changeTask)
              'taskLink': {
                'taskId': task?.id,
                'expectedPlanVersion': task?.planVersion,
                'expectedTaskId': original.taskId,
              },
          },
        ),
      );
      if (result.id != original.id ||
          result.date != date ||
          result.minutes != minutes ||
          (changeTask && result.taskId != task?.id)) {
        throw const FormatException('Unexpected updated study record');
      }
      return result;
    } on ApiError catch (e) {
      if (e.status != null && e.status! >= 400 && e.status! < 500) rethrow;
      throw const StudySaveUncertain(editing: true);
    } on FormatException {
      throw const StudySaveUncertain(editing: true);
    } on TypeError {
      throw const StudySaveUncertain(editing: true);
    }
  }

  Future<void> deleteStudySession(StudyRecord original) async {
    try {
      final data = await _send(
        'DELETE',
        '/study/sessions/${original.id}',
        body: {
          'expectedStudyDate': isoDay(original.date),
          'expectedDurationMinutes': original.minutes,
          'expectedTaskId': original.taskId,
        },
      );
      if (data['sessionId'] != original.id || data['deleted'] != true) {
        throw const FormatException('Unexpected deleted study record');
      }
    } on ApiError catch (e) {
      if (e.status != null && e.status! >= 400 && e.status! < 500) rethrow;
      throw const StudyDeleteUncertain();
    } on FormatException {
      throw const StudyDeleteUncertain();
    } on TypeError {
      throw const StudyDeleteUncertain();
    }
  }

  Future<StudyTaskPage> studyPlanTasks({
    DateTime? date,
    bool includeReplaced = false,
    int page = 0,
  }) async => StudyTaskPage.from(
    await _send(
      'GET',
      Uri(
        path: '/study/plan-tasks',
        queryParameters: {
          if (date != null) 'date': isoDay(date),
          'includeReplaced': '$includeReplaced',
          'page': '$page',
          'pageSize': '50',
        },
      ).toString(),
    ),
  );

  Future<StudyRecordPage> studySessions(
    DateTime start,
    DateTime end, {
    int page = 0,
    int pageSize = 20,
  }) async => StudyRecordPage.from(
    await _send(
      'GET',
      Uri(
        path: '/study/sessions',
        queryParameters: {
          'startDate': isoDay(start),
          'endDate': isoDay(end),
          'page': '$page',
          'pageSize': '$pageSize',
        },
      ).toString(),
    ),
  );

  Future<StudyStats> studyStats(DateTime start, DateTime end) async =>
      StudyStats.from(
        await _send(
          'GET',
          Uri(
            path: '/dashboard/study-stats',
            queryParameters: {
              'period': 'CUSTOM',
              'startDate': isoDay(start),
              'endDate': isoDay(end),
            },
          ).toString(),
        ),
      );
}
