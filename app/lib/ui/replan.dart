import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'design.dart';
import 'pace_colors.dart';

/// 홈에 뜨는 재편성 추천: 계획이 많이 밀렸을 때 남은 일정을 다시 짜 보라고 알린다.
class ReplanCard extends StatelessWidget {
  final ReplanAdvice advice;
  final VoidCallback? onOpen, onLater;
  ReplanCard(this.advice, {super.key, this.onOpen, this.onLater});
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 12),
    child: Semantics(
      container: true,
      label: '일정 재편성 추천',
      child: Pane(
        color: PaceColors.of(context).warningSurface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.update_rounded,
                  size: 19,
                  color: PaceColors.of(context).warning,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '계획 지연 · 일정 재편성 추천',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ),
              ],
            ),
            SizedBox(height: 8),
            Text(
              '어제까지 계획한 ${durationLabel(advice.dueMinutes)} 중 '
              '${durationLabel(advice.doneMinutes)} 기록 · '
              '밀린 ${durationLabel(advice.behindMinutes)} (전체 계획의 ${advice.percent}%)',
              style: TextStyle(fontSize: 13, height: 1.55),
            ),
            SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(onPressed: onOpen, child: Text('다시 짠 일정 보기')),
                TextButton(onPressed: onLater, child: Text('나중에')),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

/// 다시 짠 일정을 확인하고 받아들인다. 받아들이면 true 로 닫힌다.
class ReplanScreen extends StatefulWidget {
  final PassApi api;
  final ReplanAdvice advice;

  /// [12-02] 사용자가 "밀린 학습" 카드에서 직접 고른 재편성 (추천 기준에 못 미쳐도 받아들일 수 있다).
  final bool force;
  ReplanScreen(this.api, this.advice, {super.key, this.force = false});
  @override
  State<ReplanScreen> createState() => _ReplanScreenState();
}

class _ReplanScreenState extends State<ReplanScreen> {
  bool busy = false;
  String? error;

  Future<void> accept() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.acceptReplan(force: widget.force);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.advice, plan = a.proposal;
    final days = [...plan.days]
      ..sort((x, y) => (x['date'] as String).compareTo(y['date'] as String));
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: Text('일정 재편성')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: WidthLimit(
                  child: ListView.builder(
                    padding: EdgeInsets.fromLTRB(20, 12, 20, 20),
                    itemCount: days.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) return _summary(a, plan, days);
                      final day = days[i - 1];
                      final date = DateTime.parse(day['date'] as String);
                      return Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: Pane(
                          padding: 15,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${shortDay(date)} (${weekdays[date.weekday - 1]})',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    durationLabel(
                                      day['allocatedMinutes'] as int,
                                    ),
                                    style: TextStyle(
                                      color: blue,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              for (final t in rows(day['allocations']))
                                Padding(
                                  padding: EdgeInsets.only(top: 8),
                                  child: Text.rich(
                                    TextSpan(
                                      style: TextStyle(
                                        color: muted,
                                        fontSize: 13,
                                        height: 1.55,
                                      ),
                                      children: [
                                        TextSpan(
                                          text:
                                              "${t['certificationName'] ?? ''} · ",
                                        ),
                                        TextSpan(
                                          text: t['subjectName'] as String,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        TextSpan(
                                          text: " · ${t['minutes']}분",
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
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
                    },
                  ),
                ),
              ),
              StickyActions('이 일정으로 바꾸기', accept, busy: busy, error: error),
            ],
          ),
        ),
      ),
    );
  }

  Widget _summary(ReplanAdvice a, Preview plan, List<Json> days) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        a.keepsToday ? '오늘은 그대로, 내일부터 재배정' : '남은 공부 오늘부터 재배정',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w800,
          letterSpacing: -.8,
          height: 1.35,
        ),
      ),
      SizedBox(height: 8),
      Text(a.planName, style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 12),
      Pane(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            HelpText('다시 배정할 공부량'),
            SizedBox(height: 6),
            Text(
              durationLabel(plan.requiredMinutes),
              style: TextStyle(
                fontSize: 33,
                fontWeight: FontWeight.w800,
                letterSpacing: -1,
              ),
            ),
            SizedBox(height: 8),
            HelpText(
              days.isEmpty
                  ? '배정된 날짜 없음'
                  : '${shortDay(DateTime.parse(days.first['date'] as String))} – '
                        '${shortDay(DateTime.parse(days.last['date'] as String))} · 공부하는 날 ${days.length}일',
            ),
            const SizedBox(height: 10),
            Divider(height: 1, color: PaceColors.of(context).divider),
            const SizedBox(height: 10),
            HelpText(
              '어제까지 계획 ${durationLabel(a.dueMinutes)} · 기록 ${durationLabel(a.doneMinutes)}\n'
              '밀린 시간 ${durationLabel(a.behindMinutes)} (전체의 ${a.percent}%)',
            ),
          ],
        ),
      ),
      if (plan.missingMinutes > 0)
        AlertText(
          '원래 끝내려던 날까지 ${durationLabel(plan.missingMinutes)} 배정 불가 · '
          '하루 시간 늘리기 또는 끝낼 날짜 늦추기 필요',
        ),
      SizedBox(height: 8),
      HelpText(
        a.keepsToday
            ? '오늘 일정과 학습기록을 유지하고, 공부한 시간을 제외한 남은 분량을 내일부터 나눠요. 이전 계획은 목록에 보관해요.'
            : '요일과 하루 학습시간을 유지하고, 공부한 시간을 제외한 분량을 다시 나눠요. 학습기록과 이전 계획은 그대로 보관해요.',
      ),
      Heading('다시 짠 일정'),
    ],
  );
}
