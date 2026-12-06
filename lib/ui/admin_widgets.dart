import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'admin_api.dart';
import 'admin_info.dart';
import 'design.dart';

Json adminObject(Object? value) => object(value);
Json adminOptional(Object? value) => value is Json ? value : {};
int adminNumber(Object? value) => value is num ? value.toInt() : 0;

/// [12-06 비용 절감] 달러 금액 표시. 숫자가 아니면(옛 서버) null → 줄을 숨긴다
String? adminUsd(Object? value) {
  if (value is! num) return null;
  if (value > 0 && value < 0.01) return '\$0.01 미만';
  return '\$${value.toStringAsFixed(2)}';
}

/// [12-06] 12345 -> 12,345
String adminCount(Object? value) {
  final digits = adminNumber(value).abs().toString();
  final out = StringBuffer(adminNumber(value) < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}
String adminText(Object? value) =>
    value == null || value == '' ? '—' : '$value';
const adminSources = {
  'ALL': '전체 출처',
  'VELOG': 'velog',
  'TISTORY': '티스토리',
  'NAVER_BLOG': '네이버 블로그',
  'NAVER_CAFE': '네이버 카페',
  'DUMMY': '더미',
  'OTHER': '기타',
};

/// 자격증 코드 → 이름 (자격증 필터와 건수 표의 이름).
/// [12-05] 목록을 앱에 적어 두지 않고 서버(/overview/home 의 certificates)가 DB 값으로 내려준다.
/// 자격증이 늘어도 앱을 고치지 않는다. 받기 전에는 "전체 자격증"만 있다.
final adminCertificates = <String, String>{'ALL': '전체 자격증'};

/// 서버가 보낸 [{code, name}] 을 [adminCertificates] 에 넣는다. 목록이 아니거나 비어 있으면 그대로 둔다.
void setAdminCertificates(Object? rows) {
  if (rows is! List) return;
  final found = <String, String>{
    for (final row in rows)
      if (row is Map && row['code'] is String && row['name'] is String)
        row['code'] as String: row['name'] as String,
  };
  if (found.isEmpty) return;
  adminCertificates
    ..clear()
    ..['ALL'] = '전체 자격증'
    ..addAll(found);
}

const adminStatuses = {
  'ALL': '전체 상태',
  'VALID': '검증됨 · VALID',
  'PENDING': '검토 대기 · PENDING',
  'EXCLUDED': '제외됨 · EXCLUDED',
};
const adminStates = {
  'IDLE': '대기 중',
  'RUNNING': '수집 중',
  'DONE': '수집 완료',
  'STOPPED': '접근 거부·오류로 중단',
  'CANCELLED': '관리자가 중단함',
};

class AdminSection extends StatelessWidget {
  final String title;
  final List<Widget> children;

  /// [11-21] 값이 있으면 제목 옆에 "수집자료정보" 링크를 보여 준다 (adminInfoTopics 의 키)
  final String? info;
  const AdminSection(this.title, this.children, {super.key, this.info});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (info != null) ...[
              const SizedBox(width: 6),
              AdminInfoLink(info!),
            ],
          ],
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );
}

class AdminChoice extends StatelessWidget {
  final String label, value;
  final Map<String, String> options;
  final ValueChanged<String>? onChanged;
  const AdminChoice(
    this.label,
    this.value,
    this.options,
    this.onChanged, {
    super.key,
  });
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      isDense: false,
      itemHeight: null,
      decoration: InputDecoration(labelText: label),
      selectedItemBuilder: (context) => options.values
          .map(
            (text) => Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      items: options.entries
          .map(
            (e) => DropdownMenuItem(
              value: e.key,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  e.value,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          )
          .toList(),
      onChanged: onChanged == null
          ? null
          : (v) {
              if (v != null) onChanged!(v);
            },
    ),
  );
}

class AdminLoading extends StatelessWidget {
  const AdminLoading({super.key});
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(28),
    child: Center(
      child: CircularProgressIndicator(semanticsLabel: '관리자 정보 불러오는 중'),
    ),
  );
}

class AdminFailure extends StatelessWidget {
  final Object error;
  final VoidCallback? retry;
  const AdminFailure(this.error, {this.retry, super.key});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AlertText(friendly(error)),
      if (retry != null)
        OutlinedButton.icon(
          onPressed: retry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('다시 불러오기'),
        ),
    ],
  );
}

Future<bool> adminConfirm(
  BuildContext context,
  String title,
  String message, {
  String action = '실행',
  bool danger = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(message, style: const TextStyle(height: 1.6)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('취소'),
          ),
          FilledButton(
            style: danger
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(c).colorScheme.error,
                  )
                : null,
            onPressed: () => Navigator.pop(c, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

const _fieldLabels = <String, String>{
  'status': '상태',
  'mode': '실행 방식',
  'message': '안내',
  'target': '목표 건수',
  'success': '성공',
  'failed': '실패',
  'skipped': '건너뜀',
  'saved': '저장',
  'updated': '변경',
  'unchanged': '변경 없음',
  'unregistered': '미등록 자격증',
  'rounds': '확인한 시험일정',
  'connected': 'DB 연결',
  'database': '데이터베이스',
  'version': '서버 버전',
  'elapsedMs': '조회 시간(ms)',
  'tableCount': '테이블 수',
  'tables': '테이블별 행 수',
  'table': '테이블',
  'rows': '행 수',
  'emptyTables': '빈 테이블',
  'error': '오류 안내',
  'key': '구분',
  'count': '건수',
  'bySource': '출처별 건수',
  'byCert': '자격증별 건수',
  'lastCollectedAt': '마지막 수집 시각',
  'reviewId': '후기 번호',
  'source': '출처',
  'certName': '자격증',
  'certificateCode': '자격증 코드',
  'examType': '시험 종류',
  // [12-03] 통합 수집(/sync) 결과
  'failedSteps': '실패한 단계 수',
  'steps': '단계별 결과',
  'step': '단계 코드',
  'name': '단계',
  'result': '결과',
  'ok': '성공 여부',
  'failedLines': '실패한 줄 수',
  'lines': '수집 기록',
  'reviewStatus': '검증 상태',
  'excludeReason': '제외 이유',
  'passYn': '합격 여부',
  'majorType': '전공 여부',
  'prepDays': '준비 기간(일)',
  'dailyMinutes': '후기 하루 학습량(분)',
  'totalHours': '후기 총 학습량(시간)',
  'studySubjects': '학습 과목',
  'studyMethod': '학습 방법',
  'evidenceText': '근거 요약',
  'postedAt': '작성일',
  'sourceUrl': '원문 주소',
  'collectedAt': '수집 시각',
  'url': '주소',
  'site': '사이트',
  'verdict': '검사 결과',
  'authorHashed': '작성자 해시 처리',
  'review': '추출한 후기',
  'quality': '품질 검사',
  'reviewSummary': '후기 요약',
  'candidates': '후기 후보',
  'messages': '탐색 안내',
  'label': '제목',
  'listedDate': '목록 작성일',
  'alreadySaved': '저장 여부',
  'linkCount': '발견한 주소 수',
  'invalid': '추가하지 못한 값',
  'addedListings': '추가한 목록',
  'addedSeeds': '추가한 글 주소',
  'duplicates': '중복',
  'removed': '삭제 여부',
  'executed': '초기화 실행 여부',
  'velog': 'velog 후기',
  'tistory': '티스토리 후기',
  'report': '복구 리포트',
  'snapshotAt': '복구 기준 시각',
  'before': '초기화 전 후기',
  'beforeValid': '초기화 전 검증된 후기',
  'restored': '복구한 후기',
  'restoredValid': '복구한 검증 후기',
  'restoreRate': '복구율(%)',
  'validRestoreRate': '검증 후기 복구율(%)',
  'sameValues': '동일한 값',
  'sameValueRate': '값 일치율(%)',
  'bySite': '사이트별 결과',
  'missing': '미복구 주소',
  'ledgerUrls': '수집 이력 건수',
  'ledgerEverSaved': '저장한 이력 건수',
  'title': '제목',
  'link': '주소',
  'date': '날짜',
  'sampleCount': '표본 수',
  'certificateId': '자격증 번호',
  'examCategory': '시험 구분',
  'referenceHours': '참고 학습시간',
};
String _displayValue(Object? v) {
  if (v == true) return '예';
  if (v == false) return '아니요';
  const labels = {
    'SAMPLE': 'SAMPLE · 샘플 자료',
    'RULE_BASED': 'RULE_BASED · 규칙 기반',
    'WRITTEN': '필기',
    'PRACTICAL': '실기',
    'MAJOR': '전공',
    'RELATED': '유사전공',
    'NON_MAJOR': '비전공',
    'Y': '합격',
    'N': '불합격',
    'SAVE_VALID': '검증 후기 저장 대상',
    'SAVE_PENDING': '검토 대기 저장 대상',
    'SAVE_EXCLUDED': '제외 후기 저장 대상',
    'SKIP': '저장 대상 아님',
  };
  return labels[v] ?? adminStatuses[v] ?? adminSources[v] ?? adminText(v);
}

class AdminValueTree extends StatelessWidget {
  final Object? value;
  const AdminValueTree(this.value, {super.key});
  @override
  Widget build(BuildContext context) {
    if (value is Map) {
      final entries = (value as Map).entries.where(
        (e) => !{'listingFile', 'seedFile', 'ledgerFile'}.contains(e.key),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: entries.map((e) {
          final label =
              _fieldLabels[e.key] ??
              adminCertificates[e.key] ??
              adminSources[e.key] ??
              '${e.key}';
          if (e.value is Map || e.value is List) {
            return ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 12, bottom: 12),
                  child: AdminValueTree(e.value),
                ),
              ],
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(color: muted, fontSize: 12)),
                const SizedBox(height: 4),
                SelectableText(
                  _displayValue(e.value),
                  style: const TextStyle(fontSize: 14, height: 1.5),
                ),
              ],
            ),
          );
        }).toList(),
      );
    }
    if (value is List) {
      final list = value as List;
      if (list.isEmpty) {
        return Padding(
          padding: EdgeInsets.all(12),
          child: Text('표시할 항목이 없습니다.', style: TextStyle(color: muted)),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: list
            .map(
              (v) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AdminValueTree(v),
              ),
            )
            .toList(),
      );
    }
    return SelectableText(
      _displayValue(value),
      style: const TextStyle(height: 1.6),
    );
  }
}

/// [12-04] 처리 결과 맨 위에 보여 줄 요약. 건수나 단계가 있는 결과만 요약하고, 모르는 모양이면 빈 목록.
List<String> adminSummaryLines(Object? value) {
  if (value is! Map) return const [];
  final v = Json.from(value);
  final steps = v['steps'];
  if (steps is List) {
    final rows = steps.whereType<Map>().map((e) => Json.from(e)).toList();
    final ok = rows.where((s) => s['ok'] == true).length;
    return [
      '${rows.length}단계 중 $ok단계 성공',
      for (final s in rows)
        '${adminText(s['name'])} · ${s['ok'] == true ? '성공' : '실패'}${_stepDetail(s)}',
    ];
  }
  final line = _countLine(v);
  return [?line];
}

const _countLabels = [
  ('success', '성공'),
  ('saved', '저장'),
  ('updated', '변경'),
  ('unchanged', '변경 없음'),
  ('failed', '실패'),
  ('skipped', '건너뜀'),
  ('addedListings', '목록 추가'),
  ('addedSeeds', '글 추가'),
  ('duplicates', '중복'),
];

String? _countLine(Json v) {
  final parts = [
    for (final (key, label) in _countLabels)
      if (v[key] is num) '$label ${v[key]}건',
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

String _stepDetail(Json step) {
  final error = step['error'];
  if (step['ok'] != true && error is String && error.isNotEmpty) {
    return ' ($error)';
  }
  final result = step['result'];
  if (result is! Map) return '';
  final r = Json.from(result);
  final line = _countLine(r);
  if (line != null) return ' ($line)';
  final lines = r['lines'];
  return lines is List ? ' (기록 ${lines.length}줄)' : '';
}

class AdminDocumentScreen extends StatelessWidget {
  final String title;
  final Object? value;
  const AdminDocumentScreen(this.title, this.value, {super.key});
  @override
  Widget build(BuildContext context) {
    final summary = adminSummaryLines(value);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ScrollBody(
          children: [
            if (summary.isNotEmpty) ...[
              Pane(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      summary.first,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        height: 1.5,
                      ),
                    ),
                    for (final line in summary.skip(1))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          line,
                          style: TextStyle(color: muted, height: 1.5),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            AdminValueTree(value),
          ],
        ),
      ),
    );
  }
}

Future<void> showAdminDocument(
  BuildContext context,
  String title,
  Object? value, {
  required AdminApi api,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder: (_) =>
        AdminAccessGate(api, child: AdminDocumentScreen(title, value)),
  ),
);

/// Covers every admin route, including detail pages, when access is invalidated.
class AdminAccessGate extends StatefulWidget {
  final AdminApi api;
  final Widget child;
  final bool ownsApi;
  const AdminAccessGate(
    this.api, {
    required this.child,
    this.ownsApi = false,
    super.key,
  });
  @override
  State<AdminAccessGate> createState() => _AdminAccessGateState();
}

class _AdminAccessGateState extends State<AdminAccessGate> {
  @override
  void dispose() {
    if (widget.ownsApi) widget.api.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.api, widget.api.session]),
    builder: (context, _) => widget.api.accessible
        ? widget.child
        : Scaffold(
            appBar: AppBar(title: const Text('관리자 접근 확인')),
            body: SafeArea(
              child: ScrollBody(
                children: [
                  AlertText('관리자 권한이 없거나 로그인이 만료되었어요. 뒤로 돌아가 로그인 정보를 확인해 주세요.'),
                ],
              ),
            ),
          ),
  );
}
