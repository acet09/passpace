// Chat plan card pieces: the calculated plan result view (PlanResult) and its shared text styles (Note, strong).

import 'package:flutter/material.dart';

import '../data/chat_plan.dart';
import '../data/models.dart';
import 'design.dart';

const strong = TextStyle(fontWeight: FontWeight.w700, fontSize: 14);

class Note extends StatelessWidget {
  final String text;
  const Note(this.text, {super.key});
  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: muted, fontSize: 13, height: 1.5));
}

class PlanResult extends StatelessWidget {
  final ChatPlanReply reply;
  final ChatPlanSetup setup;
  final Json request;
  final VoidCallback? onSave;
  const PlanResult(
    this.reply,
    this.setup, {
    super.key,
    required this.request,
    required this.onSave,
  });

  static String _hours(num minutes) => (minutes / 60).toStringAsFixed(1);

  Widget _day(Json day) {
    final date = DateTime.parse(day['date'] as String);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${shortDay(date)} (${weekdays[date.weekday - 1]}) · '
            '${day['allocatedMinutes']}/${day['availableMinutes']}분',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          ),
          for (final a in rows(day['allocations']))
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Note(
                '- ${a['certificationName'] ?? ''} / ${a['subjectName']}: ${a['minutes']}분',
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final plan = reply.plan, days = plan.days;
    final picked = (request['studyWeekdays'] as List)
        .map((d) => weekdays[(d as int) - 1])
        .join('·');
    final budget = setup.budgetHours;
    final spare = budget == null ? 0 : budget * 60 - plan.requiredMinutes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 14),
        SelectableText(
          reply.answer,
          style: const TextStyle(fontSize: 13, height: 1.6),
        ),
        const SizedBox(height: 8),
        Note('선택 학습 요일: $picked · 선택하지 않은 요일에는 공부를 배정하지 않습니다.'),
        if (budget != null) ...[
          const SizedBox(height: 6),
          Note(
            spare >= 0
                ? '전체 $budget시간 중 기본 학습 추정 ${_hours(plan.requiredMinutes)}시간을 배정했습니다. '
                      '남은 ${_hours(spare)}시간은 복습 예산이며 아직 날짜별 계획에는 배정하지 않았습니다.'
                : '전체 $budget시간 예산보다 추정 학습량이 ${_hours(-spare)}시간 많습니다. 시험일까지 추가 시간이 필요합니다.',
          ),
        ],
        const SizedBox(height: 16),
        Text('날짜별 계획 (${days.length}일)', style: strong),
        if (days.isEmpty) const Note('배정된 날짜가 없어요.'),
        for (final day in days.take(7)) _day(day),
        if (days.length > 7)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            shape: const Border(),
            collapsedShape: const Border(),
            expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
            title: Text(
              '나머지 일정 ${days.length - 7}일 펼치기',
              style: const TextStyle(fontSize: 13),
            ),
            children: [for (final day in days.skip(7)) _day(day)],
          ),
        const SizedBox(height: 14),
        PrimaryAction(
          setup.saved ? '학습계획에 넣기 완료' : '이 계획을 학습계획에 넣기',
          onSave,
          busy: setup.saving,
        ),
        if (setup.saveNote != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(liveRegion: true, child: Note(setup.saveNote!)),
          ),
        // 부족 안내는 서버가 만든 문장을 그대로 보여 준다.
        if (plan.shortageAdvice != null)
          AlertText([plan.shortageAdvice!, ...plan.shortageDetails].join('\n')),
        const SizedBox(height: 10),
        const Note('30분 단위로 배정해요. 기출·복습 시간은 따로 넣지 않았고, 시험일은 임시 날짜일 수 있어요.'),
      ],
    );
  }
}
