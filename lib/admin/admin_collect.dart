import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/models.dart';
import 'admin_api.dart';
import 'admin_widgets.dart';
import '../ui/design.dart';

/// [12-06] 관리자 3탭: 수집 탭 고급 = 크롤링 · 네이버 검색 수집, 정제 탭 고급 = 네이버 본문 재판정
enum AdminCollectPart { collect, refine }

class AdminCollectScreen extends StatefulWidget {
  final AdminApi api;
  final AdminCollectPart part;
  const AdminCollectScreen(
    this.api, {
    this.part = AdminCollectPart.collect,
    super.key,
  });
  @override
  State<AdminCollectScreen> createState() => _AdminCollectScreenState();
}

class _AdminCollectScreenState extends State<AdminCollectScreen>
    with WidgetsBindingObserver {
  final limit = TextEditingController(text: '100');
  // [11-29] 네이버 본문 재판정
  final rejudgeLimit = TextEditingController(text: '500');
  String rejudgeMode = 'NAVER_BLOG';
  Json? rejudge, rejudgeTargets;
  final form = GlobalKey<FormState>();
  String mode = 'NEW';

  /// [12-01] 크롤링 수집 사이트 (체크한 곳만 수집). 서버에는 모두 고르면 'ALL', 아니면 쉼표로 이어 보낸다
  static const crawlSites = {'VELOG': 'velog', 'TISTORY': '티스토리'};
  final Set<String> sites = {...crawlSites.keys};
  // [12-04] 시나공·맞추다는 수집에서 제외: 'ALL' 을 보내면 서버가 전체를 수집하므로 항상 이름을 적어 보낸다
  String get site => crawlSites.keys.where(sites.contains).join(',');
  bool rss = true, tsearch = true, loading = false, busy = false;
  Object? error;
  Json? crawl, naver, counts;
  Timer? timer;
  bool foreground = true;
  bool get crawlRunning => crawl?['state'] == 'RUNNING';
  bool get naverRunning => adminOptional(naver?['job'])['state'] == 'RUNNING';
  bool get rejudgeRunning => rejudge?['state'] == 'RUNNING';
  bool get anyRunning => crawlRunning || naverRunning || rejudgeRunning;
  bool get _refine => widget.part == AdminCollectPart.refine;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
  }

  @override
  void dispose() {
    timer?.cancel();
    limit.dispose();
    rejudgeLimit.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    timer?.cancel();
    if (foreground && mounted && widget.api.accessible) {
      if (ModalRoute.of(context)?.isCurrent == true) {
        refresh();
      } else {
        schedule();
      }
    }
  }

  void schedule() {
    timer?.cancel();
    if (foreground && widget.api.accessible && anyRunning) {
      timer = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        if (ModalRoute.of(context)?.isCurrent != true) {
          schedule();
          return;
        }
        refresh();
      });
    }
  }

  Future<void> refresh() async {
    if (loading || busy) return;
    timer?.cancel();
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final values = await Future.wait([
        widget.api.get('/jobs/reviews'),
        widget.api.get('/jobs/naver'),
        widget.api.get('/overview/by-cert'),
        widget.api.get('/jobs/rejudge'),
        // 대상 수는 DB 전체를 세므로 3초 자동 조회 중에는 다시 세지 않는다
        if (_refine && (!anyRunning || rejudgeTargets == null))
          widget.api.get('/overview/rejudge-targets'),
      ]);
      if (!mounted) return;
      setState(() {
        crawl = adminObject(values[0]);
        naver = adminObject(values[1]);
        counts = adminObject(values[2]);
        rejudge = adminObject(values[3]);
        if (values.length > 4) rejudgeTargets = adminObject(values[4]);
      });
      schedule();
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> run(bool isNaver, {bool cancel = false}) async {
    if (busy || loading) return;
    if (!cancel && !isNaver && !form.currentState!.validate()) return;
    if (!cancel && !isNaver && sites.isEmpty)
      return; // 사이트를 하나도 고르지 않음 (화면에 안내 표시)
    final title = cancel
        ? '수집 중단'
        : isNaver
        ? '네이버 수집 시작'
        : '수집 시작';
    final fields = <String, String>{};
    if (!isNaver && !cancel) {
      fields.addAll({
        'limit': limit.text.trim(),
        'site': site,
        'mode': mode,
        'rss': '$rss',
        'tsearch': '$tsearch',
      });
    }
    if (!await adminConfirm(
          context,
          title,
          cancel
              ? '처리 중인 글까지 처리한 뒤 서버의 수집을 중단합니다.'
              : '기존 서버의 후기 수집을 실행합니다. 앱에서 나가도 서버 작업은 계속될 수 있습니다.',
          action: cancel ? '중단하기' : '시작하기',
        ) ||
        !mounted) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    timer?.cancel();
    try {
      final path =
          '/jobs/${isNaver ? 'naver' : 'reviews'}/${cancel ? 'cancel' : 'start'}';
      final value = adminObject(await widget.api.post(path, fields));
      if (!mounted) return;
      setState(() {
        if (isNaver) {
          naver = value;
        } else {
          crawl = value;
        }
      });
      schedule();
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// [11-29] 네이버 본문 재판정 시작·중단 (POST /admin/collect/jobs/rejudge/start · cancel)
  Future<void> runRejudge({bool cancel = false}) async {
    if (busy || loading) return;
    final n = int.tryParse(rejudgeLimit.text.trim());
    if (!cancel && (n == null || n < 1 || n > 20000)) {
      setState(() => error = '재판정 건수는 1~20,000 사이의 정수로 입력해 주세요.');
      return;
    }
    if (!await adminConfirm(
          context,
          cancel ? '재판정 중단' : '재판정 시작',
          cancel
              ? '처리 중인 글까지 판정한 뒤 재판정을 멈춥니다.'
              : '저장된 네이버 후기의 본문을 열어 다시 판정합니다 (최대 $n건). 글마다 본문을 요청하므로 시간이 걸리고, 끝나면 참고 학습시간 재집계를 눌러 주세요.',
          action: cancel ? '중단하기' : '시작하기',
        ) ||
        !mounted) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    timer?.cancel();
    try {
      final value = adminObject(
        await widget.api.post(
          cancel ? '/jobs/rejudge/cancel' : '/jobs/rejudge/start',
          cancel ? const {} : {'mode': rejudgeMode, 'limit': '$n'},
        ),
      );
      if (!mounted) return;
      setState(() => rejudge = value);
      schedule();
    } catch (e) {
      if (mounted) setState(() => error = e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget job(Json? data) {
    if (data == null) {
      return Text('상태를 불러와 주세요.', style: TextStyle(color: muted));
    }
    final processed = adminNumber(data['processed']),
        target = adminNumber(data['target']);
    final candidates = adminNumber(data['candidates']);
    final goal = candidates > 0 ? math.min(candidates, target) : target;
    final progress = goal > 0 ? (processed / goal).clamp(0.0, 1.0) : null;
    return Pane(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            adminStates[data['state']] ?? '상태 확인 필요',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          if (data['state'] == 'RUNNING') ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: progress,
              semanticsLabel: '후기 수집 진행률',
            ),
          ],
          const SizedBox(height: 10),
          Text(
            '처리 ${adminText(data['processed'])}건 · 목표 ${adminText(data['target'])}건',
            style: const TextStyle(height: 1.6),
          ),
          Text(
            '저장 ${adminText(data['saved'])} · 검증 ${adminText(data['valid'])}\n건너뜀 ${adminText(data['skipped'])} · 실패 ${adminText(data['failed'])}',
            style: TextStyle(color: muted, height: 1.7),
          ),
          if (data['phase'] != null) ...[
            const SizedBox(height: 8),
            Text(
              '${data['phase']}',
              style: TextStyle(color: blue, height: 1.5),
            ),
          ],
          if (data['message'] != null) ...[
            const SizedBox(height: 8),
            Text(
              '${data['message']}',
              style: TextStyle(fontSize: 12, color: muted, height: 1.5),
            ),
          ],
          TextButton(
            onPressed: () =>
                showAdminDocument(context, '수집 상세', data, api: widget.api),
            child: const Text('실행 상세 보기'),
          ),
        ],
      ),
    );
  }

  Widget certCounts(String area) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: const Text('자격증별 건수'),
    children: [
      AdminValueTree(adminOptional(adminOptional(counts?[area])['byCert'])),
    ],
  );
  @override
  Widget build(BuildContext context) {
    final blocked = busy || loading || !widget.api.accessible;
    final news = naver?['recentNews'];
    return Scaffold(
      appBar: AppBar(
        title: Text(_refine ? '네이버 본문 재판정' : '후기 수집'),
        actions: [
          IconButton(
            tooltip: '수집 상태 새로고침',
            onPressed: blocked ? null : refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ScrollBody(
          refresh: refresh,
          children: [
            if (error != null)
              AdminFailure(error!, retry: blocked ? null : refresh),
            if (loading && crawl == null) const AdminLoading(),
            if (busy) Text('서버에 요청 중…', style: TextStyle(color: blue)),
            if (!_refine) ...[
              AdminSection('크롤링 수집', info: 'crawl', [
                job(crawl),
                certCounts('crawl'),
                Form(
                  key: form,
                  child: Column(
                    children: [
                      TextFormField(
                        controller: limit,
                        enabled: !blocked && !crawlRunning && !naverRunning,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '수집 목표 건수',
                          helperText: '10~1,000건 · 새 후보가 적으면 수집 건수도 줄어듭니다.',
                        ),
                        validator: (v) {
                          final n = int.tryParse(v?.trim() ?? '');
                          return n == null || n < 10 || n > 1000
                              ? '10~1,000 사이의 정수를 입력해 주세요.'
                              : null;
                        },
                      ),
                      const SizedBox(height: 16),
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '수집 사이트',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      // 체크박스를 한 줄에 같은 너비로 채운다
                      Row(
                        children: [
                          for (final e in crawlSites.entries)
                            Expanded(
                              child: InkWell(
                                key: ValueKey('crawl-site-${e.key}'),
                                onTap: blocked || crawlRunning || naverRunning
                                    ? null
                                    : () => setState(() {
                                        if (!sites.remove(e.key))
                                          sites.add(e.key);
                                      }),
                                child: Row(
                                  children: [
                                    IgnorePointer(
                                      child: Checkbox(
                                        value: sites.contains(e.key),
                                        onChanged:
                                            blocked ||
                                                crawlRunning ||
                                                naverRunning
                                            ? null
                                            : (_) {},
                                        visualDensity: VisualDensity.compact,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                    ),
                                    Flexible(
                                      child: Text(
                                        e.value,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (sites.isEmpty)
                        const Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            '수집할 사이트를 하나 이상 골라 주세요.',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      const SizedBox(height: 8),
                      AdminChoice(
                        '수집 방식',
                        mode,
                        const {
                          'NEW': '일반 수집',
                          'RECOVER': '복구 수집',
                          'RETRY': '실패분 다시 시도',
                        },
                        blocked || crawlRunning || naverRunning
                            ? null
                            : (v) => setState(() => mode = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('티스토리 RSS에서 새 글 찾기'),
                        value: rss,
                        onChanged: blocked || crawlRunning || naverRunning
                            ? null
                            : (v) => setState(() => rss = v),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('티스토리 검색으로 블로그 찾기'),
                        value: tsearch,
                        onChanged: blocked || crawlRunning || naverRunning
                            ? null
                            : (v) => setState(() => tsearch = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                PrimaryAction(
                  '수집 시작',
                  blocked || crawl == null || anyRunning
                      ? null
                      : () => run(false),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: blocked || !crawlRunning
                      ? null
                      : () => run(false, cancel: true),
                  child: const Text('크롤링 중단'),
                ),
              ]),
              AdminSection('네이버 검색 API', info: 'naver', [
                job(adminOptional(naver?['job'])),
                const SizedBox(height: 12),
                Text(
                  '오늘 API 호출 ${adminText(naver?['usedToday'])} / ${adminText(naver?['dailyLimit'])}',
                  style: TextStyle(color: muted, height: 1.6),
                ),
                if (naver?['keyReady'] == false)
                  const AlertText('서버에 네이버 검색 API 키가 설정되어 있지 않습니다.'),
                certCounts('naver'),
                PrimaryAction(
                  '네이버 수집 시작',
                  blocked || naver?['keyReady'] != true || anyRunning
                      ? null
                      : () => run(true),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: blocked || !naverRunning
                      ? null
                      : () => run(true, cancel: true),
                  child: const Text('네이버 수집 중단'),
                ),
                if (news is List && news.isNotEmpty)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('최근 뉴스 · 참고 정보'),
                    children: [AdminValueTree(news)],
                  ),
              ]),
            ],
            // [11-29] 네이버 수집은 요약문만 저장 → 본문 재판정을 해야 후기로 쓸 수 있다
            if (_refine)
              AdminSection('네이버 본문 재판정', [
                Text(
                  '네이버 수집은 요약문만 저장해요. 여기서 본문을 열어 합격 여부·공부시간·학습 방식·과목 언급을 다시 판정해야 후기로 쓸 수 있어요. 끝나면 정제 탭의 [후기 정리 실행]이나 "과목 정리·참고시간 다시 집계"로 참고 학습시간을 다시 집계해 주세요.',
                  style: TextStyle(color: muted, height: 1.6),
                ),
                const SizedBox(height: 8),
                Text(
                  '남은 대상 · 블로그 ${adminText(rejudgeTargets?['NAVER_BLOG'])}건 · 카페 ${adminText(rejudgeTargets?['NAVER_CAFE'])}건 · 시간 없음 ${adminText(rejudgeTargets?['NO_TIME'])}건',
                  key: const ValueKey('admin-rejudge-targets'),
                  style: const TextStyle(height: 1.6),
                ),
                const SizedBox(height: 10),
                job(rejudge),
                const SizedBox(height: 12),
                AdminChoice(
                  '재판정 대상',
                  rejudgeMode,
                  const {
                    'NAVER_BLOG': '네이버 블로그 (요약문만 있는 글)',
                    'NAVER_CAFE': '네이버 카페 (가입한 카페, 쿠키 필요)',
                    'NO_TIME': '"시간 정보 없음"으로 제외된 글',
                  },
                  blocked || anyRunning
                      ? null
                      : (v) => setState(() => rejudgeMode = v),
                ),
                TextField(
                  controller: rejudgeLimit,
                  enabled: !blocked && !anyRunning,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '이번에 처리할 최대 건수',
                    helperText: '1~20,000건 · 시간당 약 850건 (블로그 기준)',
                  ),
                ),
                const SizedBox(height: 12),
                PrimaryAction(
                  '재판정 시작',
                  blocked || rejudge == null || anyRunning
                      ? null
                      : () => runRejudge(),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: blocked || !rejudgeRunning
                      ? null
                      : () => runRejudge(cancel: true),
                  child: const Text('재판정 중단'),
                ),
              ]),
            const SizedBox(height: 20),
            Text(
              '실행 중에는 3초마다 상태를 확인합니다. 화면을 나가거나 앱이 배경으로 가면 조회를 멈춥니다.',
              style: TextStyle(color: muted, fontSize: 12, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }
}
