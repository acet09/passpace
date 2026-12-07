import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/data/study_models.dart';
import 'package:passpace_mobile/data/study_timer.dart';
import 'package:passpace_mobile/data/subject_colors.dart';
import 'package:passpace_mobile/ui/design.dart' show darkMode;
import 'package:passpace_mobile/ui/study_records.dart';
import 'package:passpace_mobile/ui/subject_color_picker.dart';

import '../test/study_records_test.dart' show settleStudyUi, tapStudy;
import '../test/support/study_fixture.dart';
import '../test/timer_navigation_test.dart' show boot, nav;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Home polish preserves plan credit and separates real and live time',
    (t) async {
      final initialTheme = darkMode.value;
      addTearDown(() => darkMode.value = initialTheme);
      darkMode.value = false;

      final today = dayInSeoul();
      final todayText = isoDay(today);
      final pastFree = plusDays(today, -1);
      final pastBoth = plusDays(today, -2);
      final pastEmpty = plusDays(today, -3);
      final future = plusDays(today, 7);
      const certification = '정보처리기사 필기';
      const subjects = [
        (501, '소프트웨어 개발', 40, 20, SubjectColorChoice.purple),
        (502, '데이터베이스 구축', 25, 20, SubjectColorChoice.teal),
        (503, 'SQL 기본 및 활용', 20, 10, SubjectColorChoice.blue),
        (504, '네트워크 보안', 15, 5, SubjectColorChoice.orange),
      ];
      var carried = false;
      var withPlan = true;
      final fixture = StudyFixture(
        empty: true,
        override: (request) async {
          if (request.url.path == '/api/certifications') {
            return studyEnvelope({'certifications': []});
          }
          if (request.url.path != '$plannerPath/saved') return null;
          return studyEnvelope({
            'plan': !withPlan
                ? null
                : {
                    'planId': 5,
                    'versionNo': 3,
                    'planName': '학습계획',
                    'startDate': isoDay(plusDays(today, -14)),
                    'endDate': isoDay(plusDays(future, 7)),
                    'tasks': [
                      for (final (id, name, goal, _, _) in subjects)
                        {
                          'taskId': id,
                          'date': todayText,
                          'subjectName': name,
                          'certificationName': certification,
                          'minutes': goal,
                          'creditedMinutes': 0,
                          if (carried && id == 501)
                            'carriedFromDate': isoDay(pastFree),
                        },
                      {
                        'taskId': 510,
                        'date': isoDay(pastBoth),
                        'subjectName': subjects.first.$2,
                        'certificationName': certification,
                        'minutes': 40,
                        'doneMinutes': 40,
                        'creditedMinutes': 40,
                      },
                      {
                        'taskId': 511,
                        'date': isoDay(future),
                        'subjectName': subjects.first.$2,
                        'certificationName': certification,
                        'minutes': 90,
                        'creditedMinutes': 0,
                      },
                    ],
                  },
          });
        },
      );
      addTearDown(fixture.dispose);
      fixture.planTasks
        ..clear()
        ..addAll([
          for (final (id, name, _, _, _) in subjects)
            {
              'taskId': id,
              'planId': 5,
              'planVersion': 3,
              'planStatus': 'ACTIVE',
              'subjectId': id + 100,
              'subjectName': name,
              'certificationName': certification,
              'scheduledDate': todayText,
            },
        ]);
      fixture.history.addAll([
        {
          'sessionId': 10,
          'studyDate': isoDay(pastFree),
          'durationMinutes': 30,
          'inputMethod': 'MANUAL',
        },
        {
          'sessionId': 11,
          'studyDate': isoDay(pastBoth),
          'durationMinutes': 40,
          'taskId': 510,
          'planId': 5,
          'subjectName': subjects.first.$2,
          'inputMethod': 'MANUAL',
        },
      ]);
      await fixture.session.restore();
      await SubjectColorPreferences(
        fixture.session.drafts,
        fixture.session.origin,
        fixture.session.user!.id,
      ).save({
        for (final (_, name, _, _, color) in subjects)
          SubjectColorPreferences.keyForNames(certification, name): color.name,
      });

      final ringFinder = find.byKey(const ValueKey('today-study-progress'));
      final actualFinder = find.byKey(const ValueKey('today-study-time'));
      final freeNote = find.byKey(const ValueKey('today-unlinked-note'));
      final carriedNote = find.text('밀린 분량 맨 앞 배치 · 오늘 진행률에 포함');
      final liveNote = find.text('측정 시간 포함');
      final calendar = find.byKey(const PageStorageKey('home-week-schedule'));
      Finder cell(DateTime date) =>
          find.byKey(ValueKey('home-week-day-${isoDay(date)}'));
      String actualTime() =>
          t.widget<Text>(actualFinder).textSpan!.toPlainText();
      CircularProgressIndicator ring() => t.widget(ringFinder);
      LinearProgressIndicator bar(int task) =>
          t.widget(find.byKey(ValueKey('today-task-progress-$task')));

      Future<void> reopen() async {
        await t.pumpWidget(const SizedBox.shrink());
        await settleStudyUi(t);
        await boot(t, fixture);
      }

      Future<void> shot(String name) async {
        await settleStudyUi(t);
        await binding.takeScreenshot('pace-home-$name');
      }

      Future<void> reveal(Finder finder, {double alignment = .06}) async {
        await Scrollable.ensureVisible(t.element(finder), alignment: alignment);
        await settleStudyUi(t);
      }

      void setTodayRecords({
        bool full = false,
        bool extra = false,
        bool free = true,
      }) {
        fixture.history.removeWhere(
          (record) => record['studyDate'] == todayText,
        );
        fixture.history.addAll([
          for (final (id, name, goal, completed, _) in subjects)
            {
              'sessionId': id - 480,
              'studyDate': todayText,
              'durationMinutes':
                  (full ? goal : completed) + (extra && id == 501 ? 25 : 0),
              'taskId': id,
              'planId': 5,
              'subjectId': id + 100,
              'subjectName': name,
              'inputMethod': 'MANUAL',
            },
          if (free)
            {
              'sessionId': 40,
              'studyDate': todayText,
              'durationMinutes': 40,
              'inputMethod': 'MANUAL',
            },
        ]);
      }

      await boot(t, fixture);
      await binding.convertFlutterSurfaceToImage();
      expect(actualTime(), '0분');
      expect(ring().value, 0);
      expect(ring().color, Colors.transparent);
      for (final (id, _, _, _, color) in subjects) {
        expect(bar(id).value, 0);
        expect(bar(id).valueColor?.value, Colors.transparent);
        expect(bar(id).color, color.color);
      }
      expect(find.textContaining('목표까지'), findsNothing);
      expect(liveNote, findsNothing);
      expect(carriedNote, findsNothing);
      await shot('zero');

      setTodayRecords();
      await reopen();
      expect(actualTime(), '1시간 35분');
      expect(ring().value, .55);
      expect(ring().color, const Color(0xffb5d952));
      expect(find.text('목표까지 45분'), findsOneWidget);
      expect(find.text('실제 1시간 35분'), findsOneWidget);
      expect(
        t
            .widget<Text>(find.byKey(ValueKey('home-week-percent-$todayText')))
            .data,
        '55%',
      );
      expect(t.widget<Text>(freeNote).data, contains('40분 · 달성률 제외'));
      for (final (id, _, goal, completed, color) in subjects) {
        expect(bar(id).value, completed / goal);
        expect(bar(id).color, color.color);
      }
      await shot('progress-light');
      darkMode.value = true;
      await settleStudyUi(t);
      expect(actualTime(), '1시간 35분');
      expect(ring().value, .55);
      expect(ring().color, const Color(0xffc8e881));
      final iconContrasts = <String, double>{};
      for (final (id, _, _, _, color) in subjects) {
        final badge = find.byKey(ValueKey('today-task-color-$id'));
        final icon = t.widget<Icon>(
          find.descendant(of: badge, matching: find.byType(Icon)),
        );
        final surface =
            (t.widget<DecoratedBox>(badge).decoration as BoxDecoration).color!;
        final first = icon.color!.computeLuminance();
        final second = surface.computeLuminance();
        final contrast =
            (math.max(first, second) + .05) / (math.min(first, second) + .05);
        expect(contrast, greaterThanOrEqualTo(4.5));
        expect(bar(id).color, color.color);
        iconContrasts[color.name] = contrast;
      }
      await shot('progress-dark');
      darkMode.value = false;
      await settleStudyUi(t);

      Future<void> goToWeek(DateTime date, DateTime shown) async {
        final first = plusDays(shown, 1 - shown.weekday);
        if (date.isBefore(first)) await tapStudy(t, find.byTooltip('이전 주'));
        if (date.isAfter(plusDays(first, 6))) {
          await tapStudy(t, find.byTooltip('다음 주'));
        }
        expect(cell(date), findsOneWidget);
      }

      await reveal(calendar);
      await goToWeek(pastFree, today);
      await tapStudy(t, cell(pastFree));
      expect(t.widget<Semantics>(cell(pastFree)).properties.selected, isTrue);
      expect(
        t.widget<Semantics>(cell(pastFree)).properties.label,
        contains('기록 있음'),
      );
      final mark = find.descendant(
        of: cell(pastFree),
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      );
      expect(mark, findsOneWidget);
      if (cell(today).evaluate().isNotEmpty) {
        expect(t.widget<Semantics>(cell(today)).properties.selected, isFalse);
        expect(
          t.widget<Semantics>(cell(today)).properties.label,
          contains('오늘'),
        );
      }
      expect(find.text('실제 30분'), findsOneWidget);
      expect(find.text('예정 없음'), findsOneWidget);
      expect(actualTime(), '30분');
      Scrollable.of(t.element(calendar)).position.jumpTo(0);
      await shot('weekly-selection');
      await goToWeek(pastBoth, pastFree);
      await tapStudy(t, cell(pastBoth));
      expect(find.text('예정 40분'), findsOneWidget);
      expect(find.text('실제 40분'), findsOneWidget);
      await goToWeek(pastEmpty, pastBoth);
      await tapStudy(t, cell(pastEmpty));
      expect(find.text('일정 없음'), findsOneWidget);
      expect(find.text('실제 기록 없음'), findsOneWidget);
      await reopen();
      await reveal(calendar);
      await tapStudy(t, find.byTooltip('다음 주'));
      expect(t.widget<Semantics>(cell(future)).properties.selected, isTrue);
      expect(
        t.widget<Semantics>(cell(future)).properties.label,
        contains('1시간 30분'),
      );
      expect(find.text('예정 1시간 30분'), findsOneWidget);
      expect(find.text('실제 기록 없음'), findsOneWidget);
      await tapStudy(t, find.byTooltip('이전 주'));
      expect(cell(today), findsOneWidget);

      setTodayRecords(full: true, free: false);
      await reopen();
      expect(ring().value, 1);
      expect(find.text('목표 달성'), findsOneWidget);
      expect(find.textContaining('목표보다'), findsNothing);
      await shot('goal');

      setTodayRecords(full: true, extra: true, free: false);
      await reopen();
      expect(ring().value, 1);
      expect(actualTime(), '2시간 5분');
      expect(find.text('목표보다 25분 더 공부'), findsOneWidget);
      await shot('over-goal');

      carried = true;
      setTodayRecords(full: true, free: false);
      await reopen();
      expect(carriedNote, findsNothing);
      setTodayRecords();
      await reopen();
      expect(carriedNote, findsOneWidget);
      expect(liveNote, findsNothing);
      await shot('carried');

      final timer = t
          .state<StudyRecordsScreenState>(
            find.byType(StudyRecordsScreen, skipOffstage: false),
          )
          .timer!;
      expect(
        await timer.choose(StudyTaskChoice.from(fixture.planTasks.first)),
        isTrue,
      );
      expect(await timer.start(), isTrue);
      await timer.alignElapsed(const Duration(minutes: 12).inMilliseconds);
      await settleStudyUi(t);
      expect(timer.phase, StudyTimerPhase.running);
      expect(actualFinder, findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == '학습 달성률' &&
              widget.properties.value == '67%',
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      await shot('running-timer');
      expect(await timer.pause(), isTrue);
      await nav(t, '홈');
      expect(actualTime(), '1시간 47분');
      expect(ring().value, closeTo(.67, .001));
      expect(liveNote, findsOneWidget);
      await shot('live');

      expect(await timer.beginSave(), isTrue);
      await fixture.session.account!.saveStudySession(
        today,
        12,
        task: timer.task,
      );
      await timer.complete();
      await settleStudyUi(t);
      expect(actualTime(), '1시간 47분');
      expect(ring().value, .67);
      expect(liveNote, findsNothing);

      withPlan = false;
      await reopen();
      expect(actualTime(), '1시간 47분');
      expect(find.text('학습 목표 없음'), findsOneWidget);
      expect(ring().value, 0);
      expect(ring().color, Colors.transparent);
      expect(find.text('0%'), findsNothing);
      expect(find.textContaining('목표까지'), findsNothing);
      await shot('no-plan');
      expect(t.takeException(), isNull);
      binding.reportData ??= {};
      binding.reportData!['home-polish'] = {
        'source': 'isolated study history and saved-plan responses',
        'sameRecords': {
          'actualMinutes': 95,
          'creditedMinutes': 55,
          'freeMinutes': 40,
        },
        'timer': {'liveMinutes': 12, 'beforeSave': 107, 'afterSave': 107},
        'icons': iconContrasts,
        'weeklySelectionAndNavigation': true,
      };
    },
  );
}
