import 'dart:ui' show FrameTiming;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/data/study_models.dart';
import 'package:passpace_mobile/data/study_timer.dart';
import 'package:passpace_mobile/data/subject_colors.dart';
import 'package:passpace_mobile/main.dart';
import 'package:passpace_mobile/ui/design.dart'
    show athleticWhiteTheme, darkMode;
import 'package:passpace_mobile/ui/pace_dial.dart';
import 'package:passpace_mobile/ui/focus_fluid.dart';
import 'package:passpace_mobile/ui/study_records.dart';
import 'package:passpace_mobile/ui/study_timer_progress.dart';

import '../test/study_records_test.dart' show settleStudyUi, tapStudy;
import '../test/support/study_fixture.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Perfect Pulse Android review with isolated study data', (
    t,
  ) async {
    late final StudyFixture fixture;
    const subjects = [
      (501, 11, '소프트웨어 개발', 2, 1, 'purple'),
      (502, 12, '데이터 모델링의 이해', 32, 8, 'blue'),
      (503, 13, '데이터베이스 구축', 24, 18, 'teal'),
      (504, 14, 'SQL 기본 및 활용', 40, 0, 'rose'),
    ];
    const certification = '정보처리기사 필기';
    fixture = StudyFixture(
      empty: true,
      override: (request) async {
        if (request.url.path != '$plannerPath/saved') return null;
        return studyEnvelope({
          'plan': {
            'planId': 5,
            'versionNo': 3,
            'planName': '12월 학습 페이스',
            'startDate': isoDay(plusDays(fixture.today, -4)),
            'endDate': isoDay(plusDays(fixture.today, 14)),
            'tasks': [
              for (final (id, _, name, minutes, _, _) in subjects)
                {
                  'taskId': id,
                  'date': isoDay(fixture.today),
                  'certificationName': certification,
                  'subjectName': name,
                  'minutes': minutes,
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
        for (final (task, subject, name, _, _, _) in subjects)
          {
            'taskId': task,
            'planId': 5,
            'planVersion': 3,
            'planStatus': 'ACTIVE',
            'subjectId': subject,
            'subjectName': name,
            'certificationName': certification,
            'scheduledDate': isoDay(fixture.today),
          },
      ]);
    fixture.history.addAll([
      for (final (task, subject, name, _, recorded, _) in subjects)
        if (recorded > 0)
          {
            'sessionId': task - 500,
            'studyDate': isoDay(fixture.today),
            'durationMinutes': recorded,
            'taskId': task,
            'planId': 5,
            'subjectId': subject,
            'subjectName': name,
            'inputMethod': 'MANUAL',
          },
    ]);
    await fixture.session.restore();
    await SubjectColorPreferences(
      fixture.session.drafts,
      fixture.session.origin,
      fixture.session.user!.id,
    ).save({
      for (final (_, _, name, _, _, color) in subjects)
        SubjectColorPreferences.keyForNames(certification, name): color,
    });

    final timings = <FrameTiming>[];
    void collect(List<FrameTiming> batch) => timings.addAll(batch);
    binding.addTimingsCallback(collect);
    addTearDown(() => binding.removeTimingsCallback(collect));
    final initialDark = darkMode.value;
    addTearDown(() => darkMode.value = initialDark);

    Future<void> open() async {
      await t.pumpWidget(PassPaceApp(fixture.session));
      await settleStudyUi(t);
      await tapStudy(
        t,
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('기록'),
        ),
      );
    }

    Future<void> choose(int task) async {
      await tapStudy(t, find.text('과목 선택'));
      await tapStudy(t, find.byKey(ValueKey('study-task-$task')));
    }

    StudyTimer timer() => t
        .state<StudyRecordsScreenState>(find.byType(StudyRecordsScreen))
        .timer!;
    const ringKey = ValueKey('study-timer-progress');
    double? ring() =>
        t.widget<CircularProgressIndicator>(find.byKey(ringKey)).value;

    darkMode.value = false;
    await open();
    await binding.convertFlutterSurfaceToImage();
    await settleStudyUi(t);
    expect(ring(), 0);
    await binding.takeScreenshot('pace-free-light');

    await tapStudy(t, find.text('과목 선택'));
    expect(find.text('자유 학습'), findsOneWidget);
    await binding.takeScreenshot('pace-subject-picker-light');
    await tapStudy(t, find.byKey(const ValueKey('study-task-504')));
    expect(ring(), 0);
    await binding.takeScreenshot('pace-level-zero-light');

    await choose(501);
    expect(ring(), .5);
    expect(find.text('오늘 전체 목표'), findsOneWidget);
    await binding.takeScreenshot('pace-ready-purple-light');
    await choose(502);
    expect(ring(), .25);
    await binding.takeScreenshot('pace-ready-blue-light');

    darkMode.value = true;
    await settleStudyUi(t);
    await binding.takeScreenshot('pace-ready-blue-dark');
    await choose(504);
    expect(ring(), 0);
    await binding.takeScreenshot('pace-level-zero-dark');
    await choose(501);
    expect(ring(), .5);
    await binding.takeScreenshot('pace-ready-purple-dark');
    await choose(503);
    expect(ring(), .75);
    await binding.takeScreenshot('pace-level-three-quarters-dark');

    // Use the same persistence protocol as the real timer to approach the
    // threshold without requiring a long timed run during every review.
    await t.pumpWidget(const SizedBox.shrink());
    await settleStudyUi(t);
    var now = DateTime.utc(
      fixture.today.year,
      fixture.today.month,
      fixture.today.day,
      1,
    );
    var ticks = 0;
    final seed = StudyTimer(
      fixture.session.drafts,
      fixture.session.origin,
      fixture.session.user!.id,
      now: () => now,
      ticks: () => ticks,
    );
    await seed.restore();
    expect(
      await seed.choose(StudyTaskChoice.from(fixture.planTasks.first)),
      true,
    );
    expect(await seed.start(), true);
    ticks += 45000;
    now = now.add(const Duration(seconds: 45));
    expect(await seed.pause(), true);
    seed.dispose();

    await open();
    expect(timer().phase, StudyTimerPhase.paused);
    expect(timer().elapsed.inSeconds, 45);
    await binding.takeScreenshot('pace-paused-purple-dark');

    var sawWave = false;
    var observingWave = true;
    final marker = find.byKey(const ValueKey('pace-dial-goal-wave'));
    void observeWave(Duration _) {
      if (!observingWave) return;
      sawWave |= marker.evaluate().isNotEmpty;
      binding.addPostFrameCallback(observeWave);
    }

    binding.addPostFrameCallback(observeWave);
    await tapStudy(t, find.text('계속 측정'));
    final later = find.text('나중에');
    if (later.evaluate().isNotEmpty) await tapStudy(t, later);
    expect(timer().phase, StudyTimerPhase.running);
    await binding.takeScreenshot('pace-running-purple-dark');
    final dial = find.byType(PaceDial);
    expect(MediaQuery.disableAnimationsOf(t.element(dial)), false);
    expect(TickerMode.valuesOf(t.element(dial)).enabled, true);
    expect(t.widget<PaceDial>(dial).actualRatio, lessThan(1));
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    debugPrint('PERFECT_PULSE_REVIEW_READY');
    await timer().alignElapsed(56000);
    await t.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 135 && timer().elapsed.inSeconds < 63; i++) {
      await t.pump(const Duration(milliseconds: 65));
    }
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
    observingWave = false;
    debugPrint(
      'PACE_DIAL_LIVE_GOAL elapsed=${timer().elapsed.inSeconds}s '
      'wave=$sawWave lifecycle=${binding.lifecycleState}',
    );
    expect(sawWave, true);
    await settleStudyUi(t);
    expect(ring(), 1);
    expect(timer().phase, StudyTimerPhase.running);
    await binding.takeScreenshot('pace-achieved-purple-dark');
    final extra = find.byKey(const ValueKey('pace-dial-overtime-ring'));
    await timer().alignElapsed(84000);
    await settleStudyUi(t);
    await t.pump(const Duration(milliseconds: 240));
    await t.pump(const Duration(milliseconds: 50));
    expect(extra, findsOneWidget);
    expect(t.widget<PaceDial>(dial).actualRatio, closeTo(1.2, .01));
    await binding.takeScreenshot('pace-overtime-120-dark');
    darkMode.value = false;
    await settleStudyUi(t);
    expect(marker, findsNothing);
    await binding.takeScreenshot('pace-overtime-120-light');
    darkMode.value = true;
    await settleStudyUi(t);
    await tapStudy(t, find.widgetWithText(FilledButton, '일시정지'));
    await tapStudy(t, find.text('계속 측정'));
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('pace-dial-goal-wave')), findsNothing);
    await tapStudy(t, find.widgetWithText(FilledButton, '일시정지'));
    expect(timer().elapsed.inMinutes, 1);
    await tapStudy(t, find.text('기록 저장'));
    expect(
      fixture.requests.where(
        (r) => r.method == 'POST' && r.url.path == '/study/sessions',
      ),
      hasLength(1),
    );
    expect(timer().elapsed, Duration.zero);
    expect(ring(), 1);
    expect(find.text('배정 시간 도달'), findsNothing);
    await binding.takeScreenshot('pace-saved-purple-dark');
    await t.pump(const Duration(seconds: 2));

    for (final (elapsed, percent, dark) in [
      (0, 100, true),
      (24, 120, false),
      (24, 120, true),
      (60, 150, false),
      (120, 200, true),
      (150, 225, true),
    ]) {
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: athleticWhiteTheme(
            dark ? ThemeData.dark() : ThemeData.light(),
          ),
          home: Scaffold(
            body: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: StudyTimerProgress(
                  api: fixture.session.account!,
                  task: StudyTaskChoice.from(fixture.planTasks.first),
                  subjectColor: const Color(0xff8868d5),
                  date: fixture.today,
                  elapsed: Duration(seconds: elapsed),
                  label:
                      '00:${(elapsed ~/ 60).toString().padLeft(2, '0')}:${(elapsed % 60).toString().padLeft(2, '0')}',
                  canRead: () => true,
                  onForbidden: () {},
                  maxDiameter: 300,
                ),
              ),
            ),
          ),
        ),
      );
      await settleStudyUi(t);
      expect(find.text('$percent%'), findsOneWidget);
      expect(ring(), 1);
      expect(find.text('배정 시간 도달'), findsNothing);
      expect(extra, elapsed == 0 ? findsNothing : findsOneWidget);
      final mode = dark ? 'dark' : 'light';
      await binding.takeScreenshot('pace-exact-$percent-$mode');
    }

    final finishedInLiveFlow = sawWave;
    // Verify the short wave at a controlled frame. Screenshot conversion can
    // skip over this interval even when the full timer reaches its goal.
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    Future<void> renderDial(
      double fraction,
      int seconds, {
      double? actualRatio,
      bool reduceMotion = false,
      Color accent = const Color(0xff8868d5),
      bool dark = true,
    }) => t.pumpWidget(
      MaterialApp(
        theme: athleticWhiteTheme(dark ? ThemeData.dark() : ThemeData.light()),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(
            body: Center(
              child: PaceDial(
                diameter: 280,
                selection: accent,
                phase: StudyTimerPhase.running,
                elapsed: Duration(seconds: seconds),
                label: '00:01:00',
                accent: accent,
                fraction: fraction,
                actualRatio: actualRatio,
                active: true,
                allocation: '배정 2분',
              ),
            ),
          ),
        ),
      ),
    );
    await renderDial(.5, 30);
    await settleStudyUi(t);
    final fluid = find.byKey(const ValueKey('focus-fluid-surface'));
    double wavePhase() =>
        (t.widget<CustomPaint>(fluid).painter! as FocusFluidPainter)
            .phase
            .value;
    final phase = wavePhase();
    await t.pump(const Duration(milliseconds: 420));
    expect(wavePhase(), greaterThan(phase));
    await binding.takeScreenshot('pace-running-half-dark');
    await t.pump(const Duration(seconds: 2));
    timings.clear();
    for (var i = 0; i < 135; i++) {
      await t.pump(const Duration(milliseconds: 18));
    }
    final raster =
        timings.map((frame) => frame.rasterDuration.inMicroseconds).toList()
          ..sort();
    final build =
        timings.map((frame) => frame.buildDuration.inMicroseconds).toList()
          ..sort();

    await renderDial(.99, 59);
    await settleStudyUi(t);
    timings.clear();
    await renderDial(1, 60);
    var controlledWaveObserved = false;
    for (var i = 0; i < 73; i++) {
      await t.pump(const Duration(milliseconds: 18));
      controlledWaveObserved |= marker.evaluate().isNotEmpty;
    }
    expect(controlledWaveObserved, true);
    expect(marker, findsNothing);
    final pulseRaster =
        timings.map((frame) => frame.rasterDuration.inMicroseconds).toList()
          ..sort();
    await settleStudyUi(t);
    for (final (actual, expected) in [
      (1.1, .1),
      (1.2, .2),
      (1.5, .5),
      (2.0, 1.0),
    ]) {
      await renderDial(1, (actual * 60).round(), actualRatio: actual);
      await settleStudyUi(t);
      expect(
        t.widget<TweenAnimationBuilder<double>>(extra).tween.end,
        closeTo(expected, .0001),
      );
      expect(ring(), 1);
      if (actual != 1.2) {
        await binding.takeScreenshot(
          'pace-overtime-${(actual * 100).round()}-detail-dark',
        );
      }
    }
    await t.pumpWidget(const SizedBox.shrink());
    await renderDial(1, 120, actualRatio: 2);
    await settleStudyUi(t);
    expect(marker, findsNothing);
    await renderDial(.99, 59, actualRatio: .99, reduceMotion: true);
    await renderDial(1, 60, actualRatio: 1, reduceMotion: true);
    expect(ring(), 1);
    expect(marker, findsNothing);
    expect(extra, findsNothing);
    await settleStudyUi(t);
    final goalLabel = find.text('목표 달성');
    for (final (accent, dark) in [
      (const Color(0xff3972dc), true),
      (const Color(0xff17846f), true),
      (const Color(0xff8868d5), false),
    ]) {
      await renderDial(.99, 59, accent: accent, dark: dark);
      await settleStudyUi(t);
      expect(marker, findsNothing);
      await renderDial(1, 60, accent: accent, dark: dark);
      await t.pump(const Duration(milliseconds: 360));
      expect(marker, findsOneWidget);
      expect(goalLabel, findsOneWidget);
      await t.pump(const Duration(milliseconds: 900));
      expect(marker, findsNothing);
      expect(goalLabel, findsNothing);
    }
    binding.reportData ??= {};
    binding.reportData!['perfect-pulse'] = {
      'syntheticStudyData': true,
      'goalWaveObserved': controlledWaveObserved,
      'goalWaveObservedInLiveFlow': finishedInLiveFlow,
      'pulseAccentChecks': [
        'purple-dark',
        'blue-dark',
        'teal-dark',
        'purple-light',
      ],
      'frameSamples': raster.length,
      'rasterP90Microseconds': raster.isEmpty
          ? null
          : raster[(raster.length * .9).ceil() - 1],
      'rasterOver16ms': raster.where((time) => time > 16667).length,
      'buildP90Microseconds': build.isEmpty
          ? null
          : build[(build.length * .9).ceil() - 1],
      'pulseFrameSamples': pulseRaster.length,
      'pulseRasterP90Microseconds': pulseRaster.isEmpty
          ? null
          : pulseRaster[(pulseRaster.length * .9).ceil() - 1],
      'pulseRasterOver16ms': pulseRaster.where((time) => time > 16667).length,
      'timingWindow': '2.4 seconds of visible wave motion without screenshots',
    };
    expect(t.takeException(), isNull);
  });
}
