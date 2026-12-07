import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/data/subject_colors.dart';
import 'package:passpace_mobile/ui/design.dart' show darkMode;

import '../test/study_records_test.dart'
    show openStudy, selectStudyRecordAction, settleStudyUi, tapStudy;
import '../test/support/study_fixture.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Pace Insights renders and explores saved Android data', (
    t,
  ) async {
    final today = dayInSeoul();
    final originalTheme = darkMode.value;
    addTearDown(() => darkMode.value = originalTheme);
    const subjects = [
      (501, 11, '소프트웨어 개발', '정보처리기사 필기', 'purple'),
      (502, 12, 'SQL 기본 및 활용', 'SQL 개발자', 'blue'),
      (503, 13, '데이터베이스 구축', '정보처리기사 필기', 'teal'),
    ];
    var failStats = false;
    var failComparison = false;
    int? comparisonMinutes;
    final previousStart = isoDay(plusDays(today, -13));
    final previousEnd = isoDay(plusDays(today, -7));
    final fixture = StudyFixture(
      empty: true,
      override: (request) async {
        if (request.url.path == '$plannerPath/saved') {
          return studyEnvelope({
            'plan': {
              'planId': 5,
              'versionNo': 3,
              'planName': '자격증 학습계획',
              'startDate': isoDay(plusDays(today, -12)),
              'endDate': isoDay(plusDays(today, 20)),
              'tasks': [
                for (final (i, minutes) in [(0, 70), (1, 50)])
                  {
                    'taskId': subjects[i].$1,
                    'date': isoDay(today),
                    'subjectName': subjects[i].$3,
                    'certificationName': subjects[i].$4,
                    'minutes': minutes,
                    'creditedMinutes': 0,
                  },
                {
                  'taskId': 504,
                  'date': isoDay(plusDays(today, -1)),
                  'subjectName': subjects[2].$3,
                  'certificationName': subjects[2].$4,
                  'minutes': 90,
                  'creditedMinutes': 0,
                },
              ],
            },
          });
        }
        if (failStats && request.url.path == '/dashboard/study-stats') {
          return studyEnvelope({'ko': '통계를 불러오지 못했어요'}, 503);
        }
        final query = request.url.queryParameters;
        if (request.url.path == '/dashboard/study-stats' &&
            query['startDate'] == previousStart &&
            query['endDate'] == previousEnd) {
          if (failComparison) {
            return studyEnvelope({'ko': '비교 기간을 불러오지 못했어요'}, 503);
          }
          if (comparisonMinutes case final minutes?) {
            return studyEnvelope({
              'period': 'CUSTOM',
              'startDate': previousStart,
              'endDate': previousEnd,
              'timezone': 'Asia/Seoul',
              'totalMinutes': minutes,
              'dailyStudyMinutes': [
                for (var i = 0; i < 7; i++)
                  {
                    'studyDate': isoDay(plusDays(today, -13 + i)),
                    'durationMinutes': i == 0 ? minutes : 0,
                  },
              ],
              'subjectStudyMinutes': [],
            });
          }
        }
        return null;
      },
    );
    addTearDown(fixture.dispose);
    fixture.planTasks
      ..clear()
      ..addAll([
        for (final (task, subject, name, certification, _) in subjects)
          {
            'taskId': task,
            'planId': 5,
            'planVersion': 3,
            'subjectId': subject,
            'subjectName': name,
            'certificationName': certification,
            'scheduledDate': isoDay(today),
            'planStatus': 'ACTIVE',
          },
      ]);
    fixture.history.addAll([
      for (final (id, ago, minutes, subject) in [
        (1, 0, 75, 0),
        (2, 0, 70, 1),
        (3, 1, 35, 2),
        (4, 2, 50, 0),
        (5, 2, 15, null),
        (6, 3, 95, 2),
        (7, 5, 25, null),
        (8, 6, 45, 1),
        (9, 7, 100, 0),
        (10, 8, 75, 1),
        (11, 9, 90, 2),
        (12, 12, 70, 0),
      ])
        {
          'sessionId': id,
          'studyDate': isoDay(plusDays(today, -ago)),
          'durationMinutes': minutes,
          'inputMethod': 'MANUAL',
          if (subject != null) ...{
            'taskId': ago == 1 ? 504 : subjects[subject].$1,
            'planId': 5,
            'subjectId': subjects[subject].$2,
            'subjectName': subjects[subject].$3,
          },
        },
    ]);
    await fixture.session.restore();
    await SubjectColorPreferences(
      fixture.session.drafts,
      fixture.session.origin,
      fixture.session.user!.id,
    ).save({
      for (final (_, _, name, certification, color) in subjects)
        SubjectColorPreferences.keyForNames(certification, name): color,
    });

    final statsTab = find.byKey(const ValueKey('open-study-statistics'));
    final historyTab = find.byKey(const ValueKey('open-study-history'));
    final total = find.byKey(const ValueKey('study-total'));
    final donut = find.byKey(const ValueKey('insights-donut'));
    final month = find.byKey(const ValueKey('insights-activity-month'));
    final charts = find.byKey(const ValueKey('study-view-1'));
    final actualMode = find.byKey(const ValueKey('insights-mode-actual'));
    final rateMode = find.byKey(const ValueKey('insights-mode-rate'));
    final selectedTime = find.byKey(const ValueKey('insights-selected-time'));
    final selectedRate = find.byKey(const ValueKey('insights-selected-rate'));
    final target = find.byKey(const ValueKey('insights-rate-target'));
    final badge = find.byKey(const ValueKey('insights-comparison-badge'));
    Finder trend(DateTime date) =>
        find.byKey(ValueKey('insights-trend-${isoDay(date)}'));
    Finder plotPart(DateTime date, String key) =>
        find.descendant(of: trend(date), matching: find.byKey(ValueKey(key)));
    Finder heat(DateTime date) =>
        find.byKey(ValueKey('insights-activity-${isoDay(date)}'));
    String totalLabel() => t.widget<Text>(total).textSpan!.toPlainText();
    String selectedLabel() =>
        t.widget<Text>(selectedTime).textSpan!.toPlainText();
    String rateLabel() {
      final value = t.widget<Text>(selectedRate);
      return value.data ?? value.textSpan!.toPlainText();
    }

    Finder bar(DateTime date) => plotPart(date, 'insights-trend-bar');
    Finder rateEmpty(DateTime date) => plotPart(date, 'insights-rate-empty');
    final breakdown = find.byKey(const ValueKey('insights-trend-breakdown'));
    Finder detail(Object id) => find.descendant(
      of: breakdown,
      matching: find.byKey(ValueKey(('insights-trend-detail', id))),
    );
    void checkRateColors({required bool dark, required List<int> ticks}) {
      final surface = dark ? const Color(0xff1c2635) : Colors.white;
      final secondary = dark
          ? const Color(0xffa5b4c6)
          : const Color(0xff526680);
      final accent = dark ? const Color(0xffc8e881) : const Color(0xff20334e);
      final l1 = surface.computeLuminance();
      final l2 = accent.computeLuminance();
      expect(
        (math.max(l1, l2) + .05) / (math.min(l1, l2) + .05),
        greaterThan(4.5),
      );
      for (final tick in ticks) {
        final label = t.widget<Text>(
          find.byKey(ValueKey(('insights-rate-tick', tick))),
        );
        expect(label.style!.color, tick >= 100 ? accent : secondary);
        expect(
          label.style!.fontWeight,
          tick == 100 ? FontWeight.w800 : FontWeight.w600,
        );
      }
    }

    Finder slice(DateTime date, Object id) => find.descendant(
      of: trend(date),
      matching: find.byKey(ValueKey(('insights-trend-slice', id))),
    );
    void metrics() {
      for (final (label, value) in [
        ('일평균', '59분'),
        ('학습한 날', '6일'),
        ('하루 최대', '2시간 25분'),
      ]) {
        final column = find
            .ancestor(of: find.text(label), matching: find.byType(Column))
            .first;
        expect(
          find.descendant(of: column, matching: find.text(value)),
          findsOneWidget,
        );
      }
      expect(find.text('최장 학습일'), findsNothing);
    }

    String rowLabel(String column, int index) => t
        .widget<Text>(find.byKey(ValueKey('insights-subject-$column-$index')))
        .data!;

    ({List<String> times, List<String> shares}) table() {
      final times = [for (var row = 0; row < 4; row++) rowLabel('time', row)];
      final shares = [for (var row = 0; row < 4; row++) rowLabel('share', row)];
      for (final column in ['time', 'share']) {
        final ends = [
          for (var row = 0; row < 4; row++)
            t
                .getTopRight(
                  find.byKey(ValueKey('insights-subject-$column-$row')),
                )
                .dx,
        ];
        expect(ends, everyElement(closeTo(ends.first, .01)));
      }
      return (times: times, shares: shares);
    }

    int statsRequests() => fixture.requests
        .where((request) => request.url.path == '/dashboard/study-stats')
        .length;

    Future<void> shot(String name) async {
      const review = {
        'light-stacked',
        'light-comparison',
        'dark-attainment',
        'under-target',
        'on-target',
        'many-subjects-rate',
        'many-subjects-actual',
        'many-subjects-detail',
        'planned-only',
        'unavailable-target',
        'no-target',
      };
      if (!review.contains(name) && !name.contains('-scroll-')) return;
      await settleStudyUi(t);
      await binding.takeScreenshot('pace-insights-$name');
    }

    Future<void> scrollTo(Finder finder, {double alignment = .06}) async {
      await Scrollable.ensureVisible(t.element(finder), alignment: alignment);
      await settleStudyUi(t);
    }

    Future<void> scrollTop() async {
      final viewport = find
          .descendant(of: charts, matching: find.byType(Scrollable))
          .first;
      t.state<ScrollableState>(viewport).position.jumpTo(0);
      await settleStudyUi(t);
    }

    final scrollCaptures = <String, Object>{};
    Future<void> captureScroll(String mode) async {
      final viewport = find
          .descendant(of: charts, matching: find.byType(Scrollable))
          .first;
      final scroll = t.state<ScrollableState>(viewport).position;
      final bounds = t.getRect(charts);
      final offsets = <double>[];
      while (true) {
        offsets.add(scroll.pixels);
        await shot('$mode-scroll-${offsets.length - 1}');
        if (scroll.extentAfter <= .5) break;
        scroll.jumpTo(
          math.min(scroll.pixels + bounds.height * .82, scroll.maxScrollExtent),
        );
        await settleStudyUi(t);
      }
      expect(scroll.extentAfter, lessThanOrEqualTo(.5));
      expect(
        find.byKey(const ValueKey('insights-details')).hitTestable(),
        findsOneWidget,
      );
      scrollCaptures[mode] = {
        'top': bounds.top,
        'bottom': bounds.bottom,
        'offsets': offsets,
        'devicePixelRatio': t.view.devicePixelRatio,
      };
      await scrollTop();
    }

    darkMode.value = false;
    await openStudy(t, fixture);
    final historySummary = find.byKey(const ValueKey('history-summary'));
    expect(
      find.descendant(
        of: historySummary,
        matching: find.text('6시간 50분', findRichText: true),
      ),
      findsOneWidget,
    );
    await tapStudy(t, statsTab);
    await binding.convertFlutterSurfaceToImage();
    final api = fixture.session.account!;
    final current = await api.studyStats(plusDays(today, -6), today);
    final previous = await api.studyStats(
      plusDays(today, -13),
      plusDays(today, -7),
    );
    final stored = fixture.selected({
      'startDate': isoDay(current.start),
      'endDate': isoDay(current.end),
    });
    final rawMinutes = stored.fold(
      0,
      (sum, row) => sum + (row['durationMinutes'] as int),
    );
    expect((current.start, current.end), (plusDays(today, -6), today));
    expect(
      (previous.start, previous.end),
      (plusDays(today, -13), plusDays(today, -7)),
    );
    expect((current.totalMinutes, previous.totalMinutes), (410, 335));
    expect(rawMinutes, current.totalMinutes);
    expect((current.totalMinutes / current.days.length).round(), 59);
    expect(current.days.where((day) => day.minutes > 0).length, 6);
    expect(current.days.map((day) => day.minutes).reduce(math.max), 145);
    expect(totalLabel(), '6시간 50분');
    metrics();
    expect(find.text('+22%'), findsOneWidget);
    expect(find.text('이전 7일 대비'), findsOneWidget);
    expect(
      fixture.requests.any(
        (request) =>
            request.url.path == '/dashboard/study-stats' &&
            request.url.queryParameters['startDate'] == previousStart &&
            request.url.queryParameters['endDate'] == previousEnd,
      ),
      isTrue,
    );
    await shot('light-overview');
    await captureScroll('light');
    const weekMinutes = [145, 35, 65, 95, 0, 25, 45];
    expect(durationLabel(weekMinutes.reduce((a, b) => a + b)), totalLabel());
    expect(current.days.map((day) => day.minutes), weekMinutes.reversed);
    for (final (offset, minutes) in weekMinutes.indexed) {
      await tapStudy(t, trend(plusDays(today, -offset)));
      expect(selectedLabel(), durationLabel(minutes));
    }
    await tapStudy(t, trend(today));
    final actualHeight = t.getSize(bar(today)).height;
    final todayColor = t.widget<ColoredBox>(slice(today, 11)).color;
    expect(actualHeight, greaterThan(0));
    expect(
      t.getSize(slice(today, 11)).height / actualHeight,
      closeTo(75 / 145, .002),
    );
    await scrollTo(find.text('학습 추세'));
    await shot('light-stacked');
    await tapStudy(t, rateMode);
    expect(rateLabel(), '121%');
    expect(find.text('2시간 25분 / 2시간 목표', findRichText: true), findsOneWidget);
    expect(find.text('25분 초과'), findsOneWidget);
    expect(t.widget<Text>(selectedRate).style!.color, const Color(0xff20334e));
    checkRateColors(dark: false, ticks: [0, 50, 100, 150]);
    expect(t.widget<ColoredBox>(slice(today, 11)).color, todayColor);
    expect(t.getTopLeft(bar(today)).dy, lessThan(t.getCenter(target).dy));
    await scrollTo(find.text('학습 추세'));
    await shot('light-comparison');

    await tapStudy(t, trend(plusDays(today, -2)));
    expect(find.text('과거 계획 조회 불가'), findsOneWidget);
    await scrollTo(find.text('학습 추세'));
    await shot('light-date');
    final zeroBar = trend(plusDays(today, -4));
    await tapStudy(t, actualMode);
    await tapStudy(t, zeroBar);
    expect(selectedLabel(), '0분');
    expect(bar(plusDays(today, -4)), findsNothing);

    await scrollTo(find.text('과목별 공부시간'));
    expect(find.text('자유 학습'), findsOneWidget);
    final lightTable = table();
    expect(lightTable.times, ['2시간 10분', '2시간 5분', '1시간 55분', '40분']);
    expect(lightTable.shares, ['32%', '30%', '28%', '10%']);
    const bySubject = [130, 125, 115, 40];
    expect(durationLabel(bySubject.reduce((a, b) => a + b)), totalLabel());
    await shot('light-subjects');
    final donutRect = t.getRect(donut);
    final chosen = find.byKey(const ValueKey('insights-donut-label'));
    var coveredMinutes = 0;
    for (final (index, name) in [
      '데이터베이스 구축',
      '소프트웨어 개발',
      'SQL 기본 및 활용',
      '자유 학습',
    ].indexed) {
      final minutes = bySubject[index];
      final angle =
          2 * math.pi * (coveredMinutes + minutes / 2) / 410 - math.pi / 2;
      final point =
          donutRect.center +
          Offset(math.cos(angle), math.sin(angle)) * (donutRect.width / 2 - 13);
      await t.tapAt(point);
      await settleStudyUi(t);
      expect(t.widget<Text>(chosen).data, name);
      if (index == 0) await shot('light-donut-selected');
      await t.tapAt(point);
      await settleStudyUi(t);
      expect(t.widget<Text>(chosen).data, '총 학습시간');
      coveredMinutes += minutes;
    }

    await scrollTo(find.text('학습 활동'));
    expect(t.widget<Text>(month).data, '${today.year}년 ${today.month}월');
    await tapStudy(t, heat(plusDays(today, -1)));
    expect(find.text('35분 학습'), findsOneWidget);
    await scrollTo(find.text('학습 활동'));
    await shot('light-activity');
    final tomorrow = plusDays(today, 1);
    if (tomorrow.month == today.month) {
      final tomorrowCell = heat(tomorrow);
      await tapStudy(t, tomorrowCell);
      expect(
        t
            .widget<Text>(
              find.byKey(const ValueKey('insights-activity-selected')),
            )
            .data,
        '미래 날짜',
      );
      final fill =
          t
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: tomorrowCell,
                      matching: find.byType(AnimatedContainer),
                    ),
                  )
                  .decoration!
              as BoxDecoration;
      expect(fill.color, Colors.transparent);
      expect(fill.border, isNull);
    }
    await tapStudy(t, find.byTooltip('활동 이전 달'));
    final earlier = DateTime(today.year, today.month - 1);
    expect(t.widget<Text>(month).data, '${earlier.year}년 ${earlier.month}월');
    await scrollTo(find.text('학습 활동'));
    await shot('earlier-month');
    await tapStudy(t, find.byTooltip('활동 다음 달'));
    expect(t.widget<Text>(month).data, '${today.year}년 ${today.month}월');

    await tapStudy(t, actualMode);
    await tapStudy(t, trend(today));
    await scrollTop();
    final readsBeforeTheme = statsRequests();
    darkMode.value = true;
    await settleStudyUi(t);
    expect(totalLabel(), '6시간 50분');
    metrics();
    expect(selectedLabel(), '2시간 25분');
    expect(find.text('+22%'), findsOneWidget);
    expect(find.text('이전 7일 대비'), findsOneWidget);
    expect(statsRequests(), readsBeforeTheme);
    await scrollTop();
    await shot('dark-overview');
    await captureScroll('dark');
    await scrollTo(find.text('학습 추세'));
    await shot('dark-stacked');
    await tapStudy(t, rateMode);
    expect(rateLabel(), '121%');
    expect(t.widget<Text>(selectedRate).style!.color, const Color(0xffc8e881));
    checkRateColors(dark: true, ticks: [0, 50, 100, 150]);
    await scrollTo(find.text('학습 추세'));
    await shot('dark-attainment');
    await tapStudy(t, actualMode);
    await scrollTo(find.text('과목별 공부시간'));
    final darkTable = table();
    expect(darkTable.times, lightTable.times);
    expect(darkTable.shares, lightTable.shares);
    await shot('dark-subjects');
    await tapStudy(t, find.byKey(const ValueKey('insights-subject-0')));
    await scrollTo(find.text('과목별 공부시간'));
    await shot('dark-donut-selected');
    await tapStudy(t, find.byKey(const ValueKey('insights-subject-0')));
    await scrollTo(find.text('학습 활동'));
    const darkPalette = [
      Color(0xff30435d),
      Color(0xff345c50),
      Color(0xff477861),
      Color(0xff8fbd62),
      Color(0xffc8e881),
    ];
    final legend = find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          (widget.properties.label?.startsWith('활동량 기준.') ?? false),
    );
    final swatches = find.descendant(
      of: legend,
      matching: find.byType(DecoratedBox),
    );
    for (final label in ['없음', '1~29분', '30~59분', '60~119분', '2시간 이상']) {
      expect(
        find.descendant(of: legend, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(
      t
          .widgetList<DecoratedBox>(swatches)
          .map((swatch) => (swatch.decoration as BoxDecoration).color),
      darkPalette,
    );
    for (final (level, offset) in [4, 5, 1, 3, 0].indexed) {
      final date = plusDays(today, -offset);
      if (date.month != today.month) continue;
      final cell = heat(date);
      final fill =
          t
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: cell,
                      matching: find.byType(AnimatedContainer),
                    ),
                  )
                  .decoration!
              as BoxDecoration;
      expect(fill.color, darkPalette[level]);
      final number = t.widget<Text>(
        find.descendant(of: cell, matching: find.text('${date.day}')),
      );
      final background = fill.color!.computeLuminance();
      final foreground = number.style!.color!.computeLuminance();
      final contrast =
          (math.max(background, foreground) + .05) /
          (math.min(background, foreground) + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
    }
    await tapStudy(t, heat(plusDays(today, -1)));
    expect(find.text('35분 학습'), findsOneWidget);
    await scrollTo(find.text('학습 활동'));
    await shot('dark-activity');
    await tapStudy(t, rateMode);
    await scrollTop();
    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-30')));
    expect(totalLabel(), '12시간 25분');
    expect(find.text('이전 기간 학습기록 없음'), findsOneWidget);
    expect(rateLabel(), '121%');
    await scrollTo(find.text('학습 추세'));
    await shot('dark-comparison');

    await tapStudy(t, historyTab);
    await tapStudy(t, find.byKey(const ValueKey('history-add')));
    await t.enterText(find.byKey(const ValueKey('study-minutes')), '30');
    await tapStudy(t, find.text('공부시간 저장'));
    await tapStudy(t, statsTab);
    expect(totalLabel(), '12시간 55분');
    final newId =
        fixture.history.singleWhere(
              (record) => record['durationMinutes'] == 30,
            )['sessionId']
            as int;
    await tapStudy(t, historyTab);
    await selectStudyRecordAction(t, newId, 'edit');
    await t.enterText(find.byKey(const ValueKey('study-minutes')), '45');
    await tapStudy(t, find.text('수정 내용 저장'));
    await tapStudy(t, statsTab);
    expect(totalLabel(), '13시간 10분');
    await tapStudy(t, historyTab);
    await selectStudyRecordAction(t, newId, 'delete');
    await tapStudy(t, find.widgetWithText(FilledButton, '삭제'));
    await tapStudy(t, statsTab);
    expect(totalLabel(), '12시간 25분');

    failStats = true;
    final refresh = find.ancestor(
      of: charts,
      matching: find.byType(RefreshIndicator),
    );
    await t.widget<RefreshIndicator>(refresh).onRefresh();
    await settleStudyUi(t);
    expect(total, findsNothing);
    expect(find.text('다시 불러오기'), findsOneWidget);
    await shot('error-dark');
    final empty = StudyFixture(empty: true);
    addTearDown(empty.dispose);
    await t.pumpWidget(const SizedBox.shrink());
    await openStudy(t, empty);
    await tapStudy(t, statsTab);
    expect(totalLabel(), '0분');
    expect(find.text('이 기간에 기록한 공부시간이 없어요'), findsOneWidget);
    expect(donut, findsNothing);
    await shot('empty-dark');
    await t.pumpWidget(const SizedBox.shrink());
    darkMode.value = false;
    await openStudy(t, empty);
    await tapStudy(t, statsTab);
    expect(Theme.of(t.element(total)).brightness, Brightness.light);
    final activityFill =
        t
                .widget<AnimatedContainer>(
                  find.descendant(
                    of: heat(today),
                    matching: find.byType(AnimatedContainer),
                  ),
                )
                .decoration!
            as BoxDecoration;
    expect(activityFill.color, const Color(0xffe8edf4));
    await shot('empty-light');

    failStats = false;
    comparisonMinutes = 500;
    await t.pumpWidget(const SizedBox.shrink());
    await openStudy(t, fixture);
    await tapStudy(t, statsTab);
    expect(totalLabel(), '6시간 50분');
    for (final (name, minutes, unavailable, label) in [
      ('decrease', 500, false, '−18%'),
      ('unchanged', 410, false, '이전 기간과 같아요'),
      ('no-previous', 0, false, '이전 기간 학습기록 없음'),
      ('comparison-unavailable', 0, true, '이전 기간을 확인할 수 없어요'),
    ]) {
      comparisonMinutes = minutes;
      failComparison = unavailable;
      final statsRefresh = find.ancestor(
        of: charts,
        matching: find.byType(RefreshIndicator),
      );
      await t.widget<RefreshIndicator>(statsRefresh).onRefresh();
      await settleStudyUi(t);
      expect(find.text(label), findsOneWidget);
      expect(badge, name == 'decrease' ? findsOneWidget : findsNothing);
      expect(totalLabel(), '6시간 50분');
      await shot(name);
    }

    // Exercise exact geometry using saved, dated plan links and study history.
    const cases = [
      (6, 300, 120, '250%', 'many-subjects-rate'),
      (5, 65, 120, '54%', 'under-target'),
      (4, 120, 120, '100%', 'on-target'),
      (3, 145, 120, '121%', 'above-target'),
      (2, 0, 120, '0%', 'planned-only'),
      (1, 35, null, '과거 계획 조회 불가', 'unavailable-target'),
      (0, 40, null, '계획 없음', 'no-target'),
    ];
    const matrixSubjects = [
      ('소프트웨어 개발', 'purple'),
      ('SQL 기본 및 활용', 'blue'),
      ('데이터베이스 구축', 'teal'),
      ('보안 관리', 'orange'),
      ('운영 체제', 'rose'),
      ('컴퓨터 구조', 'grey'),
    ];
    const certification = '정보처리기사 필기';
    int taskId(int offset, int index) => 800 + offset * 10 + index;
    final tasks = [
      for (final (offset, _, goal, _, _) in cases)
        if (goal != null)
          for (var i = 0; i < (offset == 6 ? matrixSubjects.length : 1); i++)
            {
              'taskId': taskId(offset, i),
              'date': isoDay(plusDays(today, -offset)),
              'subjectName': matrixSubjects[i].$1,
              'certificationName': certification,
              'minutes': offset == 6 ? goal ~/ matrixSubjects.length : goal,
              'creditedMinutes': 0,
            },
    ];
    final matrix = StudyFixture(
      empty: true,
      override: (request) async {
        if (request.url.path != '$plannerPath/saved') return null;
        return studyEnvelope({
          'plan': {
            'planId': 8,
            'versionNo': 1,
            'planName': '학습계획',
            'startDate': isoDay(plusDays(today, -6)),
            'endDate': isoDay(today),
            'tasks': tasks,
          },
        });
      },
    );
    addTearDown(matrix.dispose);
    matrix.planTasks
      ..clear()
      ..addAll([
        for (final task in tasks)
          {
            'taskId': task['taskId'],
            'planId': 8,
            'planVersion': 1,
            'subjectId': (task['taskId'] as int) % 10 + 21,
            'subjectName': task['subjectName'],
            'certificationName': certification,
            'scheduledDate': task['date'],
            'planStatus': 'ACTIVE',
          },
      ]);
    matrix.history.addAll([
      for (final (offset, actual, goal, _, _) in cases)
        if (actual > 0)
          for (var i = 0; i < (offset == 6 ? matrixSubjects.length : 1); i++)
            {
              'sessionId': 101 + offset * 10 + i,
              'studyDate': isoDay(plusDays(today, -offset)),
              'durationMinutes': offset == 6 ? 25 + 10 * i : actual,
              'inputMethod': 'MANUAL',
              if (goal != null) ...{
                'taskId': taskId(offset, i),
                'planId': 8,
                'subjectId': 21 + i,
                'subjectName': matrixSubjects[i].$1,
              },
            },
      {
        'sessionId': 190,
        'studyDate': isoDay(plusDays(today, -6)),
        'durationMinutes': 24,
        'inputMethod': 'MANUAL',
      },
    ]);
    final manyDate = plusDays(today, -6);
    Future<void> saveColors({String? replacement}) =>
        SubjectColorPreferences(
          matrix.session.drafts,
          matrix.session.origin,
          matrix.session.user!.id,
        ).save({
          for (final (index, (name, color)) in matrixSubjects.indexed)
            SubjectColorPreferences.keyForNames(certification, name): index == 0
                ? replacement ?? color
                : color,
        });

    await matrix.session.restore();
    await saveColors();
    await t.pumpWidget(const SizedBox.shrink());
    await openStudy(t, matrix);
    await tapStudy(t, statsTab);
    await tapStudy(t, trend(manyDate));
    expect(selectedLabel(), '5시간 24분');
    final actualStack = t.getRect(bar(manyDate));
    for (var i = 0; i < matrixSubjects.length; i++) {
      expect(
        t.getSize(slice(manyDate, 21 + i)).height / actualStack.height,
        closeTo((25 + i * 10) / 324, .002),
      );
    }
    final originalColor = t.widget<ColoredBox>(slice(manyDate, 21)).color;
    await scrollTo(find.text('학습 추세'));
    expect(find.text('더 보기 +5'), findsOneWidget);
    expect(detail(21), findsOneWidget);
    expect(detail(22), findsNothing);
    await shot('many-subjects-actual');
    final toggleSubjects = find.byKey(
      const ValueKey('insights-trend-subjects'),
    );
    await tapStudy(t, toggleSubjects);
    expect(find.text('접기'), findsOneWidget);
    for (final (index, (name, _)) in matrixSubjects.indexed) {
      expect(
        find.descendant(of: detail(21 + index), matching: find.text(name)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: detail(21 + index),
          matching: find.text(durationLabel(25 + 10 * index)),
        ),
        findsOneWidget,
      );
    }
    final free = detail((null, null, '과목 미연결'));
    expect(
      find.descendant(of: free, matching: find.text('자유 학습')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: free, matching: find.text('24분')),
      findsOneWidget,
    );
    await shot('many-subjects-detail');
    await tapStudy(t, toggleSubjects);
    expect(find.text('더 보기 +5'), findsOneWidget);
    expect(detail(22), findsNothing);

    await tapStudy(t, rateMode);
    expect(rateLabel(), '250%');
    expect(t.widget<ColoredBox>(slice(manyDate, 21)).color, originalColor);
    await tapStudy(t, toggleSubjects);
    expect(
      find.descendant(of: breakdown, matching: find.text('자유 학습')),
      findsNothing,
    );
    expect(find.text('해당 날짜의 계획에 연결된 기록만 반영'), findsOneWidget);
    expect(find.text('5시간 / 2시간 목표', findRichText: true), findsOneWidget);
    checkRateColors(dark: false, ticks: [0, 100, 200, 300]);
    await tapStudy(t, toggleSubjects);
    final measuredCases = <String, Object?>{};
    for (final (offset, actual, goal, label, name) in cases) {
      final date = plusDays(today, -offset);
      final day = trend(date);
      if (offset == 5) {
        await tapStudy(
          t,
          find.descendant(of: day, matching: find.byType(FittedBox)),
        );
      } else if (offset == 4 || offset == 3) {
        await tapStudy(t, find.byTooltip('추세 다음 날짜'));
      } else {
        await tapStudy(t, day);
      }
      await scrollTo(find.text('학습 추세'));
      expect(rateLabel(), label);
      expect(target, findsOneWidget);
      final hasBar = actual > 0 && goal != null;
      expect(bar(date), hasBar ? findsOneWidget : findsNothing);
      if (goal != null) {
        expect(
          t.widget<Text>(selectedRate).style!.color,
          actual >= goal ? const Color(0xff20334e) : const Color(0xff202937),
        );
      }
      if (!hasBar) {
        expect(t.widget<Text>(rateEmpty(date)).data, goal == null ? '–' : '0%');
      }
      if (hasBar) {
        final real = t.getRect(bar(date));
        final goalHeight = real.bottom - t.getCenter(target).dy;
        expect(real.height / goalHeight, closeTo(actual / goal, .002));
      }
      measuredCases[name] = {
        'linked': goal == null ? null : actual,
        'goal': goal,
      };
      await shot(name);
    }
    expect(t.widget<Text>(rateEmpty(plusDays(today, -2))).data, '0%');
    expect(t.widget<Text>(rateEmpty(plusDays(today, -1))).data, '–');
    expect(t.widget<Text>(rateEmpty(today)).data, '–');
    await tapStudy(t, find.byTooltip('추세 이전 날짜'));
    expect(rateLabel(), '과거 계획 조회 불가');
    await tapStudy(t, actualMode);
    expect(selectedLabel(), '35분');
    expect(find.text('과거 계획 조회 불가'), findsNothing);

    await saveColors(replacement: 'orange');
    await t.pumpWidget(const SizedBox.shrink());
    await openStudy(t, matrix);
    await tapStudy(t, statsTab);
    await tapStudy(t, trend(manyDate));
    expect(
      t.widget<ColoredBox>(slice(manyDate, 21)).color,
      const Color(0xffc66a2c),
    );
    await tapStudy(t, rateMode);
    expect(
      t.widget<ColoredBox>(slice(manyDate, 21)).color,
      const Color(0xffc66a2c),
    );
    await scrollTo(find.text('학습 추세'));
    await shot('updated-subject-color');
    await tapStudy(t, actualMode);

    final details = find.byKey(const ValueKey('insights-details'));
    await tapStudy(t, details);
    expect(find.text('일별 공부시간'), findsOneWidget);
    expect(t.takeException(), isNull);
    binding.reportData ??= {};
    binding.reportData!['pace-insights'] = {
      'data': 'isolated saved records',
      'periods': [7, 30],
      'lastConfirmedTotals': [
        '6시간 50분',
        '12시간 25분',
        '12시간 55분',
        '13시간 10분',
        '12시간 25분',
      ],
      'writesVerified': ['POST', 'PATCH', 'DELETE'],
      'darkPaletteAndContrast': true,
      'monthMove': true,
      'planExcess': true,
      'pastPlanUnavailable': true,
      'identicalThemeTotalsAndShares': true,
      'comparisonStates': [
        'increase',
        'decrease',
        'unchanged',
        'no-previous',
        'unavailable',
      ],
      'scrollCaptures': scrollCaptures,
      'attainmentGeometry': measuredCases,
    };
  });
}
