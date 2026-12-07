import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:passpace_mobile/data/api.dart';
import 'package:passpace_mobile/data/session.dart';
import 'package:passpace_mobile/main.dart';
import 'package:passpace_mobile/data/models.dart';
import 'package:passpace_mobile/ui/dashboard.dart';
import 'package:passpace_mobile/ui/design.dart';
import 'package:passpace_mobile/ui/pace_colors.dart';
import 'package:passpace_mobile/ui/plan_preview.dart';
import 'package:passpace_mobile/ui/plan_comparison.dart';

import 'support/draft_storage.dart';
import 'support/study_fixture.dart';
import 'timer_navigation_test.dart' show boot, nav;

Json samplePlanData() => {
  'planId': 1,
  'planName': 'SAMPLE',
  'versionNo': 1,
  'startDate': '2026-11-15',
  'endDate': '2026-11-21',
  'tasks': [
    {
      'date': '2026-11-15',
      'certificationName': '정보처리기사 필기 (2027~)',
      'subjectName': '데이터베이스 구축과 소프트웨어 개발 기초',
      'minutes': 960,
    },
  ],
};

SavedPlan samplePlan() => SavedPlan.from(samplePlanData());

class _Store implements SessionStore {
  String value = jsonEncode({'origin': emulatorOrigin, 'token': 'SAMPLE'});
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async {
    value = next;
  }
}

Future<void> screen(
  WidgetTester t,
  Widget child, {
  required double width,
  required double scale,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 720);
  await t.pumpWidget(
    MaterialApp(
      theme: paceTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: child),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  double contrast(Color a, Color b) {
    final l1 = a.computeLuminance(), l2 = b.computeLuminance();
    return l1 >= l2 ? (l1 + .05) / (l2 + .05) : (l2 + .05) / (l1 + .05);
  }

  testWidgets('다크 모드에서 비활성 버튼 안내에도 충분한 대비를 유지한다', (t) async {
    darkMode.value = true;
    addTearDown(() => darkMode.value = false);
    await screen(
      t,
      ColoredBox(
        color: pal.surface,
        child: const PrimaryAction('공부 가능시간을 선택해 주세요', null),
      ),
      width: 412,
      scale: 1,
    );
    final action = find.byType(FilledButton);
    expect(t.widget<FilledButton>(action).onPressed, isNull);
    final label = find.descendant(of: action, matching: find.byType(RichText));
    final material = find.descendant(
      of: action,
      matching: find.byType(Material),
    );
    final background = Color.alphaBlend(
      t.widget<Material>(material).color!,
      pal.surface,
    );
    final foreground = Color.alphaBlend(
      t.widget<RichText>(label).text.style!.color!,
      background,
    );
    expect(contrast(foreground, background), greaterThanOrEqualTo(4.5));
  });
  test('Athletic White 작은 글자, 상태 및 진행 그래픽의 대비', () {
    for (final colors in [
      PaceColors.light,
      PaceColors.homeLight,
      PaceColors.dark,
    ]) {
      for (final (foreground, background) in [
        (colors.text, colors.canvas),
        (colors.textSecondary, colors.canvas),
        (colors.textSecondary, colors.surface),
        (colors.textSecondary, colors.surfaceSecondary),
        (colors.textSecondary, colors.warningSurface),
        (colors.onBrand, colors.brand),
        (colors.actionText, colors.surface),
        (colors.actionText, colors.surfaceSecondary),
        (colors.success, colors.surface),
        (colors.warning, colors.surface),
        (colors.warning, colors.warningSurface),
        (colors.error, colors.surface),
      ]) {
        expect(
          contrast(foreground, background),
          greaterThanOrEqualTo(4.5),
          reason: '${foreground.toARGB32()} on ${background.toARGB32()}',
        );
      }
      for (final fill in [
        colors.progressFill,
        colors.goalRingFill,
        const Color(0xff8868d5),
        const Color(0xff17846f),
        const Color(0xffc66a2c),
      ]) {
        final edge = colors.graphicOutline(fill, colors.progressTrack) ?? fill;
        expect(contrast(edge, colors.progressTrack), greaterThanOrEqualTo(3));
        expect(contrast(edge, colors.surface), greaterThanOrEqualTo(3));
      }
    }
  });

  for (final (dark, canvas, brand) in [
    (false, Color(0xfff7f8fa), Color(0xffd0ef76)),
    (true, Color(0xff101722), Color(0xffc8e881)),
  ]) {
    testWidgets('홈에 Athletic White 적용 · 다크 모드 $dark', (t) async {
      final fixture = StudyFixture();
      darkMode.value = dark;
      addTearDown(() => darkMode.value = false);
      addTearDown(fixture.dispose);
      await boot(t, fixture);

      ThemeData screenTheme() =>
          Theme.of(t.element(find.byType(NavigationBar)));

      expect(screenTheme().scaffoldBackgroundColor, canvas);
      expect(screenTheme().navigationBarTheme.indicatorColor, brand);
      expect(find.text('오늘의 학습'), findsOneWidget);
      await nav(t, '내 정보');
      expect(screenTheme().scaffoldBackgroundColor, pal.paper);
      expect(screenTheme().colorScheme.primary, brand);
      await nav(t, '홈');
      expect(screenTheme().scaffoldBackgroundColor, canvas);
    });
  }

  testWidgets('다크 모드 전환 중에도 입력을 막지 않고 현재 탭을 유지한다', (t) async {
    final fixture = StudyFixture();
    FlutterSecureStorage.setMockInitialValues({});
    addTearDown(() => darkMode.value = false);
    addTearDown(fixture.dispose);
    await boot(t, fixture);
    await nav(t, '내 정보');

    final change = setDarkMode(true);
    Object? pointerError;
    try {
      GestureBinding.instance.handlePointerEvent(
        const PointerHoverEvent(position: Offset(1, 1)),
      );
    } catch (error) {
      pointerError = error;
    }
    await t.pumpAndSettle();
    expect(pointerError, isNull);
    await change;
    expect(await FlutterSecureStorage().read(key: darkModeKey), '1');
    expect(find.text('다크 모드'), findsOneWidget);
    await nav(t, '홈');
    final theme = Theme.of(t.element(find.byType(NavigationBar)));
    expect(theme.scaffoldBackgroundColor, PaceColors.dark.canvas);
  });

  testWidgets('과목 상세는 기존 배경과 라임 강조색을 사용한다', (t) async {
    final task = samplePlan().byDay.values.single.single;
    await t.pumpWidget(
      MaterialApp(
        theme: paceTheme(),
        home: Scaffold(
          appBar: AppBar(title: const Text('학습계획')),
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTaskDetails(context, task, onAsk: (_) {}),
              child: const Text('과목 상세 열기'),
            ),
          ),
        ),
      ),
    );
    final theme = Theme.of(t.element(find.byType(Scaffold)));
    expect(theme.scaffoldBackgroundColor, lightPalette.paper);
    expect(theme.appBarTheme.backgroundColor, lightPalette.paper);
    expect(theme.bottomSheetTheme.backgroundColor, Colors.white);
    expect(theme.colorScheme.primary, PaceColors.light.brand);
    expect(theme.navigationBarTheme.indicatorColor, PaceColors.light.brand);
    await t.tap(find.text('과목 상세 열기'));
    await t.pumpAndSettle();
    final sheet = t.widget<BottomSheet>(find.byType(BottomSheet));
    expect(
      sheet.backgroundColor ?? theme.bottomSheetTheme.backgroundColor,
      Colors.white,
    );
  });

  testWidgets('처리 중 표시도 비활성 버튼 배경에서 읽을 수 있다', (t) async {
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: paceTheme(),
        home: const Scaffold(
          body: Center(child: PrimaryAction('저장', null, busy: true)),
        ),
      ),
    );
    await t.pump();
    final progress = t.widget<CircularProgressIndicator>(
      find.byType(CircularProgressIndicator),
    );
    final fill = t
        .widget<Material>(
          find
              .descendant(
                of: find.byType(FilledButton),
                matching: find.byType(Material),
              )
              .first,
        )
        .color!;
    final foreground = progress.color ?? blue;
    final background = Color.alphaBlend(fill, Colors.white);
    final a = foreground.computeLuminance(), b = background.computeLuminance();
    final ratio = (a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05));
    expect(ratio, greaterThanOrEqualTo(3));
  });
  for (final width in [320.0, 360.0, 412.0]) {
    for (final scale in [1.5, 2.0]) {
      testWidgets('앱의 계획·프로필·목표: 너비 $width, 글자 $scale', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 720);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final client = MockClient((r) async {
          final Object data;
          if (r.url.path == '/auth/user-info') {
            data = {
              'loginId': 'SAMPLE',
              'nickname': '화면검증',
              'email': 'sample@example.invalid',
              'majorType': 'RELATED',
              'majorTypeLabel': '유사전공',
            };
          } else if (r.url.path == '/users/me/goal') {
            data = {
              'goal': {
                'dailyMinutes': 180,
                'targetExamDate': '2026-12-20',
                'familiarity': {},
              },
              'subjects': [],
              'examRounds': [],
            };
          } else if (r.url.path == '$plannerPath/catalog') {
            data = {
              'profileDailyMinutes': 180,
              'goals': [
                {
                  'key': 'sample',
                  'certificationName': 'SAMPLE 시험',
                  'suggestedExamDate': isoDay(plusDays(dayInSeoul(), 20)),
                  'subjects': [
                    {'subjectId': 1, 'name': 'SAMPLE 과목', 'baseHours': 10},
                  ],
                },
              ],
            };
          } else if (r.url.path == '$plannerPath/saved') {
            final p = samplePlanData();
            final today = dayInSeoul();
            p['startDate'] = isoDay(today);
            p['endDate'] = isoDay(plusDays(today, 7));
            p['tasks'][0]['date'] = isoDay(today);
            data = {'plan': p};
          } else {
            throw StateError(r.url.path);
          }
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({'status': 'SUCCESS', 'code': 200, 'data': data}),
            ),
            200,
          );
        });
        addTearDown(client.close);
        final session = Session(_Store(), client, drafts: MemoryDraftStorage());
        await session.restore();
        await t.pumpWidget(
          MediaQuery(
            data: MediaQueryData(
              size: Size(width, 720),
              textScaler: TextScaler.linear(scale),
            ),
            child: PassPaceApp(session),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.tap(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.text('학습계획'),
          ),
        );
        await t.pumpAndSettle();
        final scroll = find
            .descendant(
              of: find.byKey(const PageStorageKey('plan-scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        expect(
          find.byKey(const ValueKey('plan-month-calendar')),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
        await t.scrollUntilVisible(
          find.textContaining('오늘 ·'),
          260,
          scrollable: scroll,
        );
        expect(t.takeException(), isNull);
        await t.tap(find.text('내 정보').last);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        expect(find.text('학습계획 관리'), findsNothing);
        final planTab = find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('학습계획'),
        );
        await t.tap(planTab);
        await t.pumpAndSettle();
        await t.tap(planTab);
        await t.pumpAndSettle();
        await t.pumpAndSettle();
        await t.tap(find.byTooltip('학습계획 관리'));
        await t.pumpAndSettle();
        final create = find.byKey(const ValueKey('plan-menu-create'));
        await t.tap(create);
        await t.pumpAndSettle();
        final defaults = find.text('기본 학습 설정');
        await t.ensureVisible(defaults);
        await t.pumpAndSettle();
        await t.tap(defaults);
        await t.pumpAndSettle();
        await t.tap(find.text('기본값 수정'));
        await t.pumpAndSettle();
        expect(find.text('기본값 저장'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
      testWidgets('긴 과목·그래프·비교: 너비 $width, 글자 $scale', (t) async {
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        final p = samplePlan();
        final preview = Preview.from({
          'totalRemainingMinutes': 960,
          'totalShortfallMinutes': 0,
          'feasible': true,
          'notices': [],
          'days': [
            {'date': '2026-11-15', 'allocatedMinutes': 960, 'allocations': []},
          ],
          // 서버가 계산해 주는 "지금 쓰는 계획과의 차이"
          'comparison': {
            'planId': 1,
            'versionNo': 1,
            'token': '1:1',
            'beforeMinutes': p.on(DateTime(2026, 11, 15)).single.minutes,
            'afterMinutes': 0,
            'added': 0,
            'removed': 1,
            'adjusted': 0,
            'changes': [
              {
                'date': '2026-11-15',
                'certificationName': p.on(DateTime(2026, 11, 15)).single.exam,
                'subjectName': p.on(DateTime(2026, 11, 15)).single.subject,
                'before': p.on(DateTime(2026, 11, 15)).single.minutes,
                'after': 0,
              },
            ],
          },
        });
        await screen(
          t,
          ScrollBody(
            children: [
              TaskTile(p.on(DateTime(2026, 11, 15)).single, onTap: () {}),
              WeekLoad(preview.weekAt(0)),
              PlanComparisonSummary(
                preview.comparison!,
                feasible: preview.feasible,
              ),
            ],
          ),
          width: width,
          scale: scale,
        );
        expect(t.takeException(), isNull);
        final details = find.text('변경 상세 1건 보기');
        await t.ensureVisible(details);
        await t.tap(details);
        await t.pumpAndSettle();
        expect(find.text('계획 변경 상세'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  }
  testWidgets('작은 화면의 날짜 선택도 Android 터치 영역을 충족한다', (t) async {
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final semantics = t.ensureSemantics();
    try {
      await screen(
        t,
        ScrollBody(
          children: [
            WeekStrip(
              selected: DateTime(2026, 11, 15),
              today: DateTime(2026, 11, 15),
              plan: samplePlan(),
              change: (_) {},
            ),
          ],
        ),
        width: 320,
        scale: 1.5,
      );
      final day = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            (w.properties.label ?? '').contains('15일') &&
            w.properties.button == true,
      );
      expect(t.getSize(day).width, greaterThanOrEqualTo(48));
      final viewport = t.getRect(find.byType(HorizontalChoices));
      expect(t.getRect(day).left, greaterThanOrEqualTo(viewport.left - 1));
      expect(t.getRect(day).right, lessThanOrEqualTo(viewport.right + 1));
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
    } finally {
      semantics.dispose();
    }
  });
  testWidgets('큰 글자·키보드·긴 오류에서도 다음 버튼을 사용할 수 있다', (t) async {
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var pressed = 0;
    await screen(
      t,
      Column(
        children: [
          const Expanded(child: SingleChildScrollView(child: Text('입력 내용'))),
          StickyActions(
            '계획 미리보기',
            () => pressed++,
            onBack: () {},
            summary: '12개 시험 · 주 7일 · 하루 960분',
            error: '목표 시험일과 학습 시작일을 확인해 주세요. 입력한 내용은 보존됩니다. 날짜를 수정한 뒤 다시 계획을 확인해 주세요.',
          ),
        ],
      ),
      width: 320,
      scale: 2,
    );
    // A small visible area represents the space left above the keyboard.
    t.view.physicalSize = const Size(320, 420);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.tap(find.widgetWithText(FilledButton, '계획 미리보기'));
    expect(pressed, 1);
  });
}
