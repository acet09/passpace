part of 'pace_insights.dart';

typedef _TrendMetric = ({InsightsSubject subject, int minutes, int linked});

class _TrendDay {
  const _TrendDay(
    this.day,
    this.goal,
    this.subjects,
    this.linkedMinutes, {
    required this.future,
    required this.past,
  });

  final StudyDay day;
  final int? goal;
  final List<_TrendMetric>? subjects;
  final int? linkedMinutes;
  final bool future, past;

  double? get rate => future || (goal ?? 0) <= 0 || linkedMinutes == null
      ? null
      : 100 * linkedMinutes! / goal!;

  String status(bool rateMode) {
    if (future) return '미래 날짜';
    if (!rateMode) return day.minutes == 0 ? '학습기록 없음' : '';
    if (goal == null) return past ? '과거 계획 조회 불가' : '계획 조회 불가';
    if (goal == 0) return '계획 없음';
    if (linkedMinutes == null) return '달성률 확인 불가';
    final difference = linkedMinutes! - goal!;
    if (difference == 0) return '목표 달성';
    return '${durationLabel(difference.abs())} ${difference > 0 ? '초과' : '부족'}';
  }

  List<InsightsSubject> slices(bool rateMode) => [
    for (final metric in subjects ?? const <_TrendMetric>[])
      if (!rateMode || metric.linked > 0)
        (
          id: metric.subject.id,
          name: metric.subject.name,
          color: metric.subject.color,
          minutes: rateMode ? metric.linked : metric.minutes,
        ),
  ];
}

List<_TrendDay> _trendDays(
  StudyStats stats,
  DateTime today,
  Map<DateTime, List<StudyTask>> planned,
  bool planReady,
  List<InsightsSubjectRecords>? history,
) {
  final tasksByDate = {
    for (final entry in planned.entries)
      entry.key: entry.value.map((task) => task.id).nonNulls.toSet(),
  };
  final breakdown = <DateTime, List<_TrendMetric>>{};
  for (final group in history ?? const <InsightsSubjectRecords>[]) {
    final durations = <DateTime, (int, int)>{
      // [12-06 병합] 서버가 날짜별로 합친 값이 있으면 기록 없이 그대로 쓴다.
      for (final MapEntry(:key, :value) in group.daily?.entries ?? const [])
        key: (value.minutes, value.onPlan),
    };
    for (final record in group.daily == null
        ? group.records
        : const <StudyRecord>[]) {
      final date = record.date;
      final (minutes, linked) = durations[date] ?? (0, 0);
      durations[date] = (
        minutes + record.minutes,
        linked +
            (tasksByDate[date]?.contains(record.taskId) == true
                ? record.minutes
                : 0),
      );
    }
    for (final entry in durations.entries) {
      (breakdown[entry.key] ??= []).add((
        subject: group.subject,
        minutes: entry.value.$1,
        linked: entry.value.$2,
      ));
    }
  }

  return stats.days.map((day) {
    final past = day.date.isBefore(today);
    final tasks = planned[day.date];
    final goal = tasks?.isNotEmpty == true
        ? tasks!.fold<int>(0, (sum, task) => sum + task.minutes)
        : planReady && !past
        ? 0
        : null;
    final slices = breakdown[day.date] ?? const <_TrendMetric>[];
    final confirmed =
        slices.fold(0, (sum, it) => sum + it.minutes) == day.minutes &&
        (history != null || day.minutes == 0);
    return _TrendDay(
      day,
      goal,
      confirmed ? slices : null,
      day.minutes == 0
          ? 0
          : confirmed && tasks?.every((task) => task.id != null) == true
          ? slices.fold<int>(0, (sum, it) => sum + it.linked)
          : null,
      future: day.date.isAfter(today),
      past: past,
    );
  }).toList();
}

String _rateLabel(double rate) {
  if (rate > 0 && rate < 1) return '1% 미만';
  if (rate != 100 && rate.round() == 100) {
    return '${rate.toStringAsFixed(1)}%';
  }
  return '${rate.round()}%';
}

class _InsightsTrend extends StatefulWidget {
  const _InsightsTrend({
    required this.stats,
    required this.today,
    required this.planned,
    required this.planReady,
    required this.subjectRecords,
    required this.subjectRecordsFailed,
    required this.initialComparison,
    required this.onMode,
    required this.initialDate,
    required this.onDate,
    required this.animateEntry,
  });

  final StudyStats stats;
  final DateTime today;
  final Map<DateTime, List<StudyTask>> planned;
  final bool planReady, subjectRecordsFailed, initialComparison, animateEntry;
  final List<InsightsSubjectRecords>? subjectRecords;
  final ValueChanged<bool> onMode;
  final DateTime? initialDate;
  final ValueChanged<DateTime> onDate;

  @override
  State<_InsightsTrend> createState() => _InsightsTrendState();
}

class _InsightsTrendState extends State<_InsightsTrend>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();
  late final AnimationController _intro = AnimationController(vsync: this);
  late List<_TrendDay> _days = _readDays();
  late int _index = _initialIndex();
  late bool _rateMode = widget.initialComparison;
  bool _showAllSubjects = false;
  StudyStats? _animatedStats;
  double _cellWidth = 48;

  List<_TrendDay> _readDays() => _trendDays(
    widget.stats,
    widget.today,
    widget.planned,
    widget.planReady,
    widget.subjectRecords,
  );

  int _initialIndex() {
    final index = _days.indexWhere((it) => it.day.date == widget.initialDate);
    return index < 0 ? _days.length - 1 : index;
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialDate != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reveal(_index, animate: false);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _animate();
  }

  @override
  void didUpdateWidget(covariant _InsightsTrend oldWidget) {
    super.didUpdateWidget(oldWidget);
    _days = _readDays();
    if (oldWidget.stats.start != widget.stats.start ||
        oldWidget.stats.end != widget.stats.end) {
      _index = _days.length - 1;
      _showAllSubjects = false;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    _animate();
  }

  void _animate() {
    if (!widget.animateEntry || MediaQuery.disableAnimationsOf(context)) {
      _intro.value = 1;
    } else if (!identical(_animatedStats, widget.stats)) {
      _intro.duration = const Duration(milliseconds: 380);
      _intro.forward(from: 0);
    }
    _animatedStats = widget.stats;
  }

  void _changeMode(bool rateMode) {
    if (_rateMode == rateMode) return;
    setState(() {
      _rateMode = rateMode;
      _showAllSubjects = false;
    });
    widget.onMode(rateMode);
    if (!MediaQuery.disableAnimationsOf(context)) {
      _intro.duration = const Duration(milliseconds: 240);
      _intro.forward(from: 0);
    }
  }

  void _move(int index) {
    _select(index);
    _reveal(index);
  }

  void _reveal(int index, {bool animate = true}) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final center = (_days.length - index - .5) * _cellWidth;
    final target = (center - position.viewportDimension / 2).clamp(
      0.0,
      position.maxScrollExtent,
    );
    final duration = _motion(context, 200);
    if (!animate || duration == Duration.zero) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(target, duration: duration, curve: Curves.easeOutCubic);
    }
  }

  void _select(int index) {
    if (_index == index) return;
    setState(() {
      _index = index;
      _showAllSubjects = false;
    });
    widget.onDate(_days[index].day.date);
  }

  @override
  void dispose() {
    _intro.dispose();
    _scroll.dispose();
    super.dispose();
  }

  int _step() {
    if (_rateMode) {
      final peak = _days.fold<double>(
        100,
        (max, it) => math.max(max, it.rate ?? 0),
      );
      for (final unit in [50, 100, 150, 200, 300, 500, 750, 1000]) {
        if (peak * 1.08 <= 3 * unit) return unit;
      }
      return (peak * 1.08 / 3000).ceil() * 1000;
    }
    final peak = _days.fold(
      0,
      (max, it) => it.future ? max : math.max(max, it.day.minutes),
    );
    for (final unit in [10, 15, 30, 45, 60, 90, 120, 180, 240, 360, 480]) {
      if (peak <= 3 * unit) return unit;
    }
    return (peak / 180).ceil() * 60;
  }

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final selection = _days[_index];
    final step = _step();
    final showRateKey = _rateMode && _days.any((day) => (day.rate ?? 0) == 0);
    return _InsightSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TrendHeader(rateMode: _rateMode, change: _changeMode),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _TrendSelection(day: selection, rateMode: _rateMode),
              ),
              IconButton(
                tooltip: '추세 이전 날짜',
                onPressed: _index == 0 ? null : () => _move(_index - 1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              IconButton(
                tooltip: '추세 다음 날짜',
                onPressed: _index == _days.length - 1
                    ? null
                    : () => _move(_index + 1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: 13),
          LayoutBuilder(
            builder: (context, box) {
              final scaler = MediaQuery.textScalerOf(context);
              final axisWidth = math.min(box.maxWidth * .31, scaler.scale(55));
              final fittedWidth = (box.maxWidth - axisWidth) / _days.length;
              _cellWidth = _days.length <= 7 && fittedWidth >= 30
                  ? fittedWidth
                  : math.max(48, fittedWidth);
              final plotHeight = math.max(176.0, scaler.scale(52) * 2.8);
              final inset = scaler.scale(8);
              final graphHeight = plotHeight - inset * 2;
              final ceiling = step * 3;
              double y(int value) => graphHeight * (1 - value / ceiling);
              final ticks = [
                for (final value in [ceiling, step * 2, step, 0])
                  if (!_rateMode ||
                      (y(value) - y(100)).abs() >= scaler.scale(16))
                    value,
                if (_rateMode) 100,
              ];
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: axisWidth,
                    height: plotHeight,
                    child: Stack(
                      children: [
                        for (final value in ticks)
                          Positioned(
                            top: y(value),
                            left: 0,
                            right: 4,
                            height: inset * 2,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _rateMode ? '$value%' : durationLabel(value),
                                  key: _rateMode
                                      ? ValueKey(('insights-rate-tick', value))
                                      : null,
                                  semanticsLabel: _rateMode && value == 100
                                      ? '목표 100퍼센트'
                                      : null,
                                  style: _caption(colors).copyWith(
                                    color: _rateMode && value >= 100
                                        ? colors.actionText
                                        : null,
                                    fontWeight: _rateMode && value == 100
                                        ? FontWeight.w800
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: inset,
                          height: graphHeight,
                          child: CustomPaint(
                            painter: _TrendGuides(
                              grid: colors.divider,
                              targetFraction: _rateMode ? 100 / ceiling : null,
                            ),
                          ),
                        ),
                        SizedBox(
                          height: plotHeight + scaler.scale(32),
                          child: ListView.builder(
                            key: const ValueKey('insights-trend-scroll'),
                            reverse: true,
                            controller: _scroll,
                            scrollDirection: Axis.horizontal,
                            itemExtent: _cellWidth,
                            itemCount: _days.length,
                            itemBuilder: (context, reverseIndex) {
                              final index = _days.length - 1 - reverseIndex;
                              final day = _days[index];
                              return _TrendBar(
                                key: ValueKey(
                                  'insights-trend-${isoDay(day.day.date)}',
                                ),
                                day: day,
                                plotHeight: graphHeight,
                                inset: inset,
                                width: math.min(31, _cellWidth * .62),
                                ceiling: ceiling,
                                rateMode: _rateMode,
                                selected: index == _index,
                                progress: _intro,
                                select: () => _select(index),
                                showMonth: index == 0 || day.day.date.day == 1,
                              );
                            },
                          ),
                        ),
                        if (_rateMode)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: inset + y(100) - .75,
                            height: 1.5,
                            child: IgnorePointer(
                              child: CustomPaint(
                                key: const ValueKey('insights-rate-target'),
                                painter: _TrendTarget(colors.textSecondary),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
          if (showRateKey)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('0% 반영 기록 없음 · – 산출 불가', style: _caption(colors)),
            ),
          if (!selection.future)
            _TrendBreakdown(
              date: selection.day.date,
              subjects: !_rateMode || selection.rate != null
                  ? selection.slices(_rateMode)
                  : const [],
              expanded: _showAllSubjects,
              toggle: () =>
                  setState(() => _showAllSubjects = !_showAllSubjects),
              note: _rateMode
                  ? '해당 날짜의 계획에 연결된 기록만 반영'
                  : selection.day.minutes > 0 && selection.subjects == null
                  ? widget.subjectRecords == null &&
                            !widget.subjectRecordsFailed
                        ? '과목별 기록 확인 중'
                        : '과목별 기록을 확인할 수 없어요'
                  : null,
            ),
        ],
      ),
    );
  }
}

class _TrendSelection extends StatelessWidget {
  const _TrendSelection({required this.day, required this.rateMode});

  final _TrendDay day;
  final bool rateMode;

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final caption = _caption(colors);
    final rate = rateMode ? day.rate : null;
    final status = day.status(rateMode);
    final showTime = !day.future && !rateMode;
    return Semantics(
      liveRegion: true,
      child: AnimatedSwitcher(
        duration: _motion(context, 180),
        layoutBuilder: (current, previous) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [...previous, ?current],
        ),
        child: Column(
          key: ValueKey((
            day.day.date,
            rateMode,
            day.day.minutes,
            day.goal,
            rate,
          )),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_dated(day.day.date), style: caption),
            const SizedBox(height: 3),
            if (showTime)
              _InsightTime(
                day.day.minutes,
                textKey: const ValueKey('insights-selected-time'),
              )
            else if (rate != null)
              _TrendAttainment(day: day, rate: rate, status: status)
            else
              Text(
                status,
                key: const ValueKey('insights-selected-rate'),
                style: TextStyle(
                  color: colors.text,
                  fontSize: 15,
                  height: 1.15,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            if (showTime && status.isNotEmpty)
              Text(status, style: caption)
            else if (rateMode &&
                rate == null &&
                !day.future &&
                day.day.minutes > 0)
              Text('공부시간 ${durationLabel(day.day.minutes)}', style: caption),
          ],
        ),
      ),
    );
  }
}

class _TrendAttainment extends StatelessWidget {
  const _TrendAttainment({
    required this.day,
    required this.rate,
    required this.status,
  });

  final _TrendDay day;
  final double rate;
  final String status;

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final caption = _caption(colors);
    final label = _rateLabel(rate);
    final percent = label.endsWith('%');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 9,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text.rich(
              TextSpan(
                text: percent ? label.substring(0, label.length - 1) : label,
                children: [
                  if (percent)
                    const TextSpan(text: '%', style: TextStyle(fontSize: 19)),
                ],
              ),
              key: const ValueKey('insights-selected-rate'),
              style: TextStyle(
                color: rate >= 100 ? colors.actionText : colors.text,
                fontSize: 30,
                height: 1.08,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(status, style: caption),
          ],
        ),
        const SizedBox(height: 4),
        Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: durationLabel(day.linkedMinutes!),
                style: TextStyle(
                  color: colors.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              TextSpan(text: ' / ${durationLabel(day.goal!)} 목표'),
            ],
          ),
          semanticsLabel:
              '실제 ${durationLabel(day.linkedMinutes!)}, 목표 ${durationLabel(day.goal!)}',
          style: caption,
        ),
      ],
    );
  }
}

class _TrendHeader extends StatelessWidget {
  const _TrendHeader({required this.rateMode, required this.change});

  final bool rateMode;
  final ValueChanged<bool> change;

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tabs = ViewSwitch(
      selected: rateMode ? 1 : 0,
      selectedForeground: dark ? colors.text : colors.actionText,
      indicatorColor: colors.brand,
      options: [
        ViewSwitchOption(
          '공부시간',
          const ValueKey('insights-mode-actual'),
          () => change(false),
        ),
        ViewSwitchOption(
          '달성률',
          const ValueKey('insights-mode-rate'),
          () => change(true),
        ),
      ],
    );
    final title = Text('학습 추세', style: _heading(colors));
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final tabWidth = math.max(142.0, scaler.scale(145));
        if (constraints.maxWidth < tabWidth + scaler.scale(88)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              SizedBox(width: tabWidth, child: tabs),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: title),
            SizedBox(width: tabWidth, child: tabs),
          ],
        );
      },
    );
  }
}

class _TrendBar extends StatelessWidget {
  const _TrendBar({
    super.key,
    required this.day,
    required this.plotHeight,
    required this.inset,
    required this.width,
    required this.ceiling,
    required this.rateMode,
    required this.selected,
    required this.progress,
    required this.select,
    required this.showMonth,
  });

  final _TrendDay day;
  final double plotHeight, inset, width;
  final int ceiling;
  final bool rateMode, selected, showMonth;
  final Animation<double> progress;
  final VoidCallback select;

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final rate = rateMode ? day.rate : null;
    final value = day.future
        ? 0.0
        : rateMode
        ? rate ?? 0.0
        : day.day.minutes.toDouble();
    final slices = value > 0 ? day.slices(rateMode) : const <InsightsSubject>[];
    final label = day.future
        ? '미래 날짜'
        : rateMode
        ? (rate == null ? day.status(true) : _rateLabel(rate))
        : day.day.minutes > 0
        ? durationLabel(day.day.minutes)
        : '학습기록 없음';
    return Semantics(
      button: true,
      selected: selected,
      label: '${_dated(day.day.date)}, $label',
      onTap: select,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: select,
        excludeFromSemantics: true,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.only(top: inset),
              child: SizedBox(
                height: plotHeight,
                child: value <= 0
                    ? rateMode
                          ? Align(
                              alignment: Alignment.bottomCenter,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: ExcludeSemantics(
                                  child: Text(
                                    rate == 0 ? '0%' : '–',
                                    key: const ValueKey('insights-rate-empty'),
                                    style: _caption(colors)
                                        .copyWith(fontSize: 11),
                                  ),
                                ),
                              ),
                            )
                          : null
                    : Align(
                        alignment: Alignment.bottomCenter,
                        child: AnimatedBuilder(
                          animation: progress,
                          builder: (_, child) {
                            final height =
                                plotHeight *
                                value /
                                ceiling *
                                Curves.easeOutCubic.transform(progress.value);
                            return SizedBox(
                              key: const ValueKey('insights-trend-bar'),
                              height: height,
                              width: width,
                              child: ClipRRect(
                                borderRadius: BorderRadius.vertical(
                                  top: Radius.circular(
                                    math.min(4.5, height / 2),
                                  ),
                                ),
                                child: child,
                              ),
                            );
                          },
                          child: slices.isEmpty
                              ? ColoredBox(color: colors.scheduleMarker)
                              : Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final slice in slices.reversed)
                                      Expanded(
                                        flex: slice.minutes,
                                        child: ColoredBox(
                                          key: ValueKey((
                                            'insights-trend-slice',
                                            slice.id,
                                          )),
                                          color:
                                              slice.color ??
                                              colors.scheduleMarker,
                                        ),
                                      ),
                                  ],
                                ),
                        ),
                      ),
              ),
            ),
            SizedBox(height: inset + 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                showMonth
                    ? '${day.day.date.month}/${day.day.date.day}'
                    : '${day.day.date.day}',
                style: _caption(colors).copyWith(
                  color: selected ? colors.text : colors.textSecondary,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 4),
            AnimatedContainer(
              duration: _motion(context, 180),
              curve: Curves.easeOutCubic,
              height: 2,
              width: selected ? 15 : 0,
              decoration: BoxDecoration(
                color: colors.goalRingFill,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrendGuides extends CustomPainter {
  const _TrendGuides({required this.grid, required this.targetFraction});

  final Color grid;
  final double? targetFraction;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final fraction in [0.0, 1 / 3, 2 / 3, 1.0]) {
      if (targetFraction case final target?
          when (target - fraction).abs() * size.height < 3) {
        continue;
      }
      final y = size.height * (1 - fraction);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_TrendGuides oldDelegate) =>
      oldDelegate.grid != grid || oldDelegate.targetFraction != targetFraction;
}

class _TrendTarget extends CustomPainter {
  const _TrendTarget(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.25;
    final y = size.height / 2;
    for (var x = 0.0; x < size.width; x += 9) {
      canvas.drawLine(
        Offset(x, y),
        Offset(math.min(size.width, x + 5), y),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TrendTarget oldDelegate) => oldDelegate.color != color;
}

class _TrendBreakdown extends StatelessWidget {
  const _TrendBreakdown({
    required this.date,
    required this.subjects,
    required this.expanded,
    required this.toggle,
    required this.note,
  });

  final DateTime date;
  final List<InsightsSubject> subjects;
  final bool expanded;
  final VoidCallback toggle;
  final String? note;

  @override
  Widget build(BuildContext context) {
    if (subjects.isEmpty && note == null) return const SizedBox.shrink();
    final colors = _tones(context);
    final caption = _caption(colors);
    const previewCount = 2;
    final hidden = subjects.length - previewCount;
    return Column(
      key: const ValueKey('insights-trend-breakdown'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (subjects.isNotEmpty) ...[
          Divider(height: 1, color: colors.divider),
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '${shortDay(date)} 학습 내역',
                    style: caption.copyWith(
                      color: colors.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              if (hidden > 0)
                Semantics(
                  expanded: expanded,
                  child: TextButton(
                    key: const ValueKey('insights-trend-subjects'),
                    onPressed: toggle,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.textSecondary,
                      padding: const EdgeInsets.only(left: 8),
                      minimumSize: const Size(48, 36),
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    child: Text(
                      expanded ? '접기' : '더 보기 +$hidden',
                      style: caption,
                    ),
                  ),
                ),
            ],
          ),
          for (final subject
              in expanded ? subjects : subjects.take(previewCount))
            _TrendSubjectLabel(subject),
        ],
        if (note case final text?)
          Padding(
            padding: EdgeInsets.only(top: subjects.isEmpty ? 0 : 6),
            child: Text(text, style: caption),
          ),
      ],
    );
  }
}

class _TrendSubjectLabel extends StatelessWidget {
  const _TrendSubjectLabel(this.subject);

  final InsightsSubject subject;

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final caption = _caption(colors);
    return Padding(
      key: ValueKey(('insights-trend-detail', subject.id)),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: subject.color ?? colors.scheduleMarker,
              borderRadius: BorderRadius.circular(2),
            ),
            child: const SizedBox.square(dimension: 9),
          ),
          const SizedBox(width: 7),
          Expanded(
            flex: 5,
            child: Text(subject.name, style: caption.copyWith(fontSize: 13)),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 3,
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Text(
                durationLabel(subject.minutes),
                textAlign: TextAlign.end,
                style: caption.copyWith(
                  color: colors.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
