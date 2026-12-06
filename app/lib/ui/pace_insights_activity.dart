part of 'pace_insights.dart';

enum _ActivityBand {
  none('없음', '기록 없음'),
  short('1~29분'),
  halfHour('30~59분'),
  hour('60~119분', '1시간에서 1시간 59분'),
  twoHours('2시간 이상');

  const _ActivityBand(this.label, [this.spoken]);

  final String label;
  final String? spoken;

  static _ActivityBand forMinutes(int? minutes) => switch (minutes) {
    null || 0 => none,
    < 30 => short,
    < 60 => halfHour,
    < 120 => hour,
    _ => twoHours,
  };
}

class _InsightsActivity extends StatefulWidget {
  const _InsightsActivity({
    required this.stats,
    required this.today,
    required this.read,
    required this.retry,
    required this.initialSelection,
    required this.onSelection,
  });

  final StudyStats stats;
  final DateTime today;
  final InsightsRangeReader read;
  final void Function(DateTime, DateTime) retry;
  final DateTime initialSelection;
  final ValueChanged<DateTime> onSelection;

  @override
  State<_InsightsActivity> createState() => _InsightsActivityState();
}

class _InsightsActivityState extends State<_InsightsActivity> {
  static const _darkActivityTints = [
    Color(0xff345c50),
    // Keep the middle tone dark enough for the light date label.
    Color(0xff477861),
    Color(0xff8fbd62),
  ];

  late var _month = DateTime(_selected.year, _selected.month);
  late var _selected = widget.initialSelection;
  int _direction = 0;

  void _moveMonth(int direction) {
    setState(() {
      _direction = direction;
      _month = DateTime(_month.year, _month.month + direction);
      _selected =
          _month.year == widget.today.year && _month.month == widget.today.month
          ? widget.today
          : _month;
    });
    widget.onSelection(_selected);
  }

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final last = DateTime(_month.year, _month.month + 1, 0);
    final through = last.isAfter(widget.today) ? widget.today : last;
    final matches =
        !widget.stats.start.isAfter(_month) &&
        !widget.stats.end.isBefore(through);
    final future = matches ? null : widget.read(_month, through);
    final activeMonth = DateTime(widget.today.year, widget.today.month);
    final colorTones = Theme.of(context).brightness == Brightness.dark
        ? [colors.surfaceSecondary, ..._darkActivityTints, colors.brand]
        : const [
            Color(0xffe8edf4),
            Color(0xffedf6d8),
            Color(0xffdfefaf),
            Color(0xffcfe982),
            Color(0xffb5d952),
          ];

    return _InsightSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('학습 활동', style: _heading(colors)),
          Row(
            children: [
              IconButton(
                tooltip: '활동 이전 달',
                onPressed: _month == DateTime(1000)
                    ? null
                    : () => _moveMonth(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Text(
                  '${_month.year}년 ${_month.month}월',
                  key: const ValueKey('insights-activity-month'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: colors.text,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              IconButton(
                tooltip: '활동 다음 달',
                onPressed: _month == activeMonth ? null : () => _moveMonth(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          FutureBuilder<StudyStats>(
            future: future,
            builder: (context, snapshot) {
              final activity = matches
                  ? widget.stats
                  : snapshot.connectionState == ConnectionState.done
                  ? snapshot.data
                  : null;
              final values = {
                for (final day in activity?.days ?? <StudyDay>[])
                  day.date: day.minutes,
              };
              final selectedTime = values[_selected];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (snapshot.hasError && !matches)
                    TextButton(
                      onPressed: () => widget.retry(_month, through),
                      child: const Text('월간 활동을 불러오지 못했어요 · 다시 시도'),
                    )
                  else if (activity == null)
                    LinearProgressIndicator(
                      color: colors.goalRingFill,
                      backgroundColor: colors.divider,
                      semanticsLabel: '월간 활동 불러오는 중',
                    ),
                  ClipRect(
                    child: AnimatedSwitcher(
                      duration: _motion(context, 225),
                      switchInCurve: Curves.easeOutCubic,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.topCenter,
                        children: [if (activity != null) ...previous, ?current],
                      ),
                      transitionBuilder: (child, animation) => SlideTransition(
                        position: Tween<Offset>(
                          begin: Offset(_direction * .075, 0),
                          end: Offset.zero,
                        ).animate(animation),
                        child: FadeTransition(opacity: animation, child: child),
                      ),
                      child: _calendar(values, last.day, colorTones),
                    ),
                  ),
                  const SizedBox(height: 11),
                  _ActivityLegend(tones: colorTones),
                  const SizedBox(height: 14),
                  Divider(height: 1, color: colors.divider),
                  const SizedBox(height: 10),
                  Semantics(
                    liveRegion: true,
                    child: AnimatedSwitcher(
                      duration: _motion(context, 170),
                      layoutBuilder: (current, previous) => Stack(
                        alignment: AlignmentDirectional.centerStart,
                        children: [...previous, ?current],
                      ),
                      child: Column(
                        key: ValueKey((
                          _selected,
                          selectedTime,
                          snapshot.hasError,
                        )),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_dated(_selected), style: _caption(colors)),
                          const SizedBox(height: 3),
                          Text(
                            _selected.isAfter(widget.today)
                                ? '미래 날짜'
                                : selectedTime == null
                                ? snapshot.hasError
                                      ? '조회할 수 없어요'
                                      : '학습시간 확인 중'
                                : selectedTime == 0
                                ? '학습기록 없음'
                                : '${durationLabel(selectedTime)} 학습',
                            key: const ValueKey('insights-activity-selected'),
                            style: _heading(colors).copyWith(fontSize: 17),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _calendar(Map<DateTime, int> values, int days, List<Color> tones) {
    final colors = _tones(context);
    final firstIndex = _month.weekday - 1;
    final weeks = ((days + firstIndex) / 7).ceil();
    return Column(
      key: ValueKey(_month),
      children: [
        Row(
          children: [
            for (final day in weekdays)
              Expanded(
                child: Center(child: Text(day, style: _caption(colors))),
              ),
          ],
        ),
        const SizedBox(height: 6),
        for (var week = 0; week < weeks; week++)
          Row(
            children: [
              for (var weekday = 0; weekday < 7; weekday++)
                Expanded(
                  child: _cell(
                    week * 7 + weekday - firstIndex + 1,
                    days,
                    values,
                    tones,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _cell(
    int day,
    int days,
    Map<DateTime, int> values,
    List<Color> tones,
  ) {
    if (day < 1 || day > days) return const SizedBox(height: 48);
    final date = DateTime(_month.year, _month.month, day);
    final minutes = values[date];
    final future = date.isAfter(widget.today);
    final today = date == widget.today;
    final selected = date == _selected;
    final colors = _tones(context);
    final band = _ActivityBand.forMinutes(minutes);
    final background = future || minutes == null
        ? Colors.transparent
        : tones[band.index];
    final luminance = background.computeLuminance() + .05;
    final lightInk = PaceColors.dark.text;
    final darkInk = colors.onBrand;
    final ink = band == _ActivityBand.none
        ? (future ? colors.textSecondary : colors.text)
        : luminance / (darkInk.computeLuminance() + .05) >= 4.5
        ? darkInk
        : lightInk;
    final radius = BorderRadius.circular(7);
    return Semantics(
      button: true,
      selected: selected,
      label:
          '${_dated(date)}${today ? ', 오늘' : ''}, '
          '${future
              ? '미래 날짜'
              : minutes == null
              ? '조회 중 또는 조회 불가'
              : minutes == 0
              ? '학습기록 없음'
              : durationLabel(minutes)}',
      child: InkWell(
        key: ValueKey('insights-activity-${isoDay(date)}'),
        onTap: () {
          setState(() => _selected = date);
          widget.onSelection(date);
        },
        borderRadius: radius,
        child: ExcludeSemantics(
          child: SizedBox(
            height: 48,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: AnimatedContainer(
                duration: _motion(context, 160),
                decoration: BoxDecoration(
                  borderRadius: radius,
                  color: background,
                  border: selected && !future
                      ? Border.all(color: colors.outline, width: 1.3)
                      : null,
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$day',
                          style: _caption(colors).copyWith(
                            color: ink,
                            fontWeight: today || selected
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    if (today && !selected || future && selected)
                      Positioned(
                        bottom: 5,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: ink,
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: const SizedBox(width: 7, height: 2),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityLegend extends StatelessWidget {
  const _ActivityLegend({required this.tones});

  final List<Color> tones;

  @override
  Widget build(BuildContext context) {
    final caption = _caption(_tones(context));
    final spoken = _ActivityBand.values
        .map((band) => band.spoken ?? band.label)
        .join(', ');
    return Semantics(
      label: '활동량 기준. $spoken',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('학습량', style: caption.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final band in _ActivityBand.values)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: tones[band.index],
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const SizedBox(height: 12),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            band.label,
                            textAlign: TextAlign.center,
                            style: caption,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
