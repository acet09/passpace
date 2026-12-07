import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/plan_comparison.dart';
import 'design.dart';
import 'pace_colors.dart';

class PlanComparisonSummary extends StatelessWidget {
  final PlanComparison comparison;
  final bool feasible;
  PlanComparisonSummary(this.comparison, {super.key, required this.feasible});
  @override
  Widget build(BuildContext context) {
    final c = comparison;
    return Pane(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            !c.hasPrevious ? '첫 학습계획' : '지금 쓰는 계획과 비교',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          SizedBox(height: 9),
          if (!c.hasPrevious)
            HelpText(
              feasible
                  ? '바로 사용으로 저장하면 총 ${durationLabel(c.afterMinutes)}의 일정이 시작돼요.'
                  : '계산한 일정의 미리보기예요.',
            )
          else ...[
            LayoutBuilder(
              builder: (context, b) {
                final values = [
                  _Total('지금 계획 총 시간', c.beforeMinutes),
                  _Total('새 계획 총 시간', c.afterMinutes, emphasized: true),
                ];
                if (b.maxWidth < 250 ||
                    MediaQuery.textScalerOf(context).scale(14) > 20) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [values[0], SizedBox(height: 12), values[1]],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: values[0]),
                    SizedBox(width: 10),
                    Expanded(child: values[1]),
                  ],
                );
              },
            ),
            SizedBox(height: 9),
            HelpText('계획 전체 기간에 배정된 시간의 합'),
            SizedBox(height: 10),
            if (c.changes.isEmpty)
              HelpText('날짜·시험·과목별 배정 시간이 같아요.')
            else
              OutlinedButton.icon(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => _ComparisonDetails(c, feasible: feasible),
                  ),
                ),
                icon: Icon(Icons.compare_arrows_rounded, size: 20),
                label: Text('변경 상세 ${c.changes.length}건 보기'),
              ),
          ],
        ],
      ),
    );
  }
}

class _Total extends StatelessWidget {
  final String label;
  final int value;
  final bool emphasized;
  _Total(this.label, this.value, {this.emphasized = false});
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: EdgeInsets.all(13),
    decoration: BoxDecoration(
      color: emphasized ? pale : paper,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(
        color: emphasized ? PaceColors.of(context).brand : line,
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(color: emphasized ? blue : muted, fontSize: 13),
        ),
        SizedBox(height: 7),
        Text(
          durationLabel(value),
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 21,
            color: emphasized ? blue : ink,
          ),
        ),
      ],
    ),
  );
}

class _ComparisonDetails extends StatelessWidget {
  final PlanComparison comparison;
  final bool feasible;
  _ComparisonDetails(this.comparison, {required this.feasible});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('계획 변경 상세')),
    body: SafeArea(
      child: WidthLimit(
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 28),
          itemCount: comparison.changes.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: EdgeInsets.only(bottom: 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PlanComparisonSummaryHeader(comparison),
                    SizedBox(height: 10),
                    HelpText(
                      feasible
                          ? '바로 사용으로 저장하면 아래 변경사항이 반영돼요.'
                          : '아래는 미리보기에서 비교한 내용이에요.',
                    ),
                  ],
                ),
              );
            }
            final change = comparison.changes[i - 1];
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Pane(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            change.key.date,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        StatusTag(
                          change.label,
                          color: change.after == 0 ? amber : blue,
                          background: change.after == 0 ? pal.warm : pale,
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    HelpText(change.key.exam),
                    Text(
                      change.key.subject,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 5,
                      children: [
                        Text(
                          '현재 ${durationLabel(change.before)}',
                          style: TextStyle(fontSize: 14, color: muted),
                        ),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 17,
                          color: muted,
                        ),
                        Text(
                          '변경 후 ${durationLabel(change.after)}',
                          style: TextStyle(
                            fontSize: 14,
                            color: blue,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

class PlanComparisonSummaryHeader extends StatelessWidget {
  final PlanComparison comparison;
  const PlanComparisonSummaryHeader(this.comparison, {super.key});
  @override
  Widget build(BuildContext context) => Text(
    '추가 ${comparison.added} · 제외 ${comparison.removed} · 시간 변경 ${comparison.adjusted}',
    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
  );
}
