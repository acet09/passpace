import 'dart:async';

import 'package:flutter/material.dart';

import '../data/api.dart' show friendly;
import '../data/models.dart';
import 'admin_api.dart';
import 'admin_collect.dart';
import 'admin_operations.dart';
import 'admin_results.dart';
import 'admin_sources.dart';
import 'admin_update.dart';
import 'admin_widgets.dart';
import 'design.dart';

/// [12-06 용성] 관리자 홈 = 공통 상단(DB·후기 수) + 수집 / 정제 / 결과 3탭 + ⋮ 관리 메뉴.
/// 수집 탭 버튼은 LLM 을 돌리지 않고(scope=collect), 정제 탭 버튼은 LLM 이 켜진 서버면 비용을 확인한다(scope=refine).
class AdminScreen extends StatefulWidget {
  final AdminApi api;
  const AdminScreen(this.api, {super.key});
  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  bool loading = true;

  /// 첫 조회가 끝났는가 (끝나기 전에는 화면 전체를 로딩으로 둔다)
  bool loadedOnce = false;
  Object? error;

  /// [12-04] 홈에 필요한 값은 /overview/home 한 번으로 받는다 (예전에는 요청 4번)
  Json? home;
  Json get database => adminOptional(home?['db']);
  Json get summary => adminOptional(home?['summary']);
  List<Json> get certs => _rows(home?['validByCert']);

  static List<Json> _rows(Object? value) => value is List
      ? value.whereType<Map>().map((e) => Json.from(e)).toList()
      : <Json>[];

  // ── 후기 업데이트 (서버가 순서대로 실행, 한 번에 하나) ──
  Json? update;

  /// [12-06] LLM 정제 요약 (GET /overview/llm). 옛 서버면 null
  Json? llm;
  Timer? poll;
  bool updateBusy = false, syncBusy = false;
  final updateErrors = <String, String?>{};
  String? syncMessage;
  bool get updateRunning => adminUpdateRunning(update);

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    poll?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    // 홈 묶음이 실패해도 실행 상태·LLM 요약은 따로 읽고, 탭·메뉴는 그대로 쓸 수 있게 둔다
    try {
      final value = adminObject(await widget.api.get('/overview/home'));
      setAdminCertificates(value['certificates']);
      if (mounted) setState(() => home = value);
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
    try {
      await Future.wait([loadUpdate(), loadLlm()]);
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
          loadedOnce = true;
        });
      }
    }
  }

  /// 옛 서버(후기 업데이트 없음)면 조용히 넘어간다 → 실행 버튼이 "서버 업데이트 필요"로 꺼진다
  Future<void> loadUpdate() async {
    final wasRunning = updateRunning;
    try {
      final value = adminObject(await widget.api.get('/jobs/update'));
      if (!mounted) return;
      setState(() => update = value);
    } catch (_) {
      return;
    }
    _syncPolling();
    // 실행이 끝나면 LLM 요약·후기 수를 새로 읽는다
    if (wasRunning && !updateRunning) {
      unawaited(loadLlm());
      unawaited(_reloadHome());
    }
  }

  Future<void> loadLlm() async {
    try {
      final value = adminObject(await widget.api.get('/overview/llm'));
      if (mounted) setState(() => llm = value);
    } catch (_) {
      if (mounted) setState(() => llm = null);
    }
  }

  Future<void> _reloadHome() async {
    try {
      final value = adminObject(await widget.api.get('/overview/home'));
      if (mounted) setState(() => home = value);
    } catch (_) {
      return;
    }
  }

  void _syncPolling() {
    if (updateRunning) {
      poll ??= Timer.periodic(const Duration(seconds: 3), (_) => loadUpdate());
    } else {
      poll?.cancel();
      poll = null;
    }
  }

  /// scope = collect · refine. llmOn 이 null 이면 llm 파라미터를 보내지 않는다 (수집)
  Future<void> startUpdate(String scope, {bool? llmOn}) async {
    if (updateBusy) return;
    setState(() {
      updateBusy = true;
      updateErrors[scope] = null;
    });
    try {
      final value = adminObject(
        await widget.api.post('/jobs/update/start', {
          'scope': scope,
          if (llmOn != null) 'llm': '$llmOn',
        }),
      );
      if (!mounted) return;
      setState(() => update = value);
      _syncPolling();
    } catch (e) {
      if (mounted) setState(() => updateErrors[scope] = friendly(e));
    } finally {
      if (mounted) setState(() => updateBusy = false);
    }
  }

  Future<void> cancelUpdate(String scope) async {
    if (updateBusy) return;
    setState(() => updateBusy = true);
    try {
      final value = adminObject(await widget.api.post('/jobs/update/cancel'));
      if (!mounted) return;
      setState(() => update = value);
      _syncPolling();
    } catch (e) {
      if (mounted) setState(() => updateErrors[scope] = friendly(e));
    } finally {
      if (mounted) setState(() => updateBusy = false);
    }
  }

  /// 정제: LLM 이 켜진 서버면 매번 비용 확인 (LLM 요약을 못 읽었어도 확인한다), 꺼져 있으면 바로 규칙 판정만
  Future<void> startRefine() async {
    if (llm?['enabled'] == false) return startUpdate('refine', llmOn: false);
    final choice = await askRefineLlm(
      context,
      runLimit: llm == null ? null : adminNumber(llm!['runLimit']),
      remaining: llm == null ? null : adminNumber(llm!['remaining']),
      costPerReview: llm?['recentCostPerReviewUsd'] is num
          ? (llm!['recentCostPerReviewUsd'] as num).toDouble()
          : null,
    );
    if (choice == null || !mounted) return;
    await startUpdate('refine', llmOn: choice);
  }

  Future<void> runSync() async {
    if (syncBusy) return;
    setState(() {
      syncBusy = true;
      syncMessage = '가져오는 중이에요. 1~3분 걸릴 수 있어요.';
    });
    try {
      await widget.api.post('/jobs/sync/start');
      if (mounted) setState(() => syncMessage = '시험일정·자격증 정보를 가져왔어요.');
    } catch (e) {
      if (mounted) setState(() => syncMessage = friendly(e));
    } finally {
      if (mounted) setState(() => syncBusy = false);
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

  Widget entries(List<Widget> tiles) => Pane(
    padding: 0,
    child: Column(
      children: [
        for (final (i, tile) in tiles.indexed) ...[
          if (i > 0) const Divider(),
          tile,
        ],
      ],
    ),
  );

  // ── 공통 상단 ──
  Widget header() {
    final ok = database['connected'] == true;
    return WidthLimit(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              ok
                  ? Icons.check_circle_outline_rounded
                  : Icons.error_outline_rounded,
              color: ok ? green : amber,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ok ? 'DB 연결 정상' : 'DB 연결 확인 필요',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '후기 ${adminCount(summary['total'])}건 · 마지막 수집 ${adminText(summary['lastCollectedAt']).replaceAll('T', ' ')}',
                    style: const TextStyle(fontSize: 13, height: 1.5),
                  ),
                  Text(
                    key: const ValueKey('admin-connection-target'),
                    connectionTarget(database, widget.api.session.origin),
                    style: TextStyle(color: muted, fontSize: 12, height: 1.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── 수집 탭 ──
  Widget collectTab() => ScrollBody(
    refresh: load,
    children: [
      AdminSection('자격증 정보', [
        Pane(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '시험일정 · 응시료 · 합격률 · 자격 정보',
                style: TextStyle(color: muted, fontSize: 13, height: 1.5),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: !widget.api.accessible || syncBusy ? null : runSync,
                icon: const Icon(Icons.event_available_rounded),
                label: Text(syncBusy ? '가져오는 중' : '일정·정보 가져오기'),
              ),
              if (syncMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  syncMessage!,
                  style: const TextStyle(fontSize: 13, height: 1.5),
                ),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: !widget.api.accessible
                      ? null
                      : () => open(AdminOperationsScreen(widget.api)),
                  child: const Text('개별로 가져오기 (고급)'),
                ),
              ),
            ],
          ),
        ),
      ]),
      AdminSection('새 후기', [
        AdminUpdateCard(
          scope: 'collect',
          description: 'velog·티스토리에서 새 글을 찾고 네이버 검색으로 후기를 모아요. LLM 정제는 하지 않아요. 앱을 닫아도 서버에서 계속돼요.',
          startLabel: '새 후기 찾기',
          icon: Icons.manage_search_rounded,
          status: update,
          busy: updateBusy,
          error: updateErrors['collect'],
          onStart: widget.api.accessible ? () => startUpdate('collect') : null,
          onCancel: () => cancelUpdate('collect'),
        ),
      ]),
      AdminSection('수집 설정 · 개별 실행', [
        entries([
          entry(
            Icons.travel_explore_rounded,
            '수집 범위',
            '검색어·주소 관리와 미리보기',
            AdminSourcesScreen(widget.api),
          ),
          entry(
            Icons.tune_rounded,
            '후기 수집',
            '개별 실행 (고급): 크롤링 · 네이버 검색 수집을 따로 실행',
            AdminCollectScreen(widget.api),
          ),
        ]),
      ]),
    ],
  );

  // ── 정제 탭 ──
  Widget refineTab() => ScrollBody(
    refresh: load,
    children: [
      AdminSection('후기 정리', [
        AdminUpdateCard(
          scope: 'refine',
          description: '본문 판정 → LLM 정제 → 과목 언급 정리 → 참고 학습시간 집계를 순서대로 실행해요. LLM 이 켜진 서버면 실행 전에 비용을 한 번 더 확인해요.',
          startLabel: '후기 정리 실행',
          icon: Icons.auto_fix_high_rounded,
          status: update,
          busy: updateBusy,
          error: updateErrors['refine'],
          note: llm?['enabled'] == false ? 'LLM 꺼짐 — 규칙 판정만' : null,
          onStart: widget.api.accessible ? startRefine : null,
          onCancel: () => cancelUpdate('refine'),
        ),
      ]),
      AdminSection('지난 LLM 정제', [llmCard()]),
      AdminSection('개별 실행 (고급)', [
        entries([
          entry(
            Icons.fact_check_outlined,
            '네이버 본문 재판정',
            '요약문만 있는 네이버 글의 본문을 열어 다시 판정',
            AdminCollectScreen(widget.api, part: AdminCollectPart.refine),
          ),
          entry(
            Icons.functions_rounded,
            '과목 정리·참고시간 다시 집계',
            '과목 언급 채우기 · 참고 학습시간 재집계',
            AdminOperationsScreen(widget.api, group: AdminOperationGroup.post),
          ),
        ]),
      ]),
    ],
  );

  Widget llmCard() {
    final value = llm;
    final style = TextStyle(color: muted, fontSize: 13, height: 1.6);
    if (value == null) {
      return Pane(
        child: Text(
          'LLM 정제 결과를 불러오지 못했어요. 서버 업데이트 필요 여부를 확인해 주세요.',
          style: style,
        ),
      );
    }
    if (value['available'] != true) {
      return Pane(
        child: Text(
          '이 DB 에는 LLM 정제 기록 표가 없어요 (db/03_llm_extraction.sql).',
          style: style,
        ),
      );
    }
    final results = adminOptional(value['results']);
    return Pane(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            [
              '반영 ${adminCount(results['APPLIED'])}건',
              '후기 아님 ${adminCount(results['NOT_REVIEW'])}건',
              '본문 없음 ${adminCount(results['NO_BODY'])}건',
              if (adminNumber(results['FALLBACK']) > 0)
                '규칙 유지 ${adminCount(results['FALLBACK'])}건',
            ].join(' · '),
            style: const TextStyle(fontWeight: FontWeight.w600, height: 1.6),
          ),
          Text(
            '토큰 입력 ${adminCount(value['inputTokens'])} · 출력 ${adminCount(value['outputTokens'])}',
            style: style,
          ),
          if (adminUsd(value['costUsd']) case final usd?)
            Text('누적 비용 약 $usd (토큰 × 표준 단가 추정)', style: style),
          if (adminText(value['lastProcessedAt']).isNotEmpty)
            Text(
              '마지막 처리 ${adminText(value['lastProcessedAt']).replaceAll('T', ' ')}',
              style: style,
            ),
          Text(
            '남은 대상 ${adminCount(value['remaining'])}건 · 한 번 실행에 최대 ${adminCount(value['runLimit'])}건',
            style: style,
          ),
        ],
      ),
    );
  }

  // ── 결과 탭 (읽기 전용, admin_results.dart) ──
  Widget resultsTab() =>
      AdminResultsTab(api: widget.api, certs: certs, open: open, refresh: load);

  void menu(String choice) {
    switch (choice) {
      case 'db':
        showAdminDocument(context, 'DB 상태', database, api: widget.api);
      case 'summary':
        showAdminDocument(context, '수집 요약', summary, api: widget.api);
      case 'reset':
        open(AdminResetScreen(widget.api));
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('수집 관리'),
        actions: [
          IconButton(
            tooltip: '관리자 정보 새로고침',
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: '관리 메뉴',
            enabled: widget.api.accessible,
            onSelected: menu,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'db', child: Text('DB 상세')),
              PopupMenuItem(value: 'summary', child: Text('출처별·자격증별 건수')),
              PopupMenuItem(value: 'reset', child: Text('복구 리포트·후기 초기화')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: !loadedOnce
            ? ScrollBody(refresh: load, children: const [AdminLoading()])
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (home != null)
                    header()
                  else if (error != null)
                    WidthLimit(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                        child: AdminFailure(
                          error!,
                          retry: widget.api.accessible && !loading
                              ? load
                              : null,
                        ),
                      ),
                    ),
                  if (home != null && error != null)
                    WidthLimit(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: AlertText('새로고침하지 못했어요: ${friendly(error!)}'),
                      ),
                    ),
                  const TabBar(
                    tabs: [
                      Tab(text: '수집'),
                      Tab(text: '정제'),
                      Tab(text: '결과'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [collectTab(), refineTab(), resultsTab()],
                    ),
                  ),
                ],
              ),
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
