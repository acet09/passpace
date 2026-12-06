import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/api.dart';
import '../data/chat_plan.dart';
import '../data/models.dart';
import 'chat_plan.dart';
import 'design.dart';
import 'pace_colors.dart';

class ChatScreen extends StatefulWidget {
  final PassApi api;

  /// 채팅 안에서 만든 계획을 저장했을 때 (홈·학습계획 새로고침용).
  final VoidCallback? onPlanSaved;
  ChatScreen(this.api, {super.key, this.onPlanSaved});
  @override
  State<ChatScreen> createState() => ChatScreenState();
}

class _Turn {
  final String question;
  Reply? reply;
  ChatPlanSetup? plan;
  String? planError, planNote;
  bool planLoading = false, planRetry = false;
  final key = GlobalKey();
  _Turn(this.question);
}

class ChatScreenState extends State<ChatScreen> {
  final turns = <_Turn>[];
  final draft = TextEditingController(), scroll = ScrollController();
  final planInputs = ChatPlanInputs();
  int? conversation;
  bool busy = false;
  String? error;
  @override
  void dispose() {
    draft.dispose();
    scroll.dispose();
    planInputs.dispose();
    super.dispose();
  }

  void prepareQuestion(String question) {
    draft.text = draft.text.trim().isEmpty
        ? question
        : '${draft.text}\n$question';
    draft.selection = TextSelection.collapsed(offset: draft.text.length);
  }

  void bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) {
        scroll.animateTo(
          scroll.position.maxScrollExtent,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // 계획 카드는 길어서 맨 아래 대신 질문부터 보이게 올린다.
  void _reveal(_Turn turn) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = turn.key.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(
        target,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> send([String? preset]) async {
    final text = (preset ?? draft.text).trim();
    if (busy || text.isEmpty) return;
    final turn = _Turn(text);
    FocusScope.of(context).unfocus();
    setState(() {
      turns.add(turn);
      busy = true;
      error = null;
      draft.clear();
    });
    bottom();
    try {
      // 가장 최근에 연 계획 카드의 상태를 함께 보낸다 → 서버가 "주말은 빼줘" 같은 조정 요청을 읽는다.
      final card = turns
          .map((t) => t.plan)
          .whereType<ChatPlanSetup>()
          .lastOrNull;
      final reply = await widget.api.chat(
        text,
        conversation,
        plan: card == null || card.busy ? null : card.cardState(planInputs),
      );
      if (!mounted) return;
      setState(() {
        turn.reply = reply;
        conversation = reply.conversation;
      });
      if (reply.notice == autoPlanNotice) {
        await _openPlan(turn);
      } else if (reply.planChange case final change? when card != null) {
        await _applyChange(turn, card, change);
      } else if (!reply.llm) {
        // 서버가 질문을 읽지 못했으면(상담 도우미 꺼짐·실패 → 기본 안내) 앱이 요일만 직접 읽는다.
        // AI 가 읽고 바꿀 것이 없다고 답한 질문("주말에 몰아서 해도 될까요?")은 건드리지 않는다.
        _applyWeekdays(turn);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          turns.remove(turn);
          error = friendly(e);
          draft.text = text;
        });
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (turn.plan == null) {
          bottom();
        } else {
          _reveal(turn);
        }
      }
    }
  }

  /// 서버가 읽은 조정 요청(시간·요일·기간·과목 이해도)을 카드에 반영하고, 입력이 끝난 카드면 바로 다시 계산한다.
  /// 카드는 이 답변 아래로 옮겨, 조정한 말 바로 밑에서 바뀐 계획을 보게 한다.
  Future<void> _applyChange(
    _Turn turn,
    ChatPlanSetup card,
    PlanChange change,
  ) async {
    if (!card.apply(change, planInputs)) return;
    // 바뀐 카드를 이 답변 바로 아래로 옮겨 보여 준다 (위로 올라가 찾지 않아도 되게).
    setState(() {
      for (final earlier in turns) {
        if (earlier.plan == card && earlier != turn) {
          earlier
            ..plan = null
            ..planNote = '이 계획 카드는 조정한 답변 아래로 옮겼어요.';
        }
      }
      turn.plan = card;
    });
    final id = conversation;
    if (card.current(planInputs) != null || id == null) {
      setState(() => turn.planNote = '계획 카드에 반영했어요. 남은 질문에 답하면 계산할 수 있어요.');
      return;
    }
    try {
      final request = card.buildRequest(planInputs);
      setState(() {
        card.busy = true;
        card.error = null;
      });
      final result = await widget.api.previewChat(request, id);
      card
        ..request = request
        ..result = result
        ..saved = false
        ..saveNote = null;
      turn.planNote = '계획 카드를 바뀐 값으로 다시 계산했어요.';
    } catch (e) {
      turn.planNote = '계획 카드에 반영했지만 다시 계산하지 못했어요: ${friendly(e)}';
    } finally {
      card.busy = false;
      if (mounted) setState(() {});
    }
  }

  /// 계획 카드를 연 뒤 "화요일은 안 돼"처럼 요일만 다시 말하면 열려 있는 카드의 공부 요일을 바꾼다.
  void _applyWeekdays(_Turn turn) {
    if (!turns.any((t) => t.plan != null)) return;
    // "평일 1시간, 주말 3시간"처럼 요일마다 다른 시간을 말했으면 요일별 시간으로 바꾼다.
    final perDay = weekdayMinutesInMessage(turn.question);
    if (perDay != null) {
      planInputs.update(() {
        planInputs.split = false;
        planInputs.byWeekday = true;
        planInputs.setDayMinutes(perDay);
      });
      final text = [
        for (final day in perDay.keys.toList()..sort())
          '${weekdays[day - 1]} ${durationLabel(perDay[day]!)}',
      ].join(' · ');
      setState(
        () => turn.planNote =
            '요일별 공부시간을 바꿨어요: $text. '
            '위 계획 카드에서 다시 계산하면 반영됩니다.',
      );
      return;
    }
    final days = weekdaysInMessage(turn.question);
    if (days == null) return;
    planInputs.update(() {
      planInputs.weekdays
        ..clear()
        ..addAll(days);
      // 요일별 시간을 쓰는 중이면 안 되는 요일의 시간을 지운다.
      planInputs.dayMinutes.removeWhere((day, _) => !days.contains(day));
    });
    setState(
      () => turn.planNote =
          '공부 요일을 바꿨어요: ${weekdayNames(days)}. '
          '위 계획 카드에서 다시 계산하면 이 요일에만 배정됩니다.',
    );
  }

  /// 서버가 계획 입력을 요청한 답변: 과목 목록을 읽어 같은 대화 안에 계획 카드를 연다.
  Future<void> _openPlan(_Turn turn) async {
    if (turn.planLoading) return;
    setState(() {
      turn.planLoading = true;
      turn.planError = null;
    });
    try {
      // 목록을 못 읽은 경우에만 다시 시도할 수 있다. 질문 자체의 문제는 다시 열어도 같다.
      turn.planRetry = true;
      final catalog = await widget.api.catalog();
      turn.planRetry = false;
      turn.plan = ChatPlanSetup.from(
        turn.question,
        catalog,
        planInputs,
        dayInSeoul(),
        goals: turn.reply?.planGoals,
        goalMinutes: turn.reply?.planGoalMinutes,
      );
    } catch (e) {
      turn.planError = e is ApiError ? e.message : '과목 목록을 불러오지 못했어요.';
    } finally {
      turn.planLoading = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> newChat() async {
    if (busy) {
      toast(context, '답변을 받은 뒤 새 대화를 열 수 있어요.');
      return;
    }
    if (turns.isEmpty && draft.text.isEmpty) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('새 대화를 시작할까요?'),
        content: Text('화면에 표시된 대화와 작성 중인 질문을 지웁니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text('새 대화'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      setState(() {
        turns.clear();
        draft.clear();
        conversation = null;
        error = null;
      });
    }
  }

  /// [12-02] 지난 대화 목록을 열고, 고른 대화를 화면에 다시 불러와 이어서 묻는다.
  /// 저장된 것은 질문과 답변 글뿐이라 계획 카드는 다시 열리지 않는다.
  Future<void> openHistory() async {
    if (busy) {
      toast(context, '답변을 받은 뒤 지난 대화를 열 수 있어요.');
      return;
    }
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) => _HistorySheet(widget.api, current: conversation),
    );
    if (picked == null || !mounted) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final messages = await widget.api.conversationMessages(picked);
      if (!mounted) return;
      final loaded = <_Turn>[];
      for (final m in messages) {
        final text = (m['content'] as String? ?? '').trim();
        if (text.isEmpty) continue;
        if (m['role'] == 'user') {
          loaded.add(_Turn(text));
        } else if (loaded.isNotEmpty && loaded.last.reply == null) {
          loaded.last.reply = Reply.past(picked, text);
        } else {
          // 질문 없이 이어진 답변(계획 계산 요약 등)
          loaded.add(_Turn('')..reply = Reply.past(picked, text));
        }
      }
      setState(() {
        turns
          ..clear()
          ..addAll(loaded);
        draft.clear();
        conversation = picked;
      });
      bottom();
    } catch (e) {
      if (mounted) setState(() => error = friendly(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> copy(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) toast(context, '복사했어요.');
  }

  OutlineInputBorder _composeBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(15),
    borderSide: BorderSide(color: color),
  );

  @override
  Widget build(BuildContext context) => WidthLimit(
    child: Column(
      children: [
        Expanded(
          child: ListView(
            controller: scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(20, 14, 20, 18),
            children: [
              if (turns.isEmpty)
                Entrance(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      PageTitle(
                        '무엇이 궁금한가요?',
                        description: '공부 방법, 내 진행 상황, 계획 조정을 물어보세요.',
                      ),
                      SizedBox(height: 12),
                      for (final q in [
                        'SQLD는 어떤 과목부터 공부할까요?',
                        'SQLD 응시료와 합격 기준을 알려 주세요.',
                        '비전공인데 데이터 쪽으로 가려면 어떤 자격증이 좋을까요?',
                        '내 학습계획, 지금 잘 따라가고 있나요?',
                        '최근 일주일 공부를 요약해 주세요.',
                      ])
                        Material(
                          color: Colors.transparent,
                          shape: Border(bottom: BorderSide(color: line)),
                          child: InkWell(
                            onTap: () => send(q),
                            child: Padding(
                              padding: EdgeInsets.symmetric(vertical: 14),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      q,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        height: 1.5,
                                      ),
                                    ),
                                  ),
                                  SizedBox(width: 8),
                                  Icon(
                                    Icons.arrow_outward_rounded,
                                    size: 17,
                                    color: muted,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              for (final turn in turns) ...[
                if (turn.question.isEmpty)
                  SizedBox(key: turn.key, height: 10)
                else
                  Align(
                    key: turn.key,
                    alignment: Alignment.centerRight,
                    child: Container(
                      margin: EdgeInsets.only(left: 40, top: 14, bottom: 18),
                      padding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: pale,
                        borderRadius: BorderRadius.only(
                          topLeft: Radius.circular(15),
                          topRight: Radius.circular(15),
                          bottomLeft: Radius.circular(15),
                          bottomRight: Radius.circular(4),
                        ),
                      ),
                      child: SelectableText(
                        turn.question,
                        style: TextStyle(
                          color: ink,
                          fontSize: 14,
                          height: 1.55,
                        ),
                      ),
                    ),
                  ),
                if (turn.reply case final r?)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        margin: EdgeInsets.only(top: 4),
                        decoration: BoxDecoration(
                          color: PaceColors.of(context).brand,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: CustomPaint(
                          painter: MarkPainter(PaceColors.of(context).onBrand),
                        ),
                      ),
                      SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'PASS PACE',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    r.past
                                        ? '지난 답변'
                                        : r.llm
                                        ? 'AI 상담 답변'
                                        : '기본 학습 안내',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: muted,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '답변 복사',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => copy(r.answer),
                                  icon: Icon(
                                    Icons.content_copy_rounded,
                                    size: 16,
                                    color: muted,
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              padding: EdgeInsets.fromLTRB(13, 12, 13, 12),
                              decoration: BoxDecoration(
                                color: surface,
                                border: Border.all(color: line),
                                borderRadius: BorderRadius.only(
                                  topLeft: Radius.circular(4),
                                  topRight: Radius.circular(15),
                                  bottomLeft: Radius.circular(15),
                                  bottomRight: Radius.circular(15),
                                ),
                              ),
                              child: SelectableText(
                                r.answer,
                                style: TextStyle(fontSize: 14, height: 1.7),
                              ),
                            ),
                            // [12-02] 자격증을 추천한 답변: 추천한 시험의 계획을 바로 만들 수 있는 버튼
                            if (r.notice != autoPlanNotice &&
                                (r.planGoals ?? []).isNotEmpty) ...[
                              SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  for (final goal in r.planGoals!)
                                    OutlinedButton.icon(
                                      onPressed: busy
                                          ? null
                                          : () => send('$goal 계획 짜줘'),
                                      icon: Icon(
                                        Icons.event_note_rounded,
                                        size: 16,
                                      ),
                                      label: Text('$goal 계획 만들기'),
                                    ),
                                ],
                              ),
                            ],
                            if ((r.notice ?? '').trim().isNotEmpty &&
                                r.notice != autoPlanNotice) ...[
                              SizedBox(height: 14),
                              Divider(),
                              SizedBox(height: 12),
                              HelpText(r.notice!),
                            ],
                            if (r.sources.isNotEmpty)
                              ExpansionTile(
                                tilePadding: EdgeInsets.zero,
                                title: Text(
                                  '참고 출처',
                                  style: TextStyle(fontSize: 12),
                                ),
                                children: r.sources
                                    .map(
                                      (s) => ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: SelectableText(
                                          s,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: blue,
                                          ),
                                        ),
                                        trailing: IconButton(
                                          tooltip: '출처 주소 복사',
                                          onPressed: () => copy(s),
                                          icon: Icon(
                                            Icons.content_copy_rounded,
                                            size: 16,
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                if (turn.plan case final plan?)
                  ChatPlanCard(
                    widget.api,
                    plan,
                    planInputs,
                    conversation: () =>
                        turns.contains(turn) ? conversation : null,
                    onSaved: widget.onPlanSaved,
                    onAsk: () => send('이 계획 결과를 설명해 주세요. 부족하면 어떻게 조정하면 좋을까요?'),
                  ),
                if (turn.planNote case final note?)
                  Padding(
                    padding: EdgeInsets.only(top: 10),
                    child: Semantics(
                      liveRegion: true,
                      child: Pane(
                        color: pale,
                        padding: 14,
                        child: Text(
                          note,
                          style: TextStyle(fontSize: 13, height: 1.5),
                        ),
                      ),
                    ),
                  ),
                if (turn.planError case final message?) ...[
                  AlertText(message),
                  if (turn.planRetry)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: turn.planLoading
                            ? null
                            : () => _openPlan(turn),
                        child: Text('계획 입력 다시 열기'),
                      ),
                    ),
                ],
              ],
              if (busy)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 15),
                  child: Pane(
                    child: Row(
                      children: [
                        SizedBox.square(
                          dimension: 17,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '질문에 맞는 답변을 준비하고 있어요.',
                            style: TextStyle(color: muted, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (error != null) AlertText(error!),
            ],
          ),
        ),
        Material(
          color: surface,
          shape: Border(top: BorderSide(color: line)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(19, 10, 19, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: TextField(
                    controller: draft,
                    enabled: !busy,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: '궁금한 학습 내용을 입력하세요',
                      hintStyle: TextStyle(color: muted, fontSize: 14),
                      border: _composeBorder(line),
                      enabledBorder: _composeBorder(line),
                      disabledBorder: _composeBorder(line),
                      focusedBorder: _composeBorder(blue),
                    ),
                    textInputAction: TextInputAction.newline,
                  ),
                ),
                SizedBox(width: 8),
                ListenableBuilder(
                  listenable: draft,
                  builder: (_, _) => IconButton.filled(
                    tooltip: '질문 보내기',
                    onPressed: busy || draft.text.trim().isEmpty
                        ? null
                        : () => send(),
                    style: IconButton.styleFrom(
                      minimumSize: Size(48, 50),
                      backgroundColor: PaceColors.of(context).brand,
                      foregroundColor: PaceColors.of(context).onBrand,
                      disabledBackgroundColor: rail,
                      disabledForegroundColor: muted,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                    icon: Icon(Icons.arrow_upward_rounded),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// [12-02] 지난 대화 목록 (최근 순). 대화를 누르면 그 대화의 번호를 돌려준다.
class _HistorySheet extends StatefulWidget {
  final PassApi api;
  final int? current;
  _HistorySheet(this.api, {this.current});
  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  late Future<List<Json>> list = widget.api.conversations();

  static String _when(Object? value) {
    final at = DateTime.tryParse(value as String? ?? '');
    return at == null
        ? ''
        : '${at.month}월 ${at.day}일 ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .7,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '지난 대화',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            SizedBox(height: 4),
            HelpText('대화를 누르면 다시 열어 이어서 물어볼 수 있어요.'),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder<List<Json>>(
                future: list,
                builder: (context, found) {
                  if (found.hasError) {
                    return Column(
                      children: [
                        AlertText(friendly(found.error!)),
                        TextButton(
                          onPressed: () =>
                              setState(() => list = widget.api.conversations()),
                          child: const Text('다시 불러오기'),
                        ),
                      ],
                    );
                  }
                  if (!found.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final items = found.data!;
                  if (items.isEmpty) {
                    return Center(child: HelpText('아직 저장된 대화가 없어요.'));
                  }
                  return ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final c = items[i];
                      final id = c['conId'] as int;
                      final title = (c['title'] as String? ?? '').trim();
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          title.isEmpty ? '제목 없는 대화' : title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '${_when(c['lastMessageAt'])} · 메시지 ${c['messageCount']}개'
                          '${id == widget.current ? ' · 지금 보는 대화' : ''}',
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          color: muted,
                        ),
                        onTap: () => Navigator.pop(context, id),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
