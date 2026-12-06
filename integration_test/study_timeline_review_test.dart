import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/data/subject_colors.dart';
import 'package:passpace_mobile/ui/design.dart' show darkMode;
import 'package:passpace_mobile/ui/pace_colors.dart';
import 'package:passpace_mobile/ui/study_records.dart';

import '../test/study_records_test.dart'
    show
        openStudy,
        revealStudyRow,
        selectStudyRecordAction,
        settleStudyUi,
        tapStudy;
import '../test/support/study_fixture.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Study Timeline renders and updates confirmed Android records', (
    t,
  ) async {
    final fixture = StudyFixture(empty: true);
    addTearDown(fixture.dispose);
    final originalTheme = darkMode.value;
    addTearDown(() => darkMode.value = originalTheme);
    const subjects = [
      (501, 11, '소프트웨어 개발', '정보처리기사 필기', 'purple'),
      (502, 12, 'SQL 기본 및 활용', 'SQL 개발자', 'blue'),
      (503, 13, '데이터베이스 구축', '정보처리기사 필기', 'teal'),
    ];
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
            'scheduledDate': isoDay(fixture.today),
            'planStatus': 'ACTIVE',
          },
      ]);
    fixture.history.addAll([
      for (final (id, daysAgo, minutes, choice) in [
        (1, 0, 15, null),
        (2, 0, 25, 1),
        (3, 0, 45, 0),
        (4, 1, 40, 2),
        (5, 2, 60, 0),
        (6, 3, 30, 1),
        (7, 4, 50, 2),
        (8, 6, 40, 0),
        (9, 14, 60, 1),
      ])
        {
          'sessionId': id,
          'studyDate': isoDay(plusDays(fixture.today, -daysAgo)),
          'durationMinutes': minutes,
          'inputMethod': 'MANUAL',
          if (choice != null) ...{
            'taskId': subjects[choice].$1,
            'planId': 5,
            'subjectId': subjects[choice].$2,
            'subjectName': subjects[choice].$3,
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

    Future<void> shot(String name) async {
      await t.pump(const Duration(milliseconds: 150));
      await binding.takeScreenshot('pace-timeline-$name');
    }

    final history = find.byType(StudyRecordsScreen);
    final date = find.byKey(ValueKey('history-day-${isoDay(fixture.today)}'));
    final input = find.byKey(const ValueKey('study-minutes'));
    final total = find.byKey(const ValueKey('history-summary'));
    Finder summary(String text) => find.descendant(
      of: total,
      matching: find.text(text, findRichText: true),
    );
    void counts(String days, String entries) {
      expect(
        t.widget<Text>(find.byKey(const ValueKey('history-day-count'))).data,
        days,
      );
      expect(
        t.widget<Text>(find.byKey(const ValueKey('history-record-count'))).data,
        entries,
      );
    }

    final record = find.byKey(const ValueKey('study-record-3'));
    final actions = find.byKey(const ValueKey('study-actions-3'));
    final timeline = find.byKey(const ValueKey('study-view-0'));
    final tabs = find.byKey(const ValueKey('study-pane-switch'));
    final toolbarAdd = find.byKey(const ValueKey('history-add'));
    final emptyAdd = find.byKey(const ValueKey('history-empty-add'));
    ScrollController scroll() =>
        t.state<StudyRecordsScreenState>(history).recordsScroll;
    Color? fill(Finder button) =>
        t.widget<TextButton>(button).style?.backgroundColor?.resolve({});

    void checkViewport() {
      final viewport = find.descendant(
        of: timeline,
        matching: find.byType(Viewport),
      );
      final tabSurface = find
          .ancestor(of: tabs, matching: find.byType(ColoredBox))
          .first;
      expect(t.widget<Viewport>(viewport).clipBehavior, Clip.hardEdge);
      expect(t.widget<ColoredBox>(tabSurface).color.a, 1);
      expect(t.getTopLeft(viewport).dy, t.getBottomLeft(tabs).dy);
      expect(
        t.getBottomLeft(viewport).dy,
        lessThanOrEqualTo(t.getTopLeft(find.byType(NavigationBar)).dy),
      );
    }

    Future<void> goTop() async {
      for (var tries = 0; tries < 20 && history.evaluate().isEmpty; tries++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(
        history,
        findsOneWidget,
        reason: 'Return from the record form or dialog',
      );
      scroll().jumpTo(0);
      await settleStudyUi(t);
    }

    darkMode.value = false;
    await openStudy(t, fixture);
    await binding.convertFlutterSurfaceToImage();
    await settleStudyUi(t);
    expect(summary('5시간 5분'), findsOneWidget);
    counts('6일', '8개');
    expect(
      find.descendant(of: date, matching: find.text('오늘 · 3개 기록')),
      findsOneWidget,
    );
    expect(find.text('자유 학습'), findsOneWidget);
    expect(find.text('정보처리기사 필기'), findsOneWidget);
    checkViewport();
    expect(scroll().offset, 0);
    expect(fill(toolbarAdd), PaceColors.homeLight.brand);
    await shot('light');

    await tapStudy(t, date);
    expect(record, findsNothing);
    await shot('collapsed-light');
    debugPrint('STUDY_TIMELINE_COLLAPSED');
    await tapStudy(t, date);
    expect(record, findsOneWidget);
    await goTop();

    darkMode.value = true;
    await settleStudyUi(t);
    checkViewport();
    expect(fill(toolbarAdd), PaceColors.dark.brand);
    await shot('dark');
    await revealStudyRow(t, actions);
    await tapStudy(t, actions);
    await shot('menu-dark');
    final edit = find.byKey(const ValueKey('study-edit-3'));
    Navigator.of(t.element(edit)).pop();
    await settleStudyUi(t);

    await goTop();
    await tapStudy(t, find.byKey(const ValueKey('history-add')));
    await t.enterText(input, '35');
    await tapStudy(t, find.text('공부시간 저장'));
    await goTop();
    expect(summary('5시간 40분'), findsOneWidget);
    counts('6일', '9개');
    await shot('added-dark');

    await selectStudyRecordAction(t, 10, 'edit');
    await t.enterText(input, '50');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await goTop();
    expect(
      fixture.history.firstWhere(
        (record) => record['sessionId'] == 10,
      )['durationMinutes'],
      50,
    );
    expect(summary('5시간 55분'), findsOneWidget);
    expect(
      find.descendant(of: date, matching: find.text('2시간 15분')),
      findsOneWidget,
    );
    await shot('edited-dark');

    scroll().jumpTo(64);
    await settleStudyUi(t);
    final addedActions = find.byKey(const ValueKey('study-actions-10'));
    expect(addedActions.hitTestable(), findsOneWidget);
    await t.tap(addedActions);
    await settleStudyUi(t);
    await tapStudy(t, find.byKey(const ValueKey('study-delete-10')));
    await tapStudy(t, find.widgetWithText(FilledButton, '삭제'));
    expect(scroll().offset, closeTo(64, 1));
    await goTop();
    expect(summary('5시간 5분'), findsOneWidget);
    counts('6일', '8개');
    expect(find.byKey(const ValueKey('study-record-10')), findsNothing);
    await shot('deleted-dark');
    for (final method in ['POST', 'PATCH', 'DELETE']) {
      expect(
        fixture.requests.where((request) => request.method == method),
        hasLength(1),
      );
    }

    const earlierOffsets = [8, 9, 10, 11, 12, 13, 15, 16];
    fixture.history.addAll([
      for (final (index, daysAgo) in earlierOffsets.indexed)
        {
          'sessionId': 21 + index,
          'studyDate': isoDay(plusDays(fixture.today, -daysAgo)),
          'durationMinutes': 20,
          'inputMethod': 'MANUAL',
        },
    ]);
    await tapStudy(t, find.byKey(const ValueKey('history-period')));
    await tapStudy(t, find.byKey(const ValueKey('history-days-30')));
    expect(summary('8시간 45분'), findsOneWidget);
    counts('15일', '17개');
    await t.pump(const Duration(seconds: 4));
    await shot('period-30-dark');
    scroll().jumpTo(64);
    await settleStudyUi(t);
    expect(date.hitTestable(), findsOneWidget);
    await t.tap(date);
    await settleStudyUi(t);
    expect(record, findsNothing);
    expect(scroll().offset, closeTo(64, 1));
    await t.tap(date);
    await settleStudyUi(t);
    expect(record, findsOneWidget);
    expect(scroll().offset, closeTo(64, 1));

    final earlier = plusDays(fixture.today, -earlierOffsets.last);
    final lastDate = find.byKey(ValueKey('history-day-${isoDay(earlier)}'));
    await revealStudyRow(t, lastDate);
    if (earlier.month != fixture.today.month ||
        earlier.year != fixture.today.year) {
      final month = find.text('${earlier.year}년 ${earlier.month}월');
      await revealStudyRow(t, month);
      await Scrollable.ensureVisible(t.element(month), alignment: .42);
      await settleStudyUi(t);
      expect(month.hitTestable(), findsOneWidget);
    }
    await shot('months-dark');
    await revealStudyRow(t, lastDate);
    await tapStudy(t, lastDate);
    final lastRecord = find.byKey(const ValueKey('study-record-28'));
    await revealStudyRow(t, lastRecord);
    scroll().jumpTo(scroll().position.maxScrollExtent);
    await settleStudyUi(t);
    checkViewport();
    expect(scroll().position.extentAfter, closeTo(0, 1));
    final navTop = t.getTopLeft(find.byType(NavigationBar)).dy;
    expect(t.getBottomLeft(lastRecord).dy, lessThanOrEqualTo(navTop - 27));
    expect(lastRecord.hitTestable(), findsOneWidget);
    await shot('bottom-dark');

    darkMode.value = false;
    await settleStudyUi(t);
    checkViewport();
    await shot('bottom-light');
    await goTop();
    expect(scroll().position.extentBefore, 0);
    checkViewport();
    await shot('period-30-light');

    fixture.history.clear();
    final refresh = find.ancestor(
      of: find.byKey(const ValueKey('study-view-0')),
      matching: find.byType(RefreshIndicator),
    );
    await t.widget<RefreshIndicator>(refresh).onRefresh();
    await settleStudyUi(t);
    expect(find.text('이 기간에 저장한 기록이 없어요'), findsOneWidget);
    expect(fill(toolbarAdd), PaceColors.homeLight.surfaceSecondary);
    expect(fill(emptyAdd), PaceColors.homeLight.brand);
    await shot('empty-light');
    darkMode.value = true;
    await settleStudyUi(t);
    expect(fill(toolbarAdd), PaceColors.dark.surfaceSecondary);
    expect(fill(emptyAdd), PaceColors.dark.brand);
    await shot('empty-dark');
    await tapStudy(t, emptyAdd);
    await t.enterText(input, '30');
    await tapStudy(t, find.text('공부시간 저장'));
    await goTop();
    expect(fill(toolbarAdd), PaceColors.dark.brand);
    expect(emptyAdd, findsNothing);
    await shot('restored-dark');
    expect(t.takeException(), isNull);
    binding.reportData ??= {};
    binding.reportData!['study-timeline'] = {
      'data': 'isolated fixtures',
      'periods': [7, 30],
      'writesVerified': ['POST', 'PATCH', 'DELETE'],
    };
  });
}
