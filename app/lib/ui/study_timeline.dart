import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/study_models.dart';
import 'pace_colors.dart';

typedef StudyTimelineKey = ({DateTime date, int? recordId, bool month});

class StudyTimeline extends StatefulWidget {
  const StudyTimeline({
    super.key,
    required this.controller,
    required this.range,
    required this.rows,
    required this.header,
    required this.footer,
    required this.rowBuilder,
  });

  final ScrollController controller;
  final (int, DateTime, DateTime) range;
  final List<StudyTimelineKey> rows;
  final Widget header, footer;
  final Widget Function(StudyTimelineKey row) rowBuilder;

  @override
  State<StudyTimeline> createState() => _StudyTimelineState();
}

class _StudyTimelineState extends State<StudyTimeline> {
  var _listKey = GlobalKey<SliverAnimatedListState>();
  late var _rows = List.of(widget.rows);

  @override
  void didUpdateWidget(covariant StudyTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    final list = _listKey.currentState;
    if (widget.range != oldWidget.range || list == null) {
      _listKey = GlobalKey<SliverAnimatedListState>();
      _rows = List.of(widget.rows);
      return;
    }

    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 210);
    void remove(int index) {
      final row = _rows.removeAt(index);
      final outgoing = oldWidget.rowBuilder(row);
      list.removeItem(
        index,
        (_, animation) => IgnorePointer(
          child: ExcludeSemantics(child: _transition(animation, outgoing)),
        ),
        duration: duration,
      );
    }

    final next = widget.rows.toSet();
    for (var index = _rows.length - 1; index >= 0; index--) {
      if (!next.contains(_rows[index])) remove(index);
    }
    final previous = _rows.toSet();
    for (var index = 0; index < widget.rows.length; index++) {
      final row = widget.rows[index];
      if (index < _rows.length && _rows[index] == row) continue;
      if (previous.contains(row)) remove(_rows.indexOf(row, index + 1));
      _rows.insert(index, row);
      list.insertItem(index, duration: duration);
    }
  }

  Widget _transition(Animation<double> animation, Widget child) {
    final eased = animation.drive(CurveTween(curve: Curves.easeInOutCubic));
    return SizeTransition(
      sizeFactor: eased,
      alignment: Alignment.topCenter,
      child: FadeTransition(opacity: animation, child: child),
    );
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: widget.controller,
    physics: const AlwaysScrollableScrollPhysics(),
    slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        sliver: SliverToBoxAdapter(child: widget.header),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverAnimatedList(
          key: _listKey,
          initialItemCount: _rows.length,
          itemBuilder: (_, index, animation) {
            final row = _rows[index];
            return KeyedSubtree(
              key: ValueKey(row),
              child: _transition(animation, widget.rowBuilder(row)),
            );
          },
        ),
      ),
      SliverSafeArea(
        top: false,
        sliver: SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          sliver: SliverToBoxAdapter(child: widget.footer),
        ),
      ),
    ],
  );
}

class StudyTimelineDay extends StatelessWidget {
  const StudyTimelineDay({
    super.key,
    required this.date,
    required this.minutes,
    required this.recordCount,
    required this.colors,
    required this.expanded,
    required this.today,
    required this.divider,
    required this.partial,
    required this.partialCount,
    required this.onTap,
  });

  final DateTime date;
  final int minutes, recordCount;
  final PaceColors colors;
  final bool expanded, today, divider, partial, partialCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final secondary = TextStyle(
      color: colors.textSecondary,
      fontSize: 12,
      height: 1.25,
    );
    final label = '${durationLabel(minutes)}${partial ? ' 이상' : ''}';
    final count = '$recordCount개${partialCount ? ' 이상' : ''} 기록';
    final weekday = '${weekdays[date.weekday - 1]}요일';
    final dateWidth = MediaQuery.textScalerOf(context).scale(12) > 16
        ? 69.0
        : 54.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: divider ? Border(top: BorderSide(color: colors.divider)) : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Semantics(
          expanded: expanded,
          button: true,
          label:
              '${date.year}년 ${shortDay(date)} $weekday, $label, $count${today ? ', 오늘' : ''}',
          onTap: onTap,
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('history-day-${isoDay(date)}'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  SizedBox(
                    width: dateWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${date.day}',
                          style: TextStyle(
                            color: colors.text,
                            fontSize: 27,
                            height: 1.08,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(weekday, style: secondary),
                      ],
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(today ? '오늘 · $count' : count, style: secondary),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          style: TextStyle(
                            color: colors.text,
                            fontSize: 20,
                            height: 1.16,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 48,
                    child: Center(
                      child: AnimatedRotation(
                        turns: expanded ? .5 : 0,
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 210),
                        curve: Curves.easeInOutCubic,
                        child: Icon(
                          Icons.expand_more,
                          size: 21,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class StudyTimelineRecord extends StatelessWidget {
  const StudyTimelineRecord({
    super.key,
    required this.record,
    required this.name,
    required this.certification,
    required this.accent,
    required this.free,
    required this.first,
    required this.last,
    required this.colors,
    required this.canWrite,
    required this.onEdit,
    required this.onDelete,
  });

  final StudyRecord record;
  final String name;
  final String? certification;
  final Color? accent;
  final bool free, first, last, canWrite;
  final PaceColors colors;
  final VoidCallback onEdit, onDelete;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final compact = constraints.maxWidth < 295 || textScale > 1.35;
      final dark = Theme.of(context).brightness == Brightness.dark;
      final groupSurface = dark ? colors.surface : colors.surfaceSecondary;
      final symbolSurface = accent == null
          ? Color.alphaBlend(
              colors.textSecondary.withValues(alpha: .10),
              groupSurface,
            )
          : Color.alphaBlend(accent!.withValues(alpha: .15), groupSurface);
      final symbolInk = accent == null
          ? colors.textSecondary
          : colors.graphicOutline(accent!, symbolSurface) ?? accent!;
      final time = Text(
        durationLabel(record.minutes),
        textAlign: TextAlign.end,
        style: TextStyle(
          color: colors.text,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      );
      Widget menuItem(IconData icon, String text, Color tone) => Row(
        children: [
          Icon(icon, size: 18, color: tone),
          const SizedBox(width: 10),
          Flexible(
            child: Text(text, style: TextStyle(color: tone)),
          ),
        ],
      );
      return Padding(
        padding: EdgeInsets.only(bottom: last ? 6 : 0),
        // Adjacent record rows share a continuous surface while remaining lazy.
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: groupSurface,
            borderRadius: BorderRadius.vertical(
              top: first ? const Radius.circular(14) : Radius.zero,
              bottom: last ? const Radius.circular(14) : Radius.zero,
            ),
          ),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(start: 12, end: 2),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: first
                    ? null
                    : Border(top: BorderSide(color: colors.divider)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: symbolSurface,
                        shape: BoxShape.circle,
                      ),
                      child: SizedBox.square(
                        dimension: 34,
                        child: Icon(
                          free
                              ? Icons.timer_outlined
                              : Icons.auto_stories_outlined,
                          key: accent == null
                              ? null
                              : ValueKey('study-record-color-${record.id}'),
                          color: symbolInk,
                          size: 17,
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (certification case final value?)
                            Text(
                              value,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          Text(
                            name,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.text,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          if (compact)
                            Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: time,
                            ),
                        ],
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(width: 9),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: constraints.maxWidth * .26,
                        ),
                        child: time,
                      ),
                    ],
                    SizedBox.square(
                      dimension: 48,
                      child: record.inputMethod == 'MANUAL'
                          ? PopupMenuButton<bool>(
                              key: ValueKey('study-actions-${record.id}'),
                              tooltip: '기록 관리',
                              padding: EdgeInsets.zero,
                              color: colors.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                              icon: Icon(
                                Icons.more_horiz,
                                size: 19,
                                color: colors.textSecondary,
                              ),
                              enabled: canWrite,
                              onSelected: (edit) =>
                                  edit ? onEdit() : onDelete(),
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: true,
                                  key: ValueKey('study-edit-${record.id}'),
                                  child: menuItem(
                                    Icons.edit_outlined,
                                    '기록 수정',
                                    colors.text,
                                  ),
                                ),
                                PopupMenuItem(
                                  value: false,
                                  key: ValueKey('study-delete-${record.id}'),
                                  child: menuItem(
                                    Icons.delete_outline,
                                    '기록 삭제',
                                    colors.error,
                                  ),
                                ),
                              ],
                            )
                          : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
