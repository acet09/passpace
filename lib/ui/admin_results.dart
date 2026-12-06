import 'package:flutter/material.dart';

import '../data/api.dart' show friendly;
import '../data/models.dart';
import 'admin_api.dart';
import 'admin_reviews.dart';
import 'admin_widgets.dart';
import 'design.dart';

/// [12-06 용성] 관리자 결과 탭 (읽기 전용): 자격증별 유효 합격 후기 · 저장된 참고 학습시간 ·
/// LLM 정제 결과(자격증별 공부 팁·난이도 수 → 과목별 공부 팁 화면) · 수집 데이터 검색.
/// 탭을 처음 열 때 GET /overview/reference · /overview/llm 을 읽는다 (계산·저장 없음).
class AdminResultsTab extends StatefulWidget {
  final AdminApi api;

  /// 홈 묶음(/overview/home)의 validByCert
  final List<Json> certs;
  final Future<void> Function(Widget page) open;

  /// 당겨서 새로고침: 홈 묶음도 다시 읽는다
  final Future<void> Function() refresh;
  const AdminResultsTab({
    super.key,
    required this.api,
    required this.certs,
    required this.open,
    required this.refresh,
  });
  @override
  State<AdminResultsTab> createState() => _AdminResultsTabState();
}

class _AdminResultsTabState extends State<AdminResultsTab> {
  List<Json>? reference;
  Json? llm;
  Object? referenceError, llmError;
  bool allMajors = false;

  static const _exams = {'WRITTEN': '필기', 'PRACTICAL': '실기'};
  static const _majors = {'MAJOR': '전공', 'NON_MAJOR': '비전공'};

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() => Future.wait([loadReference(), loadLlm()]);

  Future<void> loadReference() async {
    try {
      final value = await widget.api.get('/overview/reference');
      if (!mounted) return;
      setState(() {
        reference = value is List
            ? value.whereType<Map>().map((e) => Json.from(e)).toList()
            : <Json>[];
        referenceError = null;
      });
    } catch (e) {
      if (mounted) setState(() => referenceError = e);
    }
  }

  Future<void> loadLlm() async {
    try {
      final value = adminObject(await widget.api.get('/overview/llm'));
      if (!mounted) return;
      setState(() {
        llm = value;
        llmError = null;
      });
    } catch (e) {
      if (mounted) setState(() => llmError = e);
    }
  }

  Future<void> refreshAll() async {
    await Future.wait([widget.refresh(), load()]);
  }

  /// 80 → "80", 23.93 → "23.9"
  static String hours(Object? v) {
    if (v is! num) return '-';
    return v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);
  }

  Widget failure(Key key, Object error, Future<void> Function() retry) => Pane(
    key: key,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '서버 업데이트 필요 또는 불러오지 못했어요.\n${friendly(error)}',
          style: TextStyle(color: muted, fontSize: 13, height: 1.6),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: retry, child: const Text('다시 불러오기')),
        ),
      ],
    ),
  );

  Widget certCard() => Pane(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.certs.isEmpty)
          Text('아직 유효 합격 후기가 없어요.', style: TextStyle(color: muted)),
        for (final (i, c) in widget.certs.indexed) ...[
          if (i > 0) const SizedBox(height: 12),
          Text(
            adminText(c['certName']),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            [
              '필기 ${adminCount(c['written'])}건',
              if (c['hasPractical'] == true)
                '실기 ${adminCount(c['practical'])}건',
              '검토 대기 ${adminCount(c['pending'])}건',
            ].join(' · '),
            style: TextStyle(color: muted, fontSize: 12, height: 1.5),
          ),
        ],
      ],
    ),
  );

  Widget referenceCard() {
    if (referenceError != null) {
      return failure(
        const ValueKey('admin-reference-failure'),
        referenceError!,
        loadReference,
      );
    }
    final rows = reference;
    if (rows == null) return const AdminLoading();
    final shown = rows
        .where((r) => allMajors || r['majorType'] == null)
        .toList();
    final updated = rows
        .map((r) => adminText(r['updatedAt']))
        .where((v) => v.isNotEmpty)
        .fold<String>('', (a, b) => b.compareTo(a) > 0 ? b : a);
    return Pane(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '학습계획이 기준으로 쓰는 총 공부시간이에요. 실측은 합격 후기로 계산한 값, 잠정값은 후기가 모자라 미리 넣어 둔 값이에요.'
            '${updated.isEmpty ? '' : '\n마지막 집계 ${updated.replaceAll('T', ' ')}'}',
            style: TextStyle(color: muted, fontSize: 13, height: 1.6),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('전공별 줄도 보기'),
            value: allMajors,
            onChanged: (v) => setState(() => allMajors = v),
          ),
          if (shown.isEmpty)
            Text('저장된 참고 학습시간이 없어요.', style: TextStyle(color: muted)),
          for (final (i, r) in shown.indexed) ...[
            if (i > 0) const Divider(height: 18),
            Text(
              [
                adminText(r['certName']),
                _exams[r['examType']] ?? adminText(r['examType']),
                r['majorType'] == null
                    ? '전공 전체'
                    : _majors[r['majorType']] ?? adminText(r['majorType']),
              ].join(' · '),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              // 잠정값(PROVISIONAL)은 후기가 모자라 미리 넣어 둔 값이라 중앙값·범위가 아니다
              r['status'] == 'VERIFIED'
                  ? [
                      '중앙값 ${hours(r['meanHours'])}시간',
                      if (r['minHours'] is num && r['maxHours'] is num)
                        '범위 ${hours(r['minHours'])}~${hours(r['maxHours'])}시간',
                      '표본 ${adminCount(r['sampleCount'])}건',
                    ].join(' · ')
                  : '잠정값 ${hours(r['meanHours'])}시간 (후기 부족 · 표본 ${adminCount(r['sampleCount'])}건)',
              style: TextStyle(color: muted, fontSize: 12, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget llmCard() {
    if (llmError != null) {
      return failure(const ValueKey('admin-llm-failure'), llmError!, loadLlm);
    }
    final value = llm;
    if (value == null) return const AdminLoading();
    if (value['available'] != true) {
      return Pane(
        child: Text(
          '이 DB 에는 LLM 정제 기록 표가 없어요 (db/03_llm_extraction.sql).',
          style: TextStyle(color: muted, fontSize: 13, height: 1.6),
        ),
      );
    }
    final raw = value['byCert'];
    final certs = raw is List
        ? raw.whereType<Map>().map((e) => Json.from(e)).toList()
        : <Json>[];
    return Pane(
      padding: 0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
            child: Text(
              '공부 팁 = LLM 이 후기에서 뽑은 과목별 공부법이에요 (교재·강사 이름은 가림). 어려움·쉬움 = 과목 난이도 언급 수(규칙 + LLM).',
              style: TextStyle(color: muted, fontSize: 12, height: 1.6),
            ),
          ),
          if (certs.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '아직 LLM 으로 정제한 후기가 없어요.',
                style: TextStyle(color: muted),
              ),
            ),
          for (final (i, c) in certs.indexed) ...[
            if (i > 0) const Divider(height: 1),
            ListTile(
              key: ValueKey('llm-cert-${adminNumber(c['certId'])}'),
              title: Text(
                adminText(c['certName']),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '팁 ${adminCount(c['tips'])} · 어려움 ${adminCount(c['hard'])} · 쉬움 ${adminCount(c['easy'])} · 처리 ${adminCount(c['processed'])}',
                style: TextStyle(color: muted, fontSize: 12, height: 1.5),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: !widget.api.accessible
                  ? null
                  : () => widget.open(
                      AdminLlmTipsScreen(
                        widget.api,
                        certId: adminNumber(c['certId']),
                        certName: adminText(c['certName']),
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ScrollBody(
    refresh: refreshAll,
    children: [
      AdminSection('자격증별 유효 합격 후기', [certCard()]),
      AdminSection('후기 기반 참고 학습시간', [referenceCard()]),
      AdminSection('LLM 정제 결과', [llmCard()]),
      AdminSection('후기 목록', [
        Pane(
          padding: 0,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 10,
            ),
            leading: Icon(Icons.article_outlined, color: blue),
            title: const Text(
              '수집 데이터',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              '후기 검색·필터와 상세 정보',
              style: TextStyle(color: muted, height: 1.5, fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: !widget.api.accessible
                ? null
                : () => widget.open(AdminReviewsScreen(widget.api)),
          ),
        ),
      ]),
    ],
  );
}

/// [12-06 용성] 자격증 하나의 과목별 공부 팁 (GET /overview/llm?certId=, 과목당 최근 20개)
class AdminLlmTipsScreen extends StatefulWidget {
  final AdminApi api;
  final int certId;
  final String certName;
  const AdminLlmTipsScreen(
    this.api, {
    super.key,
    required this.certId,
    required this.certName,
  });
  @override
  State<AdminLlmTipsScreen> createState() => _AdminLlmTipsScreenState();
}

class _AdminLlmTipsScreenState extends State<AdminLlmTipsScreen> {
  Json? data;
  Object? error;
  bool loading = true;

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
      final value = adminObject(
        await widget.api.get('/overview/llm', {'certId': '${widget.certId}'}),
      );
      if (mounted) setState(() => data = value);
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final raw = data?['subjects'];
    final subjects = raw is List
        ? raw.whereType<Map>().map((e) => Json.from(e)).toList()
        : <Json>[];
    return Scaffold(
      appBar: AppBar(title: Text('${widget.certName} 공부 팁')),
      body: SafeArea(
        child: ScrollBody(
          refresh: load,
          children: [
            Text(
              'LLM 이 합격 후기에서 뽑은 과목별 공부법이에요. 과목마다 최근 20개까지 보여 줘요. 관리자 확인용이며 사용자 화면에는 아직 쓰지 않아요.',
              style: TextStyle(color: muted, fontSize: 13, height: 1.6),
            ),
            const SizedBox(height: 12),
            if (loading && data == null)
              const AdminLoading()
            else if (error != null)
              AdminFailure(error!, retry: widget.api.accessible ? load : null)
            else if (subjects.isEmpty)
              Text('이 자격증에는 아직 공부 팁이 없어요.', style: TextStyle(color: muted))
            else
              for (final s in subjects)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Pane(
                    padding: 0,
                    child: ExpansionTile(
                      title: Text(
                        adminText(s['subjectName']),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        '팁 ${adminCount(s['total'])}개',
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final tip
                            in (s['tips'] is List
                                ? (s['tips'] as List).whereType<Map>().map(
                                    (e) => Json.from(e),
                                  )
                                : const <Json>[]))
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  adminText(tip['text']),
                                  style: const TextStyle(height: 1.5),
                                ),
                                Text(
                                  '후기 #${adminText(tip['reviewId'])}',
                                  style: TextStyle(color: muted, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
