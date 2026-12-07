import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/data/study_models.dart';
import 'package:passpace_mobile/data/study_timer.dart';
import 'package:passpace_mobile/ui/design.dart';
import 'package:passpace_mobile/ui/focus_fluid.dart';
import 'package:passpace_mobile/ui/pace_colors.dart';
import 'package:passpace_mobile/ui/study_timer_progress.dart';
import 'package:passpace_mobile/ui/study_task_picker.dart';

import 'support/study_fixture.dart';
import 'study_records_test.dart' show openStudy, settleStudyUi, tapStudy;

Json planFor(StudyFixture f, {int id = 5, int version = 3, int minutes = 30}) =>
    {
      'planId': id,
      'planName': 'SAMPLE 계획',
      'versionNo': version,
      'startDate': isoDay(plusDays(f.today, -2)),
      'endDate': isoDay(plusDays(f.today, 10)),
      'tasks': [
        {
          'date': isoDay(f.today),
          'certificationName': 'SAMPLE 기사',
          'subjectName': 'SAMPLE 데이터베이스',
          'minutes': minutes,
          'creditedMinutes': 0,
        },
        {
          'date': isoDay(f.today),
          'certificationName': 'SAMPLE 다른 시험',
          'subjectName': 'SAMPLE 데이터베이스',
          'minutes': 200,
          'creditedMinutes': 0,
        },
        {
          'date': isoDay(plusDays(f.today, 1)),
          'certificationName': 'SAMPLE 기사',
          'subjectName': 'SAMPLE 데이터베이스',
          'minutes': 90,
          'creditedMinutes': 0,
        },
      ],
    };

Future<void> showProgress(
  WidgetTester t,
  StudyFixture f, {
  Duration elapsed = const Duration(minutes: 15),
  StudyTaskChoice? task,
  DateTime? date,
  bool selected = true,
  VoidCallback? forbidden,
  bool Function()? canRead,
  double? scale,
  Color? subjectColor,
  String label = '00:15:00',
  double maxDiameter = 320,
  StudyTimerPhase phase = StudyTimerPhase.paused,
  bool active = true,
  bool settle = true,
  bool reduceMotion = false,
}) async {
  if (f.session.account == null) await f.session.restore();
  await t.pumpWidget(
    MaterialApp(
      theme: paceTheme(),
      home: MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(scale ?? 1),
          disableAnimations: reduceMotion,
        ),
        child: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: StudyTimerProgress(
                api: f.session.account!,
                task: selected
                    ? task ?? StudyTaskChoice.from(f.planTasks[1])
                    : null,
                date: date ?? f.today,
                elapsed: elapsed,
                label: label,
                subjectColor: subjectColor,
                maxDiameter: maxDiameter,
                phase: phase,
                active: active,
                canRead: canRead ?? () => true,
                onForbidden: forbidden ?? () {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (settle) await settleStudyUi(t);
}

double? progress(WidgetTester t) => t
    .widget<CircularProgressIndicator>(
      find.byKey(const ValueKey('study-timer-progress')),
    )
    .value;

void main() {
  test('극단적인 과목색에서도 유체 전체가 같은 보조 글자 대비를 유지한다', () {
    for (final dark in [false, true]) {
      final theme = dark ? PaceColors.dark : PaceColors.homeLight;
      final caption = dark ? theme.textSecondary : theme.actionText;
      for (final accent in [
        Colors.black,
        Colors.white,
        Colors.yellow,
        Colors.blue,
        Colors.purple,
        Colors.teal,
      ]) {
        final tint = focusFluidColors(
          accent: accent,
          surface: theme.surface,
          caption: caption,
          dark: dark,
          energy: 1,
        );
        final ink = caption.computeLuminance();
        for (final stop in [
          tint.faceTop,
          tint.faceBottom,
          tint.backTop,
          tint.backBottom,
          tint.frontTop,
          tint.frontBottom,
        ]) {
          final fill = stop.computeLuminance();
          expect(
            (math.max(ink, fill) + .05) / (math.min(ink, fill) + .05),
            greaterThanOrEqualTo(4.5),
          );
        }
      }
    }
  });
  testWidgets('과목색 틴트와 긴 고정폭 숫자를 사용하고 자유 학습에는 달성률을 표시하지 않는다', (t) async {
    final f = StudyFixture();
    addTearDown(f.dispose);
    const dialFace = ValueKey('pace-dial-face');
    await showProgress(
      t,
      f,
      label: '123:45:06',
      subjectColor: const Color(0xff3972dc),
    );
    final blueFace =
        t.widget<DecoratedBox>(find.byKey(dialFace)).decoration
            as BoxDecoration;
    expect(blueFace.gradient, isNotNull);
    expect(find.text('123:45:06'), findsOneWidget);
    await showProgress(t, f, subjectColor: const Color(0xffc2577e));
    final roseFace =
        t.widget<DecoratedBox>(find.byKey(dialFace)).decoration
            as BoxDecoration;
    expect(roseFace.gradient, isNot(blueFace.gradient));
    await showProgress(t, f, selected: false);
    expect(progress(t), 0);
    expect(find.textContaining('%'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('목표 통과에만 파동이 발생하고 일시정지와 재개로 반복되지 않는다', (t) async {
    late StudyFixture f;
    f = StudyFixture(
      override: (r) async => r.url.path == '$plannerPath/saved'
          ? studyEnvelope({'plan': planFor(f)})
          : null,
    );
    addTearDown(f.dispose);
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 29, seconds: 59),
      phase: StudyTimerPhase.running,
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    addTearDown(
      () => t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 30),
      phase: StudyTimerPhase.running,
      settle: false,
    );
    await t.pump(const Duration(milliseconds: 160));
    final wave = find.byKey(const ValueKey('pace-dial-goal-wave'));
    final goal = find.text('목표 달성');
    expect(wave, findsNothing);
    expect(goal, findsNothing);
    expect(find.byKey(const ValueKey('pace-dial-fluid-pulse')), findsOneWidget);
    expect(
      t
          .widget<CircularProgressIndicator>(
            find.byKey(const ValueKey('study-timer-progress')),
          )
          .strokeWidth,
      greaterThanOrEqualTo(10.8),
    );
    await t.pump(const Duration(milliseconds: 90));
    expect(goal, findsOneWidget);
    final hiddenStatus = find.ancestor(
      of: find.text('집중하는 중'),
      matching: find.byWidgetPredicate(
        (widget) => widget is Opacity && widget.opacity == 0,
      ),
    );
    expect(hiddenStatus, findsOneWidget);
    await t.pump(const Duration(milliseconds: 110));
    expect(wave, findsOneWidget);
    expect(goal, findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final clock = find.byKey(const ValueKey('study-timer-clock'));
    final center = t.getCenter(clock);
    await t.pump(const Duration(milliseconds: 480));
    expect(wave, findsOneWidget);
    expect(goal, findsOneWidget);
    expect(t.getCenter(clock), center);
    await t.pump(const Duration(milliseconds: 290));
    expect(wave, findsNothing);
    expect(goal, findsNothing);
    expect(find.text('집중하는 중'), findsOneWidget);
    expect(t.getCenter(clock), center);
    await t.pumpAndSettle();
    expect(progress(t), 1);
    expect(find.byIcon(Icons.check_circle_rounded), findsNothing);
    expect(find.text('목표 달성'), findsNothing);
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 30),
      phase: StudyTimerPhase.paused,
    );
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 30, seconds: 1),
      phase: StudyTimerPhase.running,
      settle: false,
    );
    await t.pump(const Duration(milliseconds: 300));
    expect(wave, findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 31),
      phase: StudyTimerPhase.running,
      settle: false,
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(milliseconds: 300));
    expect(wave, findsNothing);
    expect(goal, findsNothing);
  });

  testWidgets('실제 누적 시간의 초과분만 별도의 링에 최대 한 바퀴 표시한다', (t) async {
    late StudyFixture f;
    f = StudyFixture(
      override: (r) async => r.url.path == '$plannerPath/saved'
          ? studyEnvelope({'plan': planFor(f, minutes: 60)})
          : null,
    );
    addTearDown(f.dispose);
    final extra = find.byKey(const ValueKey('pace-dial-overtime-ring'));
    await showProgress(t, f, elapsed: const Duration(hours: 1));
    expect(extra, findsNothing);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('배정 시간 도달'), findsNothing);
    for (final (minutes, fraction) in [
      (66, .1),
      (69, .15),
      (72, .2),
      (90, .5),
      (120, 1.0),
      (150, 1.0),
    ]) {
      await showProgress(t, f, elapsed: Duration(minutes: minutes));
      expect(progress(t), 1);
      expect(find.text('${minutes * 100 ~/ 60}%'), findsOneWidget);
      final bar = t.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('focus-subject-progress')),
      );
      expect(bar.value, 1);
      expect(
        t.widget<TweenAnimationBuilder<double>>(extra).tween.end,
        closeTo(fraction, .0001),
      );
    }
    await showProgress(
      t,
      f,
      selected: false,
      elapsed: const Duration(hours: 2),
    );
    expect(extra, findsNothing);
  });

  testWidgets('유체와 링은 같은 과목 달성률을 사용하고 자유 학습의 수위는 비어 있다', (t) async {
    late StudyFixture f;
    f = StudyFixture(
      override: (r) async => r.url.path == '$plannerPath/saved'
          ? studyEnvelope({'plan': planFor(f)})
          : null,
    );
    addTearDown(f.dispose);
    final fluid = find.byKey(const ValueKey('focus-fluid-surface'));
    await showProgress(t, f, elapsed: const Duration(minutes: 15));
    expect(fluid, findsOneWidget);
    expect(progress(t), .5);
    expect(find.text('선택 과목 · 오늘 누적'), findsOneWidget);
    await showProgress(t, f, selected: false);
    expect(find.textContaining('%'), findsNothing);
    expect(progress(t), 0);
  });

  testWidgets('수위는 링과 동기화되고 물결은 일시정지와 모션 감소에서 멈춘다', (t) async {
    late StudyFixture f;
    f = StudyFixture(
      empty: true,
      override: (r) async => r.url.path == '$plannerPath/saved'
          ? studyEnvelope({'plan': planFor(f, minutes: 60)})
          : null,
    );
    addTearDown(f.dispose);
    FocusFluidPainter fluid() =>
        t
                .widget<CustomPaint>(
                  find.byKey(const ValueKey('focus-fluid-surface')),
                )
                .painter!
            as FocusFluidPainter;
    for (final minutes in [0, 15, 30, 45, 60, 80]) {
      await showProgress(t, f, elapsed: Duration(minutes: minutes));
      expect(fluid().level.value, progress(t));
      expect(progress(t), (minutes / 60).clamp(0, 1));
    }
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 15),
      phase: StudyTimerPhase.running,
    );
    final before = fluid().phase.value;
    await t.pump(const Duration(milliseconds: 250));
    expect(fluid().phase.value, greaterThan(before));
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 15),
      phase: StudyTimerPhase.paused,
    );
    final stopped = fluid().phase.value;
    await t.pump(const Duration(seconds: 2));
    expect(fluid().phase.value, stopped);
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 15),
      phase: StudyTimerPhase.running,
      reduceMotion: true,
    );
    await t.pump(const Duration(seconds: 2));
    expect(fluid().phase.value, stopped);
    expect(progress(t), .25);
    await showProgress(
      t,
      f,
      elapsed: const Duration(minutes: 15),
      phase: StudyTimerPhase.running,
    );
    await t.pump(const Duration(milliseconds: 250));
    expect(fluid().phase.value, greaterThan(stopped));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final background = fluid().phase.value;
    await t.pump(const Duration(seconds: 1));
    expect(fluid().phase.value, background);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await showProgress(t, f, selected: false, phase: StudyTimerPhase.idle);
    expect(fluid().level.value, 0);
  });

  testWidgets('일반 글자 360폭에서 원형 시간과 측정 시작이 스크롤 없이 보인다', (t) async {
    t.view.physicalSize = const Size(360, 820);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final f = StudyFixture();
    addTearDown(f.dispose);
    await openStudy(t, f);
    await tapStudy(t, find.byKey(const ValueKey('study-timer-open')));
    expect(
      find.widgetWithText(FilledButton, '측정 시작').hitTestable(),
      findsOneWidget,
    );
  });
  testWidgets('과목 연결은 이전 계획 옵션 없이 현재 ACTIVE 과목만 제공한다', (t) async {
    final f = StudyFixture();
    addTearDown(f.dispose);
    f.planTasks.add({
      ...f.planTasks[1],
      'taskId': 900,
      'subjectName': 'SAMPLE 이전 과목',
      'planStatus': 'REPLACED',
    });
    await f.session.restore();
    await t.pumpWidget(
      MaterialApp(
        home: StudyTaskPicker(
          f.session,
          date: f.today,
          selectedId: null,
          onForbidden: () {},
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('이전 계획 포함'), findsNothing);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(find.text('SAMPLE 이전 과목'), findsNothing);
    expect(find.text('2개 과목'), findsOneWidget);
    expect(
      f.requests
          .where((r) => r.url.path == '/study/plan-tasks')
          .every((r) => r.url.queryParameters['includeReplaced'] == 'false'),
      isTrue,
    );
  });
  testWidgets('선택 날짜·시험·과목의 배정에만 이번 측정 비율을 표시한다', (t) async {
    late StudyFixture f;
    f = StudyFixture(
      override: (r) async => r.url.path == '$plannerPath/saved'
          ? studyEnvelope({'plan': planFor(f)})
          : null,
    );
    addTearDown(f.dispose);
    await showProgress(t, f);
    expect(progress(t), .5);
    expect(find.text('배정 30분'), findsOneWidget);
    expect(find.textContaining('배정 기준'), findsNothing);
    expect(find.textContaining('50%'), findsOneWidget);
    expect(find.byKey(const ValueKey('study-timer-clock')), findsOneWidget);
    final readCount = f.requests.length;
    await showProgress(t, f, elapsed: const Duration(hours: 1));
    expect(progress(t), 1);
    expect(find.text('200%'), findsOneWidget);
    expect(find.text('배정 시간 도달'), findsNothing);
    expect(f.requests.length, readCount);
    expect(f.requests.where((r) => r.method != 'GET'), isEmpty);
  });

  testWidgets('같은 날 같은 과목 여러 배정만 합치고 다음 날 시간을 가져오지 않는다', (t) async {
    late StudyFixture f;
    f = StudyFixture(
      override: (r) async {
        if (r.url.path != '$plannerPath/saved') return null;
        final plan = planFor(f, minutes: 10);
        (plan['tasks'] as List).add({
          'date': isoDay(f.today),
          'certificationName': 'SAMPLE 기사',
          'subjectName': 'SAMPLE 데이터베이스',
          'minutes': 20,
          'creditedMinutes': 0,
        });
        return studyEnvelope({'plan': plan});
      },
    );
    addTearDown(f.dispose);
    await showProgress(t, f);
    expect(progress(t), .5);
    await showProgress(t, f, date: plusDays(f.today, 2));
    expect(progress(t), 0);
    expect(find.textContaining('계획된 학습 없음'), findsOneWidget);
    expect(find.textContaining('100%'), findsNothing);
  });

  testWidgets('과목 미선택은 읽기 요청 없이 빈 원과 선택 안내를 표시한다', (t) async {
    final f = StudyFixture();
    addTearDown(f.dispose);
    await showProgress(t, f, selected: false);
    expect(progress(t), 0);
    expect(find.textContaining('과목 선택 시'), findsOneWidget);
    expect(
      f.requests.where(
        (r) =>
            r.url.path.contains('/saved') || r.url.path == '/study/plan-tasks',
      ),
      isEmpty,
    );
  });

  testWidgets('계획 ID·버전이 달라졌으면 옛 배정으로 원을 채우지 않는다', (t) async {
    late StudyFixture f;
    f = StudyFixture(
      override: (r) async => r.url.path == '$plannerPath/saved'
          ? studyEnvelope({'plan': planFor(f, id: 9, version: 4)})
          : null,
    );
    addTearDown(f.dispose);
    await showProgress(t, f);
    expect(progress(t), 0);
    expect(find.textContaining('다시 선택'), findsOneWidget);
  });

  testWidgets('현재 계획에 없는 과거 연결은 복원값을 바꾸지 않고 다시 선택 안내한다', (t) async {
    final f = StudyFixture();
    addTearDown(f.dispose);
    final old = StudyTaskChoice.from({
      ...f.planTasks[1],
      'taskId': 999,
      'planStatus': 'REPLACED',
    });
    await showProgress(t, f, task: old);
    expect(progress(t), 0);
    expect(find.textContaining('다시 선택'), findsOneWidget);
    expect(old.status, 'REPLACED');
  });

  testWidgets('같은 이름의 서로 다른 과목 ID는 모호한 배정을 합쳐 표시하지 않는다', (t) async {
    late StudyFixture f;
    f = StudyFixture(
      override: (r) async => r.url.path == '$plannerPath/saved'
          ? studyEnvelope({'plan': planFor(f)})
          : null,
    );
    f.planTasks.add({...f.planTasks[1], 'taskId': 503, 'subjectId': 13});
    addTearDown(f.dispose);
    await showProgress(t, f);
    expect(progress(t), 0);
    expect(find.textContaining('확인 불가'), findsOneWidget);
  });

  testWidgets('조회 실패 후 다시 불러오며 원은 무한 로딩으로 회전하지 않는다', (t) async {
    late StudyFixture f;
    var fail = true;
    f = StudyFixture(
      override: (r) async => r.url.path == '$plannerPath/saved'
          ? fail
                ? studyEnvelope({'ko': 'SAMPLE 실패'}, 503)
                : studyEnvelope({'plan': planFor(f)})
          : null,
    );
    addTearDown(f.dispose);
    await showProgress(t, f);
    expect(progress(t), 0);
    expect(find.textContaining('불러오기 실패'), findsOneWidget);
    fail = false;
    await t.tap(find.text('학습 시간 다시 불러오기'));
    await t.pumpAndSettle();
    expect(progress(t), .5);
  });

  testWidgets('계정이 바뀐 후 늦은 배정 응답은 표시하거나 권한 콜백하지 않는다', (t) async {
    final pending = Completer<http.Response>();
    late StudyFixture f;
    var valid = true, forbidden = 0;
    f = StudyFixture(
      override: (r) async =>
          r.url.path == '$plannerPath/saved' ? pending.future : null,
    );
    addTearDown(f.dispose);
    await showProgress(
      t,
      f,
      canRead: () => valid,
      forbidden: () => forbidden++,
    );
    valid = false;
    pending.complete(studyEnvelope({'ko': 'SAMPLE expired'}, 403));
    await t.pumpAndSettle();
    expect(forbidden, 0);
    expect(progress(t), 0);
  });

  for (final width in [320.0, 360.0, 412.0]) {
    for (final scale in [1.5, 2.0]) {
      testWidgets('원형 시간 $width 폭·$scale 글자에서 넘치지 않는다', (t) async {
        t.view.physicalSize = Size(width, 760);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        late StudyFixture f;
        f = StudyFixture(
          override: (r) async => r.url.path == '$plannerPath/saved'
              ? studyEnvelope({'plan': planFor(f, minutes: 100)})
              : null,
        );
        addTearDown(f.dispose);
        await showProgress(t, f, scale: scale, maxDiameter: 200);
        expect(t.takeException(), isNull);
        expect(progress(t), .15);
      });
    }
  }
}
