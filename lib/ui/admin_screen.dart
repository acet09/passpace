import 'package:flutter/material.dart';

import '../data/models.dart';
import 'admin_api.dart';
import 'admin_collect.dart';
import 'admin_operations.dart';
import 'admin_reviews.dart';
import 'admin_sources.dart';
import 'admin_widgets.dart';
import 'design.dart';

class AdminScreen extends StatefulWidget {
  final AdminApi api;
  const AdminScreen(this.api, {super.key});
  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

/// [12-04] 홈의 "지금 할 일" 한 줄
class _Todo {
  final IconData icon;
  final String title;
  final String detail;
  final Widget Function()? page;
  const _Todo(this.icon, this.title, this.detail, [this.page]);
}

class _AdminScreenState extends State<AdminScreen> {
  /// 이 수보다 적으면 "합격 후기가 부족한 시험"으로 알린다
  static const _lowSample = 100;
  static const _runTargets = {
    'EXAM_SCHEDULE': '시험일정',
    'SQLD_SCHEDULE': 'SQLD·ADsP 일정',
    'REVIEW_DISCOVER': '후기 찾기·저장',
  };
  static const _runStatuses = {
    'SUCCESS': '성공',
    'FAILED': '실패',
    'RUNNING': '실행 중',
    'SKIPPED': '건너뜀',
    'PARTIAL': '일부 성공',
    'DONE': '완료',
  };
  bool loading = true;
  Object? error;

  /// [12-04] 홈에 필요한 값은 /overview/home 한 번으로 받는다 (예전에는 요청 4번)
  Json? home;
  Json get database => adminOptional(home?['db']);
  Json get summary => adminOptional(home?['summary']);
  Json get jobs => adminOptional(home?['jobs']);
  Json get crawl => adminOptional(jobs['reviews']);
  Json get naver => adminOptional(adminOptional(jobs['naver'])['job']);
  Json get rejudge => adminOptional(jobs['rejudge']);
  Json get subject => adminOptional(jobs['subjectBackfill']);
  Json get targets => adminOptional(home?['rejudgeTargets']);
  List<Json> get certs => _rows(home?['validByCert']);
  List<Json> get runs => _rows(home?['recentRuns']);

  static List<Json> _rows(Object? value) => value is List
      ? value.whereType<Map>().map((e) => Json.from(e)).toList()
      : <Json>[];

  /// 12345 -> 12,345
  static String _count(Object? value) {
    final digits = adminNumber(value).toString();
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final value = adminObject(await widget.api.get('/overview/home'));
      setAdminCertificates(value['certificates']);
      if (!mounted) return;
      setState(() => home = value);
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> open(Widget page) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => AdminAccessGate(widget.api, child: page),
      ),
    );
    if (mounted && widget.api.accessible) await load();
  }

  Widget entry(IconData icon, String title, String description, Widget page) =>
      ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 10,
        ),
        leading: Icon(icon, color: blue),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(
          description,
          style: TextStyle(color: muted, height: 1.5, fontSize: 12),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: !widget.api.accessible ? null : () => open(page),
      );

  /// 수집된 자료를 보고 관리자가 지금 손댈 일을 고른다. 없으면 빈 목록.
  List<_Todo> todos() {
    final list = <_Todo>[];
    Widget collect() => AdminCollectScreen(widget.api);
    Widget post() =>
        AdminOperationsScreen(widget.api, group: AdminOperationGroup.post);
    if (crawl['state'] == 'RUNNING') {
      list.add(
        _Todo(
          Icons.sync_rounded,
          '크롤링 수집이 실행 중이에요',
          '처리 ${_count(crawl['processed'])}건 · 저장 ${_count(crawl['saved'])}건',
          collect,
        ),
      );
    }
    if (naver['state'] == 'RUNNING') {
      list.add(
        _Todo(
          Icons.sync_rounded,
          '네이버 수집이 실행 중이에요',
          '처리 ${_count(naver['processed'])}건 · 저장 ${_count(naver['saved'])}건',
          collect,
        ),
      );
    }
    if (rejudge['state'] == 'RUNNING') {
      list.add(
        _Todo(
          Icons.sync_rounded,
          '본문 재판정이 실행 중이에요',
          '처리 ${_count(rejudge['processed'])}건',
          collect,
        ),
      );
    }
    final blog = adminNumber(targets['NAVER_BLOG']);
    final noTime = adminNumber(targets['NO_TIME']);
    if (rejudge['state'] != 'RUNNING' && blog + noTime > 0) {
      list.add(
        _Todo(
          Icons.fact_check_outlined,
          '본문 재판정 대상 ${_count(blog + noTime)}건',
          '네이버 블로그 요약문 ${_count(blog)}건 · 시간 정보 재검사 ${_count(noTime)}건',
          collect,
        ),
      );
    }
    final remaining = adminNumber(subject['remaining']);
    if (subject['running'] == true || subject['autoRunning'] == true) {
      list.add(
        _Todo(
          Icons.sync_rounded,
          '과목 언급 채우기가 실행 중이에요',
          '남은 후기 약 ${_count(remaining)}건',
          post,
        ),
      );
    } else if (remaining > 0) {
      list.add(
        _Todo(
          Icons.playlist_add_check_rounded,
          '과목 언급을 채울 후기 약 ${_count(remaining)}건',
          '후처리에서 채우면 과목별 학습량 자료가 늘어나요',
          post,
        ),
      );
    }
    final low = [
      for (final c in certs)
        if (adminNumber(c['written']) < _lowSample ||
            (c['hasPractical'] == true &&
                adminNumber(c['practical']) < _lowSample))
          adminText(c['certName']),
    ];
    if (low.isNotEmpty) {
      list.add(
        _Todo(
          Icons.warning_amber_rounded,
          '합격 후기가 부족한 자격증 ${low.length}개',
          '${low.join(', ')} · 시험별 $_lowSample건 미만',
          collect,
        ),
      );
    }
    final last = DateTime.tryParse('${summary['lastCollectedAt'] ?? ''}');
    final days = last == null ? 0 : DateTime.now().difference(last).inDays;
    if (days >= 7) {
      list.add(
        _Todo(
          Icons.schedule_rounded,
          '마지막 수집이 $days일 전이에요',
          '새 후기를 수집하면 참고 학습시간이 최신 자료로 바뀌어요',
          collect,
        ),
      );
    }
    return list;
  }

  Widget todoCard() {
    final list = todos();
    if (list.isEmpty) {
      return Pane(
        child: Row(
          children: [
            Icon(Icons.check_circle_outline_rounded, color: green),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('지금 처리할 일이 없어요.', style: TextStyle(height: 1.5)),
            ),
          ],
        ),
      );
    }
    return Pane(
      padding: 0,
      child: Column(
        children: [
          for (final (i, todo) in list.indexed) ...[
            if (i > 0) const Divider(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: Icon(todo.icon, color: amber),
              title: Text(
                todo.title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                todo.detail,
                style: TextStyle(color: muted, height: 1.5, fontSize: 12),
              ),
              trailing: todo.page == null
                  ? null
                  : const Icon(Icons.chevron_right_rounded),
              onTap: todo.page == null || !widget.api.accessible
                  ? null
                  : () => open(todo.page!()),
            ),
          ],
        ],
      ),
    );
  }

  Widget certCard() => Pane(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in certs.indexed) ...[
          if (i > 0) const SizedBox(height: 12),
          Text(
            adminText(c['certName']),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            [
              '필기 ${_count(c['written'])}건',
              if (c['hasPractical'] == true) '실기 ${_count(c['practical'])}건',
              '검토 대기 ${_count(c['pending'])}건',
            ].join(' · '),
            style: TextStyle(color: muted, fontSize: 12, height: 1.5),
          ),
        ],
      ],
    ),
  );

  Widget runCard() => Pane(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, r) in runs.indexed) ...[
          if (i > 0) const SizedBox(height: 12),
          Text(
            '${_runTargets[r['syncTarget']] ?? adminText(r['syncTarget'])} · ${_runStatuses[r['status']] ?? adminText(r['status'])}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            '${adminText(r['startedAt']).split('.').first} · 성공 ${_count(r['success'])} · 실패 ${_count(r['failed'])} · 건너뜀 ${_count(r['skipped'])}\n${adminText(r['sourceName'])}',
            style: TextStyle(color: muted, fontSize: 12, height: 1.5),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('수집 관리'),
      actions: [
        IconButton(
          tooltip: '관리자 정보 새로고침',
          onPressed: loading ? null : load,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ],
    ),
    body: SafeArea(
      child: ScrollBody(
        refresh: load,
        children: [
          Text(
            '관리자',
            style: TextStyle(
              color: blue,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '학습 정보의 출처와 수집 상태를 관리하세요.',
            style: TextStyle(color: muted, height: 1.6),
          ),
          if (loading)
            const AdminLoading()
          else if (error != null)
            AdminFailure(error!, retry: widget.api.accessible ? load : null)
          else ...[
            const SizedBox(height: 20),
            Pane(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        database['connected'] == true
                            ? Icons.check_circle_outline_rounded
                            : Icons.error_outline_rounded,
                        color: database['connected'] == true ? green : amber,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              database['connected'] == true
                                  ? 'DB 연결 정상'
                                  : 'DB 연결 확인 필요',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              key: const ValueKey('admin-connection-target'),
                              connectionTarget(
                                database,
                                widget.api.session.origin,
                              ),
                              style: TextStyle(
                                color: muted,
                                fontSize: 13,
                                height: 1.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '수집된 후기 ${_count(summary['total'])}건',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '마지막 수집 ${adminText(summary['lastCollectedAt']).replaceAll('T', ' ')}',
                    style: TextStyle(color: muted, fontSize: 12, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '크롤링 · ${adminStates[crawl['state']] ?? '상태 확인 필요'}\n네이버 · ${adminStates[naver['state']] ?? '상태 확인 필요'}',
                    style: const TextStyle(height: 1.7),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: () => showAdminDocument(
                          context,
                          'DB 상태',
                          database,
                          api: widget.api,
                        ),
                        child: const Text('DB 상세'),
                      ),
                      TextButton(
                        onPressed: () => showAdminDocument(
                          context,
                          '수집 요약',
                          summary,
                          api: widget.api,
                        ),
                        child: const Text('출처별·자격증별 건수'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            // [12-04] 숫자만 보여 주던 홈에 "무엇을 해야 하는지"를 붙였다
            AdminSection('지금 할 일', [todoCard()]),
          ],
          AdminSection('관리 메뉴', [
            Pane(
              padding: 0,
              child: Column(
                children: [
                  entry(
                    Icons.sync_rounded,
                    '후기 수집',
                    '수집 시작·중단, 네이버 수집, 본문 재판정',
                    AdminCollectScreen(widget.api),
                  ),
                  const Divider(),
                  entry(
                    Icons.article_outlined,
                    '수집 데이터',
                    '후기 검색·필터와 상세 정보',
                    AdminReviewsScreen(widget.api),
                  ),
                  const Divider(),
                  entry(
                    Icons.travel_explore_rounded,
                    '수집 범위',
                    '검색어·주소 관리와 미리보기',
                    AdminSourcesScreen(widget.api),
                  ),
                  const Divider(),
                  // [12-04] "시험일정" 한 화면에 섞여 있던 작업을 성격별로 나눴다
                  entry(
                    Icons.event_note_outlined,
                    '자료 가져오기',
                    '시험일정 · 자격증 정보 · 합격률',
                    AdminOperationsScreen(widget.api),
                  ),
                  const Divider(),
                  entry(
                    Icons.tune_rounded,
                    '후처리',
                    '참고 학습시간 재집계 · 과목 언급 채우기',
                    AdminOperationsScreen(
                      widget.api,
                      group: AdminOperationGroup.post,
                    ),
                  ),
                ],
              ),
            ),
          ]),
          if (!loading && error == null && certs.isNotEmpty)
            AdminSection('자격증별 유효 합격 후기', [certCard()]),
          if (!loading && error == null && runs.isNotEmpty)
            AdminSection('최근 실행', [runCard()]),
          const SizedBox(height: 16),
          TextButton.icon(
            onPressed: widget.api.accessible
                ? () => open(AdminResetScreen(widget.api))
                : null,
            icon: const Icon(Icons.restore_rounded),
            label: const Text('복구 리포트·후기 초기화'),
          ),
        ],
      ),
    ),
  );
}

/// [11-29] 관리자 화면: 지금 어느 서버·DB에 붙어 있는지 (주소 대신 종류로)
/// 서버가 serverKind·dbKind 를 보내지 않는 옛 버전이면 앱의 서버 주소로만 짐작한다
String connectionTarget(Json? database, String origin) {
  final serverKind = database?['serverKind'];
  final dbKind = database?['dbKind'];
  final host = Uri.tryParse(origin)?.host ?? '';
  final server = switch (serverKind) {
    'DOCKER' => '팀 서버(도커)',
    'LOCAL' => '내 PC 서버',
    _ =>
      origin.endsWith(':8102') || host.startsWith('100.')
          ? '팀 서버(도커)'
          : '내 PC 서버',
  };
  final db = switch (dbKind) {
    'TEAM' => '팀 공용 DB',
    'LOCAL' => '내 PC DB',
    'OTHER' => '다른 DB',
    _ => null,
  };
  return [server, if (db != null) db, origin].join(' · ');
}
