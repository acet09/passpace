// Chat plan card piece: the "AI study strategy" section that asks the server for subject order and methods.

import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'design.dart';

/// [12-02] AI 학습 전략: 계산한 계획의 시험·과목·이해도를 보내 과목 공부 순서와 방법을 받는다.
/// 근거는 합격 후기(학습 방식 분포, 과목이 어렵다는 언급)이고, 계획표의 시간은 바꾸지 않는다.
class StrategySection extends StatefulWidget {
  final PassApi api;
  final Preview plan;
  const StrategySection(this.api, this.plan, {super.key});
  @override
  State<StrategySection> createState() => _StrategySectionState();
}

class _StrategySectionState extends State<StrategySection> {
  Json? strategy;
  String? error;
  bool loading = false;

  Future<void> load() async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final result = await widget.api.strategy([
        for (final g in widget.plan.goals)
          {
            'key': g['key'],
            'certificationName': g['certificationName'],
            'subjects': [
              for (final s in rows(g['subjects']))
                {
                  'name': s['name'],
                  'level': s['familiarity'],
                  'minutes': s['remainingMinutes'],
                },
            ],
          },
      ]);
      if (mounted) setState(() => strategy = result);
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final found = strategy;
    if (found == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: loading ? null : load,
              icon: loading
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.auto_awesome_rounded, size: 16),
              label: Text(loading ? '합격 후기를 읽고 있어요' : 'AI 학습 전략 보기'),
            ),
          ),
          if (error != null) AlertText(error!),
        ],
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Pane(
        color: pale,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              found['llmUsed'] == true ? 'AI 학습 전략' : '기본 학습 전략',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: blue,
              ),
            ),
            for (final g in rows(found['goals'])) ...[
              const SizedBox(height: 10),
              Text(
                g['certificationName'] as String? ?? '',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                [
                  for (final (i, name) in strings(g['order']).indexed)
                    '${i + 1}. $name',
                ].join('  →  '),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  height: 1.6,
                ),
              ),
              // 순서만 먼저 보여 주고, 이유·방법·과목별 팁은 펼쳐서 본다.
              Theme(
                data: Theme.of(context)
                    .copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 6),
                  expandedCrossAxisAlignment: CrossAxisAlignment.start,
                  title: Text(
                    '이유와 공부 방법 보기'
                    '${g['reference'] == true ? ' · 참고용' : ''}',
                    style: TextStyle(fontSize: 13, color: blue),
                  ),
                  children: [
                    Text(
                      g['orderReason'] as String? ?? '',
                      style: const TextStyle(fontSize: 13, height: 1.6),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      g['method'] as String? ?? '',
                      style: const TextStyle(fontSize: 13, height: 1.6),
                    ),
                    for (final t in rows(g['tips']))
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          '· ${t['subject']}: ${t['tip']}',
                          style: const TextStyle(fontSize: 13, height: 1.6),
                        ),
                      ),
                    const SizedBox(height: 6),
                    HelpText('근거: ${g['sampleLabel']}'),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            HelpText(found['notice'] as String? ?? ''),
          ],
        ),
      ),
    );
  }
}
