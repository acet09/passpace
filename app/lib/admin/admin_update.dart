import 'dart:math' show min;

import 'package:flutter/material.dart';

import '../data/models.dart';
import 'admin_widgets.dart';
import '../ui/design.dart';

/// [12-06 용성] 관리자 3탭: 수집 탭 "새 후기 찾기"(scope=collect) · 정제 탭 "후기 정리 실행"(scope=refine)
/// 서버 후기 업데이트(GET/POST /jobs/update)는 한 번에 하나만 돈다. 진행 상태는 관리자 홈이 3초마다 읽어 넘겨 준다.

/// 새 서버는 상태에 scope 키가 있다. 옛 서버는 scope 를 무시하고 LLM 포함 6단계를 다 돌리므로 실행을 막는다
bool adminUpdateSupported(Json? status) =>
    status != null && status.containsKey('scope');

bool adminUpdateRunning(Json? status) => status?['state'] == 'RUNNING';

const _stepIcons = {
  'WAIT': Icons.radio_button_unchecked_rounded,
  'RUNNING': Icons.autorenew_rounded,
  'DONE': Icons.check_circle_outline_rounded,
  'SKIPPED': Icons.remove_circle_outline_rounded,
  'FAILED': Icons.error_outline_rounded,
  'CANCELLED': Icons.cancel_outlined,
};
const _stepWords = {
  'WAIT': '대기',
  'RUNNING': '진행 중',
  'DONE': '완료',
  'SKIPPED': '건너뜀',
  'FAILED': '실패',
  'CANCELLED': '중단',
};
const _scopeWords = {'collect': '수집', 'refine': '정리', 'all': '전체 업데이트'};

class AdminUpdateCard extends StatelessWidget {
  /// collect · refine
  final String scope;
  final String description;
  final String startLabel;
  final IconData icon;
  final Json? status;
  final bool busy;
  final String? error;

  /// 버튼 아래에 늘 보이는 안내 (예: LLM 꺼짐)
  final String? note;

  /// null 이면 시작 버튼을 끈다 (권한 없음 · 요청 중 · 다른 실행 중 · 옛 서버는 카드가 직접 판단)
  final VoidCallback? onStart;
  final VoidCallback? onCancel;

  const AdminUpdateCard({
    super.key,
    required this.scope,
    required this.description,
    required this.startLabel,
    required this.icon,
    required this.status,
    required this.busy,
    this.error,
    this.note,
    required this.onStart,
    required this.onCancel,
  });

  /// 이 카드의 실행인가. 예전 방식 전체 실행(all)은 두 카드 모두에서 진행을 보고 중단할 수 있다
  bool get _mine => status?['scope'] == scope || status?['scope'] == 'all';
  bool get _running => adminUpdateRunning(status);

  @override
  Widget build(BuildContext context) {
    final supported = adminUpdateSupported(status);
    final mineRunning = _mine && _running;
    final otherRunning = _running && !_mine;
    final canStart = supported && !busy && !_running && onStart != null;
    final message = _mine ? adminText(status?['message']) : '';
    return Pane(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            description,
            style: TextStyle(color: muted, fontSize: 13, height: 1.5),
          ),
          if (!supported) ...[
            const SizedBox(height: 8),
            AlertText(
              '서버 업데이트 필요 — 이 서버는 수집·정제를 나눠 실행하지 못해요 (누르면 LLM 정제까지 한꺼번에 돌아요).',
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: canStart ? onStart : null,
                  icon: Icon(icon),
                  label: Text(
                    mineRunning
                        ? '업데이트 중 ${adminNumber(status?['current'])}/${adminNumber(status?['total'])}'
                        : startLabel,
                  ),
                ),
              ),
              if (mineRunning) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: busy ? null : onCancel,
                  child: const Text('중단'),
                ),
              ],
            ],
          ),
          if (otherRunning) ...[
            const SizedBox(height: 8),
            Text(
              '지금 ${_scopeWords[status?['scope']] ?? '다른 작업'}이(가) 실행 중이에요. 끝나면 실행할 수 있어요.',
              style: TextStyle(color: muted, fontSize: 13, height: 1.5),
            ),
          ],
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(
              note!,
              style: TextStyle(color: blue, fontSize: 13, height: 1.5),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(
              error!,
              style: TextStyle(color: amber, fontSize: 13, height: 1.5),
            ),
          ],
          if (message.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(message, style: const TextStyle(fontSize: 13, height: 1.5)),
          ],
          if (_mine) _steps(),
        ],
      ),
    );
  }

  Widget _steps() {
    final raw = status?['steps'];
    final steps = raw is List
        ? raw.whereType<Map>().map((e) => Json.from(e)).toList()
        : <Json>[];
    if (steps.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        for (final (i, step) in steps.indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  _stepIcons[step['state']] ??
                      Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: switch (step['state']) {
                    'DONE' => green,
                    'FAILED' => amber,
                    'RUNNING' => blue,
                    _ => muted,
                  },
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    [
                      '${i + 1}. ${adminText(step['label'])} · ${_stepWords[step['state']] ?? ''}',
                      if (adminText(step['message']).isNotEmpty &&
                          step['state'] != 'RUNNING')
                        adminText(step['message']),
                    ].join('\n'),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: step['state'] == 'WAIT' ? muted : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 정제 실행 전 LLM 비용 확인 (LLM 이 켜진 서버에서 매번).
/// true = LLM 포함 실행, false = LLM 빼고 실행, null = 취소.
/// runLimit·remaining 을 모르면(LLM 요약을 못 읽음) 숫자 없이 묻는다.
/// [12-06 비용 절감] costPerReview(최근 건당 평균 달러)를 알면 이번 실행의 최대 예상 비용도 보여 준다.
Future<bool?> askRefineLlm(
  BuildContext context, {
  int? runLimit,
  int? remaining,
  double? costPerReview,
}) => showDialog<bool>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('LLM 정제 확인'),
    content: Text(
      [
        runLimit == null
            ? '이번 실행에 LLM 정제가 함께 돌 수 있어요 — Claude API 비용이 들어요.'
            : '이번 실행에서 LLM 은 최대 $runLimit건 (남은 대상 ${remaining ?? '?'}건) — Claude API 비용이 들어요.',
        if (runLimit != null && costPerReview != null)
          '예상 비용 최대 약 ${adminUsd((remaining == null ? runLimit : min(runLimit, remaining)) * costPerReview)} (최근 건당 평균 기준)',
        '앞 단계(본문 판정)에서 대상이 새로 생길 수 있어요.',
      ].join('\n'),
      style: const TextStyle(height: 1.6),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('취소'),
      ),
      OutlinedButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('LLM 빼고 실행'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('LLM 포함 실행'),
      ),
    ],
  ),
);
