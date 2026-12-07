import 'package:flutter/material.dart';

import '../data/api.dart';
import '../data/models.dart';
import 'design.dart';
import 'pace_colors.dart';
import 'schedule_editor.dart';

/// 계획을 저장할 때 묻는다: 바로 사용(true) · 목록에만 추가(false) · 취소(null).
Future<bool?> askPlanSave(BuildContext context, PassApi api) async =>
    (await askPlanSaveNamed(context, api))?.activate;

/// [12-02] 저장 확인 + 계획 이름. 이름을 비워 두면 [suggested](자격증 이름)로 저장된다.
/// 돌려주는 name 은 사용자가 직접 적었을 때만 값이 있다.
Future<({bool activate, String? name})?> askPlanSaveNamed(
  BuildContext context,
  PassApi api, {
  String? suggested,

  /// 지금 쓰는 계획의 이름. 있으면 "바로 사용" 때 그 계획이 화면에서 내려간다는 안내에 넣는다.
  String? currentName,
}) async {
  final field = TextEditingController();
  try {
    final activate = await showDialog<bool>(
      context: context,
      builder: (c) {
        Widget dialog() {
          final blocked = api.timerBlocksPlanChanges;
          return AlertDialog(
            scrollable: true,
            title: Text('계획 저장'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: ValueKey('plan-name-field'),
                  controller: field,
                  maxLength: 40,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: '계획 이름',
                    hintText: suggested ?? '학습계획',
                    helperText: '비워 두면 "${suggested ?? '학습계획'}"',
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  blocked
                      ? '타이머 기록 정리 전에는 바로 사용 불가 · 목록에는 추가 가능\n\n'
                            '$planTimerBlockedMessage'
                      : currentName == null || currentName.trim().isEmpty
                      ? '바로 사용: 홈·달력·타이머가 이 계획으로 전환, 쓰던 계획은 보관함으로 이동'
                      : '바로 사용: 지금 계획 "$currentName"은 홈·달력·타이머에서 내려가 보관함으로 이동 '
                            '(보관함에서 다시 사용 가능)\n'
                            '목록에만 추가: 지금 계획 그대로 사용',
                  style: TextStyle(fontSize: 13, height: 1.5, color: muted),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c), child: Text('취소')),
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text('목록에만 추가'),
              ),
              FilledButton(
                onPressed: blocked ? null : () => Navigator.pop(c, true),
                child: Text('바로 사용'),
              ),
            ],
          );
        }

        final timer = api.planTimer;
        return timer == null
            ? dialog()
            : ListenableBuilder(listenable: timer, builder: (_, _) => dialog());
      },
    );
    if (activate == null) return null;
    final name = field.text.trim();
    return (activate: activate, name: name.isEmpty ? null : name);
  } finally {
    // 닫히는 애니메이션이 끝난 뒤에 정리한다.
    WidgetsBinding.instance.addPostFrameCallback((_) => field.dispose());
  }
}

/// [12-02] 계획 이름 앞에 붙는 표시: 상담 AI 가 짠 계획에만 AI 아이콘.
Widget planNameText(String name, {required bool ai, TextStyle? style}) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    if (ai)
      Padding(
        padding: EdgeInsets.only(right: 6, top: 3),
        child: Icon(
          Icons.auto_awesome,
          size: (style?.fontSize ?? 15) + 1,
          color: blue,
          semanticLabel: 'AI가 짠 계획',
        ),
      ),
    Expanded(child: Text(name, style: style)),
  ],
);

enum _PlanAction { activate, rename, delete }

/// 저장한 계획을 열고, 사용할 계획을 바꾸거나 삭제한다.
class PlanListScreen extends StatefulWidget {
  final PassApi api;

  /// 사용 중인 계획이 바뀌거나 계획을 지웠을 때 (홈·학습계획 새로고침용).
  final VoidCallback? onChanged;
  PlanListScreen(this.api, {super.key, this.onChanged});
  @override
  State<PlanListScreen> createState() => _PlanListScreenState();
}

class _PlanListScreenState extends State<PlanListScreen> {
  late Future<List<PlanSummary>> plans = widget.api.plans();
  int? busy;
  String? error;

  Future<void> reload() async {
    setState(() {
      plans = widget.api.plans();
    });
    try {
      await plans;
    } catch (_) {
      // 목록 영역이 오류와 다시 시도 버튼을 보여 준다.
    }
  }

  Future<void> _run(PlanSummary plan, Future<void> Function() work) async {
    if (busy != null) return;
    setState(() {
      busy = plan.id;
      error = null;
    });
    try {
      await work();
      widget.onChanged?.call();
      if (mounted) await reload();
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  Future<void> use(PlanSummary plan) => _run(plan, () async {
    await widget.api.usePlan(plan.id);
    if (mounted) toast(context, '이 계획을 사용해요. 쓰던 계획은 목록에 보관했어요.');
  });

  Future<void> remove(PlanSummary plan) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('이 계획을 삭제할까요?'),
        content: Text(
          '${plan.name}\n\n날짜별 할 일까지 함께 지워지고 되돌릴 수 없어요.'
          '${plan.active ? '\n지금 사용 중인 계획이라, 지우면 사용 중인 계획이 없어집니다.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text('취소'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: Text('삭제'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _run(plan, () async {
      await widget.api.deletePlan(plan.id);
      if (mounted) toast(context, '계획을 삭제했어요.');
    });
  }

  /// [12-02] 계획 이름 바꾸기.
  Future<void> rename(PlanSummary plan) async {
    final field = TextEditingController(text: plan.name);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('계획 이름 바꾸기'),
        content: TextField(
          key: ValueKey('plan-rename-field'),
          controller: field,
          autofocus: true,
          maxLength: 40,
          decoration: InputDecoration(labelText: '계획 이름'),
          onSubmitted: (value) => Navigator.pop(c, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text('취소')),
          FilledButton(
            onPressed: () => Navigator.pop(c, field.text),
            child: Text('저장'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => field.dispose());
    final cleaned = name?.trim() ?? '';
    if (cleaned.isEmpty || cleaned == plan.name || !mounted) return;
    await _run(plan, () async {
      await widget.api.renamePlan(plan.id, cleaned);
      if (mounted) toast(context, '계획 이름 변경 완료');
    });
  }

  void openSchedule(PlanSummary plan) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _PlanScheduleScreen(
          widget.api,
          plan,
          onChanged: () {
            if (!mounted) return;
            widget.onChanged?.call();
            reload();
          },
        ),
      ),
    );
  }

  Widget _tile(PlanSummary plan) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Semantics(
        hint: '계획 일정 보기',
        child: ListTile(
          contentPadding: EdgeInsets.fromLTRB(12, 8, 4, 8),
          onTap: busy == plan.id ? null : () => openSchedule(plan),
          title: planNameText(
            plan.name,
            ai: plan.ai,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: plan.active ? 17 : 15,
              height: 1.35,
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (plan.active) ...[
                  Builder(
                    builder: (context) {
                      final colors = PaceColors.of(context);
                      return StatusTag(
                        '사용 중',
                        color: colors.onBrand,
                        background: colors.brand,
                      );
                    },
                  ),
                  const SizedBox(height: 5),
                ],
                HelpText('${isoDay(plan.start)} ~ ${isoDay(plan.end)}'),
                HelpText(
                  '${plan.days}일 배정 · ${durationLabel(plan.totalMinutes)}',
                ),
              ],
            ),
          ),
          trailing: PopupMenuButton<_PlanAction>(
            tooltip: '${plan.name} 더보기',
            enabled: busy == null,
            icon: Icon(Icons.more_horiz_rounded),
            onSelected: (action) => switch (action) {
              _PlanAction.activate => use(plan),
              _PlanAction.rename => rename(plan),
              _PlanAction.delete => remove(plan),
            },
            itemBuilder: (context) => [
              if (!plan.active)
                PopupMenuItem(
                  value: _PlanAction.activate,
                  child: Text('이 계획 사용'),
                ),
              PopupMenuItem(value: _PlanAction.rename, child: Text('이름 바꾸기')),
              PopupMenuItem(
                value: _PlanAction.delete,
                child: Text(
                  '삭제',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            ],
          ),
        ),
      ),
      if (busy == plan.id) LinearProgressIndicator(semanticsLabel: '처리하는 중'),
    ],
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('저장한 계획')),
    body: SafeArea(
      child: FutureBuilder<List<PlanSummary>>(
        future: plans,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done && !snap.hasData) {
            return Center(child: CircularProgressIndicator());
          }
          final list = snap.data ?? <PlanSummary>[];
          final active = list.where((plan) => plan.active);
          final archived = list.where((plan) => !plan.active).toList();
          return ScrollBody(
            refresh: reload,
            children: [
              if (error != null) AlertText(error!),
              if (snap.hasError)
                EmptyPanel(
                  Icons.cloud_off_outlined,
                  '계획 목록을 불러오지 못했어요',
                  friendly(snap.error!),
                  action: '다시 시도',
                  onTap: reload,
                )
              else if (list.isEmpty)
                EmptyPanel(
                  Icons.calendar_month_outlined,
                  '아직 저장한 계획이 없어요',
                  '학습계획 만들기나 학습 상담에서 계획을 만들어 저장해 보세요.',
                )
              else ...[
                if (active.isNotEmpty) ...[
                  Heading('사용 중인 계획'),
                  for (final plan in active)
                    Material(
                      key: ValueKey('active-plan-card-${plan.id}'),
                      color: PaceColors.of(context).surface,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: _tile(plan),
                    ),
                ] else
                  HelpText('사용 중인 계획이 없어요. 더보기에서 사용할 계획을 고를 수 있어요.'),
                if (archived.isNotEmpty) ...[
                  Heading('보관한 계획'),
                  for (final (index, plan) in archived.indexed) ...[
                    if (index > 0) const Divider(height: 1),
                    _tile(plan),
                  ],
                ],
              ],
            ],
          );
        },
      ),
    ),
  );
}

/// 목록의 계획 한 건: 날짜별 할 일.
class _PlanScheduleScreen extends StatefulWidget {
  final PassApi api;
  final PlanSummary summary;
  final VoidCallback onChanged;
  const _PlanScheduleScreen(this.api, this.summary, {required this.onChanged});
  @override
  State<_PlanScheduleScreen> createState() => _PlanScheduleScreenState();
}

class _PlanScheduleScreenState extends State<_PlanScheduleScreen> {
  late Future<SavedPlan> plan = widget.api.plan(widget.summary.id);

  Future<void> edit(SavedPlan plan, {StudyTask? task}) async {
    final result = await showScheduleEditor(
      context,
      widget.api,
      plan,
      task: task,
    );
    if (result == null || !mounted) return;
    final refreshed = widget.api.plan(widget.summary.id);
    setState(() {
      this.plan = refreshed;
    });
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('계획 일정')),
    body: SafeArea(
      child: FutureBuilder<SavedPlan>(
        future: plan,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return ScrollBody(
              children: [
                EmptyPanel(
                  Icons.cloud_off_outlined,
                  '일정을 불러오지 못했어요',
                  friendly(snap.error!),
                  action: '다시 시도',
                  onTap: () => setState(() {
                    plan = widget.api.plan(widget.summary.id);
                  }),
                ),
              ],
            );
          }
          final p = snap.data!;
          final keys = p.byDay.keys.toList()..sort();
          return WidthLimit(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              itemCount: keys.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.name,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 6),
                        HelpText(
                          '${isoDay(p.start)} – ${isoDay(p.end)} · '
                          '공부하는 날 ${keys.length}일 · 총 ${durationLabel(p.totalMinutes)}',
                        ),
                        if (p.canEditSchedule)
                          TextButton.icon(
                            onPressed: () => edit(p),
                            icon: const Icon(
                              Icons.date_range_outlined,
                              size: 18,
                            ),
                            label: const Text('계획 기간 수정'),
                          )
                        else if (p.byDay.isNotEmpty)
                          Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: HelpText(scheduleServerMessage),
                          ),
                      ],
                    ),
                  );
                }
                final date = DateTime.parse(keys[i - 1]);
                final tasks = p.on(date);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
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
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            Text(
                              durationLabel(
                                tasks.fold(0, (n, t) => n + t.minutes),
                              ),
                              style: TextStyle(
                                color: blue,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        for (final t in tasks)
                          Row(
                            children: [
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: HelpText(
                                    '${t.exam.isEmpty ? '' : '${t.exam} · '}${t.subject} · ${t.minutes}분',
                                  ),
                                ),
                              ),
                              if (canEditTask(p, t))
                                Tooltip(
                                  message: '${t.subject} 날짜·배정시간 수정',
                                  child: TextButton(
                                    onPressed: () => edit(p, task: t),
                                    child: const Text('수정'),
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
          );
        },
      ),
    ),
  );
}
