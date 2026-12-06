part of 'pace_insights.dart';

class _InsightsSubjects extends StatefulWidget {
  const _InsightsSubjects({
    required this.total,
    required this.subjects,
    this.failure,
    this.animateEntry = true,
  });

  final int total;
  final List<InsightsSubject>? subjects;
  final Widget? failure;
  final bool animateEntry;

  @override
  State<_InsightsSubjects> createState() => _InsightsSubjectsState();
}

class _InsightsSubjectsState extends State<_InsightsSubjects> {
  static const _diameter = 196.0;
  static const _stroke = 22.0;
  Object? _selected, _previousSelection;

  void _select(InsightsSubject subject) => setState(() {
    _previousSelection = _selected;
    _selected = _selected == subject.id ? null : subject.id;
  });

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final subjects = widget.subjects;
    final confirmed =
        subjects != null &&
        subjects.fold(0, (sum, subject) => sum + subject.minutes) ==
            widget.total;
    final selected = subjects
        ?.where((subject) => subject.id == _selected)
        .firstOrNull;
    final tone = colors.scheduleMarker;

    return Column(
      key: const ValueKey('study-subject-breakdown'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('과목별 공부시간', style: _heading(colors)),
        const SizedBox(height: 10),
        if (widget.failure case final failure?)
          failure
        else if (subjects == null)
          Text('과목별 공부시간 확인 중', style: _caption(colors))
        else ...[
          if (confirmed)
            Center(
              child: SizedBox.square(
                dimension: _diameter,
                child: GestureDetector(
                  key: const ValueKey('insights-donut'),
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapUp: (details) {
                    final center =
                        details.localPosition -
                        const Offset(_diameter / 2, _diameter / 2);
                    const ringRadius = (_diameter - _stroke) / 2 - 2;
                    if ((center.distance - ringRadius).abs() > 22) return;
                    final ratio =
                        ((math.atan2(center.dy, center.dx) + math.pi / 2) %
                            (2 * math.pi)) /
                        (2 * math.pi);
                    var end = 0;
                    for (final subject in subjects) {
                      end += subject.minutes;
                      if (ratio < end / widget.total) {
                        _select(subject);
                        break;
                      }
                    }
                  },
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      TweenAnimationBuilder<double>(
                        key: ValueKey(
                          Object.hashAll(
                            subjects.map((it) => (it.id, it.minutes)),
                          ),
                        ),
                        tween: Tween(begin: 0.0, end: 1.0),
                        duration: widget.animateEntry
                            ? _motion(context, 520)
                            : Duration.zero,
                        curve: Curves.easeOutCubic,
                        builder: (_, sweep, _) => TweenAnimationBuilder<double>(
                          key: ValueKey(selected?.id),
                          tween: Tween(begin: 0.0, end: 1.0),
                          duration: _motion(context, 180),
                          curve: Curves.easeOut,
                          builder: (_, emphasis, _) => CustomPaint(
                            size: const Size.square(_diameter),
                            painter: _DonutPainter(
                              subjects: subjects,
                              total: widget.total,
                              selected: selected?.id,
                              previousSelection: _previousSelection,
                              progress: sweep,
                              emphasis: emphasis,
                              stroke: _stroke,
                              neutral: tone,
                              surface: colors.canvas,
                              track: colors.divider,
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        liveRegion: true,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(
                            maxWidth: 120,
                            maxHeight: 118,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: SizedBox(
                              width: 120,
                              child: AnimatedSwitcher(
                                duration: _motion(context, 180),
                                child: Column(
                                  key: ValueKey((
                                    selected?.id,
                                    selected?.minutes ?? widget.total,
                                  )),
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      selected?.name ?? '총 학습시간',
                                      key: const ValueKey(
                                        'insights-donut-label',
                                      ),
                                      style: _caption(colors),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 4),
                                    _InsightTime(
                                      selected?.minutes ?? widget.total,
                                      size: 23,
                                      center: true,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (subjects.isNotEmpty)
            Text('총 시간과 과목별 기록을 아직 대조할 수 없어요.', style: _caption(colors))
          else
            Text('이 기간의 과목별 기록을 확인할 수 없어요.', style: _caption(colors)),
          const SizedBox(height: 7),
          _SubjectTable(
            subjects: subjects,
            total: confirmed ? widget.total : null,
            selected: selected?.id,
            onSelect: _select,
          ),
        ],
      ],
    );
  }
}

class _SubjectTable extends StatelessWidget {
  const _SubjectTable({
    required this.subjects,
    required this.total,
    required this.selected,
    required this.onSelect,
  });

  final List<InsightsSubject> subjects;
  final int? total;
  final Object? selected;
  final ValueChanged<InsightsSubject> onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = _tones(context);
    final numbers = const TextStyle(
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final caption = _caption(colors).merge(numbers);
    final durationStyle = numbers.copyWith(
      color: colors.text,
      fontSize: 14,
      fontWeight: FontWeight.w700,
    );
    final values = [
      for (final subject in subjects) durationLabel(subject.minutes),
    ];
    final ratios = [
      if (total case final total?)
        for (final subject in subjects)
          '${(subject.minutes * 100 / total).round()}%',
    ];
    final theme = DefaultTextStyle.of(context).style;
    final scaler = MediaQuery.textScalerOf(context);

    double widthOf(Iterable<String> labels, TextStyle style) {
      final painter = TextPainter(
        textScaler: scaler,
        textDirection: Directionality.of(context),
      );
      final width = labels.fold(0.0, (width, label) {
        painter.text = TextSpan(text: label, style: theme.merge(style));
        painter.layout();
        return math.max(width, painter.width);
      });
      painter.dispose();
      return width.ceilToDouble() + 1;
    }

    if (subjects.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, box) {
        const padding = EdgeInsets.symmetric(horizontal: 8);
        const gap = SizedBox(width: 8);
        final timeWidth = math.min(
          box.maxWidth * .43,
          math.max(widthOf(values, durationStyle), widthOf(['공부시간'], caption)),
        );
        final ratioWidth = total == null
            ? 0.0
            : math.min(box.maxWidth * .20, widthOf(['비중', ...ratios], caption));
        Widget number(
          String value,
          double width,
          TextStyle style, [
          Key? key,
        ]) => SizedBox(
          width: width,
          child: Text(value, key: key, textAlign: TextAlign.end, style: style),
        );
        Widget columns(Widget first, String time, String ratio, {int? index}) =>
            Row(
              children: [
                Expanded(child: first),
                gap,
                number(
                  time,
                  timeWidth,
                  index == null ? caption : durationStyle,
                  index == null
                      ? null
                      : ValueKey('insights-subject-time-$index'),
                ),
                if (total != null) ...[
                  gap,
                  number(
                    ratio,
                    ratioWidth,
                    caption,
                    index == null
                        ? null
                        : ValueKey('insights-subject-share-$index'),
                  ),
                ],
              ],
            );
        return Column(
          children: [
            Padding(
              padding: padding.add(const EdgeInsets.only(top: 6, bottom: 6)),
              child: Semantics(
                header: true,
                child: columns(Text('과목', style: caption), '공부시간', '비중'),
              ),
            ),
            Divider(color: colors.divider, height: 1),
            for (final (index, subject) in subjects.indexed)
              Semantics(
                selected: total == null ? null : selected == subject.id,
                child: InkWell(
                  key: ValueKey('insights-subject-$index'),
                  onTap: total == null ? null : () => onSelect(subject),
                  borderRadius: BorderRadius.circular(10),
                  child: AnimatedContainer(
                    duration: _motion(context, 170),
                    padding: padding.add(
                      const EdgeInsets.symmetric(vertical: 7),
                    ),
                    constraints: const BoxConstraints(minHeight: 48),
                    decoration: BoxDecoration(
                      color: selected == subject.id
                          ? Color.alphaBlend(
                              colors.surfaceSecondary.withValues(alpha: .56),
                              colors.canvas,
                            )
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: columns(
                      Row(
                        children: [
                          DecoratedBox(
                            key: ValueKey('study-subject-color-$index'),
                            decoration: BoxDecoration(
                              color: subject.color ?? colors.scheduleMarker,
                              shape: BoxShape.circle,
                            ),
                            child: const SizedBox.square(dimension: 9),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              subject.name,
                              style: TextStyle(
                                color: colors.text,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      values[index],
                      total == null ? '' : ratios[index],
                      index: index,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.subjects,
    required this.total,
    required this.selected,
    required this.previousSelection,
    required this.progress,
    required this.emphasis,
    required this.stroke,
    required this.neutral,
    required this.surface,
    required this.track,
  });

  final List<InsightsSubject> subjects;
  final int total;
  final Object? selected, previousSelection;
  final double progress, emphasis, stroke;
  final Color neutral, surface, track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final outer = size.shortestSide / 2 - 2;
    final inner = outer - stroke;
    final radius = (outer + inner) / 2;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawCircle(center, radius, ring..color = track);
    const full = 2 * math.pi;
    var start = -math.pi / 2;
    for (final subject in subjects) {
      final angle = full * subject.minutes / total;
      final gap = subjects.length == 1
          ? 0.0
          : math.min(3 / radius, angle * .24);
      final shown = math.min(
        angle - gap,
        full * progress - (start + math.pi / 2) - gap / 2,
      );
      if (shown > 0) {
        final color = subject.color ?? neutral;
        double dim(Object? selection) =>
            selection == null || selection == subject.id ? 0 : .58;
        final before = dim(previousSelection);
        final after = dim(selected);
        final tone = Color.lerp(
          color,
          surface,
          before + (after - before) * emphasis,
        )!;
        if (subjects.length == 1 && progress >= 1) {
          canvas.drawCircle(center, radius, ring..color = tone);
        } else {
          canvas.drawPath(
            _segment(center, inner, outer, start + gap / 2, shown),
            Paint()..color = tone,
          );
        }
      }
      start += angle;
    }
  }

  Path _segment(
    Offset center,
    double inner,
    double outer,
    double start,
    double sweep,
  ) {
    final end = start + sweep;
    final corner = math.min(1.7, inner * sweep / 5);
    final innerInset = corner / inner;
    final outerInset = corner / outer;
    Offset point(double radius, double angle) =>
        center + Offset(math.cos(angle), math.sin(angle)) * radius;
    final path = Path()
      ..arcTo(
        Rect.fromCircle(center: center, radius: outer),
        start + outerInset,
        sweep - 2 * outerInset,
        true,
      );
    void curve(Offset control, Offset end) =>
        path.quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
    void line(Offset point) => path.lineTo(point.dx, point.dy);

    curve(point(outer, end), point(outer - corner, end));
    line(point(inner + corner, end));
    curve(point(inner, end), point(inner, end - innerInset));
    path.arcTo(
      Rect.fromCircle(center: center, radius: inner),
      end - innerInset,
      -sweep + 2 * innerInset,
      false,
    );
    curve(point(inner, start), point(inner + corner, start));
    line(point(outer - corner, start));
    curve(point(outer, start), point(outer, start + outerInset));
    return path..close();
  }

  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.subjects != subjects ||
      old.total != total ||
      old.selected != selected ||
      old.previousSelection != previousSelection ||
      old.progress != progress ||
      old.emphasis != emphasis ||
      old.stroke != stroke ||
      old.surface != surface ||
      old.neutral != neutral ||
      old.track != track;
}
